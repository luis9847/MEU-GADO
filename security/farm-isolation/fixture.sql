-- Fictional fixture; production policy/function definitions for the selected paths,
-- simplified table definitions, no production records or credentials.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN BYPASSRLS;
CREATE SCHEMA auth;
CREATE SCHEMA private;
GRANT USAGE ON SCHEMA auth, private, public TO authenticated,anon,service_role;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('aal',coalesce(nullif(current_setting('request.jwt.claim.aal',true),''),'aal1')) $$;
CREATE TABLE auth.users(id uuid PRIMARY KEY, email text);
CREATE TABLE auth.mfa_factors(user_id uuid REFERENCES auth.users(id), status text);
CREATE TABLE public.admin_users(user_id uuid PRIMARY KEY);
CREATE TABLE public.farms(id bigint PRIMARY KEY, owner_id uuid UNIQUE NOT NULL REFERENCES auth.users(id), name text NOT NULL, blocked boolean NOT NULL DEFAULT false, archived_at timestamptz, archived_by uuid);
CREATE TABLE public.farm_members(farm_id bigint REFERENCES public.farms(id), user_id uuid REFERENCES auth.users(id), role text NOT NULL, active boolean NOT NULL, PRIMARY KEY(farm_id,user_id));
CREATE TABLE public.lots(id bigint PRIMARY KEY, farm_id bigint NOT NULL REFERENCES public.farms(id), name text NOT NULL);
CREATE TABLE public.animals(id bigint PRIMARY KEY, farm_id bigint NOT NULL REFERENCES public.farms(id), number text NOT NULL);
CREATE TABLE public.feeding_plans(id uuid PRIMARY KEY, farm_id bigint NOT NULL REFERENCES public.farms(id), lot_id bigint NOT NULL CONSTRAINT feeding_plans_lot_id_fkey REFERENCES public.lots(id), archived boolean NOT NULL DEFAULT false);
CREATE TABLE public.farm_management_tasks(id uuid PRIMARY KEY, farm_id bigint NOT NULL REFERENCES public.farms(id), lot_id bigint CONSTRAINT farm_management_tasks_lot_id_fkey REFERENCES public.lots(id) ON DELETE SET NULL);
CREATE TABLE public.billing_contracts(farm_id bigint);
CREATE OR REPLACE FUNCTION private.mg_platform_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select auth.uid() is not null
 and exists(select 1 from public.admin_users where user_id=auth.uid())
 and (coalesce(auth.jwt()->>'aal','aal1')='aal2'
      or not exists(select 1 from auth.mfa_factors where user_id=auth.uid() and status='verified'));
$function$
;
CREATE OR REPLACE FUNCTION public.has_farm_role(target_farm_id bigint, allowed_roles text[])
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists(select 1 from public.farm_members fm join public.farms f on f.id=fm.farm_id
 where fm.farm_id=target_farm_id and fm.user_id=auth.uid() and fm.active=true
 and fm.role=any(allowed_roles) and f.archived_at is null and not f.blocked);
$function$
;
CREATE OR REPLACE FUNCTION public.is_farm_member(target_farm_id bigint)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists(select 1 from public.farm_members fm join public.farms f on f.id=fm.farm_id
 where fm.farm_id=target_farm_id and fm.user_id=auth.uid() and fm.active=true
 and f.archived_at is null and not f.blocked);
$function$
;
CREATE OR REPLACE FUNCTION public.farm_archive_access(p_farm_id bigint)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists(select 1 from public.admin_users where user_id=auth.uid())
 or exists(select 1 from public.farms where id=p_farm_id and archived_at is null);
