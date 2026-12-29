-- 103: the days behind "Phụ cấp ăn" on Bảng lương (Owner 2026-12-29: "ấn vào xem chi tiết những ngày được phụ cấp ăn").
-- One new function that only reads, from the same private.v1_meal_blocks the payroll adds up, so both always agree. No table, no number changes.
-- Who: whoever sees that person's line on the sheet, and the person themselves.
-- The app before this keeps working. Rollback: 103-meal-days.rollback.draft.sql
BEGIN;
CREATE FUNCTION public.brewsip_payroll_meals(_store uuid, _month text, _employee uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE d0 date;
BEGIN
  IF _month IS NULL OR _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF NOT coalesce((private.v1_pay_admin(_store) AND private.v1_pay_visible_at(_employee, _store))
      OR (private.is_active_user() AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id = _employee AND e.user_id = auth.uid())), false) THEN
    RAISE EXCEPTION 'Không có quyền xem lương của người này' USING ERRCODE='42501'; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD');
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('date', b.work_date, 'from', b.starts, 'to', b.ends, 'meals', b.meals) ORDER BY b.work_date, b.starts)
    FROM private.v1_meal_blocks(_store, d0, (d0 + interval '1 month')::date - 1, _employee) b WHERE b.meals > 0), '[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION public.brewsip_payroll_meals(uuid,text,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_payroll_meals(uuid,text,uuid) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
