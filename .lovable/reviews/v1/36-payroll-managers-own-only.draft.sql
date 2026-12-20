-- 36: Quản lý sees only their own pay in Bảng lương (Owner decision 2026-12-20, "Ẩn, chỉ thấy lương mình").
-- private.v1_pay_admin no longer includes role 'manager' (even with "Xem lương"): the store payroll sheet
-- (brewsip_payroll_month lines / brewsip_payroll_save) and the salary-advance list (brewsip_advance_list) are for the
-- Owner, the store's Partner, and an Operating Partner with "Xem lương". Own pay stays visible to everyone through
-- "Lương của bạn" (brewsip_my_pay_month), own payslips and Ứng lương. Rollback: 36-payroll-managers-own-only.rollback.draft.sql.
CREATE OR REPLACE FUNCTION private.v1_pay_admin(_store uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT private.is_owner() OR (private.v1_store_active(_store) AND (
    private.v1_role_exact(_store, ARRAY['partner']::public.app_role[])
    OR (private.is_active_user() AND EXISTS (SELECT 1 FROM public.user_store_access u
         WHERE u.user_id=auth.uid() AND u.store_id=_store AND u.role = 'operating_partner' AND u.can_view_compensation))))
$function$;
