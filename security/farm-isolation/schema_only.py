"""Only roles/schema from authenticated official archive; no data.sql read into objects or forwarded."""
import io,os,sys,subprocess,tarfile
from pathlib import Path
from recovery_real_prepare import gate
from recovery_static_audit import sql_text
from restore_preflight import verify_digest, MEMBERS, MAX_BYTES

def main():
    os.umask(0o077)
    encrypted=verify_digest(Path("/input"))
    secret=os.environ["BACKUP_ENCRYPTION_PASSWORD"]
    selected={}
    seen=set()
    size=0
    with subprocess.Popen(["openssl","enc","-d","-aes-256-cbc","-pbkdf2","-iter","200000","-pass","env:BACKUP_ENCRYPTION_PASSWORD","-in",str(encrypted)],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,env={"PATH":os.environ["PATH"],"BACKUP_ENCRYPTION_PASSWORD":secret}) as p:
        try:
            with tarfile.open(fileobj=p.stdout,mode="r|gz") as archive:
                for item in archive:
                    if item.name not in MEMBERS or item.name in seen or not item.isfile() or item.size<=0:
                        raise ValueError("archive")
                    seen.add(item.name);size+=item.size
                    if size>MAX_BYTES: raise ValueError("size")
                    if item.name=="data.sql": continue
                    if item.size>64*1024*1024: raise ValueError("schema size")
                    with archive.extractfile(item) as f: raw=f.read()
                    if len(raw)!=item.size: raise ValueError("truncated")
                    gate(sql_text(raw.decode("utf-8").splitlines(keepends=True)),item.name.split(".")[0])
                    selected[item.name]=raw
            while p.stdout.read(65536): pass
            if p.wait(timeout=20)!=0 or seen!=MEMBERS or set(selected)!={"roles.sql","schema.sql"}:
                raise ValueError("incomplete")
        except BaseException:
            p.kill()
            raise
    # The only outgoing files are validated role and schema SQL.
    with tarfile.open(fileobj=sys.stdout.buffer,mode="w|") as out:
        for name in ("roles.sql","schema.sql"):
            raw=selected[name]
            item=tarfile.TarInfo(name);item.mode=0o600;item.size=len(raw)
            out.addfile(item,io.BytesIO(raw))
    print("MG_SCHEMA_ONLY: dois arquivos estruturais; nenhum arquivo de dados encaminhado.",file=sys.stderr)

if __name__=="__main__":
    try: main()
    except Exception:
        print("MG_SCHEMA_BLOCKED: revisão estrutural necessária.",file=sys.stderr);sys.exit(1)
