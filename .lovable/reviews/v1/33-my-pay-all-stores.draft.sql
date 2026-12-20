-- 33: "Lương tháng này của bạn" for every employee, all stores at once (Owner report 2026-12-20: staff's Bảng lương
-- showed neither their base salary nor their pay at their extra store).
-- New read-only RPC brewsip_my_pay_month(_month): for the signed-in person only, one row per store they work at
-- (home store + active employee_store_links): position, base salary, hourly rate, QR hours, OT, meal allowance,
-- approved bonus, approved advances and the estimated total, using the same private.v1_payroll_compute as Bảng lương.
-- Also the payroll sheet status for that store/month. Rows with no pay and no hours are left out.
-- No table, RLS or existing-function change. Rollback: 33-my-pay-all-stores.rollback.draft.sql.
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
