"""Read-only structural audit of encrypted PostgreSQL dumps. No SQL execution."""
import os
import json
import re
import sys
import tarfile
import tempfile
import subprocess
from pathlib import Path
from collections import Counter
from pglast import parse_sql, ast
from restore_preflight import verify_digest, verify_tar

MANAGED = {"auth", "storage", "realtime", "vault", "extensions", "cron", "net",
           "supabase_migrations", "graphql", "graphql_public", "pg_catalog", "information_schema"}
META = re.compile(r"^\\(restrict|unrestrict) ([A-Za-z0-9]+)\s*$")
COPY_START = re.compile(r"^\s*COPY\b", re.I)
EXTERNAL = re.compile(r"\b(?:pg_net|pg_cron|postgres_fdw|dblink|http_request|cron\.|net\.|webhook|https?://)", re.I)

def sql_text(lines):
    """Remove and validate pg_dump psql wrappers; refuse other metacommands."""
    active = None
    out = []
    for line in lines:
        if line.lstrip().startswith("\\"):
            m = META.fullmatch(line.strip())
            if not m:
                raise ValueError("unexpected metacommand")
            kind, key = m.groups()
            if kind == "restrict" and active is None:
                active = key
            elif kind == "unrestrict" and active == key:
                active = None
            else:
                raise ValueError("unexpected wrapper")
        else:
            out.append(line)
    if active is not None:
        raise ValueError("unclosed wrapper")
    return "".join(out)

def relation(r):
    if not isinstance(r, ast.RangeVar) or r.catalogname:
        return None
    return (r.schemaname or "", r.relname)

def enumname(x):
    return getattr(x, "name", str(x))

def classify(statements, counts, tables, references, flags, known=None):
    if known is None:
        known = set()
    for raw in statements:
        n = raw.stmt
        name = type(n).__name__
        counts[name] += 1
        if name in {"CreateForeignServerStmt", "CreateFdwStmt", "CreateUserMappingStmt",
                    "CreateForeignTableStmt", "CreateEventTrigStmt", "AlterEventTrigStmt",
                    "CreateSubscriptionStmt", "AlterSubscriptionStmt", "DoStmt", "CallStmt",
                    "DropStmt", "TruncateStmt", "InsertStmt", "UpdateStmt", "DeleteStmt",
                    "CopyStmt", "AlterSystemStmt", "LoadStmt"}:
            flags.add("sensitive_top_level")
        if isinstance(n, ast.CreateStmt):
            key = relation(n.relation)
            if not key or key in tables:
                flags.add("ambiguous_table")
                continue
            tables[key] = {c.colname for c in (n.tableElts or ()) if isinstance(c, ast.ColumnDef)}
            if n.inhRelations:
                flags.add("inheritance_or_partition")
                for r in n.inhRelations:
                    references.append(("inheritance", relation(r)))
            for c in n.tableElts or ():
                if isinstance(c, ast.Constraint):
                    constraint(c, references, counts)
                elif isinstance(c, ast.ColumnDef):
                    for v in c.constraints or ():
                        constraint(v, references, counts)
        elif isinstance(n, ast.ViewStmt):
            known.add(relation(n.view))
        elif isinstance(n, ast.CreateSeqStmt):
            known.add(relation(n.sequence))
        elif isinstance(n, ast.CreateTableAsStmt):
            known.add(relation(n.into.rel))
        elif isinstance(n, ast.AlterTableStmt):
            key = relation(n.relation)
            references.append(("alter_table", key))
            for cmd in n.cmds or ():
                sub = enumname(cmd.subtype)
                if "RowSecurity" in sub:
                    counts[sub] += 1
                    if "Disable" in sub or "NoForce" in sub:
                        flags.add("rls_relaxation")
                if "DisableTrig" in sub:
                    flags.add("trigger_disable")
                if isinstance(cmd.def_, ast.Constraint):
                    constraint(cmd.def_, references, counts)
                if isinstance(cmd.def_, ast.ColumnDef) and "AddColumn" in sub and key in tables:
                    tables[key].add(cmd.def_.colname)
        elif isinstance(n, ast.IndexStmt):
            references.append(("index", relation(n.relation)))
        elif isinstance(n, (ast.CreatePolicyStmt, ast.AlterPolicyStmt)):
            references.append(("policy", relation(n.table)))
        elif isinstance(n, ast.CreateTrigStmt):
            references.append(("trigger", relation(n.relation)))
        elif isinstance(n, ast.CreateFunctionStmt):
            if any(getattr(o, "defname", None) == "security" and
                   getattr(getattr(o, "arg", None), "boolval", False)
                   for o in n.options or ()):
                counts["security_definer"] += 1

