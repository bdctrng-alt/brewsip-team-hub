BEGIN;
-- 56: remaining items of the 2026-12-22 audit.
--   Checklist  ticking an already ticked item again keeps the person and time of the first tick.
--   Profiles   nobody edits the profile of someone with the same or a higher role (Owner excepted; own profile as before).
--   R10        second-store staff can be picked for shifts, tasks and violation reports at that store;
--              marking their late check-in "Không phép" there no longer fails.
--   Password   the "temporary password" mark goes away only when the password really changed.
--   P5/P6      own KPI and raise suggestions compute only the people and months they need (same formula, one place).
--   Meals      7 continuous hours are hours really worked: up to 10 minutes late/early is forgiven,
--              a missing Ra ca gives no meal until a manager confirms it.
--   Raises     the first save of the raise settings is logged too.
-- Needs 55. Apply on Staging first; Production only after the Owner accepts.

-- ---------------------------------------------------------------- 1. hours, checklist, violations and KPI of a month
-- Moved out of v1_bonus_compute unchanged; _only = one person (own KPI, one raise proposal), NULL = whole store.
CREATE FUNCTION private.v1_kpi_people(_store uuid, _month text, _only uuid DEFAULT NULL)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  cfg jsonb := private.v1_bonus_settings(_store);
  d0 date := to_date(_month || '-01', 'YYYY-MM-DD');
  d1 date := (to_date(_month || '-01', 'YYYY-MM-DD') + interval '1 month')::date;
  people jsonb;
