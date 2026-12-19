-- Inverse of 28: back to the 22 rule (rank at the home store only). Not recommended.
BEGIN;
CREATE OR REPLACE FUNCTION private.v1_can_manage_login(_employee uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT auth.uid() IS NOT NULL AND private.is_active_user() AND EXISTS (
    SELECT 1 FROM public.employees e
    WHERE e.id=_employee AND e.user_id IS DISTINCT FROM auth.uid()
      AND (private.is_owner() OR (
        private.v1_store_active(e.store_id)
        AND private.v1_my_rank(e.store_id) >= 30
        AND private.v1_my_rank(e.store_id) > private.v1_employee_rank(e.id)
        AND NOT EXISTS (SELECT 1 FROM public.user_roles r WHERE r.user_id=e.user_id AND r.role='owner'))))
$$;
DROP FUNCTION IF EXISTS private.v1_user_top_rank(uuid);
CREATE OR REPLACE FUNCTION public.brewsip_login_contract() RETURNS int LANGUAGE sql IMMUTABLE AS $$ SELECT 22 $$;
COMMIT;