def constraint(c, references, counts):
    name = enumname(c.contype)
    counts[name] += 1
    if name == "CONSTR_FOREIGN":
        references.append(("foreign_key", relation(c.pktable)))

def allowed_data_sql(text, flags):
    for raw in parse_sql(text):
        n = raw.stmt
        if isinstance(n, ast.VariableSetStmt):
            if n.name in {"session_replication_role", "row_security"}:
                flags.add("data_security_setting")
            continue
        if isinstance(n, ast.SelectStmt):
            targets = n.targetList or ()
            if len(targets) == 1 and not n.fromClause and isinstance(targets[0].val, ast.FuncCall):
                fn = tuple(x.sval for x in targets[0].val.funcname)
                if fn in {("pg_catalog", "setval"), ("pg_catalog", "set_config")}:
                    continue
        flags.add("unexpected_data_sql")

def inspect_data(stream, flags):
    headers = {}
    other = []
    active = None
    width = 0
    for raw in stream:
        # Data rows are not decoded, saved or printed.
        if active is not None:
            if raw.rstrip(b"\r\n") == b"\\.":
                active = None
            elif raw.rstrip(b"\r\n").count(b"\t") + 1 != width:
                flags.add("copy_field_width")
            continue
        line = raw.decode("utf-8")
        if COPY_START.match(line):
            stmts = parse_sql(line)
            if len(stmts) != 1 or not isinstance(stmts[0].stmt, ast.CopyStmt):
                raise ValueError("invalid copy header")
            n = stmts[0].stmt
            key = relation(n.relation)
            if not key or not n.is_from or n.is_program or n.filename is not None or n.query or n.options or n.whereClause:
                raise ValueError("unsupported copy")
            cols = tuple(x.sval for x in n.attlist or ())
            if not cols or len(set(cols)) != len(cols) or key in headers:
                raise ValueError("ambiguous copy")
            headers[key] = set(cols)
            active, width = key, len(cols)
        else:
            other.append(line)
    if active is not None:
        raise ValueError("unterminated copy")
    allowed_data_sql(sql_text(other), flags)
    return headers

def inspect(path, fixture):
    verify_tar(path)
    counts = Counter()
    flags = set()
    tables = {}
    refs = []
    known = set()
    with tarfile.open(path, "r:gz") as a:
        for file in ("roles.sql", "schema.sql"):
            with a.extractfile(file) as stream:
                text = sql_text(stream.read().decode("utf-8").splitlines(keepends=True))
                if EXTERNAL.search(text):
                    flags.add("external_indicator")
                classify(parse_sql(text), counts, tables, refs, flags, known)
        with a.extractfile("data.sql") as stream:
            headers = inspect_data(stream, flags)
    missing = Counter()
    for key, cols in headers.items():
        if key in tables:
            if not cols <= tables[key]:
                missing["copy_columns"] += 1
        elif key[0] in MANAGED:
            missing["managed_copy"] += 1
            if key not in fixture:
                missing["managed_copy_target_missing"] += 1
                group = key[0] if key[0] in MANAGED else "other"
                missing["managed_missing_group_" + group] += 1
            elif not cols <= fixture[key]:
                missing["managed_copy_columns_missing"] += 1
        else:
            missing["undefined_copy"] += 1
    for kind, key in refs:
        if key in tables or key in known:
            continue
        if key and key[0] in MANAGED:
            missing["managed_reference"] += 1
            if key not in fixture:
                missing["managed_reference_target_missing"] += 1
        else:
            missing["undefined_reference"] += 1
            group = "unqualified" if key and not key[0] else "public" if key and key[0] == "public" else "other"
            missing["unresolved_" + kind + "_" + group] += 1
    return counts, flags, tables, headers, missing

def selftest():
    import io
    counts, flags, tables, refs = Counter(), set(), {}, []
    classify(parse_sql("CREATE TABLE public.fake (id int PRIMARY KEY); CREATE TABLE public.other (id int REFERENCES public.fake(id)); ALTER TABLE public.fake ENABLE ROW LEVEL SECURITY; CREATE INDEX ON public.fake(id);"), counts, tables, refs, flags)
    assert tables[("public", "fake")] == {"id"}
    assert counts["CONSTR_FOREIGN"] == 1 and counts["IndexStmt"] == 1 and counts["AT_EnableRowSecurity"] == 1
    good = b"COPY public.fake (id) FROM stdin;\n1\n\\.\nSELECT pg_catalog.setval('fake_seq', 1, true);\n"
    assert inspect_data(io.BytesIO(good), flags)[("public","fake")] == {"id"}
    assert not flags
    inspect_data(io.BytesIO(b"COPY public.fake (id) FROM stdin;\n1\t2\n\\.\n"), flags)
    assert "copy_field_width" in flags
    try:
        inspect_data(io.BytesIO(b"COPY public.fake (id) FROM PROGRAM 'fake';\n"), flags)
    except ValueError:
        pass
    else:
        raise AssertionError("unsafe copy accepted")
    assert sql_text(["\\restrict Ab12\n","SELECT 1;\n","\\unrestrict Ab12\n"]) == "SELECT 1;\n"
    print("Testes fictícios de análise estrutural aprovados.")

