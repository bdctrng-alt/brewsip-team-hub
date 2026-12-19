-- 32 — Đổi "Áp dụng từ ngày" khi lương giữ nguyên. Runs after 30.
-- Owner report (2026-12-19): in Lịch sử lương, whatever date is picked in "Áp dụng từ ngày" the
-- entry keeps showing today. Cause: when the amounts stay the same (only the date is changed),
-- the history trigger v1_comp_history skips the write, so nothing is saved and the old entry
-- (dated the day it was first entered) stays. Now: same amounts + a chosen date adds a history
-- row with that date (amounts old = new, note "Đổi ngày áp dụng" unless one is typed); same
-- amounts and no date gives a clear error instead of silently doing nothing.
-- Permissions unchanged (can_edit_compensation from 30). No DROP statements.

CREATE OR REPLACE FUNCTION public.brewsip_set_compensation(_employee uuid, _base numeric, _hourly numeric, _effective date, _note text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE e public.employees%ROWTYPE; c public.employee_compensation%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF NOT FOUND OR NOT private.can_edit_compensation(_employee) THEN
    RAISE EXCEPTION 'Chỉ Owner, Operating Partner hoặc Partner của cửa hàng được nhập/sửa lương (không sửa lương của chính mình hoặc cấp trên)' USING ERRCODE='42501';
  END IF;
  IF e.status='resigned' THEN RAISE EXCEPTION 'Nhân viên đã nghỉ việc'; END IF;
  IF _base IS NULL AND _hourly IS NULL THEN RAISE EXCEPTION 'Nhập lương theo giờ hoặc lương tháng'; END IF;
  IF coalesce(_base,0) < 0 OR coalesce(_base,0) > 1000000000 OR coalesce(_hourly,0) < 0 OR coalesce(_hourly,0) > 10000000 THEN
    RAISE EXCEPTION 'Mức lương không hợp lệ'; END IF;
  IF _effective IS NOT NULL AND _effective > current_date + 366 THEN RAISE EXCEPTION 'Ngày áp dụng quá xa'; END IF;
  -- 32: same amounts + a chosen date = only the start date changes. The history trigger skips
  -- rows whose amounts did not change, so write that history row here (amounts old = new).
  SELECT * INTO c FROM public.employee_compensation WHERE employee_id=_employee;
  IF FOUND AND c.base_salary IS NOT DISTINCT FROM round(_base) AND c.hourly_rate IS NOT DISTINCT FROM round(_hourly) THEN
    IF _effective IS NULL THEN RAISE EXCEPTION 'Lương không thay đổi. Muốn đổi ngày áp dụng thì chọn ngày ở ô "Áp dụng từ ngày".'; END IF;
    INSERT INTO public.employee_compensation_history(employee_id, store_id, old_base_salary, old_hourly_rate,
      base_salary, hourly_rate, effective_date, source, note, changed_by, changed_by_role)
    VALUES (_employee, e.store_id, c.base_salary, c.hourly_rate, c.base_salary, c.hourly_rate, _effective, 'manual',
      coalesce(nullif(left(btrim(coalesce(_note,'')), 2000), ''), 'Đổi ngày áp dụng'),
      auth.uid(), private.v1_user_role_at(auth.uid(), e.store_id));
    RETURN;
  END IF;
  PERFORM set_config('brewsip.comp_source', CASE WHEN EXISTS (SELECT 1 FROM public.employee_compensation WHERE employee_id=_employee) THEN 'manual' ELSE 'initial' END, true);
  PERFORM set_config('brewsip.comp_effective', coalesce(_effective, current_date)::text, true);
  PERFORM set_config('brewsip.comp_note', left(btrim(coalesce(_note,'')), 2000), true);
  PERFORM set_config('brewsip.comp_raise', '', true);
  INSERT INTO public.employee_compensation(employee_id, base_salary, hourly_rate)
  VALUES (_employee, round(_base), round(_hourly))
  ON CONFLICT (employee_id) DO UPDATE SET base_salary=EXCLUDED.base_salary, hourly_rate=EXCLUDED.hourly_rate;
  PERFORM set_config('brewsip.comp_source', '', true);
  PERFORM set_config('brewsip.comp_effective', '', true);
  PERFORM set_config('brewsip.comp_note', '', true);
END $function$;