BEGIN
  WITH emp AS (
    SELECT e.id, e.full_name, e.employee_code, private.v1_position_at(e.id, _store) AS position,
      CASE WHEN e.store_id=_store THEN e.date_of_birth END AS date_of_birth,
      CASE WHEN e.is_probation THEN 'probation' ELSE e.employment_type::text END AS kind,
      coalesce(ts.hours, 0) AS hours, coalesce(ts.ot_hours, 0) AS ot_hours,
      coalesce(ts.late_count, 0) AS late_count, coalesce(ts.late_minutes, 0) AS late_minutes,
      coalesce(ts.unexcused_absences, 0) AS absences, coalesce(ts.abandoned_shifts, 0) AS abandoned,
      coalesce(ts.approved_leave_days, 0) AS leave_days, ts.id IS NOT NULL AS has_hours
    FROM public.employees e
    LEFT JOIN public.monthly_timesheets ts ON ts.employee_id=e.id AND ts.store_id=_store AND ts.month=_month
    WHERE private.v1_at_store(e.id, _store)
      AND greatest(10, private.v1_role_rank(private.v1_user_role_at(e.user_id, _store))) < 30
      AND (private.v1_works_at(e.id, _store) OR ts.id IS NOT NULL)
      AND (_only IS NULL OR e.id=_only)),
  runs AS (
    SELECT r.id, r.run_date, r.shift, r.status, r.template_snapshot, coalesce(sd.staff_ids, '{}') AS staff_ids, sd.shift_revenue
    FROM public.checklist_shift_runs r LEFT JOIN public.shift_run_details sd ON sd.run_id=r.id
    WHERE r.store_id=_store AND r.run_date >= d0 AND r.run_date < d1),
  tasks AS (
    SELECT run.id AS run_id, run.run_date, run.shift, (x->>'id')::uuid AS item_id, x->>'label' AS label,
      least(3, greatest(1, coalesce((x->>'weight')::int, 2))) AS weight,
      coalesce(tr.result, CASE WHEN q.completed THEN 'done' WHEN run.status='completed' THEN 'missed' END) AS result,
      tr.result_reason, tr.verified_by IS NOT NULL AS verified, who
    FROM runs run
    CROSS JOIN LATERAL jsonb_array_elements(run.template_snapshot->'items') x
    LEFT JOIN public.checklist_task_results tr ON tr.run_id=run.id AND tr.item_id=(x->>'id')::uuid
    LEFT JOIN public.checklist_item_responses q ON q.run_id=run.id AND q.item_id=(x->>'id')::uuid
    CROSS JOIN LATERAL unnest(CASE WHEN tr.assigned_to IS NOT NULL THEN ARRAY[tr.assigned_to] ELSE run.staff_ids END) who
    WHERE _only IS NULL OR who=_only),
  tsum AS (
    SELECT who, sum(weight) FILTER (WHERE result IS NOT NULL AND result<>'exempt') AS w_assigned,
      sum(weight) FILTER (WHERE result='done') AS w_done,
      count(*) FILTER (WHERE result IS NOT NULL AND result<>'exempt') AS n_assigned,
      count(*) FILTER (WHERE result='done') AS n_done,
      jsonb_agg(jsonb_build_object('date', run_date, 'shift', shift, 'label', label, 'weight', weight,
        'result', coalesce(result, 'pending'), 'reason', result_reason, 'verified', verified) ORDER BY run_date, shift) AS items
    FROM tasks GROUP BY who),
  vio AS (
    SELECT v.employee_id, count(*) AS n, coalesce(sum((v.rule_snapshot->>'point_deduction')::int), 0) AS pts,
      bool_or(coalesce(vr.disqualifies_bonus, false)) AS disq,
      jsonb_agg(jsonb_build_object('date', v.incident_date, 'name', v.rule_snapshot->>'violation_name',
        'points', (v.rule_snapshot->>'point_deduction')::int, 'disqualifies', coalesce(vr.disqualifies_bonus, false)) ORDER BY v.incident_date) AS items
    FROM public.violation_records v LEFT JOIN public.violation_rules vr ON vr.id=v.violation_rule_id
    WHERE v.store_id=_store AND v.status='approved' AND v.incident_date >= d0 AND v.incident_date < d1
      AND (_only IS NULL OR v.employee_id=_only)
    GROUP BY v.employee_id),
  calc AS (
    SELECT emp.*, coalesce(ts.w_assigned, 0) AS w_assigned, coalesce(ts.w_done, 0) AS w_done,
      coalesce(ts.n_assigned, 0) AS n_assigned, coalesce(ts.n_done, 0) AS n_done, coalesce(ts.items, '[]') AS task_items,
      coalesce(vio.n, 0) AS v_count, coalesce(vio.pts, 0) AS v_points, coalesce(vio.disq, false) AS disq, coalesce(vio.items, '[]') AS v_items,
      CASE WHEN coalesce(ts.w_assigned, 0) > 0 THEN round(ts.w_done * 100.0 / ts.w_assigned, 2) END AS cl_score
    FROM emp LEFT JOIN tsum ts ON ts.who=emp.id LEFT JOIN vio ON vio.employee_id=emp.id),
  calc2 AS (
    SELECT c.*, greatest(0, coalesce(c.cl_score, 100) - c.v_points) AS kpi,
      c.kind <> 'probation' AND NOT c.disq AND c.hours > 0 AS eligible,
      CASE WHEN c.kind='probation' THEN 'Thử việc' WHEN c.disq THEN 'Vi phạm loại khỏi xét thưởng'
           WHEN c.hours <= 0 THEN 'Chưa có giờ làm' END AS why_not,
      CASE WHEN c.kind='probation' THEN NULL
           WHEN c.hours < CASE WHEN c.kind='full_time' THEN (cfg->>'full_time_hours')::numeric ELSE (cfg->>'part_time_min_hours')::numeric END
             THEN 'Chưa đủ ' || trim(to_char(CASE WHEN c.kind='full_time' THEN (cfg->>'full_time_hours')::numeric ELSE (cfg->>'part_time_min_hours')::numeric END, 'FM999990.##')) || ' giờ'
           WHEN (cfg->>'attendance_zero_on_absence')::boolean AND (c.absences > 0 OR c.abandoned > 0) THEN 'Nghỉ không phép / bỏ ca'
           WHEN 1 - c.late_count * (cfg->>'attendance_late_step')::numeric <= 0 THEN 'Đi muộn nhiều lần' END AS att_why
    FROM calc c)
  SELECT jsonb_agg(jsonb_build_object(
      'employee_id', id, 'full_name', full_name, 'employee_code', employee_code, 'position', position, 'kind', kind,
      'hours', hours, 'ot_hours', ot_hours, 'late_count', late_count, 'late_minutes', late_minutes,
      'absences', absences, 'abandoned', abandoned, 'leave_days', leave_days, 'has_hours', has_hours,
      'tasks_assigned', n_assigned, 'tasks_done', n_done, 'weight_assigned', w_assigned, 'weight_done', w_done,
      'checklist_score', cl_score, 'violation_count', v_count, 'violation_points', v_points,
      'kpi_score', kpi, 'coef', CASE WHEN eligible THEN private.v1_kpi_coef(kpi, cfg->'coef_bands') ELSE 0 END,
      'eligible', eligible, 'ineligible_reason', why_not,
      'attendance_ok', kind <> 'probation' AND att_why IS NULL, 'attendance_reason', CASE WHEN kind='probation' THEN 'Thử việc' ELSE att_why END,
      'attendance_coef', CASE WHEN kind <> 'probation' AND att_why IS NULL THEN round(1 - late_count * (cfg->>'attendance_late_step')::numeric, 2) ELSE 0 END,
      'birthday', kind <> 'probation' AND coalesce(extract(month FROM date_of_birth)::int = extract(month FROM d0)::int, false),
      'tasks', task_items, 'violations', v_items) ORDER BY full_name)
  INTO people FROM calc2;
  RETURN coalesce(people, '[]'::jsonb);
