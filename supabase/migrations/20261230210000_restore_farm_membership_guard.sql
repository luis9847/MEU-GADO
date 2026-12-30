-- Restore tenant membership checks in the permissive archive guard.
-- A non-admin must be an active member of the row's farm. The membership helper
-- also rejects blocked and archived farms.
CREATE OR REPLACE FUNCTION public.farm_archive_access(p_farm_id bigint)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT auth.uid() IS NOT NULL
     AND (
       EXISTS (
         SELECT 1
         FROM public.admin_users au
         WHERE au.user_id = (SELECT auth.uid())
       )
       OR public.is_farm_member(p_farm_id)
     );
$function$;
