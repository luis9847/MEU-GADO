-- Review candidate, isolated SQL test only.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
CREATE OR REPLACE FUNCTION public.admin_set_farm_archived(p_farm_id bigint, p_archived boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_farm public.farms%rowtype;
begin
 if not private.mg_platform_admin() then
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
end $function$
;
CREATE FUNCTION private.mg_guard_farm_admin_fields()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
 IF NEW.blocked IS DISTINCT FROM OLD.blocked OR NEW.archived_at IS DISTINCT FROM OLD.archived_at OR NEW.archived_by IS DISTINCT FROM OLD.archived_by THEN
   IF auth.uid() IS NOT NULL THEN
     IF NOT private.mg_platform_admin() THEN RAISE EXCEPTION 'Acesso administrativo e verificação de segurança necessários.' USING ERRCODE='42501'; END IF;
   ELSIF current_user NOT IN ('postgres','supabase_admin','service_role') THEN
     RAISE EXCEPTION 'Acesso administrativo necessário.' USING ERRCODE='42501';
   END IF;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.mg_guard_farm_admin_fields() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER mg_guard_farm_admin_fields BEFORE UPDATE OF blocked,archived_at,archived_by ON public.farms FOR EACH ROW EXECUTE FUNCTION private.mg_guard_farm_admin_fields();
COMMIT;
