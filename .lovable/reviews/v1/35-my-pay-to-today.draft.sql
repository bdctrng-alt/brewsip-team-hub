-- 35: "Lương của bạn" shows only pay earned up to today (Owner 2026-12-20: "chỉ cần hiện số tiền mà nhân viên làm đến
-- hôm nay ... hôm sau đi làm thêm lương thì tự cộng vào"). Replaces brewsip_my_pay_month (33/34): per store the person
-- works at (home + active links): base salary × days passed / days in month + QR hours to today × hourly rate + approved
-- OT, i.e. exactly the Ứng lương "lương đã làm" formula (v1_advance_quote), plus approved advances of that month.
-- A past month counts every day; a future month returns nothing. Meal allowance and bonus are left out (month-end items).
-- CREATE OR REPLACE, same signature. Rollback: 35-my-pay-to-today.rollback.draft.sql (= 34).
CREATE OR REPLACE FUNCTION public.brewsip_my_pay_month(_month text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE me public.employees; st public.payroll_settings; today date := private.v1_now_vn()::date;
  d0 date; d1 date; upto date; dim int; passed int;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  SELECT * INTO me FROM public.employees WHERE user_id = auth.uid() LIMIT 1;
  IF me.id IS NULL THEN RETURN '[]'::jsonb; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD'); d1 := (d0 + interval '1 month')::date - 1;
  IF d0 > today THEN RETURN '[]'::jsonb; END IF;
  upto := least(d1, today); dim := d1 - d0 + 1; passed := upto - d0 + 1;
  SELECT * INTO st FROM public.payroll_settings LIMIT 1;
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
        'store_id', s.id, 'store_name', s.store_name, 'home', s.id = me.store_id,
        'position', private.v1_position_at(me.id, s.id),
        'base_salary', p.salary, 'hourly_rate', p.rate, 'up_to', upto, 'days', passed, 'days_in_month', dim,
        'base_earned', round(p.salary * passed / dim),
        'hours', round(q.mins / 60.0, 2), 'hour_pay', round(q.mins / 60.0 * p.rate),
        'ot_hours', round(q.ot / 60.0, 2), 'ot_pay', round(q.ot / 60.0 * p.rate * st.ot_multiplier),
        'earned', round(p.salary * passed / dim) + round(q.mins / 60.0 * p.rate) + round(q.ot / 60.0 * p.rate * st.ot_multiplier),
        'advance', (SELECT coalesce(sum(v.amount), 0) FROM public.salary_advances v
                    WHERE v.employee_id = me.id AND v.store_id = s.id AND v.month = _month AND v.status = 'approved'))
      ORDER BY (s.id = me.store_id) DESC, s.store_name)
    FROM public.stores s
    LEFT JOIN LATERAL (SELECT coalesce(c.hourly_rate, 0) AS rate, coalesce(c.base_salary, 0) AS salary
                       FROM private.v1_store_pay(me.id, s.id) c) p0 ON true
    CROSS JOIN LATERAL (SELECT coalesce(p0.rate, 0) AS rate, coalesce(p0.salary, 0) AS salary) p
    CROSS JOIN LATERAL (SELECT coalesce(sum(private.v1_att_minutes(r)), 0) AS mins, coalesce(sum(r.ot_minutes), 0) AS ot
                        FROM public.attendance_records r
                        WHERE r.employee_id = me.id AND r.store_id = s.id AND r.work_date BETWEEN d0 AND upto
                          AND r.check_in_at IS NOT NULL) q
    WHERE (s.id = me.store_id OR private.v1_works_at(me.id, s.id))
      AND (p.salary > 0 OR p.rate > 0 OR q.mins > 0)
  ), '[]'::jsonb);
END
$function$;
REVOKE ALL ON FUNCTION public.brewsip_my_pay_month(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_my_pay_month(text) TO authenticated;
