# Pre-restore gates completed; no application services running.
[[ "$(query "SELECT count(*) FROM pg_tables WHERE schemaname='public'")" == 0 ]]
# Catalog of structural metadata only, generated before real data.
mkdir -p "$work/fixture"
query "SELECT COALESCE(json_agg(json_build_array(schema_name,table_name,columns) ORDER BY schema_name,table_name),'[]'::json) FROM (SELECT n.nspname schema_name,c.relname table_name,json_agg(a.attname ORDER BY a.attname) columns FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_attribute a ON a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped WHERE c.relkind IN ('r','p','v','m','S') GROUP BY n.nspname,c.relname) s;" >"$work/fixture/catalog.json"
chmod a+rx "$work/fixture"; chmod a+r "$work/fixture/catalog.json"
docker exec "$db" sh -ec 'umask 077; mkdir /tmp/mg-restore'
# Stream validated tar only between containers; no plaintext file on the runner.
if ! BACKUP_ENCRYPTION_PASSWORD="$backup_secret" docker run --rm --name "$db-decrypt" --network none --log-driver none --read-only --tmpfs /tmp:rw,nosuid,nodev,noexec,size=600m,mode=1777 --cap-drop ALL --security-opt no-new-privileges --memory 1g --cpus 1 --pids-limit 64 --mount "type=bind,source=$RUNNER_TEMP/mg-encrypted-backup,target=/input,readonly" --mount "type=bind,source=$work/fixture,target=/fixture,readonly" --env BACKUP_ENCRYPTION_PASSWORD mg-real-prep:local | docker exec -i "$db" sh -ec 'umask 077; tar -xf - -C /tmp/mg-restore'; then
  unset backup_secret
  echo "Restauração não iniciada: gate do artefato ou transporte isolado falhou."
  exit 1
fi
unset backup_secret
docker exec "$db" sh -ec 'for f in roles.sql schema.sql data.sql manifest.sql; do test -s "/tmp/mg-restore/$f"; done; test "$(ls -1 /tmp/mg-restore | wc -l)" = 4'
echo "Pré-condições aprovadas; material validado disponível somente em tmpfs."
# These are generated locally, not derived from untrusted SQL.
docker exec -i "$db" sh -ec 'umask 077; cat > /tmp/mg-restore/privileges.sql' <<'SQL'
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM anon, authenticated, service_role;
SQL
docker exec -i "$db" sh -ec 'umask 077; cat > /tmp/mg-restore/validate.sql' < scripts/recovery_real_validate.sql
# Raw psql output is never returned to Actions. It remains in the database's tmpfs.
if ! docker exec -e "PGPASSWORD=$password" "$db" sh -ec '
  cd /tmp/mg-restore
  psql -X -w -q -h /var/run/postgresql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -v VERBOSITY=sqlstate --single-transaction \
    -c "SELECT 1" -c "\\echo MG_STAGE_PRIVILEGES" -f privileges.sql -c "\\echo MG_STAGE_ROLES" -f roles.sql -c "\\echo MG_STAGE_SCHEMA" -f schema.sql -c "\\echo MG_STAGE_MANIFEST" -f manifest.sql \
    -c "SET LOCAL session_replication_role=replica" -c "\\echo MG_STAGE_DATA" -f data.sql \
    -c "SET LOCAL session_replication_role=origin" -c "\\echo MG_STAGE_VALIDATION" -f validate.sql > result.log 2>&1
'; then
  echo "Importação interrompida; transação revertida. Nenhum SQL ou valor exibido."
  docker exec "$db" sh -c 'grep -xE "MG_STAGE_(PRIVILEGES|ROLES|SCHEMA|MANIFEST|DATA|VALIDATION)" /tmp/mg-restore/result.log | tail -n 1' || true
  docker exec "$db" sh -c 'grep -oE "ERROR: +[A-Z0-9]{5}$" /tmp/mg-restore/result.log | sed "s/ERROR: */SQLSTATE: /" | sort -u | head -n 5' || true
  docker exec "$db" rm -rf /tmp/mg-restore
  exit 1
fi
docker exec "$db" sh -ec 'grep -qx MG_VALIDACAO_CONCLUIDA /tmp/mg-restore/result.log'
[[ "$(query "SELECT current_setting('session_replication_role')='origin' AND current_setting('cron.launch_active_jobs')='off' AND current_setting('pg_net.database_name')='template1'")" == t ]]
[[ "$(query "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE (application_name LIKE 'pg_net%' OR backend_type LIKE 'pg_net%') AND datname='template1') AND NOT EXISTS (SELECT 1 FROM pg_stat_activity WHERE (application_name LIKE 'pg_net%' OR backend_type LIKE 'pg_net%') AND datname IS DISTINCT FROM 'template1')")" == t ]]
[[ "$(docker exec "$db" sh -c 'ls -1 /sys/class/net')" == lo ]]
echo "Restauração transacional concluída; contagens privadas, chaves estrangeiras examinadas, RLS, índices e isolamento confirmados."
docker exec "$db" rm -rf /tmp/mg-restore
echo "Arquivos SQL e logs temporários removidos."
