"""Static recovery inventory. Never executes SQL or connects to a database."""
import os
import re
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

from scripts.restore_preflight import verify_digest, verify_tar

COPY = re.compile(rb'^COPY\s+(?:"([^"\r\n]+)"|([a-zA-Z_][a-zA-Z_0-9]*))\s*\.\s*(?:"[^"\r\n]+"|[a-zA-Z_][a-zA-Z_0-9]*)\s*\(.*\)\s+FROM stdin;\s*$', re.I)
RULES = {
    "extensions": rb'\bCREATE\s+EXTENSION\b',
    "roles_privileges": rb'\b(?:CREATE|ALTER)\s+ROLE\b|\b(?:GRANT|REVOKE)\b',
    "functions_triggers": rb'\b(?:CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION|CREATE\s+(?:EVENT\s+)?TRIGGER)\b',
    "rls_policies": rb'\b(?:CREATE\s+POLICY|ENABLE\s+ROW\s+LEVEL\s+SECURITY)\b',
    "external_indicators": rb'\b(?:pg_net|pg_cron|dblink|postgres_fdw|http_request|cron\.|net\.|webhook|https?://)',
    "program_or_foreign": rb'\b(?:COPY\b[^\n]*\bPROGRAM|CREATE\s+(?:FOREIGN\s+DATA\s+WRAPPER|SERVER|USER\s+MAPPING|EVENT\s+TRIGGER))\b',
    "psql_meta": rb'(?m)^\s*\\(?!restrict\b|unrestrict\b)',
}
PATTERNS = {name: re.compile(pattern, re.I) for name, pattern in RULES.items()}
SCHEMA_GROUPS = {"public", "auth", "storage", "vault", "other"}


def inspect_tar(path):
    verify_tar(path)
    flags = {k: False for k in PATTERNS}
    groups = set()
    nonempty = set()
    blocks = 0
    with tarfile.open(path, "r:gz") as archive:
        for member in archive:
            stream = archive.extractfile(member)
            if stream is None:
                raise ValueError("Invalid member.")
            with stream:
                if member.name != "data.sql":
                    # Scan definitions in memory, never print matches or names.
                    content = stream.read()
                    for name, pattern in PATTERNS.items():
                        flags[name] |= bool(pattern.search(content))
                    continue
                group = None
                for line in stream:
                    if group is not None:
                        if line.rstrip(b"\r\n") == b"\\.":
                            group = None
                        else:
                            nonempty.add(group)
                        continue
                    match = COPY.match(line)
                    if match:
                        schema = (match.group(1) or match.group(2)).decode("ascii", "replace").lower()
                        group = schema if schema in SCHEMA_GROUPS else "other"
                        groups.add(group)
                        blocks += 1
                    elif re.match(rb"^\s*(?:COPY|INSERT\s+INTO)\b", line, re.I):
                        raise ValueError("Unexpected data dump format.")
                    else:
                        for name, pattern in PATTERNS.items():
                            flags[name] |= bool(pattern.search(line))
                if group is not None:
                    raise ValueError("Unterminated COPY block.")
    return flags, groups, nonempty, blocks


def run(folder):
    encrypted = verify_digest(folder)
    password = os.environ.get("BACKUP_ENCRYPTION_PASSWORD")
    if not password:
        raise ValueError("Missing secret.")
    with tempfile.TemporaryDirectory(prefix="mg-recovery-inventory-") as tmp:
        plain = Path(tmp) / "backup.tar.gz"
        proc = subprocess.run(
            ["openssl", "enc", "-d", "-aes-256-cbc", "-pbkdf2", "-iter", "200000",
             "-pass", "env:BACKUP_ENCRYPTION_PASSWORD", "-in", str(encrypted), "-out", str(plain)],
            env={"PATH": os.environ["PATH"], "BACKUP_ENCRYPTION_PASSWORD": password},
            capture_output=True, timeout=180)
        if proc.returncode:
            raise ValueError("Decryption failed.")
        flags, groups, nonempty, blocks = inspect_tar(plain)
    print("Inspeção estática concluída; nenhum SQL executado.")
    print("Blocos COPY encontrados: " + ("sim" if blocks else "não"))
    for group in sorted(SCHEMA_GROUPS):
        print("Grupo " + group + ": " + ("com linhas" if group in nonempty else "blocos vazios" if group in groups else "não identificado"))
    for name, present in sorted(flags.items()):
        print("Indicador " + name + ": " + ("presente" if present else "não identificado"))
    print("Indicadores heurísticos; ausência de indicador não prova segurança. Nenhum dado, nome de tabela, URL ou conteúdo SQL exibido.")


if __name__ == "__main__":
    try:
        if len(sys.argv) != 2:
            raise ValueError("Invalid arguments.")
        run(Path(sys.argv[1]))
    except (ValueError, OSError, tarfile.TarError, subprocess.SubprocessError, KeyError):
        print("Inventário bloqueado; formato ou integridade requer revisão privada.", file=sys.stderr)
        sys.exit(1)
