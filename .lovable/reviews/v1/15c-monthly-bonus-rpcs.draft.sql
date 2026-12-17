-- V1 DRAFT 15c — KPI & THƯỞNG THÁNG: functions (part B of 15). Order: 15 → 15b → 15c.
-- Functions only: no table or policy changes. All reads/writes of the new tables go through these
-- SECURITY DEFINER RPCs, which re-check store roles with the existing helpers.
--  * Settings: Owner only.  * Hours, probation, sheet preparation: Quản lý / OP / Partner / Owner
--    of that store.  * Shift roster, revenue, task results: Trưởng ca and above.
--  * Approve: Owner, or an OP with delegated approval (v1_can_approve); nobody but the Owner
--    approves a sheet they prepared.  * Approved sheet is locked; only the Owner reopens, with a
--    reason.  * Nhân viên / Trưởng ca see only their own line.
-- Formula = src/lib/bonus.ts (same rounding); the Owner's worked example is checked in SQL too.
BEGIN;
DO $$ BEGIN
  IF to_regclass('public.checklist_task_results') IS NULL THEN RAISE EXCEPTION '15b is required before 15c'; END IF;
END $$;

-- ───────────── helpers ─────────────
CREATE FUNCTION private.v1_bonus_settings(_store uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT to_jsonb(b) - 'id' - 'updated_by' - 'updated_at'
  FROM public.bonus_settings b WHERE b.store_id = _store OR b.store_id IS NULL
  ORDER BY b.store_id NULLS LAST LIMIT 1
$$;

CREATE FUNCTION private.v1_kpi_coef(_score numeric, _bands jsonb) RETURNS numeric
LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT coalesce((SELECT least(1, greatest(0, (b->>'coef')::numeric)) FROM jsonb_array_elements(_bands) b
                   WHERE floor(_score) >= (b->>'min')::numeric ORDER BY (b->>'min')::numeric DESC LIMIT 1), 0)
$$;

-- fund × hours / total hours of everyone × coef, rounded per person; trimmed if over the fund,
-- topped up only when the whole fund is owed. _rows: [{id, hours, coef, eligible}].
-- Returns {"<id>": amount, ...}.
CREATE FUNCTION private.v1_split_fund(_fund numeric, _rows jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  WITH r AS (
    SELECT x->>'id' AS id, greatest(0, coalesce((x->>'hours')::numeric, 0)) AS hours,
           least(1, greatest(0, coalesce((x->>'coef')::numeric, 0))) AS coef,
           coalesce((x->>'eligible')::boolean, false) AS eligible
    FROM jsonb_array_elements(coalesce(_rows, '[]'::jsonb)) x),
  t AS (SELECT sum(hours) AS total FROM r),
  e AS (SELECT r.id, CASE WHEN t.total > 0 AND r.eligible AND r.hours > 0 AND _fund > 0
                     THEN _fund * r.hours * r.coef / t.total ELSE 0 END AS exact FROM r, t),
  a AS (SELECT id, exact, round(exact) AS amt FROM e),
  s AS (SELECT sum(exact) AS ex, sum(amt) AS rd FROM a),
  c AS (SELECT CASE WHEN abs(ex - _fund) < 0.000001 THEN _fund ELSE least(_fund, rd) END AS cap, rd FROM s),
  d AS (SELECT (rd - cap)::int AS diff FROM c),
  o AS (SELECT a.*, row_number() OVER (ORDER BY CASE WHEN d.diff > 0 THEN a.amt - a.exact ELSE a.exact - a.amt END DESC, a.id) AS rk, d.diff
        FROM a, d WHERE a.exact > 0)
  SELECT coalesce(jsonb_object_agg(a.id, a.amt - CASE WHEN o.rk IS NOT NULL AND o.rk <= abs(o.diff) THEN sign(o.diff) ELSE 0 END), '{}'::jsonb)
  FROM a LEFT JOIN o ON o.id = a.id
$$;

-- The whole month for one store, computed from live data (nothing saved).
CREATE FUNCTION private.v1_bonus_compute(_store uuid, _month text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  cfg jsonb := private.v1_bonus_settings(_store);
  d0 date := to_date(_month || '-01', 'YYYY-MM-DD');
  d1 date := (to_date(_month || '-01', 'YYYY-MM-DD') + interval '1 month')::date;
  k public.revenue_kpis%ROWTYPE;
  target numeric; actual numeric; reached boolean;
  people jsonb; perf jsonb; rev jsonb; att jsonb; shifts jsonb;
  rev_fund numeric; total_hours numeric;
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE store_id=_store AND month=_month;
  target := CASE WHEN k.id IS NOT NULL AND k.target_status='approved' THEN k.target_revenue ELSE (cfg->>'revenue_target')::numeric END;
  actual := k.actual_revenue;
  reached := actual IS NOT NULL AND actual >= target;
  rev_fund := CASE WHEN reached THEN (cfg->>'revenue_fund')::numeric ELSE 0 END;

  -- Pool members: Trưởng ca / Nhân viên of this store (rank < Quản lý), active or with hours.
  WITH emp AS (
    SELECT e.id, e.full_name, e.employee_code, e.position, e.date_of_birth,
      CASE WHEN e.is_probation THEN 'probation' ELSE e.employment_type::text END AS kind,
      coalesce(ts.hours, 0) AS hours, coalesce(ts.ot_hours, 0) AS ot_hours,
      coalesce(ts.late_count, 0) AS late_count, coalesce(ts.late_minutes, 0) AS late_minutes,
      coalesce(ts.unexcused_absences, 0) AS absences, coalesce(ts.abandoned_shifts, 0) AS abandoned,
      coalesce(ts.approved_leave_days, 0) AS leave_days, ts.id IS NOT NULL AS has_hours
    FROM public.employees e
    LEFT JOIN public.monthly_timesheets ts ON ts.employee_id=e.id AND ts.store_id=_store AND ts.month=_month
    WHERE e.store_id=_store AND private.v1_employee_rank(e.id) < 30 AND (e.status='active' OR ts.id IS NOT NULL)),
  runs AS (
    SELECT r.id, r.run_date, r.shift, r.status, r.template_snapshot, coalesce(sd.staff_ids, '{}') AS staff_ids, sd.shift_revenue
    FROM public.checklist_shift_runs r LEFT JOIN public.shift_run_details sd ON sd.run_id=r.id
    WHERE r.store_id=_store AND r.run_date >= d0 AND r.run_date < d1),
  -- One row per task per responsible person. Responsible = assigned person, else everyone on the shift.
  tasks AS (
    SELECT run.id AS run_id, run.run_date, run.shift, (x->>'id')::uuid AS item_id, x->>'label' AS label,
      least(3, greatest(1, coalesce((x->>'weight')::int, 2))) AS weight,
      coalesce(tr.result, CASE WHEN q.completed THEN 'done' WHEN run.status='completed' THEN 'missed' END) AS result,
      tr.result_reason, tr.verified_by IS NOT NULL AS verified, who
    FROM runs run
    CROSS JOIN LATERAL jsonb_array_elements(run.template_snapshot->'items') x
    LEFT JOIN public.checklist_task_results tr ON tr.run_id=run.id AND tr.item_id=(x->>'id')::uuid
    LEFT JOIN public.checklist_item_responses q ON q.run_id=run.id AND q.item_id=(x->>'id')::uuid
    CROSS JOIN LATERAL unnest(CASE WHEN tr.assigned_to IS NOT NULL THEN ARRAY[tr.assigned_to] ELSE run.staff_ids END) who),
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
  people := coalesce(people, '[]'::jsonb);
  SELECT coalesce(sum((p->>'hours')::numeric), 0) INTO total_hours FROM jsonb_array_elements(people) p;

  perf := private.v1_split_fund((cfg->>'performance_fund')::numeric, (SELECT jsonb_agg(jsonb_build_object('id', p->>'employee_id', 'hours', p->'hours', 'coef', p->'coef', 'eligible', p->'eligible')) FROM jsonb_array_elements(people) p));
  rev := private.v1_split_fund(rev_fund, (SELECT jsonb_agg(jsonb_build_object('id', p->>'employee_id', 'hours', p->'hours', 'coef', p->'coef', 'eligible', p->'eligible')) FROM jsonb_array_elements(people) p));
  att := private.v1_split_fund((cfg->>'attendance_fund')::numeric, (SELECT jsonb_agg(jsonb_build_object('id', p->>'employee_id', 'hours', p->'hours', 'coef', p->'attendance_coef', 'eligible', p->'attendance_ok')) FROM jsonb_array_elements(people) p));

  -- Shift revenue bonus: each person on a shift that reached its target, judged alone.
  WITH runs AS (
    SELECT r.id, r.run_date, r.shift, r.status, r.template_snapshot, sd.staff_ids, sd.shift_revenue,
      CASE WHEN r.shift ILIKE '%tối%' THEN (cfg->>'shift_target_evening')::numeric ELSE (cfg->>'shift_target')::numeric END AS target
    FROM public.checklist_shift_runs r JOIN public.shift_run_details sd ON sd.run_id=r.id
    WHERE r.store_id=_store AND r.run_date >= d0 AND r.run_date < d1),
  per AS (
    SELECT run.id AS run_id, run.run_date, run.shift, run.shift_revenue, run.target, who,
      run.shift_revenue IS NOT NULL AND run.shift_revenue >= run.target AS reached,
      NOT EXISTS (
        SELECT 1 FROM jsonb_array_elements(run.template_snapshot->'items') x
        LEFT JOIN public.checklist_task_results tr ON tr.run_id=run.id AND tr.item_id=(x->>'id')::uuid
        LEFT JOIN public.checklist_item_responses q ON q.run_id=run.id AND q.item_id=(x->>'id')::uuid
        WHERE (tr.assigned_to IS NULL OR tr.assigned_to=who)
          AND coalesce(tr.result, CASE WHEN q.completed THEN 'done' ELSE 'missed' END) NOT IN ('done','exempt')) AS cl_ok,
      EXISTS (SELECT 1 FROM public.violation_records v WHERE v.employee_id=who AND v.status='approved' AND v.incident_date=run.run_date) AS violated
    FROM runs run CROSS JOIN LATERAL unnest(run.staff_ids) who)
  SELECT coalesce(jsonb_agg(jsonb_build_object('run_id', per.run_id, 'date', per.run_date, 'shift', per.shift,
      'revenue', per.shift_revenue, 'target', per.target, 'employee_id', who,
      'amount', CASE WHEN reason IS NULL THEN (cfg->>'shift_bonus')::numeric ELSE 0 END, 'reason', reason) ORDER BY per.run_date, per.shift), '[]'::jsonb)
  INTO shifts
  FROM per CROSS JOIN LATERAL (SELECT CASE
      WHEN NOT per.reached THEN 'Ca chưa đạt doanh thu'
      WHEN NOT EXISTS (SELECT 1 FROM jsonb_array_elements(people) p WHERE p->>'employee_id'=per.who::text AND p->>'kind'<>'probation') THEN 'Không thuộc diện xét thưởng'
      WHEN NOT per.cl_ok THEN 'Chưa hoàn thành checklist được giao'
      WHEN per.violated THEN 'Có vi phạm trong ca' END AS reason) rs;

  SELECT jsonb_agg(p || jsonb_build_object(
      'performance_bonus', coalesce((perf->>(p->>'employee_id'))::numeric, 0),
      'revenue_bonus', coalesce((rev->>(p->>'employee_id'))::numeric, 0),
      'attendance_bonus', coalesce((att->>(p->>'employee_id'))::numeric, 0),
      'shift_bonus', coalesce((SELECT sum((s->>'amount')::numeric) FROM jsonb_array_elements(shifts) s WHERE s->>'employee_id'=p->>'employee_id'), 0),
      'shift_awards', coalesce((SELECT jsonb_agg(s) FROM jsonb_array_elements(shifts) s WHERE s->>'employee_id'=p->>'employee_id'), '[]'::jsonb),
      'birthday_bonus', CASE WHEN (p->>'birthday')::boolean THEN 100000 ELSE 0 END) ORDER BY p->>'full_name')
  INTO people FROM jsonb_array_elements(people) p;
  people := coalesce((SELECT jsonb_agg(p || jsonb_build_object('total',
      (p->>'performance_bonus')::numeric + (p->>'revenue_bonus')::numeric + (p->>'attendance_bonus')::numeric
      + (p->>'shift_bonus')::numeric + (p->>'birthday_bonus')::numeric)) FROM jsonb_array_elements(people) p), '[]'::jsonb);

  RETURN jsonb_build_object('store_id', _store, 'month', _month, 'settings', cfg,
    'total_hours', total_hours, 'revenue_target', target, 'revenue_actual', actual, 'revenue_reached', reached,
    'revenue_fund', rev_fund, 'people', people,
    'performance_paid', (SELECT coalesce(sum((p->>'performance_bonus')::numeric), 0) FROM jsonb_array_elements(people) p),
    'revenue_paid', (SELECT coalesce(sum((p->>'revenue_bonus')::numeric), 0) FROM jsonb_array_elements(people) p),
    'attendance_paid', (SELECT coalesce(sum((p->>'attendance_bonus')::numeric), 0) FROM jsonb_array_elements(people) p),
    'shift_paid', (SELECT coalesce(sum((p->>'shift_bonus')::numeric), 0) FROM jsonb_array_elements(people) p));
END $$;

-- ───────────── settings (Owner) ─────────────
CREATE FUNCTION public.brewsip_bonus_settings(_store uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT CASE WHEN private.is_active_user() AND (_store IS NULL OR private.has_store_access(_store) OR private.is_owner())
    THEN private.v1_bonus_settings(_store) END
$$;
CREATE FUNCTION public.brewsip_bonus_settings_save(_s jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF jsonb_typeof(_s->'coef_bands') <> 'array' OR jsonb_array_length(_s->'coef_bands') NOT BETWEEN 1 AND 10
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(_s->'coef_bands') b WHERE (b->>'coef')::numeric NOT BETWEEN 0 AND 1 OR (b->>'min')::numeric NOT BETWEEN 0 AND 100) THEN
    RAISE EXCEPTION 'Thang hệ số không hợp lệ: hệ số từ 0 đến 1, điểm từ 0 đến 100';
  END IF;
  UPDATE public.bonus_settings SET
    performance_fund=round((_s->>'performance_fund')::numeric), revenue_fund=round((_s->>'revenue_fund')::numeric),
    revenue_target=round((_s->>'revenue_target')::numeric), shift_bonus=round((_s->>'shift_bonus')::numeric),
    shift_target=round((_s->>'shift_target')::numeric), shift_target_evening=round((_s->>'shift_target_evening')::numeric),
    coef_bands=_s->'coef_bands', full_time_hours=(_s->>'full_time_hours')::numeric, part_time_min_hours=(_s->>'part_time_min_hours')::numeric,
    attendance_fund=round((_s->>'attendance_fund')::numeric), attendance_late_step=(_s->>'attendance_late_step')::numeric,
    attendance_zero_on_absence=(_s->>'attendance_zero_on_absence')::boolean, updated_by=auth.uid(), updated_at=now()
  WHERE store_id IS NULL;
END $$;

-- ───────────── hours & probation (Quản lý and above) ─────────────
CREATE FUNCTION public.brewsip_timesheet_save(_store uuid, _month text, _rows jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE x jsonb;
BEGIN
  IF NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý, Partner hoặc Owner được nhập giờ làm' USING ERRCODE='42501';
  END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets WHERE store_id=_store AND month=_month AND status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa giờ làm được';
  END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(_rows) LOOP
    IF NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id::text=x->>'employee_id' AND e.store_id=_store) THEN
      RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này';
    END IF;
    INSERT INTO public.monthly_timesheets(store_id, employee_id, month, hours, ot_hours, late_count, late_minutes,
      unexcused_absences, abandoned_shifts, approved_leave_days, note, entered_by)
    VALUES (_store, (x->>'employee_id')::uuid, _month, coalesce((x->>'hours')::numeric,0), coalesce((x->>'ot_hours')::numeric,0),
      coalesce((x->>'late_count')::int,0), coalesce((x->>'late_minutes')::int,0), coalesce((x->>'unexcused_absences')::int,0),
      coalesce((x->>'abandoned_shifts')::int,0), coalesce((x->>'approved_leave_days')::numeric,0), nullif(btrim(coalesce(x->>'note','')),''), auth.uid())
    ON CONFLICT (store_id, employee_id, month) DO UPDATE SET hours=EXCLUDED.hours, ot_hours=EXCLUDED.ot_hours,
      late_count=EXCLUDED.late_count, late_minutes=EXCLUDED.late_minutes, unexcused_absences=EXCLUDED.unexcused_absences,
      abandoned_shifts=EXCLUDED.abandoned_shifts, approved_leave_days=EXCLUDED.approved_leave_days, note=EXCLUDED.note,
      entered_by=auth.uid(), updated_at=now()
    WHERE (public.monthly_timesheets.hours, public.monthly_timesheets.ot_hours, public.monthly_timesheets.late_count,
           public.monthly_timesheets.late_minutes, public.monthly_timesheets.unexcused_absences, public.monthly_timesheets.abandoned_shifts,
           public.monthly_timesheets.approved_leave_days, public.monthly_timesheets.note)
      IS DISTINCT FROM (EXCLUDED.hours, EXCLUDED.ot_hours, EXCLUDED.late_count, EXCLUDED.late_minutes, EXCLUDED.unexcused_absences,
           EXCLUDED.abandoned_shifts, EXCLUDED.approved_leave_days, EXCLUDED.note);
  END LOOP;
END $$;

CREATE FUNCTION public.brewsip_set_probation(_employee uuid, _on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE s uuid;
BEGIN
  SELECT store_id INTO s FROM public.employees WHERE id=_employee;
  IF s IS NULL OR NOT private.v1_kpi_can(s, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Không có quyền sửa nhân viên này' USING ERRCODE='42501';
  END IF;
  UPDATE public.employees SET is_probation=_on, updated_at=now() WHERE id=_employee AND is_probation IS DISTINCT FROM _on;
END $$;

-- ───────────── shift roster, revenue, task results (Trưởng ca and above) ─────────────
CREATE FUNCTION public.brewsip_run_kpi(_run uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT jsonb_build_object(
    'run_id', r.id, 'shift', r.shift, 'run_date', r.run_date,
    'can_edit', private.has_store_role(r.store_id, ARRAY['manager','shift_leader']::public.app_role[]) AND NOT EXISTS (
       SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=r.store_id AND b.month=to_char(r.run_date,'YYYY-MM') AND b.status IN ('submitted','approved')),
    'staff_ids', coalesce(sd.staff_ids, '{}'), 'shift_revenue', sd.shift_revenue,
    'target', CASE WHEN r.shift ILIKE '%tối%' THEN (private.v1_bonus_settings(r.store_id)->>'shift_target_evening')::numeric
                   ELSE (private.v1_bonus_settings(r.store_id)->>'shift_target')::numeric END,
    'staff', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id', e.id, 'full_name', e.full_name) ORDER BY e.full_name)
                       FROM public.employees e WHERE e.store_id=r.store_id AND e.status='active' AND private.v1_employee_rank(e.id) < 30), '[]'),
    'results', coalesce((SELECT jsonb_agg(jsonb_build_object('item_id', t.item_id, 'assigned_to', t.assigned_to, 'result', t.result,
                         'reason', t.result_reason, 'verified_by_name', private.v1_person_label(t.verified_by), 'verified_at', t.verified_at))
                        FROM public.checklist_task_results t WHERE t.run_id=r.id), '[]'))
  FROM public.checklist_shift_runs r LEFT JOIN public.shift_run_details sd ON sd.run_id=r.id
  WHERE r.id=_run AND private.v1_store_active(r.store_id)
    AND private.has_store_role(r.store_id, ARRAY['manager','shift_leader','staff']::public.app_role[])
$$;

CREATE FUNCTION private.v1_run_editable(_run uuid) RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE r public.checklist_shift_runs%ROWTYPE;
BEGIN
  SELECT * INTO r FROM public.checklist_shift_runs WHERE id=_run;
  IF NOT FOUND OR NOT private.v1_store_active(r.store_id) OR NOT private.has_store_role(r.store_id, ARRAY['manager','shift_leader']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Trưởng ca trở lên được ghi người làm ca, doanh thu ca và xác nhận kết quả' USING ERRCODE='42501';
  END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=r.store_id AND b.month=to_char(r.run_date,'YYYY-MM') AND b.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
  END IF;
  RETURN r.store_id;
END $$;

CREATE FUNCTION public.brewsip_shift_detail_save(_run uuid, _staff uuid[], _revenue numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE s uuid := private.v1_run_editable(_run);
BEGIN
  IF _revenue IS NOT NULL AND _revenue < 0 THEN RAISE EXCEPTION 'Doanh thu ca không hợp lệ'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(coalesce(_staff,'{}')) x WHERE NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=x AND e.store_id=s)) THEN
    RAISE EXCEPTION 'Người làm ca phải thuộc cửa hàng này';
  END IF;
  INSERT INTO public.shift_run_details(run_id, store_id, staff_ids, shift_revenue, entered_by)
  VALUES (_run, s, (SELECT coalesce(array_agg(DISTINCT x), '{}') FROM unnest(coalesce(_staff,'{}')) x), round(_revenue), auth.uid())
  ON CONFLICT (run_id) DO UPDATE SET staff_ids=EXCLUDED.staff_ids, shift_revenue=EXCLUDED.shift_revenue, entered_by=auth.uid(), updated_at=now();
END $$;

CREATE FUNCTION public.brewsip_task_result_save(_run uuid, _item uuid, _assigned uuid, _result text, _reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE s uuid := private.v1_run_editable(_run); reason text := nullif(btrim(coalesce(_reason,'')),'');
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.checklist_shift_runs r, jsonb_array_elements(r.template_snapshot->'items') x WHERE r.id=_run AND x->>'id'=_item::text) THEN
    RAISE EXCEPTION 'Công việc không có trong ca này';
  END IF;
  IF _assigned IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_assigned AND e.store_id=s) THEN
    RAISE EXCEPTION 'Người được giao phải thuộc cửa hàng này';
  END IF;
  IF _result IS NOT NULL AND _result NOT IN ('done','failed','missed','exempt') THEN RAISE EXCEPTION 'Kết quả không hợp lệ'; END IF;
  IF _result = 'exempt' AND reason IS NULL THEN RAISE EXCEPTION 'Cần lý do miễn thực hiện'; END IF;
  IF _result IS NOT NULL AND NOT private.is_owner() AND (
       EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_assigned AND e.user_id=auth.uid())
    OR (_assigned IS NULL AND EXISTS (SELECT 1 FROM public.shift_run_details d JOIN public.employees e ON e.id = ANY(d.staff_ids)
                                      WHERE d.run_id=_run AND e.user_id=auth.uid()))) THEN
    RAISE EXCEPTION 'Không tự xác nhận việc mà chính mình chịu trách nhiệm' USING ERRCODE='42501';
  END IF;
  INSERT INTO public.checklist_task_results(run_id, store_id, item_id, assigned_to, result, result_reason, verified_by, verified_at)
  VALUES (_run, s, _item, _assigned, _result, reason, CASE WHEN _result IS NOT NULL THEN auth.uid() END, CASE WHEN _result IS NOT NULL THEN now() END)
  ON CONFLICT (run_id, item_id) DO UPDATE SET assigned_to=EXCLUDED.assigned_to, result=EXCLUDED.result, result_reason=EXCLUDED.result_reason,
    verified_by=EXCLUDED.verified_by, verified_at=EXCLUDED.verified_at, updated_at=now();
END $$;

-- ───────────── monthly sheet ─────────────
-- Live preview for managers + the saved sheet (if any). Nhân viên / Trưởng ca: only their own
-- line of an APPROVED sheet (view 'self').
CREATE FUNCTION public.brewsip_bonus_month(_month text, _store uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE res jsonb := '[]'::jsonb; s record; sh public.monthly_bonus_sheets%ROWTYPE; full_view boolean; me uuid[];
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' OR NOT private.is_active_user() THEN RETURN res; END IF;
  SELECT coalesce(array_agg(e.id), '{}') INTO me FROM public.employees e WHERE e.user_id=auth.uid();
  FOR s IN SELECT st.id, st.store_name FROM public.stores st
           WHERE st.is_active AND (_store IS NULL OR st.id=_store) AND (private.is_owner() OR private.has_store_access(st.id)) ORDER BY st.store_name LOOP
    full_view := private.v1_kpi_can(s.id, ARRAY['partner','manager']::public.app_role[]);
    SELECT * INTO sh FROM public.monthly_bonus_sheets WHERE store_id=s.id AND month=_month;
    IF full_view THEN
      res := res || jsonb_build_array(jsonb_build_object('store_id', s.id, 'store_name', s.store_name, 'view', 'full',
        'can_prepare', true, 'can_approve', private.v1_can_approve(s.id), 'is_owner', private.is_owner(),
        'sheet', CASE WHEN sh.id IS NULL THEN NULL ELSE (to_jsonb(sh) - 'settings_snapshot') || jsonb_build_object(
          'prepared_by_name', private.v1_person_label(sh.prepared_by), 'decided_by_name', private.v1_person_label(sh.decided_by),
          'reopened_by_name', private.v1_person_label(sh.reopened_by), 'self_prepared', sh.prepared_by = auth.uid(),
          'lines', (SELECT coalesce(jsonb_agg(l.detail ORDER BY l.employee_name), '[]') FROM public.monthly_bonus_lines l WHERE l.sheet_id=sh.id),
          'settings', sh.settings_snapshot) END,
        'live', CASE WHEN sh.id IS NULL OR sh.status IN ('draft','changes_requested') THEN private.v1_bonus_compute(s.id, _month) END));
    ELSE
      res := res || jsonb_build_array(jsonb_build_object('store_id', s.id, 'store_name', s.store_name, 'view', 'self',
        'can_prepare', false, 'can_approve', false,
        'sheet', CASE WHEN sh.id IS NOT NULL AND sh.status='approved' THEN jsonb_build_object('id', sh.id, 'status', sh.status,
          'decided_at', sh.decided_at, 'settings', sh.settings_snapshot,
          'lines', (SELECT coalesce(jsonb_agg(l.detail), '[]') FROM public.monthly_bonus_lines l WHERE l.sheet_id=sh.id AND l.employee_id = ANY(me))) END,
        'live', NULL));
    END IF;
  END LOOP;
  RETURN res;
END $$;

-- Freeze the live computation into the sheet (draft) or send it for approval.
CREATE FUNCTION public.brewsip_bonus_sheet_save(_store uuid, _month text, _submit boolean) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE c jsonb; sh public.monthly_bonus_sheets%ROWTYPE; p jsonb; own boolean := private.is_owner();
BEGIN
  IF NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý, Partner hoặc Owner được lập bảng thưởng' USING ERRCODE='42501';
  END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  SELECT * INTO sh FROM public.monthly_bonus_sheets WHERE store_id=_store AND month=_month FOR UPDATE;
  IF FOUND AND sh.status IN ('submitted','approved') THEN RAISE EXCEPTION 'Bảng thưởng đã gửi duyệt hoặc đã chốt'; END IF;
  c := private.v1_bonus_compute(_store, _month);
  IF _submit AND jsonb_array_length(c->'people') = 0 THEN RAISE EXCEPTION 'Chưa có nhân viên nào trong bảng thưởng'; END IF;
  IF sh.id IS NULL THEN
    INSERT INTO public.monthly_bonus_sheets(store_id, month, settings_snapshot) VALUES (_store, _month, c->'settings') RETURNING * INTO sh;
  END IF;
  DELETE FROM public.monthly_bonus_lines WHERE sheet_id=sh.id;
  UPDATE public.monthly_bonus_sheets SET status=CASE WHEN _submit THEN 'submitted' ELSE 'draft' END,
    settings_snapshot=c->'settings', total_hours=(c->>'total_hours')::numeric, revenue_actual=(c->>'revenue_actual')::numeric,
    revenue_reached=(c->>'revenue_reached')::boolean, performance_paid=(c->>'performance_paid')::numeric,
    revenue_paid=(c->>'revenue_paid')::numeric, shift_paid=(c->>'shift_paid')::numeric, attendance_paid=(c->>'attendance_paid')::numeric,
    prepared_by=auth.uid(), prepared_at=now(), decided_by=NULL, decided_at=NULL, decided_role=NULL, decision_note=NULL, updated_at=now()
  WHERE id=sh.id;
  FOR p IN SELECT * FROM jsonb_array_elements(c->'people') LOOP
    INSERT INTO public.monthly_bonus_lines(sheet_id, employee_id, employee_name, kind, hours, ot_hours, tasks_assigned, tasks_done,
      checklist_score, violation_count, violation_points, kpi_score, coef, eligible, ineligible_reason, attendance_ok,
      performance_bonus, revenue_bonus, shift_bonus, attendance_bonus, birthday_bonus, total, detail)
    VALUES (sh.id, (p->>'employee_id')::uuid, p->>'full_name', p->>'kind', (p->>'hours')::numeric, (p->>'ot_hours')::numeric,
      (p->>'tasks_assigned')::numeric, (p->>'tasks_done')::numeric, (p->>'checklist_score')::numeric, (p->>'violation_count')::int,
      (p->>'violation_points')::int, (p->>'kpi_score')::numeric, (p->>'coef')::numeric, (p->>'eligible')::boolean, p->>'ineligible_reason',
      (p->>'attendance_ok')::boolean, (p->>'performance_bonus')::numeric, (p->>'revenue_bonus')::numeric, (p->>'shift_bonus')::numeric,
      (p->>'attendance_bonus')::numeric, (p->>'birthday_bonus')::numeric, (p->>'total')::numeric, p);
  END LOOP;
  -- Shift bonus history by day, shift, store and person (replaced while the sheet is open).
  DELETE FROM public.shift_bonus_awards a USING public.checklist_shift_runs r
    WHERE a.run_id=r.id AND r.store_id=_store AND to_char(r.run_date,'YYYY-MM')=_month;
  INSERT INTO public.shift_bonus_awards(run_id, store_id, employee_id, run_date, shift, amount, eligible, reason)
  SELECT (s->>'run_id')::uuid, _store, (s->>'employee_id')::uuid, (s->>'date')::date, s->>'shift', (s->>'amount')::numeric,
    (s->>'reason') IS NULL, s->>'reason'
  FROM jsonb_array_elements(c->'people') pp, jsonb_array_elements(pp->'shift_awards') s;
  RETURN sh.id;
END $$;

CREATE FUNCTION public.brewsip_bonus_sheet_decide(_id uuid, _action text, _note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE sh public.monthly_bonus_sheets%ROWTYPE; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  SELECT * INTO sh FROM public.monthly_bonus_sheets WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_approve(sh.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc người được ủy quyền được duyệt bảng thưởng' USING ERRCODE='42501'; END IF;
  IF sh.status<>'submitted' THEN RAISE EXCEPTION 'Bảng thưởng không còn chờ duyệt'; END IF;
  IF sh.prepared_by=auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt bảng thưởng do chính mình lập'; END IF;
  IF _action NOT IN ('approve','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  IF _action<>'approve' AND note IS NULL THEN RAISE EXCEPTION 'Cần lý do khi yêu cầu chỉnh sửa'; END IF;
  UPDATE public.monthly_bonus_sheets SET status=CASE WHEN _action='approve' THEN 'approved' ELSE 'changes_requested' END,
    decided_by=auth.uid(), decided_at=now(), decided_role=CASE WHEN private.is_owner() THEN 'owner' ELSE 'operating_partner' END,
    decision_note=note, updated_at=now()
  WHERE id=_id;
END $$;

CREATE FUNCTION public.brewsip_bonus_sheet_reopen(_id uuid, _reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE reason text := nullif(btrim(coalesce(_reason,'')),'');
BEGIN
  PERFORM private.v1_require_owner();
  IF reason IS NULL THEN RAISE EXCEPTION 'Cần lý do mở lại bảng thưởng đã chốt'; END IF;
  UPDATE public.monthly_bonus_sheets SET status='changes_requested', reopened_by=auth.uid(), reopened_at=now(),
    reopen_reason=reason, updated_at=now() WHERE id=_id AND status='approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Bảng thưởng chưa chốt'; END IF;
END $$;

-- Violation rules: Owner marks a rule as "loại khỏi xét thưởng".
CREATE FUNCTION public.brewsip_rule_set_disqualifies(_rule uuid, _on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.violation_rules SET disqualifies_bonus=_on, updated_at=now() WHERE id=_rule;
END $$;

CREATE FUNCTION public.brewsip_bonus_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 15 $$;

REVOKE ALL ON FUNCTION private.v1_bonus_settings(uuid), private.v1_kpi_coef(numeric,jsonb), private.v1_split_fund(numeric,jsonb),
  private.v1_bonus_compute(uuid,text), private.v1_run_editable(uuid) FROM PUBLIC, anon, authenticated, service_role;
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['brewsip_bonus_settings(uuid)','brewsip_bonus_settings_save(jsonb)','brewsip_timesheet_save(uuid,text,jsonb)',
    'brewsip_set_probation(uuid,boolean)','brewsip_run_kpi(uuid)','brewsip_shift_detail_save(uuid,uuid[],numeric)',
    'brewsip_task_result_save(uuid,uuid,uuid,text,text)','brewsip_bonus_month(text,uuid)','brewsip_bonus_sheet_save(uuid,text,boolean)',
    'brewsip_bonus_sheet_decide(uuid,text,text)','brewsip_bonus_sheet_reopen(uuid,text)','brewsip_rule_set_disqualifies(uuid,boolean)',
    'brewsip_bonus_contract()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, service_role', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $$;
COMMIT;