END $function$;

CREATE TABLE private.login_temp_marks(
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  mark text NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE private.login_temp_marks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.login_temp_marks FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE private.login_temp_marks IS 'Fingerprint of the stored temporary-password hash, to tell whether it was really changed.';
INSERT INTO private.login_temp_marks(user_id, mark)
  SELECT id, md5(encrypted_password) FROM auth.users
  WHERE (raw_app_meta_data->>'must_change_password')::boolean AND encrypted_password IS NOT NULL;
CREATE FUNCTION private.v1_mark_temp_password(_user uuid) RETURNS void
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  INSERT INTO private.login_temp_marks(user_id, mark) SELECT id, md5(encrypted_password) FROM auth.users WHERE id=_user
  ON CONFLICT (user_id) DO UPDATE SET mark=EXCLUDED.mark, created_at=now()
$function$;
REVOKE ALL ON FUNCTION private.v1_kpi_people(uuid,text,uuid), private.v1_mark_temp_password(uuid) FROM PUBLIC, anon, authenticated;

CREATE TRIGGER trg_audit_raise_settings_first AFTER INSERT ON public.raise_settings FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

-- ---------------------------------------------------------------- 2. changes inside existing functions
CREATE FUNCTION pg_temp.patch(_fn regprocedure, _old text, _new text, _times int) RETURNS void LANGUAGE plpgsql AS $p$
DECLARE d text := pg_get_functiondef(_fn);
BEGIN
  IF (length(d) - length(replace(d, _old, ''))) / length(_old) <> _times THEN RAISE EXCEPTION '56: % is not the expected version', _fn; END IF;
  EXECUTE replace(d, _old, _new);
END $p$;
DO $do$
DECLARE d text := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure);
  a int := strpos(d, '  WITH emp AS ('); m text := E'  people := coalesce(people, \'[]\'::jsonb);\n'; z int := strpos(d, m) + length(m);
BEGIN
  IF md5(substr(d, a, z - a)) <> '452a923f3cddb384c9bc738be88d345d' THEN RAISE EXCEPTION '56: v1_bonus_compute is not the expected version'; END IF;
  EXECUTE left(d, a - 1) || E'  people := private.v1_kpi_people(_store, _month);\n' || substr(d, z);
