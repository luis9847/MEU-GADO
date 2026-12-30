#!/usr/bin/env bash
# Database-only Supabase compatibility probe; no real dump or credentials.
set -Eeuo pipefail
umask 077
for key in SUPABASE_DB_URL RESTORE_TEST_DB_URL BACKUP_ENCRYPTION_PASSWORD DATABASE_URL SUPABASE_SERVICE_ROLE_KEY; do
  if [[ -v "$key" ]]; then echo "Variável de produção/backup proibida." >&2; exit 1; fi
done
work="$(mktemp -d)"
db="mg-compat-$(basename "$work")"
cleanup() {
  rc=$?
  trap - EXIT
  if docker container inspect "$db" >/dev/null 2>&1; then docker rm -f -v "$db" >/dev/null || rc=1; fi
  docker container inspect "$db" >/dev/null 2>&1 && rc=1
  rm -rf -- "$work" || rc=1
  if [[ "$rc" == 0 && ! -e "$work" ]]; then echo "Descarte do ambiente confirmado."; fi
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

tag=docker.io/supabase/postgres:17.6.1.166
docker pull "$tag" > /dev/null
image="$(docker image inspect "$tag" --format '{{.Id}}')"
[[ "$image" =~ ^sha256:[0-9a-f]{64}$ ]]
docker image inspect "$image" --format 'Digest Supabase: {{index .RepoDigests 0}}'
password="$(openssl rand -hex 24)"
docker run -d --name "$db" --network none --no-healthcheck \
  --security-opt no-new-privileges --memory 2g --cpus 2 --pids-limit 512 \
  --tmpfs /var/lib/postgresql/data:rw,nosuid,nodev,size=768m \
  -e "POSTGRES_PASSWORD=$password" -e "PGPASSWORD=$password" -e POSTGRES_HOST=/var/run/postgresql -e POSTGRES_DB=postgres -e PGDATABASE=postgres \
  "$image" postgres -c config_file=/etc/postgresql/postgresql.conf -c listen_addresses=127.0.0.1 -c cron.launch_active_jobs=off >/dev/null
docker container inspect "$db" | python3 -c '
import json,sys
c=json.load(sys.stdin)[0]; h=c["HostConfig"]
assert h["NetworkMode"]=="none" and not h["Privileged"] and not h.get("Binds") and not h.get("PortBindings")
assert not any((c["NetworkSettings"].get("Ports") or {}).values())
assert set(c["NetworkSettings"]["Networks"]) <= {"none"}
assert "/var/lib/postgresql/data" in h.get("Tmpfs",{})
assert all(m["Type"]=="tmpfs" for m in c.get("Mounts",[]))
assert any(x in ("no-new-privileges","no-new-privileges:true") for x in h.get("SecurityOpt",[]))
assert h["Memory"]>0 and h["PidsLimit"]>0
'
query() {
  docker exec -e "PGPASSWORD=$password" "$db" psql -X -w -qAt -h /var/run/postgresql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -c "$1"
}
ready=false
for attempt in $(seq 1 120); do
  if docker exec "$db" pg_isready -q -U supabase_admin -h /var/run/postgresql -d postgres &&
     [[ "$(query "SELECT to_regprocedure('auth.uid()') IS NOT NULL AND current_setting('listen_addresses')='127.0.0.1'" 2>/dev/null || true)" == t ]]; then
    ready=true; break
  fi
  sleep 1
done
if [[ "$ready" != true ]]; then
  echo "Inicialização Supabase não concluída." >&2
  docker inspect "$db" --format 'Estado: {{.State.Status}} / saída {{.State.ExitCode}}' || true
  docker exec "$db" pg_isready -U supabase_admin -h /var/run/postgresql -d postgres || true
  query "SELECT current_user, current_setting('listen_addresses'), to_regprocedure('auth.uid()') IS NOT NULL" 2>&1 | sed "s/$password/[senha fictícia ocultada]/g" || true
  docker logs "$db" 2>&1 | sed "s/$password/[senha fictícia ocultada]/g" | grep -Ei 'FATAL:|ERROR:|PANIC:|permission denied|could not|failed|no such' | tail -n 12 || true
  exit 1
fi
[[ "$(query "SELECT current_setting('server_version_num')::int / 10000")" == 17 ]]
[[ "$(query "SHOW listen_addresses")" == "127.0.0.1" ]]
[[ "$(query "SELECT current_setting('cron.launch_active_jobs',true)")" == "off" ]]
echo "PostgreSQL Supabase $(query 'SHOW server_version'); rede externa e cron ativo bloqueados."
[[ "$(query "SELECT count(*) FROM pg_roles WHERE rolname IN ('anon','authenticated','service_role','supabase_auth_admin','supabase_storage_admin')")" == 5 ]]
echo "Roles Supabase essenciais presentes."

# Production metadata only; no customer content or IDs. Availability differs from activation.
query "WITH expected(name,version) AS (VALUES ('btree_gist','1.7'),('pg_cron','1.6.4'),('pg_net','0.20.4'),('pg_stat_statements','1.11'),('pgcrypto','1.3'),('plpgsql','1.0'),('supabase_vault','0.3.1'),('uuid-ossp','1.1')) SELECT name||' | versão exigida '||version||' | disponível='||EXISTS(SELECT 1 FROM pg_available_extension_versions a WHERE a.name=e.name AND a.version=e.version)||' | instalada='||COALESCE((SELECT extversion FROM pg_extension WHERE extname=e.name),'não') FROM expected e ORDER BY name;" > "$work/extensions.txt"
cat "$work/extensions.txt"
[[ "$(grep -c 'disponível=true' "$work/extensions.txt" || true)" == 8 ]] || echo "PENDÊNCIA: uma ou mais versões exatas indisponíveis."
# Activate only non-network btree_gist in this synthetic environment.
query "CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA extensions" >/dev/null
[[ "$(query "SELECT count(*) FROM pg_extension WHERE extname='btree_gist'")" == 1 ]]
echo "Extensão btree_gist utilizável."

# Verify Auth identity helper with fictional JWT claims and role-level isolation.
query "CREATE TABLE public.mg_synthetic_auth(id uuid PRIMARY KEY); ALTER TABLE public.mg_synthetic_auth ENABLE ROW LEVEL SECURITY; CREATE POLICY mg_scope ON public.mg_synthetic_auth TO authenticated USING ((SELECT auth.uid())=id); GRANT SELECT ON public.mg_synthetic_auth TO authenticated; INSERT INTO public.mg_synthetic_auth VALUES ('00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000002');" >/dev/null
query "SET ROLE authenticated; SET request.jwt.claim.sub='00000000-0000-0000-0000-000000000001'; SET request.jwt.claims='{\"sub\":\"00000000-0000-0000-0000-000000000001\"}'; SELECT count(*) FROM public.mg_synthetic_auth;" > "$work/auth-test.txt"
[[ "$(cat "$work/auth-test.txt")" == 1 ]]
echo "auth.uid e RLS com identidade fictícia aprovados."
query "DROP TABLE public.mg_synthetic_auth" >/dev/null

# Compare column names and types (not contents) using a snapshot of platform catalog.
query "SELECT coalesce(json_agg(json_build_array(schema_name,table_name,signature) ORDER BY schema_name,table_name),'[]'::json) FROM (SELECT n.nspname AS schema_name,c.relname AS table_name,md5(string_agg(a.attname||':'||format_type(a.atttypid,a.atttypmod),',' ORDER BY a.attname)) AS signature FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_attribute a ON a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped WHERE n.nspname IN ('auth','storage','realtime') AND c.relkind IN ('r','p') GROUP BY n.nspname,c.relname) s;" > "$work/schema.json"
python3 - "$work/schema.json" <<'PY'
import json,sys
expected = [["auth","audit_log_entries","de68f8d5311154e7c74b8ebea27f09ee"],["auth","custom_oauth_providers","4dd7f198b026474d453410154b74bab6"],["auth","flow_state","db1e3b0280c31a53292b3471650dd2d5"],["auth","identities","ae079e01564066fe866efcfa29187bde"],["auth","instances","08410c4cef77933d262564dc3306b29c"],["auth","mfa_amr_claims","edbe8ca4bc9d8495c1f6f8fde62dca38"],["auth","mfa_challenges","0229804cf363fd5a444f763f3f5281e5"],["auth","mfa_factors","7ce6fe443f347be637b0fa794555c6f9"],["auth","mfa_recovery_code_sets","ab5bdd171f32362aac9826d96aa7e76f"],["auth","mfa_recovery_codes","7daab6c673f18221d009bf12db574060"],["auth","oauth_authorizations","d60cad717af38c953fb4af941b4f0ba7"],["auth","oauth_client_states","e89829fce988c5070e5b61d03adf1f45"],["auth","oauth_clients","5a0f0f05f7adadb99ddadd85ceacd0f8"],["auth","oauth_consents","2943b6aaf6bb74d9a50e124fa6c1abfa"],["auth","one_time_tokens","f8d37b342152b2a1e8196c59e52269d8"],["auth","refresh_tokens","ffc8e949507e45a1b65370dbde951ab5"],["auth","saml_providers","f79afa297e809e44e45343f184ebd28c"],["auth","saml_relay_states","e496d4dd5ebb80c5552776e906343bc0"],["auth","schema_migrations","adb664fd72aaad8962be7f7b3d506dd1"],["auth","scim_tokens","92ab3da39d1f78e3dda16f909a73fe06"],["auth","scim_users","2a9cf51652edbf58451d1f10371fc480"],["auth","sessions","0acd1d390c40a044b4c3f25f6de82963"],["auth","sso_domains","e756ff6f0bbb43f8eab98e528b4b9fdf"],["auth","sso_providers","38e92db4d5deb24517f773a37bb3a60d"],["auth","users","4f972d37de6922a335b08a56f12c6bd6"],["auth","webauthn_challenges","3a278afc0f1232e4a0feec8a8907e8bc"],["auth","webauthn_credentials","71464b6a814decb467deedfca162e89a"],["realtime","messages","fefbddc3444d170eeed005f3bb65a90b"],["realtime","schema_migrations","c52fc78420a48538854b02b85972d903"],["realtime","subscription","71956b55073a126d0ec49411bf59e43d"],["storage","bucket_lifecycle_states","d6ebb1db85eef4d5a41b99ddb36e91d9"],["storage","buckets","885390a53a49c3ec2bf30fca467dca2a"],["storage","buckets_analytics","9fcce5a2383cb16e9a5e157d575e8976"],["storage","buckets_vectors","203695ea2db734aa92ae61a1848ed764"],["storage","lifecycle_abandoned_artifacts","dcec9c8dad3612c70f2b5e3e0a977383"],["storage","migrations","a9c858c59d859dd21a8914b9efb5a759"],["storage","objects","5259fc00eb21942dee1edf643215d12b"],["storage","s3_multipart_uploads","5b443a06c0e11b3844c067cef2a5e9ee"],["storage","s3_multipart_uploads_parts","938312d175d55c959da67d7e2a04970e"],["storage","vector_indexes","de8f708a8841bc003588da9896dfaee6"]]
actual = {(s,t): h for s,t,h in json.load(open(sys.argv[1]))}
for schema in ("auth","storage","realtime"):
    desired = {(s,t): h for s,t,h in expected if s==schema}
    available = {k:v for k,v in actual.items() if k[0]==schema}
    matches=sum(available.get(k)==v for k,v in desired.items())
    missing=sum(k not in available for k in desired)
    changed=len(desired)-matches-missing
    print(f'{schema}: esperado={len(desired)} presente={len(available)} igual={matches} ausente={missing} divergente={changed}')
    if matches != len(desired): print(f'PENDÊNCIA {schema}: migrações oficiais de serviço ainda necessárias.')
print("Comparação de colunas é parcial; não certifica constraints, índices, triggers, políticas ou recuperação completa.")
PY
echo "Diagnóstico da instância base concluído. Nenhum backup real foi importado."
