-- Rollback of 106: no day is multiplied any more. A saved Bảng lương keeps its numbers; an open month is counted at the normal
-- rate again, so read private.store_holidays before running this. Run it after the app is back to the version before.
BEGIN;
DO $do$ DECLARE d text; BEGIN
  d := pg_get_functiondef('private.v1_pay_calc(uuid,uuid,date,date)'::regprocedure);
  d := replace(d, $a$coalesce(sum(z.ot * z.hourly), 0) AS ot_pay,
      -- 106: what a holiday adds on top of the normal pay, and the minutes it is for.
      coalesce(sum(z.mins * z.hourly * (z.mul - 1)), 0) AS hol_pay, coalesce(sum(z.mins) FILTER (WHERE z.mul > 1), 0) AS hol_mins,
      coalesce(sum(z.ot * z.hourly * (z.mul - 1)), 0) AS hol_ot_pay, coalesce(sum(z.ot) FILTER (WHERE z.mul > 1), 0) AS hol_ot
    FROM (SELECT private.v1_att_minutes(r) AS mins, private.v1_att_ot(r) AS ot, d.hourly, coalesce(hd.multiplier, 1) AS mul
          FROM public.attendance_records r JOIN d ON d.day = r.work_date
          LEFT JOIN private.store_holidays hd ON hd.store_id = _store AND hd.day = r.work_date
$a$, $a$coalesce(sum(z.ot * z.hourly), 0) AS ot_pay
    FROM (SELECT private.v1_att_minutes(r) AS mins, private.v1_att_ot(r) AS ot, d.hourly
          FROM public.attendance_records r JOIN d ON d.day = r.work_date
$a$);
  d := replace(d, $a$
    round(v.hours * v.avg_rate) + CASE WHEN q.hol_mins > 0 THEN round(q.hol_pay / 60.0 * least(1, v.hours * 60 / q.hol_mins)) ELSE 0 END,
    v.ot_hours * v.avg_ot + CASE WHEN q.hol_ot > 0 THEN q.hol_ot_pay / 60.0 * least(1, v.ot_hours * 60 / q.hol_ot) ELSE 0 END,
$a$, $a$round(v.hours * v.avg_rate), v.ot_hours * v.avg_ot,
$a$);
  d := replace(d, $a$    nullif(concat_ws('; ',
      (SELECT string_agg(format('Ngày lễ %s: %s giờ, lương giờ nhân %s', to_char(n.day, 'DD/MM'),
          replace(trim_scale(round(n.mins / 60.0, 2))::text, '.', ','), replace(trim_scale(n.mul)::text, '.', ',')), '; ' ORDER BY n.day)
       FROM (SELECT hd.day, hd.multiplier AS mul, sum(private.v1_att_minutes(r) + private.v1_att_ot(r)) AS mins
             FROM private.store_holidays hd JOIN d ON d.day = hd.day AND d.hourly > 0
             JOIN public.attendance_records r ON r.employee_id = _employee AND r.store_id = _store AND r.work_date = hd.day AND r.check_in_at IS NOT NULL
             WHERE hd.store_id = _store AND hd.day BETWEEN _d0 AND _upto GROUP BY hd.day, hd.multiplier) n WHERE n.mins > 0),
$a$, $a$    nullif(concat_ws('; ',
$a$);
  EXECUTE d;
  IF md5(pg_get_functiondef('private.v1_pay_calc(uuid,uuid,date,date)'::regprocedure)) <> 'ed6118c0fd3b40c790a4bf1012315a65' THEN
    RAISE EXCEPTION '106 rollback: v1_pay_calc differs from before 106'; END IF;
END $do$;
DROP FUNCTION public.brewsip_holiday_remove(uuid);
DROP FUNCTION public.brewsip_holiday_save(uuid[],date,numeric);
DROP FUNCTION public.brewsip_holidays();
DROP FUNCTION private.v1_holiday_open(uuid,date);
DROP TABLE private.store_holidays;
NOTIFY pgrst, 'reload schema';
COMMIT;