END $do$;
SELECT pg_temp.patch('public.brewsip_my_kpi_month(text)', $x$    c := private.v1_bonus_compute(s.id, _month);
    SELECT x INTO p FROM jsonb_array_elements(coalesce(c->'people', '[]'::jsonb)) x WHERE x->>'employee_id' = me.id::text LIMIT 1;
$x$, $x$    p := private.v1_kpi_people(s.id, _month, me.id)->0; -- 56: only the caller
$x$, 1);
SELECT pg_temp.patch('public.brewsip_my_kpi_month(text)', $x$c->'settings'->'coef_bands'$x$, $x$private.v1_bonus_settings(s.id)->'coef_bands'$x$, 1);
SELECT pg_temp.patch('public.brewsip_my_kpi_month(text)', $x$DECLARE me public.employees; s record; c jsonb; p jsonb;$x$, $x$DECLARE me public.employees; s record; p jsonb;$x$, 1);
SELECT pg_temp.patch('private.v1_raise_months(uuid,uuid)', $x$    FROM m CROSS JOIN LATERAL jsonb_array_elements(CASE
      WHEN$x$, $x$    FROM m CROSS JOIN LATERAL jsonb_array_elements(CASE
      -- 56: an approved bonus sheet is final, so use its lines instead of computing the month again.
      WHEN EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=_store AND b.month=m.month AND b.status='approved')
      THEN coalesce((SELECT jsonb_agg(l.detail) FROM public.monthly_bonus_lines l JOIN public.monthly_bonus_sheets b ON b.id=l.sheet_id
        WHERE b.store_id=_store AND b.month=m.month AND b.status='approved' AND (_employee IS NULL OR l.employee_id=_employee)), '[]'::jsonb)
      WHEN$x$, 1);
SELECT pg_temp.patch('private.v1_raise_months(uuid,uuid)', $x$private.v1_bonus_compute(_store, m.month)->'people'$x$, $x$private.v1_kpi_people(_store, m.month, _employee)$x$, 1);
SELECT pg_temp.patch('private.v1_guard_history()', $x$  NEW.performed_by:=auth.uid(); NEW.performed_at:=now();
$x$, $x$  -- 56: a second tick (note, photo or double tap) keeps who did it first and when.
  IF TG_OP='UPDATE' AND OLD.completed AND NEW.completed THEN NEW.performed_by:=OLD.performed_by; NEW.performed_at:=OLD.performed_at;
  ELSE NEW.performed_by:=auth.uid(); NEW.performed_at:=now(); END IF;
$x$, 1);
SELECT pg_temp.patch('private.guard_employee_identity()', $x$      RAISE EXCEPTION 'Chỉ Owner được đổi liên kết tài khoản hoặc cửa hàng';
    END IF;
$x$, $x$      RAISE EXCEPTION 'Chỉ Owner được đổi liên kết tài khoản hoặc cửa hàng';
    END IF;
    -- 56: only people below you.
    IF TG_OP='UPDATE' AND OLD.user_id IS DISTINCT FROM auth.uid()
       AND private.v1_user_top_rank(OLD.user_id) >= private.v1_my_rank(OLD.store_id) THEN
      RAISE EXCEPTION 'Chỉ sửa được hồ sơ của người có cấp thấp hơn bạn' USING ERRCODE='42501';
    END IF;
$x$, 1);
SELECT pg_temp.patch('public.brewsip_password_changed()', $x$must_change_password';
$x$, $x$must_change_password'
     -- 56: only when the stored password is no longer the temporary one.
     AND NOT EXISTS (SELECT 1 FROM private.login_temp_marks t WHERE t.user_id=auth.uid() AND t.mark=md5(auth.users.encrypted_password));
$x$, 1);
SELECT pg_temp.patch('public.brewsip_reset_login_password(uuid)', $x$   WHERE id=u.id;
$x$, $x$   WHERE id=u.id;
  PERFORM private.v1_mark_temp_password(u.id);
$x$, 1);
SELECT pg_temp.patch('public.brewsip_create_phone_login(uuid,app_role)', $x$  UPDATE public.profiles SET full_name=e.full_name, phone=p WHERE id=uid;
$x$, $x$  PERFORM private.v1_mark_temp_password(uid);
  UPDATE public.profiles SET full_name=e.full_name, phone=p WHERE id=uid;
$x$, 1);
SELECT pg_temp.patch('public.brewsip_run_kpi(uuid)', $x$WHERE e.store_id=r.store_id AND e.status='active' AND private.v1_employee_rank(e.id) < 30)$x$, $x$WHERE private.v1_works_at(e.id, r.store_id)
                         AND private.v1_role_rank(private.v1_user_role_at(e.user_id, r.store_id)) < 30)$x$, 1);
SELECT pg_temp.patch('public.brewsip_task_result_save(uuid,uuid,uuid,text,text)', $x$NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_assigned AND e.store_id=s)$x$, $x$NOT private.v1_at_store(_assigned, s)$x$, 1);
SELECT pg_temp.patch('public.brewsip_shift_detail_save(uuid,uuid[],numeric)', $x$NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=x AND e.store_id=s)$x$, $x$NOT private.v1_at_store(x, s)$x$, 1);
SELECT pg_temp.patch('public.brewsip_reportable_employees(uuid)', $x$WHERE e.store_id=_store AND e.status='active'$x$, $x$WHERE private.v1_works_at(e.id, _store)$x$, 1);
SELECT pg_temp.patch('public.brewsip_reportable_employees(uuid)', $x$private.v1_employee_rank(e.id) <= private.v1_my_rank(_store)$x$, $x$greatest(private.v1_employee_rank(e.id), private.v1_role_rank(private.v1_user_role_at(e.user_id, _store))) <= private.v1_my_rank(_store)$x$, 1);
SELECT pg_temp.patch('private.v1_guard_violation()', $x$  IF private.v1_employee_rank(NEW.employee_id) > private.v1_my_rank(NEW.store_id) THEN$x$, $x$  IF greatest(private.v1_employee_rank(NEW.employee_id), (SELECT private.v1_role_rank(private.v1_user_role_at(e.user_id, NEW.store_id))
       FROM public.employees e WHERE e.id=NEW.employee_id)) > private.v1_my_rank(NEW.store_id) THEN$x$, 1);
