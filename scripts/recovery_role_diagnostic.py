"""Read-only offline diagnostic: never execute SQL or print any backup value."""
import os,sys,subprocess,tempfile,tarfile,re,io,contextlib
from pathlib import Path
from collections import Counter
from pglast import parse_sql,ast
import recovery_real_prepare as guard
from restore_preflight import verify_digest,verify_tar
from recovery_static_audit import sql_text
ORIGINAL_GATE=guard.gate

ROLES={"anon","authenticated","authenticator","postgres","service_role","supabase_admin","supabase_auth_admin","supabase_storage_admin","supabase_functions_admin","supabase_read_only_user","dashboard_user","pgbouncer","supabase_replication_admin"}
PARAMS={"statement_timeout","lock_timeout","idle_in_transaction_session_timeout","transaction_timeout","search_path","log_statement","log_min_duration_statement","default_transaction_isolation","default_transaction_read_only","pgrst.db_schemas","pgrst.db_extra_search_path","pgrst.db_max_rows","pgrst.db_aggregates_enabled","pgrst.db_pre_request","pgrst.db_plan_enabled","pgrst.jwt_secret","role","session_replication_role","cron.launch_active_jobs","pg_net.database_name","temp_file_limit","work_mem","timezone","default_transaction_deferrable","pgaudit.log"}
SAFE_TYPES={"AlterRoleSetStmt","AlterRoleStmt","CreateRoleStmt","VariableSetStmt","SelectStmt","CreateExtensionStmt","CreateFunctionStmt","CreateTableAsStmt","GrantStmt","GrantRoleStmt","CommentStmt","CreateSchemaStmt","AlterTableStmt","AlterOwnerStmt","CreateStmt","CreatePolicyStmt","AlterPolicyStmt","IndexStmt","CreateTrigStmt","AlterSeqStmt","CreateSeqStmt","CreatePublicationStmt","AlterPublicationStmt"}
def classify(n):
    if not isinstance(n,ast.AlterRoleSetStmt): return ""
    role=getattr(n.role,"rolename",None)
    name=getattr(n.setstmt,"name",None)
    return "/"+(role if role in ROLES else "other-role")+"/"+(name if name in PARAMS else "other-setting")+"/"+("database-specific" if n.database else "global")
def audit(text,phase,result):
    for raw in parse_sql(text):
        n=raw.stmt
        original=guard.parse_sql
        try:
            guard.parse_sql=lambda _: [raw]
            with contextlib.redirect_stderr(io.StringIO()):
                ORIGINAL_GATE("",phase)
        except ValueError:
            kind=type(n).__name__
            result[(phase,kind if kind in SAFE_TYPES else "other-statement",classify(n))]+=1
        finally:
            guard.parse_sql=original
def main():
    with tempfile.TemporaryDirectory(prefix="mg-diag-") as tmp:
        path=Path(tmp)/"backup.tar.gz"
        blob=verify_digest(Path("/input"))
        if not os.environ.get("BACKUP_ENCRYPTION_PASSWORD"): raise ValueError()
        result=subprocess.run(["openssl","enc","-d","-aes-256-cbc","-pbkdf2","-iter","200000","-pass","env:BACKUP_ENCRYPTION_PASSWORD","-in",str(blob),"-out",str(path)],capture_output=True,timeout=180,env={"PATH":os.environ["PATH"],"BACKUP_ENCRYPTION_PASSWORD":os.environ["BACKUP_ENCRYPTION_PASSWORD"]})
        if result.returncode: raise ValueError()
        verify_tar(path)
        counts=Counter()
        with tarfile.open(path,"r:gz") as a:
            for phase in ("roles","schema"):
                with a.extractfile(phase+".sql") as f:
                    audit(sql_text(f.read().decode().splitlines(keepends=True)),phase,counts)
            with a.extractfile("data.sql") as f:
                original=guard.gate
                try:
                    guard.gate=lambda text,phase: audit(text,phase,counts)
                    guard.count_data(f)
                finally: guard.gate=original
        for (phase,kind,detail),count in sorted(counts.items()):
            print("MG_DIAG "+phase+"/"+kind+detail+": "+str(count))
        print("MG_DIAG_COMPLETE: somente categorias predefinidas; nenhum SQL executado.")
if __name__=="__main__":
    try:
        os.umask(0o077);main()
    except Exception:
        print("MG_DIAG_FAILED: análise abortada sem divulgar conteúdo.",file=sys.stderr);sys.exit(1)
