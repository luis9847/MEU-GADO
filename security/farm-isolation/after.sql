\set ON_ERROR_STOP on
BEGIN;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000001';
DO $$ DECLARE n integer; BEGIN
 IF (SELECT count(*) FROM public.farms)<>1 OR NOT EXISTS(SELECT 1 FROM public.farms WHERE id=101) THEN RAISE EXCEPTION 'owner A scope'; END IF;
 IF (SELECT count(*) FROM public.animals)<>1 OR NOT EXISTS(SELECT 1 FROM public.animals WHERE farm_id=101) THEN RAISE EXCEPTION 'owner A animal scope'; END IF;
 UPDATE public.animals SET number='cross' WHERE id=20002;
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'cross update'; END IF;
 BEGIN INSERT INTO public.animals VALUES(10002,202,'cross'); RAISE EXCEPTION 'cross insert allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF public.farm_archive_access(202) OR NOT public.farm_archive_access(101) THEN RAISE EXCEPTION 'owner RPC scope'; END IF;
END $$;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000002';
DO $$ BEGIN
 IF (SELECT count(*) FROM public.farms)<>1 OR NOT EXISTS(SELECT 1 FROM public.farms WHERE id=202) OR EXISTS(SELECT 1 FROM public.animals WHERE farm_id=101) THEN RAISE EXCEPTION 'owner B scope'; END IF;
END $$;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000003';
DO $$ DECLARE n integer; BEGIN
 UPDATE public.farms SET name='Fictional A edited' WHERE id=101;
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>1 THEN RAISE EXCEPTION 'manager legitimate edit failed'; END IF;
 BEGIN UPDATE public.farms SET owner_id='00000000-0000-4000-8000-000000000003' WHERE id=101; RAISE EXCEPTION 'ownership transfer allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.farms SET id=303 WHERE id=101; RAISE EXCEPTION 'ID modification allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF public.farm_archive_access(202) OR NOT public.farm_archive_access(101) THEN RAISE EXCEPTION 'manager RPC scope'; END IF;
END $$;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000004';
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM public.farms) OR EXISTS(SELECT 1 FROM public.animals) OR public.farm_archive_access(101) THEN RAISE EXCEPTION 'inactive member scope'; END IF;
END $$;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000005';
SET LOCAL request.jwt.claim.aal='aal1';
DO $$ BEGIN IF public.farm_archive_access(202) THEN RAISE EXCEPTION 'admin without MFA'; END IF; END $$;
SET LOCAL request.jwt.claim.aal='aal2';
DO $$ BEGIN IF NOT public.farm_archive_access(202) THEN RAISE EXCEPTION 'MFA admin access'; END IF; END $$;
RESET ROLE;
SET LOCAL ROLE anon;
SET LOCAL request.jwt.claim.sub='';
DO $$ BEGIN
 BEGIN PERFORM 1 FROM public.farms; RAISE EXCEPTION 'anonymous read allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.farm_archive_access(101); RAISE EXCEPTION 'anonymous RPC allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
-- Structural integrity even when a trusted writer bypasses RLS.
DO $$ BEGIN
 BEGIN INSERT INTO public.feeding_plans VALUES('00000000-0000-4000-8000-000000000011',101,2002,true); RAISE EXCEPTION 'cross farm feeding plan accepted'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN INSERT INTO public.farm_management_tasks VALUES('00000000-0000-4000-8000-000000000012',101,2002); RAISE EXCEPTION 'cross farm task accepted'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 INSERT INTO public.feeding_plans VALUES('00000000-0000-4000-8000-000000000013',101,1001,true);
 INSERT INTO public.farm_management_tasks VALUES('00000000-0000-4000-8000-000000000014',101,1003);
 DELETE FROM public.lots WHERE id=1003;
 IF NOT EXISTS(SELECT 1 FROM public.farm_management_tasks WHERE farm_id=101 AND lot_id IS NULL) THEN RAISE EXCEPTION 'task delete compatibility'; END IF;
END $$;
ROLLBACK;
\echo MG_ISOLATION_TESTS_PASSED
