"""Read-only preflight for Meu Gado disaster recovery. No import/restore commands."""
import hashlib
import hmac
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile
from urllib.parse import parse_qsl, unquote, urlsplit

TEST_REF = "aclnxiopmlaolvnwqjce"
PROD_REF = "eghqluvfvawiynzobaza"
MAX_BYTES = 512 * 1024 * 1024
MEMBERS = {"roles.sql", "schema.sql", "data.sql"}
SUPABASE_CA = Path(__file__).resolve().parent / "certs" / "supabase-prod-ca-2021.crt"
SUPABASE_CA_SHA256 = "700723581420dd1ac98fd7e9ac529f0ef210eadcaf87fc868a3ad7d114c2f3b7"


class TargetError(ValueError):
    """Only fixed, non-secret messages are allowed in this exception."""


def target_parameters(uri, confirmation):
    if confirmation != TEST_REF:
        raise TargetError("Identificador de confirmação incorreto.")
    if not uri:
        raise TargetError("Segredo RESTORE_TEST_DB_URL ausente.")
    if any(c.isspace() for c in uri):
        raise TargetError("URI do segredo contém espaços ou quebras de linha.")
    try:
        u = urlsplit(uri)
        opts = parse_qsl(u.query, keep_blank_values=True, strict_parsing=True)
        if (u.scheme not in ("postgresql", "postgres") or
                u.username != "postgres." + TEST_REF or
                not re.fullmatch(r"aws-[0-9]+-us-west-2\.pooler\.supabase\.com", u.hostname or "") or
                u.port != 5432 or u.path != "/postgres" or
                u.fragment or not u.password or
                opts not in ([], [("sslmode", "require")], [("sslmode", "verify-full")])):
            raise ValueError
    except (ValueError, TypeError):
        raise TargetError("URI não corresponde ao Session pooler autorizado; confira usuário, host, porta e parâmetros.") from None
    # Do not pass a URI or password on the command line. Ignore URI overrides.
    return {"PGHOST": u.hostname, "PGPORT": "5432",
            "PGUSER": u.username, "PGPASSWORD": unquote(u.password),
            "PGDATABASE": "postgres", "PGSSLMODE": "verify-full",
            "PGSSLROOTCERT": str(SUPABASE_CA),
            "PGCONNECT_TIMEOUT": "10", "PGGSSENCMODE": "disable", "LC_ALL": "C"}


def verify_run(run, run_id, repository):
    if (str(run.get("id")) != run_id or run.get("conclusion") != "success" or
            run.get("status") != "completed" or run.get("head_branch") != "main" or
            run.get("path") != ".github/workflows/supabase-backup.yml" or
            run.get("repository", {}).get("full_name", "").lower() != repository.lower()):
        raise ValueError("Execução de origem não é um backup oficial bem-sucedido da main.")


def verify_digest(folder):
    files = list(folder.iterdir())
    archives = [p for p in files if re.fullmatch(r"meu-gado-supabase-[0-9TZ-]+\.tar\.gz\.enc", p.name)]
    if len(files) != 2 or len(archives) != 1:
        raise ValueError("Artefato inesperado.")
    archive = archives[0]
    checksum = folder / (archive.name + ".sha256")
    if any(p.is_symlink() or not p.is_file() for p in files):
        raise ValueError("Artefato contém entrada inválida.")
    if archive.stat().st_size > MAX_BYTES or checksum.stat().st_size > 4096:
        raise ValueError("Artefato fora do limite.")
    match = re.fullmatch(r"([a-fA-F0-9]{64})[ \t]+(?:\*| )?(?:backup/)?"+re.escape(archive.name)+r"\n?",checksum.read_text(encoding="ascii"))
    if not match:
        raise ValueError("Manifesto SHA-256 inválido.")
    with archive.open("rb") as f:
        actual = hashlib.file_digest(f, "sha256").hexdigest()
    if not hmac.compare_digest(actual, match.group(1).lower()):
        raise ValueError("Checksum SHA-256 divergente.")
    return archive


def verify_tar(path):
    # Never extract or execute SQL. Reject links, duplicate entries and oversized dumps.
    names = set()
    total = 0
    with tarfile.open(path, "r:gz") as tar:
        for item in tar:
            if item.name not in MEMBERS or item.name in names or not item.isfile() or item.size <= 0:
                raise ValueError("Conteúdo do backup inesperado.")
            names.add(item.name)
            total += item.size
            if total > MAX_BYTES:
                raise ValueError("Conteúdo descomprimido acima do limite.")
    if names != MEMBERS:
        raise ValueError("Arquivos SQL obrigatórios ausentes.")


