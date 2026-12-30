-- Require AAL2 for users who have a verified MFA factor on tenant data.
-- Accounts without an enrolled verified factor retain the current access level.
CREATE OR REPLACE FUNCTION private.mg_user_mfa_aal2_or_no_factor()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT auth.uid() IS NOT NULL
    AND (
      COALESCE(auth.jwt() ->> 'aal', 'aal1') = 'aal2'
      OR NOT EXISTS (
        SELECT 1
        FROM auth.mfa_factors
        WHERE user_id = auth.uid()
          AND status = 'verified'
      )
    );
$function$;

REVOKE ALL ON FUNCTION private.mg_user_mfa_aal2_or_no_factor() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.mg_user_mfa_aal2_or_no_factor() TO authenticated;

-- Restrictive policies are ANDed with the existing tenant ownership/member policies.
-- This preserves the existing farm isolation checks and adds the MFA assurance check.
DO $migration$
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
    IF to_regclass(format('public.%I', target_table)) IS NOT NULL
       AND NOT EXISTS (
         SELECT 1
         FROM pg_policies
         WHERE schemaname = 'public'
           AND tablename = target_table
           AND policyname = 'mg_mfa_aal2_guard'
       )
    THEN
      EXECUTE format(
        'CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR ALL TO authenticated
         USING (private.mg_user_mfa_aal2_or_no_factor())
         WITH CHECK (private.mg_user_mfa_aal2_or_no_factor())',
        'mg_mfa_aal2_guard',
        target_table
      );
    END IF;
  END LOOP;
END
$migration$;

COMMENT ON FUNCTION private.mg_user_mfa_aal2_or_no_factor() IS
  'Allows farm-data access at AAL1 unless the user has a verified MFA factor; enrolled users require AAL2.';
