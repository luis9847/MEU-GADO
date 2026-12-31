-- Close MFA bypasses through public SECURITY DEFINER RPCs.
-- These functions execute as postgres and can bypass table RLS; enforce the same
-- AAL2 rule at their entry point while preserving service-role calls with no auth.uid().
CREATE OR REPLACE FUNCTION public.admin_set_farm_archived(p_farm_id bigint, p_archived boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_farm public.farms%rowtype;
begin
  IF auth.uid() IS NOT NULL AND NOT private.mg_user_mfa_aal2_or_no_factor() THEN
    RAISE EXCEPTION 'Conclua a verificação MFA para continuar.' USING ERRCODE = '42501';
  END IF;

 if auth.uid() is null or not exists(select 1 from public.admin_users where user_id=auth.uid()) then
  raise exception 'Acesso administrativo necessário.' using errcode='42501';
 end if;
 if p_archived is null then raise exception 'Informe a ação.' using errcode='22023'; end if;
 select * into v_farm from public.farms where id=p_farm_id for update;
 if not found then raise exception 'Fazenda não encontrada.' using errcode='P0002'; end if;
 if (v_farm.archived_at is not null)=p_archived then
  return jsonb_build_object('ok',true,'changed',false);
 end if;
 update public.farms set archived_at=case when p_archived then now() else null end,
  archived_by=case when p_archived then auth.uid() else null end where id=p_farm_id;
 insert into public.admin_farm_audit(farm_id,actor_id,action)
 values(p_farm_id,auth.uid(),case when p_archived then 'archive' else 'restore' end);
 return jsonb_build_object('ok',true,'changed',true,'archived',p_archived);
end $function$;

CREATE OR REPLACE FUNCTION public.complete_first_onboarding(p_full_name text, p_document text, p_phone text, p_farm_name text, p_city text, p_state text, p_address text DEFAULT NULL::text, p_operation text DEFAULT NULL::text, p_area_hectares numeric DEFAULT NULL::numeric, p_state_registration text DEFAULT NULL::text, p_car text DEFAULT NULL::text, p_livestock_mode text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_email text;
  v_existing_farm_id bigint;
  v_farm_id bigint;
begin
  IF auth.uid() IS NOT NULL AND NOT private.mg_user_mfa_aal2_or_no_factor() THEN
    RAISE EXCEPTION 'Conclua a verificação MFA para continuar.' USING ERRCODE = '42501';
  END IF;

  if v_user_id is null then
    raise exception 'Autenticação necessária.' using errcode = '42501';
  end if;

  select email into v_email from auth.users where id = v_user_id;

  if coalesce(trim(p_full_name),'') = '' then
    raise exception 'Informe o nome completo.' using errcode = '22023';
  end if;
  if coalesce(trim(p_document),'') = '' then
    raise exception 'Informe CPF ou CNPJ.' using errcode = '22023';
  end if;
  if coalesce(trim(p_farm_name),'') = '' then
    raise exception 'Informe o nome da propriedade.' using errcode = '22023';
  end if;
  if p_livestock_mode is not null and p_livestock_mode not in ('beef','dairy','mixed') then
    raise exception 'Tipo de pecuária inválido.' using errcode = '22023';
  end if;

  insert into public.profiles(user_id, full_name, document, phone, email, updated_at)
  values (v_user_id, trim(p_full_name), trim(p_document), nullif(trim(p_phone),''), v_email, now())
  on conflict (user_id) do update set
    full_name = excluded.full_name,
    document = excluded.document,
    phone = excluded.phone,
    email = excluded.email,
    updated_at = now();

  select fm.farm_id
    into v_existing_farm_id
  from public.farm_members fm
  where fm.user_id = v_user_id and fm.active
  order by fm.created_at asc
  limit 1;

  if v_existing_farm_id is not null then
    return jsonb_build_object('ok', true, 'already_configured', true, 'farm_id', v_existing_farm_id);
  end if;

  insert into public.farms(
    owner_id, name, doc, phone, email, city, state, address, operation,
    area_hectares, state_registration, car, livestock_mode, blocked
  )
  values (
    v_user_id,
    trim(p_farm_name),
    trim(p_document),
    nullif(trim(p_phone),''),
    v_email,
    nullif(trim(p_city),''),
    upper(nullif(trim(p_state),'')),
    nullif(trim(p_address),''),
    nullif(trim(p_operation),''),
    p_area_hectares,
    nullif(trim(p_state_registration),''),
    nullif(trim(p_car),''),
    p_livestock_mode,
    false
  )
  returning id into v_farm_id;

  insert into public.farm_members(farm_id, user_id, role, active)
  values (v_farm_id, v_user_id, 'owner', true)
  on conflict (farm_id, user_id) do update set role='owner', active=true;

  return jsonb_build_object('ok', true, 'already_configured', false, 'farm_id', v_farm_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.complete_onboarding(p_full_name text, p_document text, p_phone text, p_farm_name text, p_city text DEFAULT NULL::text, p_state text DEFAULT NULL::text, p_address text DEFAULT NULL::text, p_operation text DEFAULT NULL::text, p_area_hectares numeric DEFAULT NULL::numeric, p_state_registration text DEFAULT NULL::text, p_car text DEFAULT NULL::text, p_livestock_mode text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_email text := coalesce(auth.jwt()->>'email','');
  v_farm public.farms%rowtype;
begin
  IF auth.uid() IS NOT NULL AND NOT private.mg_user_mfa_aal2_or_no_factor() THEN
    RAISE EXCEPTION 'Conclua a verificação MFA para continuar.' USING ERRCODE = '42501';
  END IF;

  if v_user_id is null then
    raise exception 'Autenticação necessária.' using errcode='42501';
  end if;

  if nullif(trim(p_full_name),'') is null then
    raise exception 'Nome completo é obrigatório.' using errcode='22023';
  end if;

  if nullif(regexp_replace(coalesce(p_document,''),'\D','','g'),'') is null then
    raise exception 'CPF/CNPJ é obrigatório.' using errcode='22023';
  end if;

  if nullif(trim(p_farm_name),'') is null then
    raise exception 'Nome da propriedade é obrigatório.' using errcode='22023';
  end if;

  if p_livestock_mode is not null and p_livestock_mode not in ('beef','dairy','mixed') then
    raise exception 'Tipo de atividade inválido.' using errcode='22023';
  end if;

  insert into public.profiles(user_id, full_name, document, phone, email)
  values(v_user_id, trim(p_full_name), trim(p_document), nullif(trim(coalesce(p_phone,'')),''), nullif(v_email,''))
  on conflict (user_id) do update set
    full_name = excluded.full_name,
    document = excluded.document,
    phone = excluded.phone,
    email = excluded.email,
    updated_at = now();

  select * into v_farm
  from public.farms
  where owner_id = v_user_id
  limit 1;

  if v_farm.id is null then
    insert into public.farms(
      owner_id,name,doc,phone,email,city,state,address,operation,area_hectares,state_registration,car,livestock_mode
    ) values (
      v_user_id,
      trim(p_farm_name),
      trim(p_document),
      nullif(trim(coalesce(p_phone,'')),''),
      nullif(v_email,''),
      nullif(trim(coalesce(p_city,'')),''),
      upper(nullif(trim(coalesce(p_state,'')),'')),
      nullif(trim(coalesce(p_address,'')),''),
      nullif(trim(coalesce(p_operation,'')),''),
      p_area_hectares,
      nullif(trim(coalesce(p_state_registration,'')),''),
      nullif(trim(coalesce(p_car,'')),''),
      p_livestock_mode
    ) returning * into v_farm;
  else
    update public.farms set
      name = coalesce(nullif(trim(p_farm_name),''), name),
      doc = coalesce(nullif(trim(p_document),''), doc),
      phone = coalesce(nullif(trim(coalesce(p_phone,'')),''), phone),
      email = coalesce(nullif(v_email,''), email),
      city = coalesce(nullif(trim(coalesce(p_city,'')),''), city),
      state = coalesce(upper(nullif(trim(coalesce(p_state,'')),'')), state),
      address = coalesce(nullif(trim(coalesce(p_address,'')),''), address),
      operation = coalesce(nullif(trim(coalesce(p_operation,'')),''), operation),
      area_hectares = coalesce(p_area_hectares, area_hectares),
      state_registration = coalesce(nullif(trim(coalesce(p_state_registration,'')),''), state_registration),
      car = coalesce(nullif(trim(coalesce(p_car,'')),''), car),
      livestock_mode = coalesce(p_livestock_mode, livestock_mode)
    where id = v_farm.id
    returning * into v_farm;
  end if;

  insert into public.farm_members(farm_id,user_id,role,active)
  values(v_farm.id,v_user_id,'owner',true)
  on conflict (farm_id,user_id) do update set role='owner', active=true;

  return jsonb_build_object(
    'ok', true,
    'user_id', v_user_id,
    'farm_id', v_farm.id,
    'farm_name', v_farm.name
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.farm_archive_access(p_farm_id bigint)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT (auth.uid() IS NULL OR private.mg_user_mfa_aal2_or_no_factor())
     AND (select exists(select 1 from public.admin_users where user_id=auth.uid())
 or exists(select 1 from public.farms where id=p_farm_id and archived_at is null));
$function$;

CREATE OR REPLACE FUNCTION public.has_farm_role(target_farm_id bigint, allowed_roles text[])
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT (auth.uid() IS NULL OR private.mg_user_mfa_aal2_or_no_factor())
     AND (select exists(select 1 from public.farm_members fm join public.farms f on f.id=fm.farm_id
 where fm.farm_id=target_farm_id and fm.user_id=auth.uid() and fm.active=true
 and fm.role=any(allowed_roles) and f.archived_at is null and not f.blocked));
$function$;

CREATE OR REPLACE FUNCTION public.is_farm_member(target_farm_id bigint)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT (auth.uid() IS NULL OR private.mg_user_mfa_aal2_or_no_factor())
     AND (select exists(select 1 from public.farm_members fm join public.farms f on f.id=fm.farm_id
 where fm.farm_id=target_farm_id and fm.user_id=auth.uid() and fm.active=true
 and f.archived_at is null and not f.blocked));
$function$;

CREATE OR REPLACE FUNCTION public.permanently_delete_trash_item(p_table text, p_id bigint)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_farm_id bigint; v_deleted_at timestamptz; v_count integer;
begin
  IF auth.uid() IS NOT NULL AND NOT private.mg_user_mfa_aal2_or_no_factor() THEN
    RAISE EXCEPTION 'Conclua a verificação MFA para continuar.' USING ERRCODE = '42501';
  END IF;

 if auth.uid() is null then raise exception 'Autenticação necessária.' using errcode='42501'; end if;
 if p_table is null or p_table not in ('animals','lots','weighings','health_events','reproductive_events','expenses','nutrition_entries','milk_production','milk_sales','milk_expenses','milk_quality_tests','dairy_lactations') then
  raise exception 'Tabela não permitida.' using errcode='22023';
 end if;
 execute format('select farm_id,deleted_at from public.%I where id=$1 for update',p_table) into v_farm_id,v_deleted_at using p_id;
 if v_farm_id is null then return false; end if;
 perform 1 from public.farms where id=v_farm_id and not blocked and archived_at is null for share;
 if not found or not public.has_farm_role(v_farm_id,array['owner']) then
  raise exception 'A exclusão exige proprietário ativo e fazenda liberada.' using errcode='42501';
 end if;
 -- Lock membership until deletion completes, preventing concurrent revocation.
 perform 1 from public.farm_members where farm_id=v_farm_id and user_id=auth.uid() and active and role='owner' for share;
 if not found then raise exception 'Sem permissão.' using errcode='42501'; end if;
 if v_deleted_at is null then return false; end if;
 execute format('delete from public.%I where id=$1 and farm_id=$2 and deleted_at is not null',p_table) using p_id,v_farm_id;
 get diagnostics v_count=row_count;
 return v_count=1;
end $function$;

CREATE OR REPLACE FUNCTION public.team_cancel_invitation(p_invitation_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_farm_id bigint;
  v_actor_role text;
begin
  IF auth.uid() IS NOT NULL AND NOT private.mg_user_mfa_aal2_or_no_factor() THEN
    RAISE EXCEPTION 'Conclua a verificação MFA para continuar.' USING ERRCODE = '42501';
  END IF;

  if auth.uid() is null then raise exception 'Autenticação necessária.' using errcode='42501'; end if;
  select farm_id into v_farm_id from public.farm_invitations where id=p_invitation_id and status='pending';
  if v_farm_id is null then raise exception 'Convite pendente não encontrado.' using errcode='P0002'; end if;
  select role into v_actor_role from public.farm_members where farm_id=v_farm_id and user_id=auth.uid() and active=true;
  if coalesce(v_actor_role not in ('owner','admin'), true) or not public.has_farm_role(v_farm_id, array['owner','admin']) then raise exception 'Sem permissão para cancelar este convite.' using errcode='42501'; end if;
  update public.farm_invitations set status='cancelled' where id=p_invitation_id;
  return jsonb_build_object('ok',true);
end;
$function$;

CREATE OR REPLACE FUNCTION public.team_claim_invitations()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_email text; v_count integer:=0; candidate record; r public.farm_invitations%rowtype; inviter_role text; inserted integer;
begin
  IF auth.uid() IS NOT NULL AND NOT private.mg_user_mfa_aal2_or_no_factor() THEN
    RAISE EXCEPTION 'Conclua a verificação MFA para continuar.' USING ERRCODE = '42501';
  END IF;

 if auth.uid() is null then raise exception 'Autenticação necessária.' using errcode='42501'; end if;
 select lower(email) into v_email from auth.users where id=auth.uid() and email_confirmed_at is not null;
 if v_email is null then return jsonb_build_object('ok',true,'claimed',0); end if;
 for candidate in select id,farm_id from public.farm_invitations where lower(email)=v_email and status='pending' order by farm_id,created_at,id loop
  -- Lock and recheck both farm status and invitation after concurrent changes.
  perform 1 from public.farms where id=candidate.farm_id and not blocked and archived_at is null for share;
  if not found then continue; end if;
  select * into r from public.farm_invitations where id=candidate.id and farm_id=candidate.farm_id and lower(email)=v_email and status='pending' for update;
  if not found then continue; end if;
  select role into inviter_role from public.farm_members where farm_id=r.farm_id and user_id=r.invited_by and active for share;
  if inviter_role is null or inviter_role not in ('owner','admin') or r.role not in ('admin','manager','employee','vet') or (inviter_role='admin' and r.role='admin') then continue; end if;
  -- A stale invitation must never reactivate or change an existing membership.
  insert into public.farm_members(farm_id,user_id,role,active,display_name,job_title,invited_at,joined_at)
  values(r.farm_id,auth.uid(),r.role,true,r.display_name,r.job_title,r.created_at,now())
  on conflict(farm_id,user_id) do nothing;
  get diagnostics inserted=row_count;
  if inserted=1 then
   update public.farm_invitations set status='accepted',accepted_at=now() where id=r.id;
   v_count:=v_count+1;
  else
   update public.farm_invitations set status='cancelled' where id=r.id;
  end if;
 end loop;
 return jsonb_build_object('ok',true,'claimed',v_count);
end $function$;

CREATE OR REPLACE FUNCTION public.team_invite(p_farm_id bigint, p_email text, p_role text, p_display_name text DEFAULT NULL::text, p_job_title text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_actor_role text;
  v_email text := lower(trim(p_email));
  v_existing_user uuid;
  v_invite_id uuid;
begin
  IF auth.uid() IS NOT NULL AND NOT private.mg_user_mfa_aal2_or_no_factor() THEN
    RAISE EXCEPTION 'Conclua a verificação MFA para continuar.' USING ERRCODE = '42501';
  END IF;

  if auth.uid() is null then
    raise exception 'Autenticação necessária.' using errcode='42501';
  end if;

  select role into v_actor_role
  from public.farm_members
  where farm_id=p_farm_id and user_id=auth.uid() and active=true;

  if coalesce(v_actor_role not in ('owner','admin'), true) or not public.has_farm_role(p_farm_id, array['owner','admin']) then
    raise exception 'Somente proprietário ou administrador pode adicionar membros.' using errcode='42501';
  end if;

  if p_role not in ('admin','manager','employee','vet') then
    raise exception 'Função inválida.' using errcode='22023';
  end if;

  if v_actor_role='admin' and p_role='admin' then
    raise exception 'Somente o proprietário pode conceder função de administrador.' using errcode='42501';
  end if;

  if v_email is null or position('@' in v_email)=0 then
    raise exception 'Informe um e-mail válido.' using errcode='22023';
  end if;

  select id into v_existing_user from auth.users where lower(email)=v_email limit 1;

  if v_existing_user is not null then
    if exists(select 1 from public.farm_members where farm_id=p_farm_id and user_id=v_existing_user) then
      raise exception 'Este usuário já faz parte desta propriedade.' using errcode='23505';
    end if;

    insert into public.farm_members(farm_id,user_id,role,active,display_name,job_title,invited_at,joined_at)
    values(p_farm_id,v_existing_user,p_role,true,nullif(trim(p_display_name),''),nullif(trim(p_job_title),''),now(),now());

    return jsonb_build_object('ok',true,'status','added','user_id',v_existing_user);
  end if;

  insert into public.farm_invitations(farm_id,email,display_name,role,job_title,invited_by)
  values(p_farm_id,v_email,nullif(trim(p_display_name),''),p_role,nullif(trim(p_job_title),''),auth.uid())
  returning id into v_invite_id;

  return jsonb_build_object('ok',true,'status','pending','invitation_id',v_invite_id);
exception
  when unique_violation then
    raise exception 'Já existe um convite pendente para este e-mail.' using errcode='23505';
end;
$function$;

CREATE OR REPLACE FUNCTION public.team_list(p_farm_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_result jsonb;
begin
  IF auth.uid() IS NOT NULL AND NOT private.mg_user_mfa_aal2_or_no_factor() THEN
    RAISE EXCEPTION 'Conclua a verificação MFA para continuar.' USING ERRCODE = '42501';
  END IF;

  if auth.uid() is null then
    raise exception 'Autenticação necessária.' using errcode='42501';
  end if;
  if not public.has_farm_role(p_farm_id, array['owner','admin','manager']) then
    raise exception 'Você não tem permissão para visualizar a equipe desta propriedade.' using errcode='42501';
  end if;

  select jsonb_build_object(
    'members', coalesce((
      select jsonb_agg(jsonb_build_object(
        'user_id', fm.user_id,
        'display_name', coalesce(fm.display_name, p.full_name, split_part(u.email,'@',1)),
        'email', u.email,
        'role', fm.role,
        'job_title', fm.job_title,
        'active', fm.active,
        'joined_at', fm.joined_at,
        'created_at', fm.created_at
      ) order by case fm.role when 'owner' then 1 when 'admin' then 2 when 'manager' then 3 when 'employee' then 4 else 5 end, coalesce(fm.display_name,p.full_name,u.email))
      from public.farm_members fm
      join auth.users u on u.id=fm.user_id
      left join public.profiles p on p.user_id=fm.user_id
      where fm.farm_id=p_farm_id
    ), '[]'::jsonb),
    'invitations', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fi.id,
        'email', fi.email,
        'display_name', fi.display_name,
        'role', fi.role,
        'job_title', fi.job_title,
        'status', fi.status,
        'created_at', fi.created_at
      ) order by fi.created_at desc)
      from public.farm_invitations fi
      where fi.farm_id=p_farm_id and fi.status='pending'
    ), '[]'::jsonb)
  ) into v_result;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.team_update_member(p_farm_id bigint, p_user_id uuid, p_role text DEFAULT NULL::text, p_active boolean DEFAULT NULL::boolean, p_display_name text DEFAULT NULL::text, p_job_title text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_actor_role text;
  v_target_role text;
  v_new_role text;
  v_new_active boolean;
  v_owner_count integer;
begin
  IF auth.uid() IS NOT NULL AND NOT private.mg_user_mfa_aal2_or_no_factor() THEN
    RAISE EXCEPTION 'Conclua a verificação MFA para continuar.' USING ERRCODE = '42501';
  END IF;

  if auth.uid() is null then
    raise exception 'Autenticação necessária.' using errcode='42501';
  end if;

  select role into v_actor_role from public.farm_members
  where farm_id=p_farm_id and user_id=auth.uid() and active=true;
  if coalesce(v_actor_role not in ('owner','admin'), true) or not public.has_farm_role(p_farm_id, array['owner','admin']) then
    raise exception 'Somente proprietário ou administrador pode alterar a equipe.' using errcode='42501';
  end if;

  select role into v_target_role from public.farm_members
  where farm_id=p_farm_id and user_id=p_user_id;
  if v_target_role is null then
    raise exception 'Membro não encontrado.' using errcode='P0002';
  end if;

  if v_actor_role='admin' and v_target_role in ('owner','admin') then
    raise exception 'Administrador não pode alterar proprietário ou outro administrador.' using errcode='42501';
  end if;

  v_new_role := coalesce(p_role,v_target_role);
  if v_new_role not in ('owner','admin','manager','employee','vet') then
    raise exception 'Função inválida.' using errcode='22023';
  end if;
  if v_actor_role='admin' and v_new_role in ('owner','admin') then
    raise exception 'Somente o proprietário pode atribuir proprietário ou administrador.' using errcode='42501';
  end if;

  select active into v_new_active from public.farm_members where farm_id=p_farm_id and user_id=p_user_id;
  v_new_active := coalesce(p_active,v_new_active);

  if v_target_role='owner' and (v_new_role<>'owner' or v_new_active=false) then
    select count(*) into v_owner_count from public.farm_members
    where farm_id=p_farm_id and role='owner' and active=true;
    if v_owner_count <= 1 then
      raise exception 'A propriedade precisa manter pelo menos um proprietário ativo.' using errcode='23514';
    end if;
  end if;

  update public.farm_members
  set role=v_new_role,
      active=v_new_active,
      display_name=case when p_display_name is null then display_name else nullif(trim(p_display_name),'') end,
      job_title=case when p_job_title is null then job_title else nullif(trim(p_job_title),'') end
  where farm_id=p_farm_id and user_id=p_user_id;

  return jsonb_build_object('ok',true,'user_id',p_user_id,'role',v_new_role,'active',v_new_active);
end;
$function$;
