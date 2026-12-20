-- 34: "Đã làm đến hôm nay" in "Lương tháng … của bạn" (Owner 2026-12-20: the month estimate and the Ứng lương
-- figure looked contradictory). brewsip_my_pay_month (33) gains 'earned' per store for the current month = pay earned up
-- to today (base salary × days passed / days in month + QR hours × rate + OT), the same number as the Ứng lương box.
-- CREATE OR REPLACE, same signature. Rollback: 34-my-pay-earned-today.rollback.draft.sql (= 33).
CREATE OR REPLACE FUNCTION public.brewsip_my_pay_month(_month text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE me public.employees;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  SELECT * INTO me FROM public.employees WHERE user_id = auth.uid() LIMIT 1;
  IF me.id IS NULL THEN RETURN '[]'::jsonb; END IF;
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
        'store_id', s.id, 'store_name', s.store_name, 'home', s.id = me.store_id,
        'position', private.v1_position_at(me.id, s.id),
        'hourly_rate', c.hourly_rate, 'base_salary', c.base_salary, 'hours', c.hours, 'ot_hours', c.ot_hours,
        'base_pay', c.base_pay, 'ot_pay', c.ot_pay, 'meal_count', c.meal_count, 'meal_pay', c.meal_pay,
        'bonus', c.bonus, 'advance', c.advance,
        'total', c.base_pay + c.ot_pay + c.meal_pay + c.bonus - c.advance,
        -- Current month only: pay earned up to today, the same number as the Ứng lương box (v1_advance_quote).
        'earned', CASE WHEN _month = to_char(private.v1_now_vn(), 'YYYY-MM')
                       THEN (private.v1_advance_quote(me.id, s.id)->>'earned')::numeric END,
        'sheet_status', (SELECT p.status FROM public.payroll_sheets p WHERE p.store_id = s.id AND p.month = _month))
      ORDER BY (s.id = me.store_id) DESC, s.store_name)
    FROM public.stores s
    CROSS JOIN LATERAL private.v1_payroll_compute(s.id, _month) c
    WHERE (s.id = me.store_id OR private.v1_works_at(me.id, s.id))
      AND c.employee_id = me.id
      AND (c.hourly_rate > 0 OR c.base_salary > 0 OR c.hours > 0 OR c.advance > 0 OR c.bonus > 0)
  ), '[]'::jsonb);
END
$function$;
REVOKE ALL ON FUNCTION public.brewsip_my_pay_month(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_my_pay_month(text) TO authenticated;
