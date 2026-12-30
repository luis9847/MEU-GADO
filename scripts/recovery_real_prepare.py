"""Validate and package a backup inside an offline temporary container.
Stdout is a private archive stream; no SQL/data/exception text is logged."""
import io,json,os,re,sys,tarfile,tempfile,subprocess
from pathlib import Path
from pglast import parse_sql,ast
from recovery_static_audit import inspect,sql_text,relation,COPY_START,selftest
from restore_preflight import verify_digest,verify_tar

SETTINGS={"statement_timeout","lock_timeout","idle_in_transaction_session_timeout","transaction_timeout",
"client_encoding","standard_conforming_strings","check_function_bodies","xmloption","client_min_messages",
"row_security","default_tablespace","default_table_access_method","search_path","session_replication_role"}
EXTS={"btree_gist","pg_cron","pg_net","pg_stat_statements","pgcrypto","plpgsql","supabase_vault","uuid-ossp"}
SCHEMA={"CreateSchemaStmt","CreateStmt","CreateSeqStmt","CreateFunctionStmt","CreateTrigStmt",
"CreatePolicyStmt","AlterPolicyStmt","AlterTableStmt","AlterSeqStmt","IndexStmt","AlterOwnerStmt","GrantStmt",
"GrantRoleStmt","AlterDefaultPrivilegesStmt","CreateExtensionStmt","CommentStmt","ViewStmt","CreateEnumStmt",
"CreateDomainStmt","AlterDomainStmt","RenameStmt","CreatePublicationStmt","AlterPublicationStmt","AlterFunctionStmt",
"AlterTypeStmt","CompositeTypeStmt","RuleStmt","CreateTableAsStmt"}
ROLE={"GrantRoleStmt","GrantStmt","CommentStmt","AlterRoleStmt","AlterRoleSetStmt","CreateRoleStmt"}
def safe_set(n,phase):
    # pg_dumpall emits this documented header; accept only the exact disabled read-only value.
    if n.name=="default_transaction_read_only":
        if phase!="roles" or len(n.args or ())!=1 or getattr(getattr(n.args[0],"val",None),"sval",None)!="off":
            raise ValueError("read-only header")
        return
    if n.name not in SETTINGS:
        raise ValueError("settings")
    if n.name=="session_replication_role":
        if phase!="data" or len(n.args or ())!=1 or getattr(getattr(n.args[0],"val",None),"sval",None)!="replica":
            raise ValueError("replication setting")
def safe_role_setting(n):
    # Only the four built-in timeout settings identified by the private audit.
    role=getattr(n.role,"rolename",None)
    setting=n.setstmt
    if n.database or role not in {"anon","authenticated","authenticator","supabase_admin"} or getattr(n.role.roletype,"name",None)!="ROLESPEC_CSTRING" or setting.name!="statement_timeout" or getattr(setting.kind,"name",None)!="VAR_SET_VALUE" or setting.is_local:
        raise ValueError("role setting scope")
    args=setting.args or ()
    if len(args)!=1 or not isinstance(args[0],ast.A_Const):
        raise ValueError("role timeout shape")
    val=args[0].val
    if isinstance(val,ast.Integer):
        ms=val.ival
    elif isinstance(val,ast.String):
        m=re.fullmatch(r"([0-9]{1,7})(ms|s|min)?",val.sval)
        if not m: raise ValueError("role timeout literal")
        ms=int(m[1])*{None:1,"ms":1,"s":1000,"min":60000}[m[2]]
    else: raise ValueError("role timeout type")
    if not 0<=ms<=3600000: raise ValueError("role timeout bound")
def safe_select(n,phase):
    targets=n.targetList or ()
    if len(targets)!=1 or n.fromClause or n.whereClause or n.withClause or n.larg or n.rarg or not isinstance(targets[0].val,ast.FuncCall):
        raise ValueError("select shape")
    call=targets[0].val
    fn=tuple(x.sval for x in call.funcname)
    args=call.args or ()
    if len(args)!=3 or any(not isinstance(x,ast.A_Const) for x in args):
        raise ValueError("select args")
    if fn==("pg_catalog","set_config"):
        if getattr(args[0].val,"sval",None)!="search_path" or getattr(args[1].val,"sval",None)!="":
            raise ValueError("set_config")
    elif fn==("pg_catalog","setval") and phase=="data":
        if not isinstance(args[0].val,ast.String) or not isinstance(args[1].val,ast.Integer) or not isinstance(args[2].val,ast.Boolean):
            raise ValueError("setval")
    else:
        raise ValueError("select function")
