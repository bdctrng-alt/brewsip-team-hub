-- 29 — Siết quyền đặt lại mật khẩu. Runs after 22 (independent of 23–27).
-- Owner report (2026-12-19): resetting passwords must never let someone get into a higher account.
-- Before: the target's rank was read only at the employee's home store, so a Partner / Operating
-- Partner / Manager whose profile sits in a store where they hold no (or a lower) role counted as
-- "Nhân viên" there, and that store's Manager could reset their password and sign in as them.
-- Also an Operating Partner could reset a Partner.
-- Now (Owner rule): only a superior at the same store resets a subordinate's password, never an
-- equal or higher rank; the target's rank is their HIGHEST role in any store; Partner and Operating
-- Partner accounts (and any Owner) are reset only by the Owner. The Owner resets anyone but
-- themselves and other Owners. brewsip_login_status / create / reset all use this one check.

DO $$ BEGIN
  IF to_regprocedure('public.brewsip_login_contract()') IS NULL THEN RAISE EXCEPTION 'Run 22 first'; END IF;
  IF public.brewsip_login_contract() >= 28 THEN RAISE EXCEPTION '28 already applied'; END IF;
END $$;

-- Highest rank a user holds anywhere (Owner 60, else best store role, 10 when none).
CREATE FUNCTION private.v1_user_top_rank(_user uuid) RETURNS int
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT CASE WHEN _user IS NULL THEN 10
    WHEN EXISTS (SELECT 1 FROM public.user_roles WHERE user_id=_user AND role='owner') THEN 60
    ELSE greatest(10, coalesce((SELECT max(private.v1_role_rank(a.role::text))
                                FROM public.user_store_access a WHERE a.user_id=_user), 10)) END
$$;
REVOKE ALL ON FUNCTION private.v1_user_top_rank(uuid) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION private.v1_can_manage_login(_employee uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT auth.uid() IS NOT NULL AND private.is_active_user() AND EXISTS (
    SELECT 1 FROM public.employees e
    WHERE e.id=_employee AND e.user_id IS DISTINCT FROM auth.uid()
      AND private.v1_user_top_rank(e.user_id) < 60
      AND (private.is_owner() OR (
        private.v1_store_active(e.store_id)
        AND private.v1_my_rank(e.store_id) >= 30
        AND private.v1_user_top_rank(e.user_id) < 40
        AND private.v1_my_rank(e.store_id) > private.v1_user_top_rank(e.user_id))))
$$;

CREATE OR REPLACE FUNCTION public.brewsip_login_contract() RETURNS int LANGUAGE sql IMMUTABLE AS $$ SELECT 28 $$;
