-- 49 — Operating Partner xem/lập Bảng lương cửa hàng mình không cần tick "Xem lương". Runs after 23.
-- Owner report (2026-12-20): "operating partner chưa xem được bảng lương". Cause: v1_pay_admin let an
-- Operating Partner in only with the per-store "Xem lương" tick (off on Production), although since 30
-- an OP already sees and sets every salary in their stores by role. Now: Owner, the store's Partner or
-- Operating Partner (by role), or a Quản lý with "Xem lương" (unchanged). Approving a sheet stays Owner/Partner.
CREATE OR REPLACE FUNCTION private.v1_pay_admin(_store uuid)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT private.is_owner() OR (private.v1_store_active(_store) AND (
    private.v1_role_exact(_store, ARRAY['partner','operating_partner']::public.app_role[])
    OR (private.is_active_user() AND EXISTS (SELECT 1 FROM public.user_store_access u
         WHERE u.user_id=auth.uid() AND u.store_id=_store AND u.role = 'manager' AND u.can_view_compensation))))
$function$;
