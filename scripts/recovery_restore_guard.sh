#!/usr/bin/env bash
# Synthetic-only rehearsal. No backup, no hosted credentials and no input path.
set -Eeuo pipefail
umask 077
[[ $# == 0 ]] || { echo "Bloqueado: argumentos não permitidos."; exit 1; }
for key in SUPABASE_DB_URL RESTORE_TEST_DB_URL BACKUP_ENCRYPTION_PASSWORD DATABASE_URL SUPABASE_SERVICE_ROLE_KEY PGHOST PGPASSWORD PGUSER PGDATABASE; do
  [[ ! -v "$key" ]] || { echo "Bloqueado: credencial ou destino externo."; exit 1; }
done
temp="$(mktemp)"
trap 'rm -f "$temp"' EXIT
python3 - "$temp" <<'PY'
import sys
from pathlib import Path
src=Path("scripts/recovery_supabase_services.sh").read_text()
pins={
"supabase/postgres:17.6.1.166":"supabase/postgres@sha256:b3bfedb107413abb3b8cb0d0874b0414a1dceb3d55bc0c778de6ad22d1f7dc86",
"supabase/gotrue:v2.200.0":"supabase/gotrue@sha256:d802683e59043f37d2e08be01cdbdc496f0003d971b0baff6963060180cc601e",
"supabase/storage-api:v1.112.8":"supabase/storage-api@sha256:7f7f2b14b0e47b30fecc79fc46603f56d411c930a474109429c68b7da5ed4ba4",
"supabase/realtime:v2.190.20":"supabase/realtime@sha256:c03efad6d4911c7e55aeeb295528371a627a3ae6be88a19144f3ed243650c6bc"
}
for before,after in pins.items():
    assert src.count(before)==1
    src=src.replace(before,after)
# Route pg_net worker only to an empty, separate fictional database. Cron remains blocked.
old=" -c cron.launch_active_jobs=off"
assert src.count(old)==1
src=src.replace(old,old+" -c shared_preload_libraries=pg_stat_statements,pg_cron,pg_net -c pg_net.database_name=template1")
# Normalize type display in the pre-existing metadata comparison.
needle='query "SELECT coalesce(json_agg(json_build_array(schema_name,table_name,signature)'
assert src.count(needle)==1
src=src.replace(needle,'query "SET search_path TO pg_catalog; SELECT coalesce(json_agg(json_build_array(schema_name,table_name,signature)')
marker="# Compare column names"
assert src.count(marker)==1
fixture=r'''
# All service startup containers removed; block until isolation and workers are verified.
[[ "$fail" == 0 ]]
for name in "$db-auth" "$db-storage" "$db-realtime"; do
  if docker container inspect "$name" >/dev/null 2>&1; then exit 1; fi
done
[[ "$(docker exec "$db" sh -c 'ls -1 /sys/class/net')" == lo ]]
[[ "$(query "SHOW cron.launch_active_jobs")" == off ]]
[[ "$(query "SHOW pg_net.database_name")" == template1 ]]
worker=false
for attempt in $(seq 1 30); do
  if [[ "$(query "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE (application_name LIKE 'pg_net%' OR backend_type LIKE 'pg_net%') AND datname='template1') AND NOT EXISTS (SELECT 1 FROM pg_stat_activity WHERE (application_name LIKE 'pg_net%' OR backend_type LIKE 'pg_net%') AND datname IS DISTINCT FROM 'template1')")" == t ]]; then
    worker=true; break
  fi
  sleep 1
done
if [[ "$worker" != true ]]; then
  echo "PENDÊNCIA: não foi possível confirmar worker na quarentena."
  query "SELECT datname, application_name, backend_type FROM pg_stat_activity WHERE application_name ILIKE '%net%' OR backend_type ILIKE '%net%' " || true
  docker logs "$db" 2>&1 | grep -Ei 'pg_net worker|background worker.*pg_net|pg_net.*FATAL|database .*template1' | tail -n 10 || true
  exit 1
fi
[[ "$(docker exec -e "PGPASSWORD=$password" "$db" psql -X -w -qAt -h /var/run/postgresql -U supabase_admin -d template1 -v ON_ERROR_STOP=1 -c "SELECT NOT EXISTS(SELECT 1 FROM pg_extension WHERE extname='pg_net') AND to_regnamespace('net') IS NULL")" == t ]]
echo "Isolamento reforçado: apenas loopback, serviços removidos, cron bloqueado, worker pg_net restrito a banco fictício vazio."
# Probe extension creation only in rolled-back transactions, never schedule jobs or send requests.
for ext in pg_net pg_cron; do
  if query "BEGIN; CREATE EXTENSION IF NOT EXISTS $ext; ROLLBACK;" >"$work/ext-probe.log" 2>&1; then
    echo "Extensão $ext: definição criável com rollback neste perfil."
  else
    echo "PENDÊNCIA $ext: definição não criável neste perfil; não reativar automaticamente."
    exit 1
  fi
done
[[ "$(query "SELECT count(*) FROM pg_extension WHERE extname IN ('pg_net','pg_cron')")" == 0 ]]
[[ "$(query "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE (application_name LIKE 'pg_net%' OR backend_type LIKE 'pg_net%') AND datname='template1') AND NOT EXISTS (SELECT 1 FROM pg_stat_activity WHERE (application_name LIKE 'pg_net%' OR backend_type LIKE 'pg_net%') AND datname IS DISTINCT FROM 'template1')")" == t ]]
echo "Worker pg_net continuou em quarentena após os testes de extensão."
apply_fiction() {
  docker exec -i -e "PGPASSWORD=$password" "$db" psql -X -w -q -h /var/run/postgresql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 --single-transaction -f - >"$work/fiction.log" 2>&1
}
if ! apply_fiction <<'SQL'
-- Simulate a permissive baseline and clear broad inherited default grants.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT SELECT ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM anon, authenticated, service_role;
SET ROLE postgres;
CREATE TABLE public.mg_private_fixture (id integer PRIMARY KEY);
CREATE TABLE public.mg_farm_fixture (id integer PRIMARY KEY, owner_id uuid NOT NULL);
CREATE TABLE public.mg_animal_fixture (id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, farm_id integer NOT NULL REFERENCES public.mg_farm_fixture(id), tag text UNIQUE NOT NULL);
CREATE TABLE public.mg_audit_fixture (animal_id bigint NOT NULL);
CREATE INDEX mg_fixture_farm_index ON public.mg_animal_fixture(farm_id);
CREATE FUNCTION public.mg_fixture_audit() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN INSERT INTO public.mg_audit_fixture VALUES (NEW.id); RETURN NEW; END $$;
REVOKE ALL ON FUNCTION public.mg_fixture_audit() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER mg_fixture_trigger AFTER INSERT ON public.mg_animal_fixture FOR EACH ROW EXECUTE FUNCTION public.mg_fixture_audit();
ALTER TABLE public.mg_private_fixture ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.mg_farm_fixture ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.mg_animal_fixture ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.mg_audit_fixture ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.mg_farm_fixture,public.mg_animal_fixture TO authenticated;
GRANT UPDATE ON public.mg_animal_fixture TO authenticated;
CREATE POLICY mg_farm_scope ON public.mg_farm_fixture TO authenticated USING (owner_id=(SELECT auth.uid()));
CREATE POLICY mg_animal_scope ON public.mg_animal_fixture TO authenticated USING (EXISTS (SELECT 1 FROM public.mg_farm_fixture f WHERE f.id=farm_id AND f.owner_id=(SELECT auth.uid()))) WITH CHECK (EXISTS (SELECT 1 FROM public.mg_farm_fixture f WHERE f.id=farm_id AND f.owner_id=(SELECT auth.uid())));
RESET ROLE;
SET LOCAL session_replication_role=replica;
COPY public.mg_farm_fixture (id,owner_id) FROM stdin;
1	00000000-0000-0000-0000-000000000001
2	00000000-0000-0000-0000-000000000002
\.
COPY public.mg_animal_fixture (id,farm_id,tag) FROM stdin;
1	1	FICT-A
2	1	FICT-B
3	2	FICT-C
\.
SELECT pg_catalog.setval('public.mg_animal_fixture_id_seq',3,true);
SET LOCAL session_replication_role=origin;
SQL
then
  echo "Falha no ensaio fictício; revisão necessária."
  grep -E 'ERROR:|FATAL:' "$work/fiction.log" | tail -n 8 || true
  exit 1
fi
[[ "$(query "SELECT count(*) FROM public.mg_farm_fixture")" == 2 ]]
[[ "$(query "SELECT count(*) FROM public.mg_animal_fixture")" == 3 ]]
[[ "$(query "SELECT count(*) FROM public.mg_audit_fixture")" == 0 ]]
[[ "$(query "SHOW session_replication_role")" == origin ]]
[[ "$(query "SELECT NOT has_table_privilege('anon','public.mg_private_fixture','SELECT') AND NOT has_table_privilege('authenticated','public.mg_private_fixture','SELECT') AND NOT has_table_privilege('service_role','public.mg_private_fixture','SELECT') AND NOT has_function_privilege('anon','public.mg_fixture_audit()','EXECUTE')")" == t ]]
echo "Privilégios padrão, COPY, contagens fictícias, supressão de trigger e retorno a origin confirmados."
# A validated FK flag does not prove old rows loaded in replica mode obey the FK.
orphan="SELECT count(*) FROM public.mg_animal_fixture a LEFT JOIN public.mg_farm_fixture f ON f.id=a.farm_id WHERE f.id IS NULL"
[[ "$(query "$orphan")" == 0 ]]
[[ "$(query "SELECT count(*) FROM pg_constraint WHERE contype='f' AND conrelid='public.mg_animal_fixture'::regclass AND convalidated")" == 1 ]]
bad="$(query "BEGIN; SET LOCAL session_replication_role=replica; INSERT INTO public.mg_animal_fixture(id,farm_id,tag) VALUES (999,999,'FICT-ORPHAN'); SET LOCAL session_replication_role=origin; $orphan; ROLLBACK;")"
[[ "$bad" == 1 && "$(query "$orphan")" == 0 ]]
if query "INSERT INTO public.mg_animal_fixture(farm_id,tag) VALUES (999,'FICT-DENIED')" > /dev/null 2>&1; then exit 1; fi
[[ "$(query "SELECT count(*) FROM pg_indexes WHERE schemaname='public' AND indexname='mg_fixture_farm_index'")" == 1 ]]
[[ "$(query "INSERT INTO public.mg_animal_fixture(farm_id,tag) VALUES (1,'FICT-NEXT') RETURNING id")" -gt 3 ]]
[[ "$(query "SELECT count(*) FROM public.mg_audit_fixture")" == 1 ]]
echo "Detecção pós-importação de órfão, FK, sequência, índice e retomada de trigger aprovadas."
a="SET ROLE authenticated; SET request.jwt.claim.sub='00000000-0000-0000-0000-000000000001'; SET request.jwt.claims='{\"sub\":\"00000000-0000-0000-0000-000000000001\"}';"
b="SET ROLE authenticated; SET request.jwt.claim.sub='00000000-0000-0000-0000-000000000002'; SET request.jwt.claims='{\"sub\":\"00000000-0000-0000-0000-000000000002\"}';"
[[ "$(query "$a SELECT count(*) FROM public.mg_animal_fixture;")" == 3 ]]
[[ "$(query "$b SELECT count(*) FROM public.mg_animal_fixture;")" == 1 ]]
if query "$a UPDATE public.mg_animal_fixture SET farm_id=2 WHERE id=1;" >/dev/null 2>&1; then exit 1; fi
[[ "$(query "SELECT count(*) FROM pg_class WHERE oid IN ('public.mg_farm_fixture'::regclass,'public.mg_animal_fixture'::regclass) AND relrowsecurity")" == 2 ]]
if printf '%s\n' 'CREATE TABLE public.mg_rollback_fixture(id integer);' 'SELECT 1/0;' | apply_fiction; then exit 1; fi
[[ "$(query "SELECT to_regclass('public.mg_rollback_fixture') IS NULL")" == t ]]
echo "RLS entre identidades fictícias, UPDATE indevido e rollback total confirmados."
'''
src=src.replace(marker,fixture+"\n"+marker)
Path(sys.argv[1]).write_text(src)
PY
bash -n "$temp"
bash "$temp"
