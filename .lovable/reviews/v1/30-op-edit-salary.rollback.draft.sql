-- Rollback of 30: back to "Owner or Partner of the store" (definitions as after 14).
CREATE OR REPLACE FUNCTION private.can_edit_compensation(_employee_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.is_owner()
    OR (private.is_active_user() AND EXISTS (
      SELECT 1 FROM public.employees e
      WHERE e.id=_employee_id AND e.user_id IS DISTINCT FROM auth.uid()
        AND private.v1_store_active(e.store_id)
        AND private.v1_role_exact(e.store_id, ARRAY['partner']::public.app_role[])
        AND private.v1_employee_rank(e.id) < 40)) $$;

CREATE OR REPLACE FUNCTION public.brewsip_set_compensation(_employee uuid, _base numeric, _hourly numeric, _effective date, _note text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE e public.employees%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF NOT FOUND OR NOT private.can_edit_compensation(_employee) THEN
    RAISE EXCEPTION 'Chỉ Owner hoặc Partner của cửa hàng được nhập/sửa lương (không sửa lương của chính mình hoặc cấp trên)' USING ERRCODE='42501';
  END IF;
  IF e.status='resigned' THEN RAISE EXCEPTION 'Nhân viên đã nghỉ việc'; END IF;
  IF _base IS NULL AND _hourly IS NULL THEN RAISE EXCEPTION 'Nhập lương theo giờ hoặc lương tháng'; END IF;
  IF coalesce(_base,0) < 0 OR coalesce(_base,0) > 1000000000 OR coalesce(_hourly,0) < 0 OR coalesce(_hourly,0) > 10000000 THEN
    RAISE EXCEPTION 'Mức lương không hợp lệ'; END IF;
  IF _effective IS NOT NULL AND _effective > current_date + 366 THEN RAISE EXCEPTION 'Ngày áp dụng quá xa'; END IF;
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
