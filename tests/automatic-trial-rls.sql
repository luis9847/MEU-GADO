-- Rollback fixture: no real account, farm, payment or subscription is changed.
begin;
select set_config('test.trial.a',gen_random_uuid()::text,true),set_config('test.trial.b',gen_random_uuid()::text,true);
create temporary table trial_before on commit drop as select * from public.farm_subscriptions;
insert into auth.users(id,email,raw_user_meta_data) values
(current_setting('test.trial.a')::uuid,gen_random_uuid()::text||'@example.invalid','{}'),
(current_setting('test.trial.b')::uuid,gen_random_uuid()::text||'@example.invalid','{}');
select set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('test.trial.a'),'role','authenticated','aal','aal1')::text,true);
set local role authenticated;
insert into public.farms(owner_id,name) values(auth.uid(),'__AUTO_TRIAL_A__');
select set_config('test.trial.farm',id::text,true) from public.farms where owner_id=auth.uid();
do $$declare s jsonb; f bigint:=current_setting('test.trial.farm')::bigint;begin
 s:=public.get_farm_plan(f);
 if s->>'status'<>'trial' or s->>'plan'<>'complete' or not (s->>'can_write')::boolean or not (s->'features'->>'expenses')::boolean then raise exception 'Automatic complete trial missing';end if;
 if (s->>'expires_at')::timestamptz<>now()+interval '30 days' then raise exception 'Incorrect trial deadline';end if;
 begin update public.farm_subscriptions set expires_at=now()+interval '365 days' where farm_id=f;raise exception 'Owner extended trial';exception when insufficient_privilege then null;end;
end $$;
insert into public.animals(farm_id,number,status,category) values(current_setting('test.trial.farm')::bigint,'TRIAL-A','active','Boi');
-- A normal farm edit cannot restart the trial.
update public.farms set city='Teste' where id=current_setting('test.trial.farm')::bigint;
reset role;
select set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('test.trial.b'),'role','authenticated','aal','aal1')::text,true);
set local role authenticated;
select public.complete_first_onboarding('Teste B','TRIAL-'||current_setting('test.trial.b'),'','__AUTO_TRIAL_B__','Teste','MG');
select public.complete_first_onboarding('Teste B','TRIAL-'||current_setting('test.trial.b'),'','__AUTO_TRIAL_B__','Teste','MG');
do $$begin
 if (select count(*) from public.farms where owner_id=auth.uid())<>1 then raise exception 'Onboarding retry created another farm';end if;
 if not exists(select 1 from public.farm_subscriptions s join public.farms f on f.id=s.farm_id where f.owner_id=auth.uid() and s.plan='complete' and s.status='trial' and s.expires_at=now()+interval '30 days') then raise exception 'Onboarding trial missing';end if;
 if exists(select 1 from public.farm_subscriptions where farm_id=current_setting('test.trial.farm')::bigint) then raise exception 'Other farm subscription exposed';end if;
 if exists(select 1 from public.animals where farm_id=current_setting('test.trial.farm')::bigint) then raise exception 'Other farm animals exposed';end if;
 begin insert into public.animals(farm_id,number,status,category) values(current_setting('test.trial.farm')::bigint,'CROSS','active','Boi');raise exception 'Cross tenant write permitted';exception when insufficient_privilege then null;end;
end $$;
reset role;
update public.farm_subscriptions set expires_at=now() where farm_id=current_setting('test.trial.farm')::bigint;
select set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('test.trial.a'),'role','authenticated','aal','aal1')::text,true);
set local role authenticated;
do $$declare s jsonb;begin
 s:=public.get_farm_plan(current_setting('test.trial.farm')::bigint);
 if (s->>'can_write')::boolean or (s->>'in_grace')::boolean then raise exception 'Expired trial still writable';end if;
 begin insert into public.animals(farm_id,number,status,category) values(current_setting('test.trial.farm')::bigint,'EXPIRED','active','Boi');raise exception 'Expired trial write permitted';exception when insufficient_privilege then null;end;
end $$;
reset role;
do $$begin
 if exists(select 1 from trial_before b full join (select s.* from public.farm_subscriptions s join trial_before old on old.farm_id=s.farm_id) a using(farm_id) where to_jsonb(b) is distinct from to_jsonb(a)) then raise exception 'Existing subscriptions changed';end if;
 if exists(select 1 from public.billing_contracts where farm_id=current_setting('test.trial.farm')::bigint) then raise exception 'Trial generated billing contract';end if;
end $$;
select 'PASS: automatic 30-day complete trial, expiry, tenant isolation, no owner extension, no billing and existing subscriptions preserved' as result;
rollback;
