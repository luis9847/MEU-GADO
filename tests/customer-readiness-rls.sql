-- Disposable users, farms and records. Nothing survives ROLLBACK.
begin;
select set_config('test.ready.a',gen_random_uuid()::text,true),set_config('test.ready.b',gen_random_uuid()::text,true);
insert into auth.users(id,email,raw_user_meta_data) values
(current_setting('test.ready.a')::uuid,gen_random_uuid()::text||'@example.invalid','{}'),
(current_setting('test.ready.b')::uuid,gen_random_uuid()::text||'@example.invalid','{}');
insert into public.farms(owner_id,name) values(current_setting('test.ready.a')::uuid,'__READINESS_A__'),(current_setting('test.ready.b')::uuid,'__READINESS_B__');
select set_config('test.ready.fa',id::text,true) from public.farms where owner_id=current_setting('test.ready.a')::uuid;
select set_config('test.ready.fb',id::text,true) from public.farms where owner_id=current_setting('test.ready.b')::uuid;
update public.farm_subscriptions set status='trial',plan='complete',expires_at=now()+interval '1 day' where farm_id in(current_setting('test.ready.fa')::bigint,current_setting('test.ready.fb')::bigint);
insert into public.lots(farm_id,name) values(current_setting('test.ready.fa')::bigint,'LOTE-A'),(current_setting('test.ready.fb')::bigint,'LOTE-B');
insert into public.animals(farm_id,number,status,category) values(current_setting('test.ready.fa')::bigint,'READY-A','active','Boi'),(current_setting('test.ready.fb')::bigint,'READY-B','active','Boi');
insert into public.weighings(farm_id,animal_id,weighing_date,weight) select farm_id,id,current_date,380 from public.animals where farm_id in(current_setting('test.ready.fa')::bigint,current_setting('test.ready.fb')::bigint);
insert into public.expenses(farm_id,category,expense_date,amount,description) values(current_setting('test.ready.fa')::bigint,'Outros',current_date,10,'Fixture'),(current_setting('test.ready.fb')::bigint,'Outros',current_date,10,'Fixture');
insert into public.health_events(farm_id,event_date,event_type) values(current_setting('test.ready.fa')::bigint,current_date,'Vacina'),(current_setting('test.ready.fb')::bigint,current_date,'Vacina');
select set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('test.ready.a'),'role','authenticated','aal','aal1')::text,true);
set local role authenticated;
do $$ declare t text;found_count bigint;affected integer;begin
 foreach t in array array['animals','lots','weighings','expenses','health_events'] loop
  execute format('select count(*) from public.%I where farm_id=$1',t) into found_count using current_setting('test.ready.fa')::bigint;
  if found_count<>1 then raise exception 'Own records unavailable in %',t;end if;
  execute format('select count(*) from public.%I where farm_id=$1',t) into found_count using current_setting('test.ready.fb')::bigint;
  if found_count<>0 then raise exception 'Other farm readable in %',t;end if;
  execute format('update public.%I set farm_id=farm_id where farm_id=$1',t) using current_setting('test.ready.fb')::bigint;
  get diagnostics affected=row_count;if affected<>0 then raise exception 'Other farm writable in %',t;end if;
 end loop;
 begin insert into public.lots(farm_id,name) values(current_setting('test.ready.fb')::bigint,'CROSS');raise exception 'Cross-farm insert accepted';exception when insufficient_privilege then null;end;
 begin update public.animals set farm_id=current_setting('test.ready.fb')::bigint where farm_id=current_setting('test.ready.fa')::bigint;raise exception 'Cross-farm move accepted';exception when insufficient_privilege then null;end;
 begin perform public.admin_set_farm_archived(current_setting('test.ready.fb')::bigint,true);raise exception 'Non-admin archive accepted';exception when insufficient_privilege then null;end;
end $$;
reset role;
select set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('test.ready.b'),'role','authenticated','aal','aal1')::text,true);
set local role authenticated;
do $$begin
 if exists(select 1 from public.animals where farm_id=current_setting('test.ready.fa')::bigint) then raise exception 'Reverse isolation failed';end if;
 if not exists(select 1 from public.animals where farm_id=current_setting('test.ready.fb')::bigint) then raise exception 'Second owner lost access';end if;
end $$;
reset role;
select 'PASS: two-farm reads/writes, cross-farm insert/move denied and admin-only archive' as result;
rollback;
