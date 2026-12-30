#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
[[ $# == 0 && -n "${BACKUP_ENCRYPTION_PASSWORD:-}" && "${MG_REAL_AUTHORIZED:-}" == "yes" ]] || { echo "Autorização/segredo ausente."; exit 1; }
for key in SUPABASE_DB_URL RESTORE_TEST_DB_URL DATABASE_URL SUPABASE_SERVICE_ROLE_KEY PGHOST PGPASSWORD PGUSER PGDATABASE; do
  [[ ! -v "$key" ]] || { echo "Destino ou credencial externa bloqueada."; exit 1; }
done
backup_secret="$BACKUP_ENCRYPTION_PASSWORD"
unset BACKUP_ENCRYPTION_PASSWORD MG_REAL_AUTHORIZED
temp="$(mktemp)"
trap 'rm -f "$temp"' EXIT
python3 - "$temp" <<'PY'
import sys
from pathlib import Path
guard=Path("scripts/recovery_restore_guard.sh").read_text()
python=guard.split("<<'PY'\n",1)[1].split("\nPY\n",1)[0]
# Reuse tested bootstrap and quarantine checks, not the synthetic fixture.
prefix,rest=python.split("fixture=r'''",1)
pre,_=rest.split("apply_fiction() {",1)
real=Path("scripts/recovery_real_block.sh").read_text()
suffix="""
src=src.replace(marker,fixture+"\\n"+marker)
src=src.replace('--network none --no-healthcheck \\\\', '--network none --no-healthcheck --log-driver none \\\\',1)
src=src.replace('--tmpfs /var/lib/postgresql/data:rw,nosuid,nodev,size=768m \\\\', '--tmpfs /var/lib/postgresql/data:rw,nosuid,nodev,size=768m --tmpfs /tmp:rw,nosuid,nodev,noexec,size=640m,mode=1777 \\\\',1)
src=src.replace('for service in "$db-auth" "$db-storage" "$db-realtime"; do','for service in "$db-auth" "$db-storage" "$db-realtime" "$db-decrypt"; do',1)
src=src.replace('rm -rf -- "$work" || rc=1','rm -rf -- "$work" || rc=1\\n  rm -f -- "$temp" || rc=1',1)
assert '--log-driver none' in src and '--tmpfs /tmp:' in src and '$db-decrypt' in src
Path(sys.argv[1]).write_text(src)
"""
exec(prefix+"fixture="+repr(pre+real)+suffix)
PY
bash -n "$temp"
# Source so backup_secret remains a non-exported shell variable until the offline parser.
source "$temp"
