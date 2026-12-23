-- 59: meal allowance for approved off-schedule hours, and make-up shifts that take over the whole punch.
-- Owner 2026-12-23: off-schedule hours a manager approved, at least 7 in a row, also earn the meal ("Có, cộng tiền ăn");
--   managers must see which of those days still need a shift on the schedule ("note … cho quản lý biết để xếp lại lịch bù").
--   1. private.v1_meal_blocks: the meal rule of 40/56 moved out of v1_payroll_rows, plus off-schedule punches counted for
--      the minutes a manager approved. Time covered by both a shift and an off-schedule punch counts once.
--   2. brewsip_attendance_day: each off-schedule punch carries "meals" (meals of the stretch it belongs to).
--   3. brewsip_schedule_save: 28 attached an off-schedule punch to ONE shift, so scheduling Sáng + Chiều + Tối afterwards
--      for one long punch paid only Sáng and showed the others as absent. The punch is now carried on through the
--      back-to-back shifts added in the same save, like "nối ca" (39) does during the day.
-- No table changes; no existing row is changed by running this. The previous app keeps working.
-- Rollback: 59-off-schedule-meal.rollback.draft.sql
BEGIN;
DO $do$ DECLARE f record; BEGIN
  FOR f IN SELECT * FROM (VALUES
    ('private.v1_payroll_rows(uuid,text)','6562610e253dbb4d8f5d196374718de9'),
    ('public.brewsip_attendance_day(uuid,date)','d260fca0cad643579be4a2c38891513e'),
    ('public.brewsip_schedule_save(uuid,date,jsonb)','226f085b8af7aed506b25a2372c6c648')) v(fn,h) LOOP
    IF md5(pg_get_functiondef(f.fn::regprocedure)) <> f.h THEN RAISE EXCEPTION '59: % is not the expected version', f.fn; END IF;
  END LOOP;
END $do$;

