\set ON_ERROR_STOP on
BEGIN;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000003';
SET LOCAL request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal1"}';

\echo MG_CASE_BASELINE_OWNER
DO $$ DECLARE n integer; BEGIN
 UPDATE public.farms SET owner_id='00000000-0000-4000-8000-000000000003' WHERE id=101;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 OR NOT public.farm_archive_access(202) THEN RAISE EXCEPTION 'baseline owner/RPC not reproduced'; END IF;
END $$;
ROLLBACK;
BEGIN;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000005';
SET LOCAL request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000005","role":"authenticated","aal":"aal1"}';

\echo MG_CASE_BASELINE_ADMIN_MFA
DO $$ BEGIN
 IF private.mg_platform_admin() THEN RAISE EXCEPTION 'fixture MFA expected false'; END IF;
 IF NOT (public.admin_set_farm_archived(202,true)->>'changed')::boolean THEN RAISE EXCEPTION 'baseline admin not reproduced'; END IF;
END $$;
ROLLBACK;