SELECT pg_temp.patch('private.v1_payroll_rows(uuid,text)', $x$        SELECT a.employee_id, a.work_date, a.start_time, extract(epoch FROM a.end_time - a.start_time) / 60.0 AS mins,
          CASE WHEN a.start_time <= lag(a.end_time) OVER w + interval '15 minutes' THEN 0 ELSE 1 END AS brk
        FROM public.schedule_assignments a JOIN public.schedule_weeks wk ON wk.id=a.week_id AND wk.status='published', d
        WHERE a.store_id=_store AND a.work_date BETWEEN d.d0 AND d.d1
          AND EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL)
        WINDOW w AS (PARTITION BY a.employee_id, a.work_date ORDER BY a.start_time)
$x$, $x$        SELECT z.employee_id, z.work_date, z.t0 AS start_time, extract(epoch FROM z.t1 - z.t0) / 60.0 AS mins,
          CASE WHEN z.t0 <= lag(z.t1) OVER w + interval '15 minutes' THEN 0 ELSE 1 END AS brk
        FROM (
          -- 56: real Vào/Ra inside the shift; up to 10 minutes late or early counts as the full shift.
          SELECT a.employee_id, a.work_date,
            CASE WHEN r.t_in <= g.s0 + interval '10 minutes' THEN g.s0 ELSE r.t_in END AS t0,
            CASE WHEN r.t_out >= g.s1 - interval '10 minutes' THEN g.s1 ELSE r.t_out END AS t1
          FROM public.schedule_assignments a JOIN public.schedule_weeks wk ON wk.id=a.week_id AND wk.status='published' CROSS JOIN d
          CROSS JOIN LATERAL (SELECT private.v1_vn_ts(a.work_date, a.start_time) AS s0, private.v1_vn_ts(a.work_date, a.end_time) AS s1) g
          CROSS JOIN LATERAL (SELECT min(x.check_in_at) AS t_in, max(x.check_out_at) AS t_out FROM public.attendance_records x
            WHERE x.assignment_id=a.id AND x.check_in_at IS NOT NULL AND x.check_out_at IS NOT NULL) r
          WHERE a.store_id=_store AND a.work_date BETWEEN d.d0 AND d.d1 AND r.t_in IS NOT NULL) z
        WHERE z.t1 > z.t0
        WINDOW w AS (PARTITION BY z.employee_id, z.work_date ORDER BY z.t0)
$x$, 1);
SELECT pg_temp.patch('private.v1_payroll_rows(uuid,text)', $x$-- Meal allowance (40): published shifts with a check-in, joined$x$, $x$-- Meal allowance (40, 56): time worked in published shifts, joined$x$, 1);
SELECT pg_temp.patch('public.guard_violation_record()', $x$    IF NOT EXISTS (
      SELECT 1 FROM public.employees e
      WHERE e.id = NEW.employee_id AND e.store_id = NEW.store_id
    ) THEN$x$, $x$    IF NOT private.v1_at_store(NEW.employee_id, NEW.store_id) THEN -- 56: second store too (also "Không phép" there)$x$, 1);

-- Second-store staff are listed too, under the store that was asked for.
CREATE OR REPLACE FUNCTION public.brewsip_performance_colleagues(_store uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, full_name text, store_id uuid, own boolean)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
  WITH s AS MATERIALIZED (
    SELECT st.id, private.has_store_role(st.id, ARRAY['partner','manager','shift_leader']::public.app_role[]) AS sees
    FROM public.stores st WHERE (_store IS NULL OR st.id=_store) AND private.v1_store_active(st.id)),
  w AS (
    SELECT e.id, e.store_id, 0 AS ord FROM public.employees e
    UNION ALL SELECT l.employee_id, l.store_id, 1 FROM public.employee_store_links l),
  x AS (
    SELECT DISTINCT ON (e.id) e.id, e.full_name, w.store_id, coalesce(e.user_id=auth.uid(), false) AS own
    FROM w JOIN s ON s.id=w.store_id JOIN public.employees e ON e.id=w.id
    WHERE s.sees OR e.user_id=auth.uid() ORDER BY e.id, w.ord, w.store_id)
  SELECT x.id, x.full_name, x.store_id, x.own FROM x ORDER BY x.full_name, x.id LIMIT 501
$function$;
COMMIT;
