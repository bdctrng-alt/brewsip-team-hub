-- Rollback of 40: restores the SQL 31 v1_payroll_compute (one meal per published shift of at least meal_min_hours with a check-in).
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
      OR EXISTS (SELECT 1 FROM public.attendance_records r, d WHERE r.employee_id=e.id AND r.store_id=_store
                   AND r.work_date BETWEEN d.d0 AND d.d1 AND r.check_in_at IS NOT NULL)
      OR EXISTS (SELECT 1 FROM public.salary_advances v WHERE v.employee_id=e.id AND v.store_id=_store AND v.month=_month AND v.status='approved'))
  ), qr AS (
    -- Same numbers as "Lấy từ chấm công QR" (brewsip_timesheet_from_attendance).
    SELECT r.employee_id, round(coalesce(sum(private.v1_att_minutes(r)),0) / 60.0, 2) AS hours,
      round(coalesce(sum(r.ot_minutes),0) / 60.0, 2) AS ot_hours
    FROM public.attendance_records r, d
    WHERE r.store_id=_store AND r.work_date BETWEEN d.d0 AND d.d1 AND r.check_in_at IS NOT NULL
    GROUP BY r.employee_id
  ), x AS (
    SELECT p.id, p.full_name,
      coalesce(c.hourly_rate,0) AS rate, coalesce(c.base_salary,0) AS salary,
      -- Saved "Nhập giờ làm" (checked by a manager) wins; otherwise hours come straight from QR check-in.
      CASE WHEN t.employee_id IS NOT NULL THEN coalesce(t.hours,0) ELSE coalesce(q.hours,0) END AS hours,
      CASE WHEN t.employee_id IS NOT NULL THEN coalesce(t.ot_hours,0) ELSE coalesce(q.ot_hours,0) END AS ot_hours,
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
    LEFT JOIN qr q ON q.employee_id=p.id
  )
  SELECT x.id, x.full_name,
    CASE WHEN x.rate > 0 AND x.salary > 0 THEN 'mixed' WHEN x.rate > 0 THEN 'hourly' WHEN x.salary > 0 THEN 'monthly' ELSE 'none' END,
    x.rate, x.salary, x.hours, x.ot_hours,
    x.salary + round(x.hours * x.rate),
    round(x.ot_hours * x.rate * (SELECT ot_multiplier FROM st)),
    x.meals, x.meals * (SELECT meal_allowance FROM st), x.bonus, x.advance
  FROM x
$function$;
