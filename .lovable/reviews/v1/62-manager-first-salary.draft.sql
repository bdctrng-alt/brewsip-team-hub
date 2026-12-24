-- 62 — Quản lý nhập lương lần đầu cho nhân viên chưa có lương. Runs after 61.
-- Owner rule (2026-12-24, "Chỉ nhập lương lần đầu"): a Quản lý of the store may enter the FIRST salary of a
-- Nhân viên or Trưởng ca of that store. Once a salary exists they can no longer change it; a change
-- goes through Xét tăng lương and waits for approval, as before.
-- Never their own pay, never someone who is (or is listed as) Quản lý, Partner or Operating Partner,
-- judged by the HIGHEST role in any store. Needs the "Xem lương" tick, like seeing pay.
-- Owner, Partner and Operating Partner keep the rights they had. Every entry goes to Lịch sử lương.
-- can_edit_compensation and the table policies are not touched: a manager can only go through the function.
-- No table and no data is changed. The previous app keeps working with it.
-- Rollback: 62-manager-first-salary.rollback.draft.sql
BEGIN;
CREATE OR REPLACE FUNCTION private.can_enter_first_salary(_employee_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.is_active_user() AND EXISTS (
    SELECT 1 FROM public.employees e
    WHERE e.id=_employee_id AND e.user_id IS DISTINCT FROM auth.uid()
      AND private.v1_store_active(e.store_id)
      AND private.v1_role_exact(e.store_id, ARRAY['manager']::public.app_role[])
      AND private.can_view_compensation(e.id)
      AND private.v1_user_top_rank(e.user_id) <= 20
      AND coalesce(e.position,'') NOT IN ('Quản lý cửa hàng','Partner','Operating Partner'))
    AND NOT EXISTS (SELECT 1 FROM public.employee_compensation c WHERE c.employee_id=_employee_id)
$$;
REVOKE ALL ON FUNCTION private.can_enter_first_salary(uuid) FROM PUBLIC;

DO $do$ DECLARE d text; BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.brewsip_set_compensation(uuid,numeric,numeric,date,text)'::regprocedure) <> '98c29e6743ec25d2ac594fa0d0a1e00f'
    OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.brewsip_compensation(uuid)'::regprocedure) <> 'f943eeb3cd309b19e89050e96b1306b1' THEN
    RAISE EXCEPTION '62: the salary functions are not the expected version'; END IF;

  d := pg_get_functiondef('public.brewsip_set_compensation(uuid,numeric,numeric,date,text)'::regprocedure);
  d := replace(d, $a$  IF NOT FOUND OR NOT private.can_edit_compensation(_employee) THEN
$a$, $a$  IF FOUND AND NOT private.can_edit_compensation(_employee) AND private.can_enter_first_salary(_employee) THEN
    -- 62: Quản lý, first salary only. A salary of 0 would lock them out without paying anybody.
    IF coalesce(_base,0) <= 0 AND coalesce(_hourly,0) <= 0 THEN RAISE EXCEPTION 'Nhập mức lương lớn hơn 0'; END IF;
  ELSIF NOT private.can_edit_compensation(_employee) AND private.v1_raise_can_propose_for(_employee)
    AND private.can_view_compensation(_employee) AND EXISTS (SELECT 1 FROM public.employee_compensation WHERE employee_id=_employee) THEN
    RAISE EXCEPTION 'Nhân viên này đã có lương. Muốn đổi thì gửi đề xuất ở Xét tăng lương.' USING ERRCODE='42501';
  ELSIF e.id IS NULL OR NOT private.can_edit_compensation(_employee) THEN
$a$);
  EXECUTE d;

  d := pg_get_functiondef('public.brewsip_compensation(uuid)'::regprocedure);
  d := replace(d, $a$    'can_edit', private.can_edit_compensation(_employee),
$a$, $a$    'can_edit', private.can_edit_compensation(_employee) OR private.can_enter_first_salary(_employee),
    'first_only', NOT private.can_edit_compensation(_employee) AND private.can_enter_first_salary(_employee),
    'by_proposal', NOT private.can_edit_compensation(_employee) AND private.v1_raise_can_propose_for(_employee),
$a$);
  EXECUTE d;

  IF position('can_enter_first_salary' IN (SELECT prosrc FROM pg_proc WHERE oid='public.brewsip_set_compensation(uuid,numeric,numeric,date,text)'::regprocedure)) = 0
    OR position('first_only' IN (SELECT prosrc FROM pg_proc WHERE oid='public.brewsip_compensation(uuid)'::regprocedure)) = 0 THEN
    RAISE EXCEPTION '62: a function was not changed'; END IF;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
