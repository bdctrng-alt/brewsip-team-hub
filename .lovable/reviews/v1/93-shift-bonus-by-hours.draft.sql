-- 93: thưởng ca by the hours worked in that part of the day (Owner 2026-12-28 "Ok"): 10.000đ per hour inside the
-- part of the day (Sáng / Chiều / Tối, the hours of the store's "Ca sáng/chiều/tối") whose revenue reached the target,
-- at most 50.000đ (shift_bonus) per part. Other conditions unchanged (checklist done, no violation in that shift).
--  * Minutes = the paid time as payroll counts it (SQL 54), inside the part of the day: Vào → Ra clipped to the
--    scheduled shift; no Ra ca = 0 until a manager enters the time; off-schedule = only the minutes a manager
--    approved. No check-in that day at all = the published schedule's minutes in that part (store not using QR);
--    neither (crew typed by hand) = the whole part.
--  * Amount = minutes × 10.000 / 60, rounded to the nearest 1.000đ (6 minutes = 1.000đ), at most 50.000đ.
--    Full sáng Cát Linh 7:00–14:30: Sáng 50.000, Chiều 25.000.
--  * Staff see the real amount the same day (brewsip_my_shift_bonus reads the same figures).
-- Runs after 92. Rollback: 93-shift-bonus-by-hours.rollback.draft.sql
BEGIN;
CREATE FUNCTION private.v1_slot_minutes(_store uuid, _employee uuid, _date date, _slot text) RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  WITH w AS (SELECT private.v1_cl_start(h, _date, _slot) s, private.v1_cl_end(h, _date, _slot) e FROM private.v1_cl_hours(_store) h),
  -- Paid time as payroll counts it (v1_att_minutes, SQL 54): no Ra ca = nothing until a manager enters it;
  -- off-schedule = only the minutes a manager approved; else Vào → Ra clipped to the scheduled shift.
  att AS (
    SELECT x.i, coalesce(x.o, x.i) o FROM (
      SELECT CASE WHEN r.sched_start IS NULL THEN r.check_in_at ELSE greatest(r.check_in_at, private.v1_vn_ts(r.work_date, r.sched_start)) END i,
        CASE WHEN r.check_out_at IS NULL THEN NULL
             WHEN r.sched_start IS NULL THEN CASE WHEN r.pay_by IS NULL THEN NULL
               ELSE least(r.check_out_at, r.check_in_at + make_interval(mins => coalesce(r.pay_minutes, 0))) END
             ELSE least(r.check_out_at, private.v1_vn_ts(r.work_date, r.sched_end)) END o
      FROM public.attendance_records r
      WHERE r.store_id = _store AND r.employee_id = _employee AND r.work_date = _date AND r.check_in_at IS NOT NULL) x),
  sch AS (
    SELECT private.v1_vn_ts(a.work_date, a.start_time) i, private.v1_vn_ts(a.work_date, a.end_time) o
    FROM public.schedule_assignments a JOIN public.schedule_weeks wk ON wk.id = a.week_id AND wk.status = 'published'
    WHERE a.store_id = _store AND a.employee_id = _employee AND a.work_date = _date AND a.leave_reason IS NULL)
  SELECT round(CASE
    WHEN EXISTS (SELECT 1 FROM att) THEN (SELECT coalesce(sum(greatest(0, extract(epoch FROM least(att.o, w.e) - greatest(att.i, w.s)))), 0) FROM att, w)
    WHEN EXISTS (SELECT 1 FROM sch) THEN (SELECT coalesce(sum(greatest(0, extract(epoch FROM least(sch.o, w.e) - greatest(sch.i, w.s)))), 0) FROM sch, w)
    ELSE (SELECT extract(epoch FROM w.e - w.s) FROM w) END / 60) $$;
REVOKE ALL ON FUNCTION private.v1_slot_minutes(uuid, uuid, date, text) FROM PUBLIC, anon, authenticated, service_role;

DO $do$
DECLARE d text := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure); p text[]; i int;
BEGIN
  p := ARRAY[
    $a$    SELECT run.id AS run_id, run.run_date, run.shift, run.shift_revenue, run.target, who,$a$,
    $a$    SELECT run.id AS run_id, run.run_date, run.shift, run.shift_revenue, run.target, who,
      private.v1_slot_minutes(_store, who, run.run_date, private.v1_cl_slot_of(NULL, NULL, run.shift)) AS minutes,$a$,
    $a$'amount', CASE WHEN reason IS NULL THEN (cfg->>'shift_bonus')::numeric ELSE 0 END, 'reason', reason)$a$,
    $a$'minutes', per.minutes, 'amount', CASE WHEN reason IS NULL THEN least((cfg->>'shift_bonus')::numeric,
        round(per.minutes * coalesce((cfg->>'shift_bonus_per_hour')::numeric, 10000) / 60, -3)) ELSE 0 END, 'reason', reason)$a$];
  IF position('v1_slot_minutes' in d) > 0 THEN RAISE EXCEPTION '93 already applied'; END IF;
  FOR i IN 1..array_length(p, 1) BY 2 LOOP
    IF length(d) - length(replace(d, p[i], '')) <> length(p[i]) THEN RAISE EXCEPTION '93: v1_bonus_compute is not the expected version (patch %)', (i + 1) / 2; END IF;
    d := replace(d, p[i], p[i + 1]);
  END LOOP;
  EXECUTE d;
END $do$;
COMMIT;