-- 1. Meals per stretch of work (next start at most 15 min after the previous end). Each full meal_min_hours = 1 meal.
CREATE FUNCTION private.v1_meal_blocks(_store uuid, _from date, _to date, _employee uuid DEFAULT NULL)
 RETURNS TABLE(employee_id uuid, work_date date, starts timestamptz, ends timestamptz, meals integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE need numeric := (SELECT s.meal_min_hours FROM public.payroll_settings s LIMIT 1);
BEGIN
  RETURN QUERY
  WITH z AS (
    -- 56: real Vào/Ra inside a published shift; up to 10 minutes late or early counts as the full shift.
    SELECT a.employee_id AS emp, a.work_date AS wd,
      CASE WHEN r.check_in_at <= g.s0 + interval '10 minutes' THEN g.s0 ELSE r.check_in_at END AS t0,
      CASE WHEN r.check_out_at >= g.s1 - interval '10 minutes' THEN g.s1 ELSE r.check_out_at END AS t1
    FROM public.schedule_assignments a
    JOIN public.schedule_weeks wk ON wk.id = a.week_id AND wk.status = 'published'
    JOIN public.attendance_records r ON r.assignment_id = a.id AND r.check_in_at IS NOT NULL AND r.check_out_at IS NOT NULL
    CROSS JOIN LATERAL (SELECT private.v1_vn_ts(a.work_date, a.start_time) AS s0, private.v1_vn_ts(a.work_date, a.end_time) AS s1) g
    WHERE a.store_id = _store AND a.work_date BETWEEN _from AND _to AND (_employee IS NULL OR a.employee_id = _employee)
    UNION ALL
    -- 59: off-schedule, only the minutes a manager approved.
    SELECT r.employee_id, r.work_date, r.check_in_at, r.check_in_at + private.v1_att_minutes(r) * interval '1 minute'
    FROM public.attendance_records r
    WHERE r.store_id = _store AND r.work_date BETWEEN _from AND _to AND (_employee IS NULL OR r.employee_id = _employee)
      AND r.assignment_id IS NULL AND r.pay_by IS NOT NULL AND r.check_in_at IS NOT NULL AND r.check_out_at IS NOT NULL
  ), p AS (
    SELECT z.*, max(z.t1) OVER (PARTITION BY z.emp, z.wd ORDER BY z.t0, z.t1 ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS seen
    FROM z WHERE z.t1 > z.t0
  ), g AS (
    SELECT p.*, sum(CASE WHEN p.t0 <= p.seen + interval '15 minutes' THEN 0 ELSE 1 END)
      OVER (PARTITION BY p.emp, p.wd ORDER BY p.t0, p.t1 ROWS UNBOUNDED PRECEDING) AS grp
    FROM p
  )
  SELECT g.emp, g.wd, min(g.t0), max(g.t1),
    CASE WHEN need <= 0 THEN 1
      -- Time already covered by an earlier record is not counted again.
      ELSE floor(sum(greatest(0, extract(epoch FROM g.t1 - greatest(g.t0, g.seen)))) / 3600.0 / need)::int END
  FROM g GROUP BY g.emp, g.wd, g.grp;
END $function$;
REVOKE ALL ON FUNCTION private.v1_meal_blocks(uuid, date, date, uuid) FROM PUBLIC;

DO $do$ DECLARE d text; a int; b int; BEGIN
  d := pg_get_functiondef('private.v1_payroll_rows(uuid,text)'::regprocedure);
  a := position(E'  blk AS (\n' IN d); b := position(E'  x AS (\n' IN d);
  EXECUTE left(d, a - 1) || E'  -- Meal allowance (40, 56, 59).\n  meal AS (\n'
    || E'    SELECT b.employee_id, sum(b.meals)::int AS meals FROM d CROSS JOIN LATERAL private.v1_meal_blocks(_store, d.d0, d.d1) b\n'
    || E'    GROUP BY b.employee_id\n  ),\n' || substr(d, b);

  -- 2. Meals on off-schedule punches.
  d := pg_get_functiondef('public.brewsip_attendance_day(uuid,date)'::regprocedure);
  EXECUTE replace(d, $a$private.v1_att_json(r) || jsonb_build_object('name', e.full_name) ORDER BY$a$,
    $a$private.v1_att_json(r) || jsonb_build_object('name', e.full_name,
        'meals', CASE WHEN r.pay_by IS NULL OR r.check_out_at IS NULL THEN 0 ELSE coalesce((SELECT max(b.meals)
          FROM private.v1_meal_blocks(_store, _date, _date, r.employee_id) b WHERE r.check_in_at BETWEEN b.starts AND b.ends), 0) END) ORDER BY$a$);

  -- 3. Carry a finished punch on through the back-to-back shifts added in this save.
  d := pg_get_functiondef('public.brewsip_schedule_save(uuid,date,jsonb)'::regprocedure);
  d := replace(d, E'DECLARE wid uuid; x jsonb; bad record;\n', E'DECLARE wid uuid; x jsonb; bad record; nx record; nid uuid;\n');
  EXECUTE replace(d, E'  PERFORM private.v1_mark_extra(wid);\n', $a$  -- 59: one long punch over several back-to-back shifts added now is split at the shift ends (like "nối ca", 39),
  -- so no hour is lost and the later shifts are not shown as absent.
  LOOP
    SELECT r.id AS rid, r.check_in_at AS cin, r.check_out_at AS cout, r.out_source AS osrc, r.out_device AS odev, r.ot_note, r.ot_note_at,
           private.v1_vn_ts(r.work_date, r.sched_end) AS cut, a.* INTO nx
    FROM public.attendance_records r
    JOIN public.schedule_assignments a ON a.employee_id = r.employee_id AND a.work_date = r.work_date AND a.store_id = r.store_id
     AND a.start_time >= r.sched_end AND a.start_time <= r.sched_end + interval '15 minutes'
    WHERE a.week_id = wid AND a.created_at = now() AND a.leave_reason IS NULL
      AND r.check_in_at < private.v1_vn_ts(r.work_date, r.sched_end)
      AND r.check_out_at >= private.v1_vn_ts(a.work_date, a.start_time) + interval '15 minutes'
      AND NOT private.v1_month_locked(_store, a.work_date)
      AND NOT EXISTS (SELECT 1 FROM public.attendance_records y WHERE y.assignment_id = a.id)
    ORDER BY a.work_date, a.start_time, r.id LIMIT 1;
    EXIT WHEN NOT FOUND;
    -- An overtime decision was about time that now belongs to the next shift.
    UPDATE public.attendance_records SET check_out_at = nx.cut, out_source = 'qr', out_device = NULL,
      ot_minutes = 0, ot_reason = NULL, ot_by = NULL, ot_at = NULL, ot_note = NULL, ot_note_at = NULL,
      updated_by = auth.uid(), updated_at = now() WHERE id = nx.rid;
    INSERT INTO public.attendance_records(store_id, employee_id, work_date, assignment_id, shift_name, sched_start, sched_end,
      check_in_at, check_out_at, in_source, out_source, out_device, ot_note, ot_note_at, updated_by)
    VALUES (_store, nx.employee_id, nx.work_date, nx.id, nx.shift_name, nx.start_time, nx.end_time,
      private.v1_vn_ts(nx.work_date, nx.start_time), nx.cout, 'qr', nx.osrc, nx.odev, nx.ot_note, nx.ot_note_at, auth.uid())
    RETURNING id INTO nid;
    INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by) VALUES
      (nx.rid, nx.cin, nx.cout, nx.cin, nx.cut, 'Xếp lịch bù: nối sang ' || nx.shift_name, auth.uid()),
      (nid, nx.cin, nx.cout, private.v1_vn_ts(nx.work_date, nx.start_time), nx.cout, 'Xếp lịch bù: nối từ ca trước', auth.uid());
  END LOOP;
  PERFORM private.v1_mark_extra(wid);
$a$);
END $do$;

-- The four functions must be the tested ones, otherwise nothing is applied.
DO $end$ BEGIN
  IF (SELECT md5(string_agg(md5(pg_get_functiondef(f::regprocedure)), ',' ORDER BY o)) FROM unnest(ARRAY['private.v1_meal_blocks(uuid,date,date,uuid)','private.v1_payroll_rows(uuid,text)','public.brewsip_attendance_day(uuid,date)','public.brewsip_schedule_save(uuid,date,jsonb)']) WITH ORDINALITY u(f, o)) <> '3c27becdb4b7f9c4fd06d60e8e4fa376' THEN
    RAISE EXCEPTION '59: result differs from the tested copy'; END IF;
END $end$;
NOTIFY pgrst, 'reload schema';
COMMIT;