def gate(text,phase):
    statements=parse_sql(text)
    for i,raw in enumerate(statements):
        n=raw.stmt
        name=type(n).__name__
        try:
            if isinstance(n,ast.VariableSetStmt):
                if getattr(n.kind,"name",None)=="VAR_RESET_ALL":
                    if phase not in {"roles","data"} or i!=len(statements)-1 or n.args or n.name or n.is_local:
                        raise ValueError("reset must be last")
                else: safe_set(n,phase)
            elif isinstance(n,ast.SelectStmt):
                safe_select(n,phase)
            elif phase=="schema" and name in SCHEMA:
                if name=="CreateExtensionStmt" and n.extname not in EXTS:
                    raise ValueError("extension")
                if name=="CreateFunctionStmt":
                    for opt in n.options or ():
                        if opt.defname=="language" and getattr(opt.arg,"sval",None) not in {"sql","plpgsql"}:
                            raise ValueError("function language")
                if name=="CreateTableAsStmt" and not n.into.skipData:
                    raise ValueError("materialization")
            elif phase=="roles" and isinstance(n,ast.AlterRoleSetStmt):
                safe_role_setting(n)
            elif phase=="roles" and name in ROLE:
                # Roles and role settings require separate inspection if present.
                if name not in {"CommentStmt","GrantStmt","GrantRoleStmt"}:
                    raise ValueError("role mutation")
            else:
                raise ValueError("statement")
        except ValueError:
            print("Bloqueio AST: "+phase+"/"+name+("/"+n.name if isinstance(n,ast.VariableSetStmt) and n.name in SETTINGS else ""),file=sys.stderr)
            raise
def ident(x):
    return '"'+x.replace('"','""')+'"'
def lit(x):
    return "'"+x.replace("'","''")+"'"
def relname(key):
    if not key[0]: raise ValueError("unqualified relation")
    return ident(key[0])+"."+ident(key[1])
def count_data(stream):
    result={}
    other=[]
    tail=[]
    active=None
    for raw in stream:
        if active is not None:
            if raw.rstrip(b"\r\n")==b"\\.":
                active=None
            else: result[active]+=1
        else:
            line=raw.decode("utf-8")
            if COPY_START.match(line):
                parsed=parse_sql(line)
                if len(parsed)!=1 or not isinstance(parsed[0].stmt,ast.CopyStmt):
                    raise ValueError("copy")
                key=relation(parsed[0].stmt.relation)
                if not key or key in result: raise ValueError("copy relation")
                result[key]=0
                active=key
                tail=[]
            else:
                other.append(line)
                tail.append(line)
    if active is not None: raise ValueError("copy end")
    text=sql_text(other)
    gate(text,"data")
    # A RESET ALL must be after the final COPY (not just the final non-COPY SQL).
    resets=lambda sql: sum(isinstance(r.stmt,ast.VariableSetStmt) and getattr(r.stmt.kind,"name",None)=="VAR_RESET_ALL" for r in parse_sql(sql))
    if resets(text)!=1 or resets(sql_text(tail))!=1:
        raise ValueError("data reset position")
    return result
def add_bytes(archive,name,data):
    if isinstance(data,str): data=data.encode()
    info=tarfile.TarInfo(name);info.size=len(data);info.mode=0o600
    archive.addfile(info,io.BytesIO(data))
