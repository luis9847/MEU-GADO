begin;
-- Keep historical prices; new reservations use the revised catalogue.
CREATE OR REPLACE FUNCTION private.mg_plan_snapshot(p_farm_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.farm_subscriptions%rowtype; heads bigint; allowed boolean; adm boolean;
begin
 adm:=private.mg_platform_admin();
 if not adm and not private.mg_plan_member(p_farm_id) then
  raise exception 'Sem acesso a esta fazenda.' using errcode='42501';
 end if;
 select * into s from public.farm_subscriptions where farm_id=p_farm_id;
 if not found then raise exception 'Plano não configurado. Contate o suporte.' using errcode='42501'; end if;
 select count(*) into heads from public.animals where farm_id=p_farm_id and deleted_at is null
 and lower(coalesce(status,'active')) in ('active','ativo','');
 allowed:=s.status in ('active','trial','legacy') and (s.expires_at is null or private.mg_access_deadline(s.status,s.expires_at)>now());
 return jsonb_build_object('farm_id',s.farm_id,'plan',s.plan,'status',s.status,
  'billing_period',s.billing_period,'expires_at',s.expires_at,'revision',s.revision,
  'server_now',now(),'can_write',allowed,'access_until',private.mg_access_deadline(s.status,s.expires_at),
  'in_grace',s.status='active' and s.expires_at<=now() and private.mg_access_deadline(s.status,s.expires_at)>now(),
  'payment_blocked',s.status='active' and private.mg_access_deadline(s.status,s.expires_at)<=now(),'is_admin',adm,
  'active_heads',heads,'head_limit',case when s.plan='essential' then 150 else null end,
  'monthly_price',case when s.plan='essential' then 90 else 130 end,
  'annual_price',case when s.plan='essential' then 900 else 1380 end,
  'features',jsonb_build_object('core',true,'expenses',s.plan='complete','planning',s.plan='complete',
   'performance',s.plan='complete','reports',s.plan='complete'));
end $function$
;
CREATE OR REPLACE FUNCTION public.billing_test_reserve(p_id uuid, p_actor uuid, p_plan text, p_period text, p_buyer text, p_seller text, p_notify_hash text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare r public.billing_test_checkouts%rowtype; price integer;
begin
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_actor::text,72411));
 if not exists(select 1 from public.admin_users where user_id=p_actor) then raise exception 'Administrador necessário.' using errcode='42501'; end if;
 select * into r from public.billing_test_checkouts where id=p_id;
 if found then
  if r.created_by<>p_actor then raise exception 'Teste de outro administrador.' using errcode='42501';end if;
  return jsonb_build_object('created',false,'row',to_jsonb(r));
 end if;
 if (select count(*) from public.billing_test_checkouts where created_by=p_actor and created_at>now()-interval '10 minutes')>=12 then raise exception 'Aguarde dez minutos para criar novos testes.' using errcode='54000'; end if;
 if p_plan is null or p_plan not in ('essential','complete') or p_period is null or p_period not in ('monthly','annual') then raise exception 'Plano ou período inválido.' using errcode='22023';end if;
 price:=case when p_plan='essential' then case when p_period='annual' then 900 else 90 end else case when p_period='annual' then 1380 else 130 end end;
 insert into public.billing_test_checkouts(id,created_by,plan,billing_period,amount,buyer_id,seller_id,notify_hash)
 values(p_id,p_actor,p_plan,p_period,price,p_buyer,p_seller,p_notify_hash) returning * into r;
 return jsonb_build_object('created',true,'row',to_jsonb(r));
end $function$
;
CREATE OR REPLACE FUNCTION public.billing_reserve(p_id uuid, p_actor uuid, p_farm_id bigint, p_plan text, p_period text, p_seller text, p_notify_hash text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare f public.farms%rowtype;s public.farm_subscriptions%rowtype;c public.billing_contracts%rowtype;price integer;
begin
 select * into f from public.farms where id=p_farm_id for update;
 if not found or f.owner_id<>p_actor or f.blocked or f.archived_at is not null then raise exception 'Somente o proprietário de uma fazenda ativa pode contratar.' using errcode='42501';end if;
 select * into s from public.farm_subscriptions where farm_id=f.id for update;
 select * into c from public.billing_contracts where id=p_id;
 if found then
  if c.created_by<>p_actor or c.farm_id<>p_farm_id or c.plan<>p_plan or c.billing_period<>p_period then raise exception 'Tentativa incompatível.' using errcode='42501';end if;
  return jsonb_build_object('created',false,'contract',to_jsonb(c));
 end if;
 if not exists(select 1 from public.billing_settings where enabled and seller_id=p_seller) then raise exception 'Contratação automática ainda indisponível.' using errcode='42501';end if;
 if p_plan is null or p_plan not in ('essential','complete') or p_period is null or p_period not in ('monthly','annual') then raise exception 'Plano inválido.' using errcode='22023';end if;
 if s.status='active' and (s.expires_at is null or s.expires_at>now()) then raise exception 'Você já possui um período ativo. A troca pode ser feita ao encerrar esse período, após cancelar a renovação.' using errcode='22023';end if;
 if exists(select 1 from public.billing_contracts where farm_id=f.id and (status<>'cancelled' or (review_reason is not null and activated_at is null))) then raise exception 'Já existe uma contratação. Consulte ou cancele a tentativa anterior antes de iniciar outra.' using errcode='22023';end if;
 if p_plan='essential' and (select count(*) from public.animals where farm_id=f.id and deleted_at is null and lower(coalesce(status,'active')) in ('active','ativo',''))>150 then raise exception 'O Essencial permite até 150 animais ativos. Escolha o Completo.' using errcode='22023';end if;
 if (select count(*) from public.billing_contracts where created_by=p_actor and created_at>now()-interval '1 hour')>=6 then raise exception 'Limite de tentativas. Aguarde uma hora.' using errcode='54000';end if;
 price:=case when p_plan='essential' then case when p_period='annual' then 900 else 90 end else case when p_period='annual' then 1380 else 130 end end;
 insert into public.billing_contracts(id,farm_id,created_by,plan,billing_period,amount,expected_revision,seller_id,notify_hash)
 values(p_id,p_farm_id,p_actor,p_plan,p_period,price,s.revision,p_seller,p_notify_hash) returning * into c;
 insert into public.billing_audit(contract_id,action) values(c.id,'reserved');
 return jsonb_build_object('created',true,'contract',to_jsonb(c));
end $function$
;
alter table public.billing_contracts drop constraint billing_contracts_amount_check;
alter table public.billing_contracts add constraint billing_contracts_amount_check check (
 case when is_pilot then plan='complete' and billing_period='monthly' and amount=5
 else amount=case when plan='essential' then case when billing_period='annual' then 900 else 90 end
 else case when billing_period='annual' then 1380 else 130 end end
 or (plan='complete' and billing_period='annual' and amount=1440) end);
alter table public.billing_test_checkouts drop constraint billing_test_checkouts_check1;
alter table public.billing_test_checkouts add constraint billing_test_checkouts_check1 check (
 amount=case when plan='essential' then case when billing_period='annual' then 900 else 90 end
 else case when billing_period='annual' then 1380 else 130 end end
 or (plan='complete' and billing_period='annual' and amount=1440));
commit;