def run(folder):
    encrypted = verify_digest(folder)
    password = os.environ.get("BACKUP_ENCRYPTION_PASSWORD")
    if not password:
        raise ValueError("missing secret")
    with tempfile.TemporaryDirectory(prefix="mg-static-") as temp:
        plain = Path(temp) / "backup.tar.gz"
        done = subprocess.run(["openssl","enc","-d","-aes-256-cbc","-pbkdf2","-iter","200000",
            "-pass","env:BACKUP_ENCRYPTION_PASSWORD","-in",str(encrypted),"-out",str(plain)],
            env={"PATH":os.environ["PATH"],"BACKUP_ENCRYPTION_PASSWORD":password},
            capture_output=True, timeout=180)
        if done.returncode:
            raise ValueError("decryption failed")
        with open("/fixture/catalog.json", encoding="utf-8") as f:
            catalog = json.load(f)
        fixture = {(schema,table):set(cols) for schema,table,cols in catalog}
        counts, flags, tables, headers, missing = inspect(plain, fixture)
    print("Checksum, descriptografia e parser PostgreSQL 17: concluídos.")
    print("Objetos estruturais (não são registros):")
    for label, val in [
        ("tabelas declaradas", len(tables)), ("blocos COPY", len(headers)),
        ("chaves primárias", counts["CONSTR_PRIMARY"]), ("chaves estrangeiras", counts["CONSTR_FOREIGN"]),
        ("índices explícitos", counts["IndexStmt"]), ("políticas", counts["CreatePolicyStmt"]+counts["AlterPolicyStmt"]),
        ("ativação RLS", counts["AT_EnableRowSecurity"]), ("funções", counts["CreateFunctionStmt"]),
        ("triggers", counts["CreateTrigStmt"]), ("grants/revokes", counts["GrantStmt"]+counts["GrantRoleStmt"]),
        ("alterações de privilégios padrão", counts["AlterDefaultPrivilegesStmt"]),
        ("extensões", counts["CreateExtensionStmt"]), ("roles declaradas", counts["CreateRoleStmt"]),
    ]:
        print(f"{label}: {val}")
    for key in ("copy_columns","managed_copy","undefined_copy","managed_reference","undefined_reference", "managed_copy_target_missing","managed_copy_columns_missing","managed_reference_target_missing"):
        print(f"Verificação {key}: {missing[key]}")
    for key in sorted(missing):
        if key.startswith(("unresolved_","managed_missing_group_")):
            print(f"Categoria {key}: {missing[key]}")
    for flag in ("external_indicator","sensitive_top_level","ambiguous_table","inheritance_or_partition",
                 "rls_relaxation","trigger_disable","data_security_setting","unexpected_data_sql","copy_field_width"):
        print(f"Indicador {flag}: {'presente' if flag in flags else 'não identificado'}")
    print("Análise sintática e referências parciais; sem execução SQL, sem validação semântica ou contagem de clientes.")
    if missing["copy_columns"] or missing["undefined_copy"] or missing["undefined_reference"] or missing["managed_copy_target_missing"] or missing["managed_copy_columns_missing"] or missing["managed_reference_target_missing"] or flags & {
        "sensitive_top_level","ambiguous_table","unexpected_data_sql","copy_field_width"}:
        print("PENDÊNCIA: revisão privada obrigatória antes de restaurar.")
    print("Arquivo descriptografado descartado.")

if __name__ == "__main__":
    try:
        os.umask(0o077)
        selftest()
        if len(sys.argv) == 2 and sys.argv[1] != "--selftest":
            run(Path(sys.argv[1]))
        elif sys.argv[1:] != ["--selftest"]:
            raise ValueError("argument")
    except Exception:
        # Never log parser exceptions: they can include SQL/data content.
        print("Inspeção bloqueada; formato, parser ou integridade requer revisão privada.", file=sys.stderr)
        sys.exit(1)
