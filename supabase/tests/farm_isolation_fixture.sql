-- Temporary PostgreSQL-only fixture for farm tenant isolation validation.
-- Synthetic identities and records; never connects to Supabase.
DO $role$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
END
$role$;
CREATE SCHEMA auth;

CREATE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $function$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid;
$function$;

CREATE TABLE public.farms (
  id bigint PRIMARY KEY,
  archived_at timestamptz,
  blocked boolean NOT NULL DEFAULT false
);
CREATE TABLE public.farm_members (
  farm_id bigint NOT NULL,
  user_id uuid NOT NULL,
  active boolean NOT NULL DEFAULT true
);
CREATE TABLE public.admin_users (user_id uuid PRIMARY KEY);
CREATE TABLE public.animals (id bigint PRIMARY KEY, farm_id bigint NOT NULL);

CREATE FUNCTION public.is_farm_member(target_farm_id bigint)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.farm_members fm
    JOIN public.farms f ON f.id = fm.farm_id
    WHERE fm.farm_id = target_farm_id
      AND fm.user_id = (SELECT auth.uid())
      AND fm.active
      AND f.archived_at IS NULL
      AND NOT f.blocked
  );
$function$;

CREATE FUNCTION public.farm_archive_access(p_farm_id bigint)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT EXISTS (SELECT 1 FROM public.admin_users WHERE user_id = auth.uid())
      OR EXISTS (SELECT 1 FROM public.farms WHERE id = p_farm_id AND archived_at IS NULL);
$function$;

ALTER TABLE public.animals ENABLE ROW LEVEL SECURITY;
CREATE POLICY farm_member_access ON public.animals
  FOR ALL TO authenticated
  USING (public.is_farm_member(farm_id))
  WITH CHECK (public.is_farm_member(farm_id));
CREATE POLICY archive_access_guard ON public.animals AS RESTRICTIVE
  FOR ALL TO authenticated
  USING (public.farm_archive_access(farm_id))
  WITH CHECK (public.farm_archive_access(farm_id));
GRANT USAGE ON SCHEMA auth, public TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.animals TO authenticated;

INSERT INTO public.farms (id) VALUES (1), (2);
INSERT INTO public.farms (id, archived_at) VALUES (3, now());
INSERT INTO public.farms (id, blocked) VALUES (4, true);
INSERT INTO public.farm_members (farm_id, user_id, active) VALUES
  (1, '22222222-2222-4222-8222-222222222222', true),
  (2, '33333333-3333-4333-8333-333333333333', true),
  (3, '55555555-5555-4555-8555-555555555555', true),
  (4, '66666666-6666-4666-8666-666666666666', true);
INSERT INTO public.animals (id, farm_id) VALUES (101, 1), (202, 2), (303, 3), (404, 4);
