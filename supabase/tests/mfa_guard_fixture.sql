-- Isolated PostgreSQL fixture for mfa_guard_validation.yml.
-- This creates no application or production data.
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE anon NOLOGIN;
CREATE SCHEMA auth;
CREATE SCHEMA private;

CREATE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $function$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid;
$function$;

CREATE FUNCTION auth.jwt()
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
  SELECT NULLIF(current_setting('request.jwt.claims', true), '')::jsonb;
$function$;

CREATE TABLE auth.mfa_factors (
  user_id uuid NOT NULL,
  status text NOT NULL
);

GRANT USAGE ON SCHEMA auth TO authenticated;
GRANT USAGE ON SCHEMA private TO authenticated;

DO $fixture$
DECLARE
  target_table text;
  farm_tables text[] := ARRAY[
    'admin_farm_audit',
    'animals',
    'billing_contracts',
    'dairy_lactations',
    'expenses',
    'farm_animal_sales',
    'farm_invitations',
    'farm_management_tasks',
    'farm_members',
    'farm_subscriptions',
    'farms',
    'feed_ingredients',
    'feeding_plans',
    'health_events',
    'lots',
    'milk_expenses',
    'milk_production',
    'milk_quality_tests',
    'milk_sales',
    'notification_reads',
    'nutrition_entries',
    'reproductive_events',
    'subscription_audit',
    'weighings'
  ];
BEGIN
  FOREACH target_table IN ARRAY farm_tables LOOP
    EXECUTE format(
      'CREATE TABLE public.%I (id integer PRIMARY KEY, farm_id integer NOT NULL DEFAULT 1)',
      target_table
    );
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', target_table);
    EXECUTE format(
      'CREATE POLICY fixture_authenticated_access ON public.%I AS PERMISSIVE FOR ALL TO authenticated USING (true) WITH CHECK (true)',
      target_table
    );
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', target_table);
    EXECUTE format('INSERT INTO public.%I (id, farm_id) VALUES (1, 1)', target_table);
  END LOOP;
END
$fixture$;

INSERT INTO auth.mfa_factors (user_id, status)
VALUES ('22222222-2222-4222-8222-222222222222', 'verified');