def verify_backup(folder):
    archive = verify_digest(folder)
    if not os.environ.get("BACKUP_ENCRYPTION_PASSWORD"):
        raise ValueError("Segredo de criptografia indisponível.")
    with tempfile.TemporaryDirectory(prefix="mg-restore-preflight-") as tmp:
        decrypted = Path(tmp) / "backup.tar.gz"
        result = subprocess.run(
            ["openssl", "enc", "-d", "-aes-256-cbc", "-pbkdf2", "-iter", "200000",
             "-pass", "env:BACKUP_ENCRYPTION_PASSWORD", "-in", str(archive), "-out", str(decrypted)],
            env={"PATH": os.environ["PATH"], "BACKUP_ENCRYPTION_PASSWORD": os.environ["BACKUP_ENCRYPTION_PASSWORD"]},
            capture_output=True, timeout=180)
        if result.returncode:
            raise ValueError("Falha de descriptografia.")
        verify_tar(decrypted)


def connection_failure(stderr):
    # Never return raw driver output; classify with fixed messages only.
    error = stderr.lower()
    for needles, message in [
        (("certificate verify failed", "certificate verification failed", "root certificate", "does not match host", "certificate has expired", "self-signed certificate"), "Verificação TLS do certificado falhou."),
        (("password authentication failed", "authentication failed", "wrong password", "invalid password"), "Falha de autenticação do segredo de testes."),
        (("tenant or user not found", "tenant not found", "user not found"), "Pooler não reconheceu o projeto ou usuário de testes."),
        (("could not translate host name", "name or service not known", "temporary failure in name resolution"), "Falha DNS do pooler de testes."),
        (("timeout", "timed out", "connection refused", "network is unreachable"), "Falha de rede ou tempo limite."),
        (("permission denied", "does not exist", "read-only transaction"), "Consulta de validação rejeitada pelo banco de testes."),
        (("unsupported startup parameter", "unsupported startup option"), "Pooler rejeitou parâmetro inicial de conexão."),
    ]:
        if any(needle in error for needle in needles):
            return message
    return "Conexão TLS ou consulta de testes falhou (erro não classificado)."


def verify_ca(path):
    try:
        actual = hashlib.sha256(path.read_bytes()).hexdigest()
    except OSError:
        raise TargetError("Certificado CA oficial ausente.") from None
    if not hmac.compare_digest(actual, SUPABASE_CA_SHA256):
        raise TargetError("Integridade do certificado CA oficial não confere.")


def check_target(params):
    verify_ca(Path(params["PGSSLROOTCERT"]))
    sql = """SELECT json_build_object(
        'version', current_setting('server_version_num')::int,
        'read_only', current_setting('transaction_read_only'),
        'public_tables', (SELECT count(*) FROM pg_tables WHERE schemaname='public'),
        'auth_users', (SELECT count(*) FROM auth.users),
        'storage_objects', (SELECT count(*) FROM storage.objects),
        'external_extensions', (SELECT count(*) FROM pg_extension WHERE extname IN ('pg_cron','pg_net','http','postgres_fdw','dblink'))
    );"""
    result = subprocess.run(
        ["psql", "-X", "-w", "-qAt", "-v", "ON_ERROR_STOP=1",
         "-c", "BEGIN READ ONLY;", "-c", "SET LOCAL statement_timeout = 15000;",
         "-c", sql, "-c", "ROLLBACK;"],
        env={"PATH": os.environ["PATH"], **params}, capture_output=True, text=True, timeout=30)
    if result.returncode:
        raise TargetError(connection_failure(result.stderr))
    info = json.loads(result.stdout)
    if (not 170000 <= info["version"] < 180000 or info["read_only"] != "on" or
            any(info[k] != 0 for k in ("public_tables", "auth_users", "storage_objects", "external_extensions"))):
        raise TargetError("Destino não é PostgreSQL 17 vazio e isolado; operação bloqueada.")


def main():
    if len(sys.argv) != 3:
        raise ValueError("Argumentos inválidos.")
    if sys.argv[1] == "verify-run":
        verify_run(json.load(sys.stdin), sys.argv[2], os.environ["GITHUB_REPOSITORY"])
        print("Origem oficial validada.")
    elif sys.argv[1] == "check-backup":
        verify_backup(Path(sys.argv[2]))
        print("SHA-256, descriptografia e estrutura do backup validados; SQL não executado.")
    elif sys.argv[1] == "check-target":
        params = target_parameters(os.environ.get("RESTORE_TEST_DB_URL", ""), sys.argv[2])
        print("Formato da URI e destino autorizado validados; iniciando conexão TLS.")
        check_target(params)
        print("Destino de testes vazio, versão 17, conexão TLS e consulta somente leitura validados.")
    else:
        raise ValueError("Operação inválida.")


if __name__ == "__main__":
    try:
        main()
    except TargetError as exc:
        print("Preflight bloqueado: " + str(exc), file=sys.stderr)
        sys.exit(1)
    except (ValueError, OSError, tarfile.TarError, subprocess.SubprocessError, KeyError):
        # No exception payload: credentials and SQL dumps must not reach Actions logs.
        print("Preflight bloqueado. Revise origem, segredo, integridade ou isolamento do destino.", file=sys.stderr)
        sys.exit(1)
