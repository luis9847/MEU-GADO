# Pre-restore gates completed; no application services running.
[[ "$(query "SELECT count(*) FROM pg_tables WHERE schemaname='public'")" == 0 ]]
docker exec "$db" sh -ec 'umask 077; mkdir /tmp/mg-restore'
# Stream validated tar only between containers; no plaintext file on the runner.
if ! BACKUP_ENCRYPTION_PASSWORD="$backup_secret" docker run --rm --name "$db-decrypt" --network none --log-driver none --read-only --tmpfs /tmp:rw,nosuid,nodev,noexec,size=600m,mode=1777 --cap-drop ALL --security-opt no-new-privileges --memory 1g --cpus 1 --pids-limit 64 --mount "type=bind,source=$RUNNER_TEMP/mg-encrypted-backup,target=/input,readonly" --env BACKUP_ENCRYPTION_PASSWORD mg-real-prep:local | docker exec -i "$db" sh -ec 'umask 077; tar -xf - -C /tmp/mg-restore'; then
  unset backup_secret
  echo "Restauração não iniciada: gate do artefato ou transporte isolado falhou."
  exit 1
fi
unset backup_secret
docker exec "$db" sh -ec 'for f in roles.sql schema.sql; do test -s "/tmp/mg-restore/$f"; done; test "$(ls -1 /tmp/mg-restore | wc -l)" = 2'
echo "Pré-condições aprovadas; apenas roles.sql e schema.sql em tmpfs."
# These are generated locally, not derived from untrusted SQL.
docker exec -i "$db" sh -ec 'umask 077; cat > /tmp/mg-restore/privileges.sql' <<'SQL'
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM anon, authenticated, service_role;
SQL
# Execute schema only inside the offline DB. Never copy or execute data.sql.
if ! docker exec -e "PGPASSWORD=$password" "$db" sh -ec '
 cd /tmp/mg-restore
 psql -X -w -q -h /var/run/postgresql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -v VERBOSITY=sqlstate --single-transaction -f privileges.sql -f roles.sql -f schema.sql > result.log 2>&1
'; then
 echo "MG_SCHEMA_IMPORT_FAILED"
 docker exec "$db" sh -c 'grep -oE "ERROR: +[A-Z0-9]{5}$" /tmp/mg-restore/result.log | sort -u | head -n 5' || true
 exit 1
fi
# No customer data exists in the relevant application relations before seeding.
[[ "$(query "SELECT count(*) FROM public.farms")" == 0 ]]
[[ "$(query "SELECT count(*) FROM public.farm_members")" == 0 ]]
[[ "$(query "SELECT count(*) FROM public.animals")" == 0 ]]
[[ "$(query "SELECT count(*) FROM auth.users")" == 0 ]]
[[ "$(query "SELECT count(*) FROM pg_tables WHERE schemaname='public'")" == 32 ]]
[[ "$(query "SELECT count(*) FROM pg_policies WHERE schemaname='public'")" == 101 ]]
echo "MG_SCHEMA_RESTORED: 32 tabelas públicas, 101 políticas; fazendas, membros, animais e auth.users vazios."
for f in full_seed.sql full_before.sql proposed.sql proposed_admin.sql full_after.sql; do
  docker exec -i "$db" sh -ec 'umask 077; cat > "/tmp/mg-restore/$1"' sh "$f" < "security/farm-isolation/$f"
  if ! docker exec -e "PGPASSWORD=$password" "$db" sh -ec '
    cd /tmp/mg-restore
    psql -X -w -q -h /var/run/postgresql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -v VERBOSITY=sqlstate -f "$1" > test.log 2>&1
  ' sh "$f"; then
    echo "MG_TEST_FAILED: $f"
    docker exec "$db" sh -c 'grep -xE "MG_CASE_[A-Z0-9_]+" /tmp/mg-restore/test.log | tail -n 1; grep -oE "ERROR: +[A-Z0-9]{5}$" /tmp/mg-restore/test.log | sort -u | head -n 5' || true
    exit 1
  fi
  echo "MG_TEST_PASSED: $f"
done
[[ "$(query "SHOW session_replication_role")" == origin ]]
[[ "$(query "SHOW cron.launch_active_jobs")" == off ]]
[[ "$(query "SHOW pg_net.database_name")" == template1 ]]
[[ "$(docker exec "$db" sh -c 'ls -1 /sys/class/net')" == lo ]]
docker exec "$db" rm -rf /tmp/mg-restore
echo "MG_FULL_ISOLATION_PASSED: testes sobre esquema integral com registros fictícios."
