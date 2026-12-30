\set ON_ERROR_STOP on
BEGIN;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000003';
DO $$ DECLARE n integer; BEGIN
  UPDATE public.farms SET owner_id='00000000-0000-4000-8000-000000000003' WHERE id=101;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>1 THEN RAISE EXCEPTION 'Baseline ownership test was not reproduced'; END IF;
  IF NOT public.farm_archive_access(202) THEN RAISE EXCEPTION 'Baseline archive RPC test was not reproduced'; END IF;
END $$;
ROLLBACK;
\echo MG_BASELINE_REPRODUCED
