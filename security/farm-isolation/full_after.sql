\set ON_ERROR_STOP on
BEGIN;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000001';
SET LOCAL request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}';

\echo MG_CASE_OWNER_A
DO $$ DECLARE n integer; BEGIN
 IF (SELECT count(*) FROM public.farms)<>1 OR (SELECT count(*) FROM public.animals)<>1 OR NOT EXISTS(SELECT 1 FROM public.animals WHERE farm_id=101) THEN RAISE EXCEPTION 'owner A isolation'; END IF;
 IF public.farm_archive_access(202) OR NOT public.farm_archive_access(101) THEN RAISE EXCEPTION 'RPC scope'; END IF;
 UPDATE public.animals SET number='FICT-CROSS' WHERE id=20002;
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'cross update'; END IF;
 BEGIN INSERT INTO public.animals(id,farm_id,number,category) VALUES(10002,202,'FICT-CROSS','Vaca'); RAISE EXCEPTION 'cross insert allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF NOT (public.team_invite(101,'claim@example.invalid','employee',NULL,NULL)->>'ok')::boolean THEN RAISE EXCEPTION 'invitation failed'; END IF;
 IF jsonb_array_length(public.team_list(101)->'invitations')<>1 THEN RAISE EXCEPTION 'invitation missing'; END IF;
END $$;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000002';
SET LOCAL request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1"}';

\echo MG_CASE_OWNER_B
DO $$ BEGIN
 IF (SELECT count(*) FROM public.farms)<>1 OR (SELECT count(*) FROM public.animals)<>1 OR EXISTS(SELECT 1 FROM public.animals WHERE farm_id=101) THEN RAISE EXCEPTION 'owner B isolation'; END IF;
 BEGIN PERFORM public.team_list(101); RAISE EXCEPTION 'cross list allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.team_invite(101,'other@example.invalid','employee',NULL,NULL); RAISE EXCEPTION 'cross invite allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.team_update_member(101,'00000000-0000-4000-8000-000000000003','owner',true,NULL,NULL); RAISE EXCEPTION 'cross member update'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000003';
SET LOCAL request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal1"}';

\echo MG_CASE_MANAGER
DO $$ DECLARE n integer; BEGIN
 UPDATE public.farms SET name='Fictional A edited' WHERE id=101; GET DIAGNOSTICS n=ROW_COUNT; IF n<>1 THEN RAISE EXCEPTION 'manager edit'; END IF;
 BEGIN UPDATE public.farms SET owner_id='00000000-0000-4000-8000-000000000003' WHERE id=101; RAISE EXCEPTION 'owner change'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.farms SET id=303 WHERE id=101; RAISE EXCEPTION 'id change'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.team_invite(101,'other@example.invalid','employee',NULL,NULL); RAISE EXCEPTION 'manager invite'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.team_update_member(101,'00000000-0000-4000-8000-000000000003','owner',true,NULL,NULL); RAISE EXCEPTION 'manager escalation'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000004';
SET LOCAL request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000004","role":"authenticated","aal":"aal1"}';

\echo MG_CASE_INACTIVE
DO $$ BEGIN IF EXISTS(SELECT 1 FROM public.animals) OR EXISTS(SELECT 1 FROM public.farms) OR public.farm_archive_access(101) THEN RAISE EXCEPTION 'inactive access'; END IF; END $$;
RESET ROLE;
SET LOCAL request.jwt.claim.sub='';
SET LOCAL request.jwt.claims='{}';
INSERT INTO auth.users(id,email,email_confirmed_at,aud,role,created_at,updated_at,raw_app_meta_data,raw_user_meta_data)
 VALUES('00000000-0000-4000-8000-000000000006','claim@example.invalid',now(),'authenticated','authenticated',now(),now(),'{}','{}');
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000006';
SET LOCAL request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000006","role":"authenticated","aal":"aal1"}';

\echo MG_CASE_CLAIM
DO $$ DECLARE result jsonb; BEGIN
 SELECT public.team_claim_invitations() INTO result;
 IF (result->>'claimed')::int IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'claim RPC'; END IF;
END $$;
\echo MG_CASE_CLAIM_SCOPE
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.farms WHERE id=101) OR EXISTS(SELECT 1 FROM public.farms WHERE id=202) THEN RAISE EXCEPTION 'claim scope'; END IF;
END $$;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000001';
SET LOCAL request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}';

\echo MG_CASE_REVOKE
DO $$ BEGIN
 IF NOT (public.team_update_member(101,'00000000-0000-4000-8000-000000000006',NULL,false,NULL,NULL)->>'ok')::boolean THEN RAISE EXCEPTION 'revocation'; END IF;
END $$;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000006';
SET LOCAL request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000006","role":"authenticated","aal":"aal1"}';

DO $$ DECLARE result jsonb; BEGIN
 SELECT public.team_claim_invitations() INTO result;
 IF (result->>'claimed')::int IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'revoked re-claim'; END IF;
END $$;
\echo MG_CASE_REVOKE_SCOPE
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM public.animals) OR public.farm_archive_access(101) THEN RAISE EXCEPTION 'revocation not effective'; END IF;
END $$;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000005';
SET LOCAL request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000005","role":"authenticated","aal":"aal1"}';

\echo MG_CASE_ADMIN_MFA
DO $$ BEGIN
 BEGIN PERFORM public.admin_set_farm_archived(202,true); RAISE EXCEPTION 'archive without MFA'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.farms SET blocked=true WHERE id=202; RAISE EXCEPTION 'block without MFA'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SET LOCAL request.jwt.claim.sub='00000000-0000-4000-8000-000000000005';
SET LOCAL request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000005","role":"authenticated","aal":"aal2"}';

DO $$ BEGIN
 IF NOT (public.admin_set_farm_archived(202,true)->>'changed')::boolean THEN RAISE EXCEPTION 'authorized admin archive'; END IF;
 IF NOT (public.admin_set_farm_archived(202,false)->>'changed')::boolean THEN RAISE EXCEPTION 'authorized admin restore'; END IF;
END $$;
RESET ROLE;
SET LOCAL request.jwt.claim.sub='';
SET LOCAL request.jwt.claims='{}';
\echo MG_CASE_COMPOSITE_FK
DO $$ BEGIN
 BEGIN
 INSERT INTO public.feeding_plans(farm_id,lot_id,name,management,meals,start_date,items,archived) VALUES(101,2002,'Fictitious cross','pasto',1,current_date,'[{"ingredient_id":"00000000-0000-4000-8000-000000000070","kg_head_day":1}]',true);
 RAISE EXCEPTION 'cross feeding plan'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
 INSERT INTO public.farm_management_tasks(farm_id,lot_id,kind,title,due_date) VALUES(101,2002,'other','Fictitious cross',current_date);
 RAISE EXCEPTION 'cross task'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 INSERT INTO public.feeding_plans(farm_id,lot_id,name,management,meals,start_date,items,archived) VALUES(101,1001,'Fictitious same','pasto',1,current_date,'[{"ingredient_id":"00000000-0000-4000-8000-000000000070","kg_head_day":1}]',true);
 INSERT INTO public.farm_management_tasks(farm_id,lot_id,kind,title,due_date) VALUES(101,1003,'other','Fictitious same',current_date);
 DELETE FROM public.lots WHERE id=1003;
 IF NOT EXISTS(SELECT 1 FROM public.farm_management_tasks WHERE farm_id=101 AND lot_id IS NULL) THEN RAISE EXCEPTION 'task delete compatibility'; END IF;
END $$;
ROLLBACK;
\echo MG_CASE_ALL_PASS
