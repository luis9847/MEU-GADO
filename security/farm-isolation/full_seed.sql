\set ON_ERROR_STOP on
\echo MG_CASE_SEED_USERS
BEGIN;
INSERT INTO auth.users(id,email,email_confirmed_at,aud,role,created_at,updated_at,raw_app_meta_data,raw_user_meta_data)
VALUES ('00000000-0000-4000-8000-000000000001','fixture1@example.invalid',now(),'authenticated','authenticated',now(),now(),'{}','{}'),
('00000000-0000-4000-8000-000000000002','fixture2@example.invalid',now(),'authenticated','authenticated',now(),now(),'{}','{}'),
('00000000-0000-4000-8000-000000000003','fixture3@example.invalid',now(),'authenticated','authenticated',now(),now(),'{}','{}'),
('00000000-0000-4000-8000-000000000004','fixture4@example.invalid',now(),'authenticated','authenticated',now(),now(),'{}','{}'),
('00000000-0000-4000-8000-000000000005','fixture5@example.invalid',now(),'authenticated','authenticated',now(),now(),'{}','{}');
INSERT INTO public.admin_users(email,user_id) VALUES('fixture5@example.invalid','00000000-0000-4000-8000-000000000005');
INSERT INTO auth.mfa_factors(id,user_id,factor_type,status,created_at,updated_at) VALUES ('00000000-0000-4000-8000-000000000050','00000000-0000-4000-8000-000000000005','totp','verified',now(),now());
\echo MG_CASE_SEED_FARMS
INSERT INTO public.farms(id,owner_id,name) VALUES (101,'00000000-0000-4000-8000-000000000001','Fictional A'),(202,'00000000-0000-4000-8000-000000000002','Fictional B');
INSERT INTO public.farm_members(farm_id,user_id,role,active) VALUES (101,'00000000-0000-4000-8000-000000000003','manager',true),(101,'00000000-0000-4000-8000-000000000004','employee',false);
INSERT INTO public.lots(id,farm_id,name) VALUES (1001,101,'Lot A'),(2002,202,'Lot B'),(1003,101,'Lot delete');
INSERT INTO public.animals(id,farm_id,number,category) VALUES(10001,101,'FICT-A','Vaca'),(20002,202,'FICT-B','Vaca');
INSERT INTO public.feed_ingredients(id,farm_id,name,kind,price_kg) VALUES('00000000-0000-4000-8000-000000000070',101,'Fictitious feed','volumoso',1);
DO $$ BEGIN
 IF (SELECT count(*) FROM public.farms)<>2 OR (SELECT count(*) FROM public.farm_subscriptions)<>2 OR (SELECT count(*) FROM public.farm_members WHERE active AND role='owner')<>2 THEN RAISE EXCEPTION 'seed'; END IF;
END $$;
COMMIT;
