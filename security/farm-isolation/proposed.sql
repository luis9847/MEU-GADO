-- REVIEW CANDIDATE ONLY. Do not execute on hosted databases without approval.
-- All changes are atomic; no existing data is rewritten.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE FUNCTION private.mg_guard_farm_identity()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id THEN
    RAISE EXCEPTION 'O identificador da fazenda não pode ser alterado.' USING ERRCODE='42501';
  END IF;
  -- A logged-in user, including a platform administrator, must not transfer
  -- canonical ownership by editing the farm profile. A distinct, audited
  -- ownership-transfer workflow is required; trusted maintenance is retained.
  IF NEW.owner_id IS DISTINCT FROM OLD.owner_id AND
     (auth.uid() IS NOT NULL OR current_user NOT IN ('postgres','supabase_admin','service_role')) THEN
    RAISE EXCEPTION 'A transferência de propriedade requer procedimento administrativo próprio.' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.mg_guard_farm_identity() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER mg_guard_farm_identity BEFORE UPDATE OF id, owner_id ON public.farms
FOR EACH ROW EXECUTE FUNCTION private.mg_guard_farm_identity();

-- Restrictive policies still operate; direct RPC no longer answers questions
-- about unrelated farms. Keep canonical owner compatibility and admin MFA.
CREATE OR REPLACE FUNCTION public.farm_archive_access(p_farm_id bigint)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT private.mg_platform_admin() OR (
    auth.uid() IS NOT NULL AND EXISTS (
      SELECT 1 FROM public.farms f WHERE f.id=p_farm_id AND f.archived_at IS NULL
      AND NOT f.blocked AND (f.owner_id=auth.uid() OR EXISTS (
        SELECT 1 FROM public.farm_members m WHERE m.farm_id=f.id
        AND m.user_id=auth.uid() AND m.active
      ))
    )
  );
$$;
REVOKE ALL ON FUNCTION public.farm_archive_access(bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.farm_archive_access(bigint) TO authenticated;

-- Fail rather than silently repair mismatched historical relationships.
ALTER TABLE public.lots ADD CONSTRAINT lots_farm_id_id_key UNIQUE (farm_id,id);
ALTER TABLE public.feeding_plans ADD CONSTRAINT feeding_plans_same_farm_lot_fk
  FOREIGN KEY (farm_id,lot_id) REFERENCES public.lots(farm_id,id) NOT VALID;
ALTER TABLE public.farm_management_tasks ADD CONSTRAINT farm_tasks_same_farm_lot_fk
  FOREIGN KEY (farm_id,lot_id) REFERENCES public.lots(farm_id,id) ON DELETE SET NULL (lot_id) NOT VALID;
ALTER TABLE public.feeding_plans VALIDATE CONSTRAINT feeding_plans_same_farm_lot_fk;
ALTER TABLE public.farm_management_tasks VALIDATE CONSTRAINT farm_tasks_same_farm_lot_fk;
ALTER TABLE public.feeding_plans DROP CONSTRAINT feeding_plans_lot_id_fkey;
ALTER TABLE public.farm_management_tasks DROP CONSTRAINT farm_management_tasks_lot_id_fkey;
COMMIT;
