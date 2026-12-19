-- Rollback for 30: restore v1_payroll_compute as it was before 30 (hours only from monthly_timesheets).
CREATE OR REPLACE FUNCTION private.v1_payroll_compute(_store uuid, _month text)
 RETURNS TABLE(employee_id uuid, employee_name text, pay_type text, hourly_rate numeric, base_salary numeric, hours numeric, ot_hours numeric, base_pay numeric, ot_pay numeric, meal_count integer, meal_pay numeric, bonus numeric, advance numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH st AS (SELECT * FROM public.payroll_settings LIMIT 1),
  d AS (SELECT to_date(_month || '-01','YYYY-MM-DD') AS d0, (to_date(_month || '-01','YYYY-MM-DD') + interval '1 month')::date - 1 AS d1),
  ppl AS (
    SELECT e.id, e.full_name FROM public.employees e
    WHERE private.v1_at_store(e.id, _store) AND (private.v1_works_at(e.id, _store)
      OR EXISTS (SELECT 1 FROM public.monthly_timesheets t WHERE t.employee_id=e.id AND t.store_id=_store AND t.month=_month)
      OR EXISTS (SELECT 1 FROM public.salary_advances v WHERE v.employee_id=e.id AND v.store_id=_store AND v.month=_month AND v.status='approved'))
  ), x AS (
    SELECT p.id, p.full_name,
      coalesce(c.hourly_rate,0) AS rate, coalesce(c.base_salary,0) AS salary,
      coalesce(t.hours,0) AS hours, coalesce(t.ot_hours,0) AS ot_hours,
      (SELECT count(*)::int FROM public.schedule_assignments a
         JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published', d
        WHERE a.employee_id=p.id AND a.store_id=_store AND a.work_date BETWEEN d.d0 AND d.d1
          AND extract(epoch FROM a.end_time - a.start_time) / 3600.0 >= (SELECT meal_min_hours FROM st)
          AND EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL)) AS meals,
      coalesce((SELECT l.total FROM public.monthly_bonus_lines l JOIN public.monthly_bonus_sheets b ON b.id=l.sheet_id
        WHERE b.store_id=_store AND b.month=_month AND b.status='approved' AND l.employee_id=p.id), 0) AS bonus,
      coalesce((SELECT sum(v.amount) FROM public.salary_advances v
        WHERE v.employee_id=p.id AND v.store_id=_store AND v.month=_month AND v.status='approved'), 0) AS advance
    FROM ppl p
    LEFT JOIN LATERAL private.v1_store_pay(p.id, _store) c ON true
    LEFT JOIN public.monthly_timesheets t ON t.employee_id=p.id AND t.store_id=_store AND t.month=_month
  )
  SELECT x.id, x.full_name,
    CASE WHEN x.rate > 0 AND x.salary > 0 THEN 'mixed' WHEN x.rate > 0 THEN 'hourly' WHEN x.salary > 0 THEN 'monthly' ELSE 'none' END,
    x.rate, x.salary, x.hours, x.ot_hours,
    x.salary + round(x.hours * x.rate),
    round(x.ot_hours * x.rate * (SELECT ot_multiplier FROM st)),
    x.meals, x.meals * (SELECT meal_allowance FROM st), x.bonus, x.advance
  FROM x
$function$;