def main():
    with tempfile.TemporaryDirectory(prefix="mg-real-") as temp:
        path=Path(temp)/"backup.tar.gz"
        encrypted=verify_digest(Path("/input"))
        if not os.environ.get("BACKUP_ENCRYPTION_PASSWORD"): raise ValueError("secret")
        done=subprocess.run(["openssl","enc","-d","-aes-256-cbc","-pbkdf2","-iter","200000","-pass","env:BACKUP_ENCRYPTION_PASSWORD","-in",str(encrypted),"-out",str(path)],capture_output=True,timeout=180,env={"PATH":os.environ["PATH"],"BACKUP_ENCRYPTION_PASSWORD":os.environ["BACKUP_ENCRYPTION_PASSWORD"]})
        if done.returncode: raise ValueError("decrypt")
        verify_tar(path)
        with open("/fixture/catalog.json") as f:
            fixture={(s,t):set(cols) for s,t,cols in json.load(f)}
        counts,flags,tables,headers,missing=inspect(path,fixture)
        if any(missing[k] for k in ("copy_columns","undefined_copy","undefined_reference","managed_copy_target_missing","managed_copy_columns_missing","managed_reference_target_missing")) or flags & {"sensitive_top_level","ambiguous_table","unexpected_data_sql","copy_field_width","rls_relaxation","trigger_disable","inheritance_or_partition"}:
            raise ValueError("static gate")
        with tarfile.open(path,"r:gz") as a:
            for phase in ("roles","schema"):
                with a.extractfile(phase+".sql") as f:
                    gate(sql_text(f.read().decode().splitlines(keepends=True)),phase)
            with a.extractfile("data.sql") as f:
                rows=count_data(f)
        if set(rows)!=set(headers): raise ValueError("manifest")
        pre=["CREATE TEMP TABLE mg_expected(rel regclass PRIMARY KEY, additional bigint NOT NULL, baseline bigint NOT NULL DEFAULT 0) ON COMMIT DROP;",
             "CREATE TEMP TABLE mg_rls_expected(rel regclass PRIMARY KEY) ON COMMIT DROP;"]
        for key,num in rows.items():
            pre.append("INSERT INTO pg_temp.mg_expected(rel,additional) VALUES ("+lit(relname(key))+"::regclass,"+str(num)+");")
        for key in tables:
            pre.append("INSERT INTO pg_temp.mg_rls_expected VALUES ("+lit(relname(key))+"::regclass);")
        pre.append("""DO $$ DECLARE r record; n bigint; BEGIN
        FOR r IN SELECT rel FROM pg_temp.mg_expected LOOP
          EXECUTE format('SELECT count(*) FROM %s',r.rel) INTO n;
          UPDATE pg_temp.mg_expected SET baseline=n WHERE rel=r.rel;
        END LOOP; END $$;""")
        with tarfile.open(fileobj=sys.stdout.buffer,mode="w|") as out,tarfile.open(path,"r:gz") as a:
            for name in ("roles.sql","schema.sql","data.sql"):
                with a.extractfile(name) as f:
                    info=tarfile.TarInfo(name);info.mode=0o600;info.size=a.getmember(name).size
                    out.addfile(info,f)
            add_bytes(out,"manifest.sql","\n".join(pre)+"\n")
        print("Validação privada do artefato e embalagem concluídas.",file=sys.stderr)
if __name__=="__main__":
    try:
        os.umask(0o077)
        if sys.argv[1:]==["--selftest"]:
            selftest();gate("SET statement_timeout=0; SELECT pg_catalog.set_config('search_path','',false);","schema")
            try: gate("SELECT pg_catalog.set_config('cron.launch_active_jobs','on',false);","schema")
            except ValueError: pass
            else: raise AssertionError("unsafe setting accepted")
            gate("ALTER ROLE anon SET statement_timeout TO '3s'; RESET ALL;","roles")
            gate("ALTER ROLE authenticated SET statement_timeout TO 5000;","roles")
            gate("SET session_replication_role=replica; RESET ALL;","data")
            tests=[("ALTER ROLE ALL SET statement_timeout=1;","roles"),("ALTER ROLE anon SET session_replication_role=replica;","roles"),("ALTER ROLE anon SET statement_timeout='999999min';","roles"),("ALTER ROLE custom_role SET statement_timeout=1;","roles"),("RESET ALL; SET statement_timeout=0;","data"),("RESET ALL;","schema")]
            for sql,phase in tests:
                try: gate(sql,phase)
                except ValueError: pass
                else: raise AssertionError("unsafe session command accepted")
            # Test the relative position of COPY versus RESET ALL.
            fixture=b"COPY public.example (id) FROM stdin;\n1\n\\.\nRESET ALL;\n"
            assert count_data(io.BytesIO(fixture))=={("public","example"):1}
            try: count_data(io.BytesIO(b"RESET ALL;\nCOPY public.example (id) FROM stdin;\n1\n\\.\n"))
            except ValueError: pass
            else: raise AssertionError("reset before COPY accepted")
            print("Teste das travas de SQL aprovado.")
        elif not sys.argv[1:]: main()
        else: raise ValueError("argument")
    except Exception:
        print("Backup bloqueado antes da execução SQL; revisão privada necessária.",file=sys.stderr)
        sys.exit(1)