$function$
;
CREATE OR REPLACE FUNCTION public.guard_archived_farm_write()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare old_id bigint; new_id bigint; is_admin boolean;
begin
 is_admin:=exists(select 1 from public.admin_users where user_id=auth.uid());
 if tg_table_name='farms' then
  if tg_op='DELETE' then
   if not private.mg_platform_admin() then raise exception 'Somente o administrador pode excluir fazendas.' using errcode='42501';end if;
   if exists(select 1 from public.billing_contracts where farm_id=old.id) then raise exception 'Preserve o histórico financeiro: arquive esta fazenda.' using errcode='22023';end if;
   return old;
  end if;
  if not is_admin and (
   (tg_op='INSERT' and (new.archived_at is not null or new.archived_by is not null)) or
   (tg_op='UPDATE' and (old.archived_at is not null or new.archived_at is distinct from old.archived_at or new.archived_by is distinct from old.archived_by))
  ) then raise exception 'Somente o administrador pode arquivar ou restaurar fazendas.' using errcode='42501'; end if;
 else
  if tg_op<>'INSERT' then old_id:=old.farm_id; end if;
  if tg_op<>'DELETE' then new_id:=new.farm_id; end if;
  if exists(select 1 from public.farms where id in(old_id,new_id) and archived_at is not null) then
   raise exception 'Fazenda arquivada. Restaure antes de alterar seus dados.' using errcode='42501';
  end if;
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end $function$
;
REVOKE ALL ON FUNCTION public.farm_archive_access(bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.farm_archive_access(bigint) TO authenticated;
CREATE TRIGGER farms_archive_write_guard BEFORE INSERT OR DELETE OR UPDATE ON public.farms FOR EACH ROW EXECUTE FUNCTION public.guard_archived_farm_write();
ALTER TABLE public.admin_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.farms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.farm_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.animals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.feeding_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.farm_management_tasks ENABLE ROW LEVEL SECURITY;
CREATE POLICY "admin_self_read" ON public."admin_users" AS PERMISSIVE FOR SELECT TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY "admin_read_animals" ON public."animals" AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM admin_users au
  WHERE (au.user_id = auth.uid()))));
CREATE POLICY "animal_member_compat_all" ON public."animals" AS PERMISSIVE FOR ALL TO authenticated USING (has_farm_role(farm_id, ARRAY['owner'::text, 'admin'::text, 'manager'::text])) WITH CHECK (has_farm_role(farm_id, ARRAY['owner'::text, 'admin'::text, 'manager'::text]));
CREATE POLICY "animal_owner_all" ON public."animals" AS PERMISSIVE FOR ALL TO authenticated USING ((EXISTS ( SELECT 1
   FROM farms f
  WHERE ((f.id = animals.farm_id) AND (f.owner_id = auth.uid()))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM farms f
  WHERE ((f.id = animals.farm_id) AND (f.owner_id = auth.uid())))));
CREATE POLICY "animals_active_member_read" ON public."animals" AS PERMISSIVE FOR SELECT TO authenticated USING (is_farm_member(farm_id));
CREATE POLICY "archive_access_guard" ON public."animals" AS RESTRICTIVE FOR ALL TO authenticated USING (farm_archive_access(farm_id)) WITH CHECK (farm_archive_access(farm_id));
CREATE POLICY "admin_read_farm_members" ON public."farm_members" AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM admin_users au
  WHERE (au.user_id = ( SELECT auth.uid() AS uid)))));
CREATE POLICY "archive_access_guard" ON public."farm_members" AS RESTRICTIVE FOR ALL TO authenticated USING (farm_archive_access(farm_id)) WITH CHECK (farm_archive_access(farm_id));
CREATE POLICY "farm_members_manager_read" ON public."farm_members" AS PERMISSIVE FOR SELECT TO authenticated USING (has_farm_role(farm_id, ARRAY['owner'::text, 'admin'::text, 'manager'::text]));
CREATE POLICY "farm_members_self_read" ON public."farm_members" AS PERMISSIVE FOR SELECT TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY "admin_read_farms" ON public."farms" AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM admin_users au
  WHERE (au.user_id = auth.uid()))));
CREATE POLICY "admin_update_farms" ON public."farms" AS PERMISSIVE FOR UPDATE TO authenticated USING ((EXISTS ( SELECT 1
   FROM admin_users au
  WHERE (au.user_id = auth.uid())))) WITH CHECK ((EXISTS ( SELECT 1
   FROM admin_users au
  WHERE (au.user_id = auth.uid()))));
CREATE POLICY "farm_member_compat_all" ON public."farms" AS PERMISSIVE FOR ALL TO authenticated USING (((NOT blocked) AND has_farm_role(id, ARRAY['owner'::text, 'admin'::text, 'manager'::text]))) WITH CHECK (((NOT blocked) AND has_farm_role(id, ARRAY['owner'::text, 'admin'::text, 'manager'::text])));
CREATE POLICY "farm_member_read_all_active" ON public."farms" AS PERMISSIVE FOR SELECT TO authenticated USING (((NOT blocked) AND is_farm_member(id)));
CREATE POLICY "farm_owner_all" ON public."farms" AS PERMISSIVE FOR ALL TO authenticated USING (((owner_id = auth.uid()) AND (NOT blocked))) WITH CHECK (((owner_id = auth.uid()) AND (NOT blocked)));
CREATE POLICY "farms_archive_guard" ON public."farms" AS RESTRICTIVE FOR ALL TO authenticated USING (((archived_at IS NULL) OR (EXISTS ( SELECT 1
   FROM admin_users
  WHERE (admin_users.user_id = ( SELECT auth.uid() AS uid)))))) WITH CHECK (((archived_at IS NULL) OR (EXISTS ( SELECT 1
   FROM admin_users
  WHERE (admin_users.user_id = ( SELECT auth.uid() AS uid))))));
CREATE POLICY "admin_read_lots" ON public."lots" AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM admin_users au
  WHERE (au.user_id = auth.uid()))));
CREATE POLICY "archive_access_guard" ON public."lots" AS RESTRICTIVE FOR ALL TO authenticated USING (farm_archive_access(farm_id)) WITH CHECK (farm_archive_access(farm_id));
CREATE POLICY "lot_member_compat_all" ON public."lots" AS PERMISSIVE FOR ALL TO authenticated USING (has_farm_role(farm_id, ARRAY['owner'::text, 'admin'::text, 'manager'::text])) WITH CHECK (has_farm_role(farm_id, ARRAY['owner'::text, 'admin'::text, 'manager'::text]));
CREATE POLICY "lot_owner_all" ON public."lots" AS PERMISSIVE FOR ALL TO authenticated USING ((EXISTS ( SELECT 1
   FROM farms f
  WHERE ((f.id = lots.farm_id) AND (f.owner_id = auth.uid()))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM farms f
  WHERE ((f.id = lots.farm_id) AND (f.owner_id = auth.uid())))));
CREATE POLICY "lots_active_member_read" ON public."lots" AS PERMISSIVE FOR SELECT TO authenticated USING (is_farm_member(farm_id));
GRANT SELECT ON public.admin_users, public.farm_members TO authenticated;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.farms TO authenticated;
GRANT SELECT,INSERT,UPDATE ON public.animals,public.lots TO authenticated;
GRANT SELECT ON public.feeding_plans, public.farm_management_tasks TO authenticated;
INSERT INTO auth.users(id,email) VALUES
 ('00000000-0000-4000-8000-000000000001','a@example.invalid'),
 ('00000000-0000-4000-8000-000000000002','b@example.invalid'),
 ('00000000-0000-4000-8000-000000000003','manager@example.invalid'),
 ('00000000-0000-4000-8000-000000000004','revoked@example.invalid'),
 ('00000000-0000-4000-8000-000000000005','admin@example.invalid');
INSERT INTO public.farms(id,owner_id,name) VALUES
 (101,'00000000-0000-4000-8000-000000000001','Fictional A'),
 (202,'00000000-0000-4000-8000-000000000002','Fictional B');
INSERT INTO public.farm_members VALUES
 (101,'00000000-0000-4000-8000-000000000001','owner',true),
 (202,'00000000-0000-4000-8000-000000000002','owner',true),
 (101,'00000000-0000-4000-8000-000000000003','manager',true),
 (101,'00000000-0000-4000-8000-000000000004','employee',false);
INSERT INTO public.admin_users VALUES ('00000000-0000-4000-8000-000000000005');
INSERT INTO auth.mfa_factors VALUES ('00000000-0000-4000-8000-000000000005','verified');
INSERT INTO public.lots VALUES (1001,101,'Lot A'),(2002,202,'Lot B'),(1003,101,'Delete test');
INSERT INTO public.animals VALUES (10001,101,'A'),(20002,202,'B');
