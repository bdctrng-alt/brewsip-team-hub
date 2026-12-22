-- Rollback of 56: puts the function bodies of 55 back and removes what 56 added. No staff data is touched.
BEGIN;
DROP TRIGGER IF EXISTS trg_audit_raise_settings_first ON public.raise_settings;
CREATE OR REPLACE FUNCTION private.v1_bonus_compute(_store uuid, _month text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
      AND (private.v1_works_at(e.id, _store) OR ts.id IS NOT NULL)),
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
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_my_kpi_month(_month text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE me public.employees; s record; c jsonb; p jsonb; out jsonb := '[]'::jsonb;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' OR NOT private.is_active_user() THEN RETURN out; END IF;
  SELECT * INTO me FROM public.employees WHERE user_id = auth.uid() LIMIT 1;
  IF me.id IS NULL THEN RETURN out; END IF;
  FOR s IN SELECT st.id, st.store_name FROM public.stores st
           WHERE private.v1_store_active(st.id) AND (st.id = me.store_id OR private.v1_works_at(me.id, st.id))
           ORDER BY (st.id = me.store_id) DESC, st.store_name LOOP
    c := private.v1_bonus_compute(s.id, _month);
    SELECT x INTO p FROM jsonb_array_elements(coalesce(c->'people', '[]'::jsonb)) x WHERE x->>'employee_id' = me.id::text LIMIT 1;
    IF p IS NULL THEN CONTINUE; END IF;
    out := out || jsonb_build_object(
      'store_id', s.id, 'store_name', s.store_name, 'month', _month,
      'kpi_score', p->'kpi_score', 'checklist_score', p->'checklist_score',
      'tasks_done', p->'tasks_done', 'tasks_assigned', p->'tasks_assigned',
      'violation_points', p->'violation_points', 'violations', coalesce(p->'violations', '[]'::jsonb),
      'coef', p->'coef', 'coef_bands', c->'settings'->'coef_bands',
      'late_count', p->'late_count', 'eligible', p->'eligible', 'ineligible_reason', p->'ineligible_reason');
  END LOOP;
  RETURN out;
END $function$;

CREATE OR REPLACE FUNCTION private.v1_raise_months(_store uuid, _employee uuid)
 RETURNS TABLE(employee_id uuid, months jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH m AS MATERIALIZED (
    SELECT g.n, d.d0, (d.d0 + interval '1 month')::date AS d1, to_char(d.d0, 'YYYY-MM') AS month
    FROM generate_series(0, 6) AS g(n)
    CROSS JOIN LATERAL (SELECT (date_trunc('month', private.v1_now_vn())::date - make_interval(months => g.n))::date AS d0) d
  ), ppl AS (
    SELECT e.id FROM public.employees e
    WHERE e.store_id=_store AND e.status='active' AND (_employee IS NULL OR e.id=_employee)
  ), score AS MATERIALIZED (
    SELECT m.month, (p->>'employee_id')::uuid AS eid, (p->>'kpi_score')::numeric AS kpi
    FROM m CROSS JOIN LATERAL jsonb_array_elements(CASE
      WHEN EXISTS (SELECT 1 FROM public.checklist_shift_runs r WHERE r.store_id=_store AND r.run_date >= m.d0 AND r.run_date < m.d1)
      THEN private.v1_bonus_compute(_store, m.month)->'people' ELSE '[]'::jsonb END) p
    WHERE (p->>'weight_assigned')::numeric > 0
  ), ts AS (
    SELECT t.employee_id AS eid, t.store_id, t.month, t.hours FROM public.monthly_timesheets t
    WHERE t.employee_id IN (SELECT ppl.id FROM ppl) AND t.month IN (SELECT m.month FROM m)
  ), qr AS (
    SELECT r.employee_id AS eid, r.store_id, to_char(r.work_date, 'YYYY-MM') AS month,
      sum(private.v1_att_minutes(r)) / 60.0 AS hours
    FROM public.attendance_records r
    WHERE r.employee_id IN (SELECT ppl.id FROM ppl) AND r.check_in_at IS NOT NULL
      AND r.work_date >= (SELECT min(m.d0) FROM m)
    GROUP BY 1, 2, 3
  ), hrs AS (
    -- Saved "Nhập giờ làm" wins over QR for that store and month, as in Bảng lương.
    SELECT z.eid, z.month, sum(z.hours) AS hours FROM (
      SELECT ts.eid, ts.month, ts.hours FROM ts
      UNION ALL
      SELECT qr.eid, qr.month, qr.hours FROM qr
      WHERE NOT EXISTS (SELECT 1 FROM ts WHERE ts.eid=qr.eid AND ts.store_id=qr.store_id AND ts.month=qr.month)) z
    GROUP BY 1, 2
  )
  SELECT ppl.id, jsonb_agg(jsonb_build_object('month', m.month, 'done', m.n > 0, 'kpi', s.kpi,
      'hours', round(coalesce(h.hours, 0), 1),
      'violations', (SELECT count(*) FROM public.violation_records v WHERE v.employee_id=ppl.id AND v.status='approved'
                       AND v.incident_date >= m.d0 AND v.incident_date < m.d1)) ORDER BY m.n)
  FROM ppl CROSS JOIN m
  LEFT JOIN score s ON s.eid=ppl.id AND s.month=m.month
  LEFT JOIN hrs h ON h.eid=ppl.id AND h.month=m.month
  GROUP BY ppl.id
$function$;

CREATE OR REPLACE FUNCTION private.v1_guard_history()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE m public.training_materials; t public.checklist_templates; r public.checklist_shift_runs; item jsonb; v uuid;
BEGIN
 PERFORM private.assert_active_writer(TG_TABLE_NAME,TG_OP);
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Feature write requires verified caller'; END IF;
 IF TG_OP='UPDATE' AND (NEW.id IS DISTINCT FROM OLD.id OR NEW.created_at IS DISTINCT FROM OLD.created_at OR NEW.created_by IS DISTINCT FROM OLD.created_by) THEN RAISE EXCEPTION 'Historical identity immutable'; END IF;
 IF TG_TABLE_NAME='training_completions' THEN
  IF TG_OP<>'INSERT' THEN RAISE EXCEPTION 'Completion append-only'; END IF;
  SELECT * INTO STRICT m FROM public.training_materials WHERE id=NEW.material_id AND store_id=NEW.store_id FOR SHARE;
  IF m.status<>'published' OR NEW.material_revision<>m.revision OR NEW.user_id<>auth.uid() OR NOT private.v1_store_active(m.store_id) OR NOT private.has_store_role(m.store_id,m.target_roles) THEN RAISE EXCEPTION 'Training acknowledgment denied or stale'; END IF;
  SELECT id INTO STRICT v FROM public.training_material_versions WHERE material_id=m.id AND revision=m.revision;
  NEW.material_version_id:=v; NEW.material_snapshot:=to_jsonb(m); NEW.completed_at:=now(); NEW.created_by:=auth.uid(); NEW.created_at:=now();
 ELSIF TG_TABLE_NAME='checklist_shift_runs' THEN
  IF TG_OP='INSERT' THEN
   SELECT * INTO STRICT t FROM public.checklist_templates WHERE id=NEW.template_id AND store_id=NEW.store_id FOR UPDATE;
   IF NOT t.is_active THEN RAISE EXCEPTION 'Inactive template'; END IF;
   SELECT id INTO STRICT v FROM public.checklist_template_versions WHERE template_id=t.id AND version=t.version;
   NEW.template_version_id:=v; NEW.kind:=t.kind; NEW.template_snapshot:=jsonb_set(to_jsonb(t), '{items}', coalesce((
     SELECT jsonb_agg(x ORDER BY o) FROM jsonb_array_elements(t.items) WITH ORDINALITY AS i(x, o)
     WHERE NOT (x ? 'weekdays') OR jsonb_array_length(x->'weekdays') = 0
        OR (x->'weekdays') @> to_jsonb(extract(isodow FROM NEW.run_date)::int)), '[]'::jsonb)); NEW.created_by:=auth.uid(); NEW.created_at:=now(); NEW.status:='open'; NEW.completed_at:=NULL;
  ELSE
   IF OLD.status='completed' OR (to_jsonb(NEW)-'status'-'completed_at'-'updated_at'-'busy'-'note') IS DISTINCT FROM (to_jsonb(OLD)-'status'-'completed_at'-'updated_at'-'busy'-'note') THEN RAISE EXCEPTION 'Run history immutable'; END IF;
   IF NEW.status='completed' THEN
    IF NOT private.has_store_role(OLD.store_id, ARRAY['manager','shift_leader']::public.app_role[]) THEN RAISE EXCEPTION 'Chỉ Trưởng ca hoặc Quản lý được xác nhận hoàn thành và đóng ca'; END IF;
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(OLD.template_snapshot->'items') x WHERE (x->>'required')::boolean AND NOT EXISTS(SELECT 1 FROM public.checklist_item_responses q WHERE q.run_id=OLD.id AND q.item_id=(x->>'id')::uuid AND q.completed AND (NOT (x->>'evidence_required')::boolean OR cardinality(q.evidence_paths)>0))) THEN RAISE EXCEPTION 'Mandatory items incomplete'; END IF;
    NEW.completed_at:=now();
   ELSE NEW.completed_at:=NULL; END IF;
  END IF;
 ELSE
  SELECT * INTO STRICT r FROM public.checklist_shift_runs WHERE id=NEW.run_id AND store_id=NEW.store_id FOR UPDATE;
  IF r.status<>'open' THEN RAISE EXCEPTION 'Completed run immutable'; END IF;
  IF TG_OP='UPDATE' AND (NEW.run_id IS DISTINCT FROM OLD.run_id OR NEW.store_id IS DISTINCT FROM OLD.store_id OR NEW.item_id IS DISTINCT FROM OLD.item_id) THEN RAISE EXCEPTION 'Response identity immutable'; END IF;
  SELECT x INTO item FROM jsonb_array_elements(r.template_snapshot->'items') x WHERE x->>'id'=NEW.item_id::text;
  IF item IS NULL THEN RAISE EXCEPTION 'Item not in run snapshot'; END IF;
  IF NEW.completed AND (item->>'evidence_required')::boolean AND cardinality(NEW.evidence_paths)=0 THEN RAISE EXCEPTION 'Evidence required'; END IF;
  IF EXISTS(SELECT 1 FROM unnest(NEW.evidence_paths) p WHERE p !~ ('^'||r.store_id::text||'/runs/'||r.id::text||'/[a-f0-9-]{36}\.(jpg|png|webp)$') OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='brewsip-checklists' AND o.name=p)) THEN RAISE EXCEPTION 'Invalid evidence object'; END IF;
  IF TG_OP='INSERT' THEN NEW.created_by:=auth.uid(); NEW.created_at:=now(); END IF;
  NEW.performed_by:=auth.uid(); NEW.performed_at:=now();
 END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION private.guard_employee_identity()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF private.v1_login_grant_ok(TG_TABLE_NAME, TG_OP, CASE WHEN TG_OP<>'INSERT' THEN to_jsonb(OLD) END, to_jsonb(NEW)) THEN RETURN NEW; END IF; -- 21 phone login
  IF private.is_auth_lifecycle('employees', TG_OP) THEN
    IF NEW.user_id IS NOT NULL
       OR (to_jsonb(NEW) - 'user_id' - 'updated_at') <> (to_jsonb(OLD) - 'user_id' - 'updated_at') THEN
      RAISE EXCEPTION 'Auth backend chỉ được gỡ liên kết login khi xóa tài khoản';
    END IF;
    RETURN NEW;
  END IF;
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  -- Không xóa hồ sơ qua tài khoản ứng dụng. Nghỉ việc dùng status='resigned';
  -- giữ nhân sự, lương, biên bản và audit để truy vết. FK RESTRICT vẫn bảo vệ admin.
  IF TG_OP='DELETE' THEN
    IF auth.uid() IS NOT NULL THEN
      RAISE EXCEPTION 'Không xóa hồ sơ nhân sự; cập nhật trạng thái resigned';
    END IF;
    RETURN OLD;
  END IF;
  IF auth.uid() IS NOT NULL AND NOT private.is_owner() THEN
    IF TG_OP='INSERT' AND NEW.user_id IS NOT NULL THEN
      RAISE EXCEPTION 'Chỉ Owner được liên kết tài khoản nhân viên';
    ELSIF TG_OP='UPDATE' AND (NEW.user_id IS DISTINCT FROM OLD.user_id
      OR NEW.store_id IS DISTINCT FROM OLD.store_id) THEN
      RAISE EXCEPTION 'Chỉ Owner được đổi liên kết tài khoản hoặc cửa hàng';
    END IF;
  END IF;
  RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_password_changed()
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  UPDATE auth.users SET raw_app_meta_data = raw_app_meta_data - 'must_change_password', updated_at=now()
   WHERE id=auth.uid() AND raw_app_meta_data ? 'must_change_password';
$function$;

CREATE OR REPLACE FUNCTION public.brewsip_reset_login_password(_employee uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e public.employees; u auth.users; pw text := private.v1_temp_password();
BEGIN
  IF NOT private.v1_can_manage_login(_employee) THEN
    RAISE EXCEPTION 'Bạn không có quyền đặt lại mật khẩu cho nhân viên này.' USING ERRCODE='P0001';
  END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee;
  SELECT * INTO u FROM auth.users WHERE id=e.user_id FOR UPDATE;
  IF u.id IS NULL THEN RAISE EXCEPTION 'Nhân viên này chưa có tài khoản đăng nhập.' USING ERRCODE='P0001'; END IF;
  UPDATE auth.users SET encrypted_password=extensions.crypt(pw, extensions.gen_salt('bf')),
    raw_app_meta_data=coalesce(raw_app_meta_data,'{}'::jsonb) || jsonb_build_object('must_change_password',true),
    recovery_token='', updated_at=now()
   WHERE id=u.id;
  DELETE FROM auth.refresh_tokens WHERE user_id=u.id::text;
  DELETE FROM auth.sessions WHERE user_id=u.id;
  PERFORM private.v1_admin_audit('login_password_reset','employees',e.id,jsonb_build_object('user',u.id),NULL);
  RETURN jsonb_build_object(
    'login', CASE WHEN u.email LIKE '%@sdt.brewsip.invalid' THEN split_part(u.email,'@',1) ELSE u.email::text END,
    'temp_password', pw);
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_create_phone_login(_employee uuid, _role app_role)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e public.employees; p text; mail text; pw text := private.v1_temp_password(); uid uuid := gen_random_uuid();
BEGIN
  IF NOT private.v1_can_manage_login(_employee) THEN
    RAISE EXCEPTION 'Bạn không có quyền tạo tài khoản cho nhân viên này.' USING ERRCODE='P0001';
  END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF e.user_id IS NOT NULL THEN RAISE EXCEPTION 'Nhân viên này đã có tài khoản. Dùng "Đặt lại mật khẩu" nếu quên.' USING ERRCODE='P0001'; END IF;
  IF e.status <> 'active' THEN RAISE EXCEPTION 'Chỉ tạo tài khoản cho nhân viên đang làm.' USING ERRCODE='P0001'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.stores WHERE id=e.store_id AND is_active) THEN RAISE EXCEPTION 'Cửa hàng đã ngừng hoạt động.' USING ERRCODE='P0001'; END IF;
  IF _role = 'owner' THEN RAISE EXCEPTION 'Không tạo tài khoản Chủ thương hiệu ở đây.' USING ERRCODE='P0001'; END IF;
  IF NOT private.is_owner() AND private.v1_role_rank(_role::text) >= private.v1_my_rank(e.store_id) THEN
    RAISE EXCEPTION 'Chỉ được tạo tài khoản có vai trò thấp hơn vai trò của bạn.' USING ERRCODE='P0001';
  END IF;
  p := private.v1_login_phone(e.phone);
  IF p IS NULL THEN RAISE EXCEPTION 'Số điện thoại trong hồ sơ chưa đúng (cần 10 số, ví dụ 0912345678). Sửa hồ sơ trước.' USING ERRCODE='P0001'; END IF;
  mail := private.v1_phone_email(p);
  IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email)=mail) THEN
    RAISE EXCEPTION 'Số điện thoại % đã được dùng cho một tài khoản khác.', p USING ERRCODE='P0001';
  END IF;

  INSERT INTO auth.users(instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, recovery_token, email_change_token_new, email_change, email_change_token_current,
    phone_change, phone_change_token, reauthentication_token)
  VALUES ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', mail,
    extensions.crypt(pw, extensions.gen_salt('bf')), now(),
    jsonb_build_object('provider','email','providers',jsonb_build_array('email'),'must_change_password',true,'login_phone',p),
    jsonb_build_object('full_name', e.full_name), now(), now(), '', '', '', '', '', '', '', '');
  INSERT INTO auth.identities(id, user_id, provider, provider_id, identity_data, created_at, updated_at, last_sign_in_at)
  VALUES (gen_random_uuid(), uid, 'email', uid::text,
    jsonb_build_object('sub', uid::text, 'email', mail, 'email_verified', true), now(), now(), NULL);

  UPDATE public.profiles SET full_name=e.full_name, phone=p WHERE id=uid;
  PERFORM set_config('brewsip.login_grant', uid::text, true);
  UPDATE public.employees SET user_id=uid WHERE id=e.id;
  INSERT INTO public.user_store_access(user_id, store_id, role, can_view_compensation)
  VALUES (uid, e.store_id, _role, false) ON CONFLICT (user_id, store_id) DO NOTHING;
  PERFORM set_config('brewsip.login_grant', '', true);
  PERFORM private.v1_admin_audit('phone_login_created','employees',e.id,
    jsonb_build_object('user',uid,'login',p,'role',_role,'store',e.store_id),NULL);
  RETURN jsonb_build_object('login', p, 'temp_password', pw, 'user_id', uid);
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_run_kpi(_run uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
$function$;

CREATE OR REPLACE FUNCTION public.brewsip_task_result_save(_run uuid, _item uuid, _assigned uuid, _result text, _reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_shift_detail_save(_run uuid, _staff uuid[], _revenue numeric)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s uuid := private.v1_run_editable(_run);
BEGIN
  IF _revenue IS NOT NULL AND _revenue < 0 THEN RAISE EXCEPTION 'Doanh thu ca không hợp lệ'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(coalesce(_staff,'{}')) x WHERE NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=x AND e.store_id=s)) THEN
    RAISE EXCEPTION 'Người làm ca phải thuộc cửa hàng này';
  END IF;
  INSERT INTO public.shift_run_details(run_id, store_id, staff_ids, shift_revenue, entered_by)
  VALUES (_run, s, (SELECT coalesce(array_agg(DISTINCT x), '{}') FROM unnest(coalesce(_staff,'{}')) x), round(_revenue), auth.uid())
  ON CONFLICT (run_id) DO UPDATE SET staff_ids=EXCLUDED.staff_ids, shift_revenue=EXCLUDED.shift_revenue, entered_by=auth.uid(), updated_at=now();
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_reportable_employees(_store uuid)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT e.id FROM public.employees e
  WHERE e.store_id=_store AND e.status='active'
    AND private.has_store_role(_store, ARRAY['manager','shift_leader']::public.app_role[])
    AND private.v1_employee_rank(e.id) <= private.v1_my_rank(_store) $function$;

CREATE OR REPLACE FUNCTION private.v1_guard_violation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.violation_rules%ROWTYPE;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Violation history cannot be deleted'; END IF;
 IF NOT private.v1_store_active(NEW.store_id) THEN RAISE EXCEPTION 'Inactive store or account'; END IF;
 -- 55: points of a month whose bonus sheet is submitted or closed no longer change.
 IF ((TG_OP='INSERT' AND NEW.status='approved') OR (TG_OP='UPDATE' AND NEW.status<>OLD.status AND 'approved' IN (NEW.status::text, OLD.status::text)))
    AND EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=NEW.store_id AND b.month=to_char(NEW.incident_date,'YYYY-MM') AND b.status IN ('submitted','approved')) THEN
  RAISE EXCEPTION 'Bảng thưởng tháng % đã gửi duyệt hoặc đã chốt nên điểm vi phạm không đổi được. Mở lại bảng thưởng trước.', to_char(NEW.incident_date,'MM/YYYY');
 END IF;
 IF TG_OP='INSERT' THEN
  IF NOT private.has_store_role(NEW.store_id,ARRAY['manager','shift_leader']::public.app_role[]) THEN RAISE EXCEPTION 'Report permission required'; END IF;
  IF private.v1_employee_rank(NEW.employee_id) > private.v1_my_rank(NEW.store_id) THEN RAISE EXCEPTION 'Cấp dưới không được lập biên bản vi phạm đối với cấp trên'; END IF;
  SELECT * INTO r FROM public.violation_rules WHERE id=NEW.violation_rule_id AND active AND (store_id IS NULL OR store_id=NEW.store_id) FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Rule is inactive or belongs to another store'; END IF;
  NEW.rule_snapshot:=jsonb_build_object('violation_code',r.violation_code,'violation_name',r.violation_name,'category',r.category,'severity',r.severity,'point_deduction',r.point_deduction);
  NEW.decision_reason:=CASE WHEN coalesce(current_setting('brewsip.late_violation', true), '') = NEW.id::text THEN NEW.decision_reason ELSE NULL END;
 ELSE
  -- SQL 37: undo of a late-check-in violation (approved -> rejected), only through brewsip_attendance_late.
  IF coalesce(current_setting('brewsip.late_violation', true), '') = OLD.id::text THEN
   IF NOT (OLD.status='approved' AND NEW.status='rejected') OR NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot
      OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date
      OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls
      OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN
    RAISE EXCEPTION 'Invalid late-violation undo';
   END IF;
   RETURN NEW;
  END IF;
  -- SQL 42: explanation on an approved record, only through brewsip_explain_violation.
  IF coalesce(current_setting('brewsip.violation_explain', true), '') = OLD.id::text THEN
   IF NOT private.is_own_employee(OLD.employee_id) OR OLD.status::text NOT IN ('pending','approved')
      OR NEW.status<>OLD.status OR NEW.decision_reason IS DISTINCT FROM OLD.decision_reason
      OR NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot OR NEW.violation_rule_id<>OLD.violation_rule_id
      OR NEW.incident_date<>OLD.incident_date OR NEW.description IS DISTINCT FROM OLD.description
      OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls THEN
    RAISE EXCEPTION 'Invalid explanation';
   END IF;
   RETURN NEW;
  END IF;
  -- SQL 42: "Hủy trừ điểm" (approved -> rejected), only through brewsip_violation_cancel.
  IF coalesce(current_setting('brewsip.violation_cancel', true), '') = OLD.id::text THEN
   IF NOT (OLD.status='approved' AND NEW.status='rejected') OR NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot
      OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date
      OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls
      OR NEW.employee_explanation IS DISTINCT FROM OLD.employee_explanation
      OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN
    RAISE EXCEPTION 'Invalid cancel';
   END IF;
   RETURN NEW;
  END IF;
  IF OLD.status<>'pending' THEN RAISE EXCEPTION 'Processed violation is immutable'; END IF;
  IF NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls THEN RAISE EXCEPTION 'Report facts and snapshot are immutable'; END IF;
  IF NEW.employee_explanation IS DISTINCT FROM OLD.employee_explanation AND NOT private.is_own_employee(OLD.employee_id) THEN RAISE EXCEPTION 'Only affected employee may explain'; END IF;
  IF NEW.status<>OLD.status THEN
   IF NOT (private.is_owner() OR private.v1_role_exact(OLD.store_id,ARRAY['manager']::public.app_role[]) OR private.v1_can_approve(OLD.store_id)) THEN RAISE EXCEPTION 'Cần Quản lý, Owner hoặc người được ủy quyền để duyệt biên bản'; END IF;
   IF private.is_own_employee(OLD.employee_id) AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự quyết định biên bản về chính mình'; END IF;
   IF OLD.reported_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt biên bản do chính mình lập'; END IF;
   IF NEW.status::text NOT IN ('approved','rejected') OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN RAISE EXCEPTION 'Manager permission and decision reason required'; END IF;
  ELSIF NEW.decision_reason IS DISTINCT FROM OLD.decision_reason THEN RAISE EXCEPTION 'Reason may change only with decision'; END IF;
 END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION private.v1_payroll_rows(_store uuid, _month text)
 RETURNS TABLE(employee_id uuid, employee_name text, pay_type text, hourly_rate numeric, base_salary numeric, hours numeric, ot_hours numeric, base_pay numeric, ot_pay numeric, meal_count integer, meal_pay numeric, bonus numeric, advance numeric, pay_note text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH st AS (SELECT * FROM public.payroll_settings LIMIT 1),
  d AS (SELECT to_date(_month || '-01','YYYY-MM-DD') AS d0, (to_date(_month || '-01','YYYY-MM-DD') + interval '1 month')::date - 1 AS d1),
  blk AS (
    -- Meal allowance (40): published shifts with a check-in, joined into blocks of back-to-back shifts
    -- (next start at most 15 min after the previous end). Each full meal_min_hours of a block = 1 meal.
    SELECT g.employee_id, sum(g.mins) AS mins FROM (
      SELECT s.employee_id, s.work_date, s.mins,
        sum(s.brk) OVER (PARTITION BY s.employee_id, s.work_date ORDER BY s.start_time) AS grp
      FROM (
        SELECT a.employee_id, a.work_date, a.start_time, extract(epoch FROM a.end_time - a.start_time) / 60.0 AS mins,
          CASE WHEN a.start_time <= lag(a.end_time) OVER w + interval '15 minutes' THEN 0 ELSE 1 END AS brk
        FROM public.schedule_assignments a JOIN public.schedule_weeks wk ON wk.id=a.week_id AND wk.status='published', d
        WHERE a.store_id=_store AND a.work_date BETWEEN d.d0 AND d.d1
          AND EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL)
        WINDOW w AS (PARTITION BY a.employee_id, a.work_date ORDER BY a.start_time)
      ) s
    ) g GROUP BY g.employee_id, g.work_date, g.grp
  ), meal AS (
    SELECT b.employee_id, sum(CASE WHEN (SELECT meal_min_hours FROM st) <= 0 THEN 1
      ELSE floor(b.mins / 60.0 / (SELECT meal_min_hours FROM st)) END)::int AS meals
    FROM blk b GROUP BY b.employee_id
  ),
  x AS (
    SELECT p.employee_id AS id, p.employee_name, c.*,
      coalesce(m.meals, 0) AS meals,
      coalesce((SELECT l.total FROM public.monthly_bonus_lines l JOIN public.monthly_bonus_sheets b ON b.id=l.sheet_id
        WHERE b.store_id=_store AND b.month=_month AND b.status='approved' AND l.employee_id=p.employee_id), 0) AS bonus,
      coalesce((SELECT sum(v.amount) FROM public.salary_advances v
        WHERE v.employee_id=p.employee_id AND v.store_id=_store AND v.month=_month AND v.status='approved'), 0) AS advance
    FROM private.v1_payroll_people(_store, _month) p CROSS JOIN d
    CROSS JOIN LATERAL private.v1_pay_calc(p.employee_id, _store, d.d0, d.d1) c
    LEFT JOIN meal m ON m.employee_id=p.employee_id
  )
  SELECT x.id, x.employee_name,
    CASE WHEN x.rate > 0 AND (x.salary > 0 OR x.base_earned > 0) THEN 'mixed' WHEN x.rate > 0 THEN 'hourly' WHEN x.salary > 0 OR x.base_earned > 0 THEN 'monthly' ELSE 'none' END,
    x.rate, x.salary, x.hours, x.ot_hours, x.base_earned + x.hour_pay, round(x.ot_base * (SELECT ot_multiplier FROM st)),
    x.meals, x.meals * (SELECT meal_allowance FROM st), x.bonus, x.advance, x.pay_note
  FROM x
$function$;

CREATE OR REPLACE FUNCTION public.guard_violation_record()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  uid uuid := auth.uid();
  is_mgr boolean;
  flag_explain boolean;
  flag_cancel boolean;
BEGIN
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  IF uid IS NULL THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.employees e
      WHERE e.id = NEW.employee_id AND e.store_id = NEW.store_id
    ) THEN
      RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này';
    END IF;
    -- SQL 37: "Đi muộn không phép" files an already-approved record (Owner decision 2026-12-20).
    IF coalesce(current_setting('brewsip.late_violation', true), '') = NEW.id::text THEN
      NEW.status := 'approved';
      NEW.approved_by := uid;
      NEW.approved_at := now();
      NEW.reported_by := uid;
      NEW.employee_explanation := NULL;
      RETURN NEW;
    END IF;
    NEW.status := 'pending';
    NEW.approved_by := NULL;
    NEW.approved_at := NULL;
    NEW.reported_by := uid;
    NEW.employee_explanation := NULL;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF OLD.status = 'approved' THEN
      RAISE EXCEPTION 'Không thể xóa biên bản đã duyệt';
    END IF;
    RETURN OLD;
  END IF;

  -- SQL 42: one-shot flags set only by brewsip_explain_violation / brewsip_violation_cancel.
  flag_explain := coalesce(current_setting('brewsip.violation_explain', true), '') = OLD.id::text;
  flag_cancel := coalesce(current_setting('brewsip.violation_cancel', true), '') = OLD.id::text;

  is_mgr := private.has_store_role(OLD.store_id, ARRAY['manager']::public.app_role[]
  );

  IF NOT is_mgr THEN
    IF NOT (OLD.status = 'pending' OR flag_explain OR flag_cancel)
       OR (NOT flag_cancel AND NOT private.is_own_employee(OLD.employee_id)) THEN
      RAISE EXCEPTION 'Không có quyền sửa biên bản này';
    END IF;
    IF NOT flag_cancel AND (to_jsonb(NEW) - 'employee_explanation' - 'updated_at')
       <> (to_jsonb(OLD) - 'employee_explanation' - 'updated_at') THEN
      RAISE EXCEPTION 'Nhân viên chỉ được gửi giải trình';
    END IF;
    IF flag_cancel THEN
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    END IF;
    NEW.updated_at := now();
    RETURN NEW;
  END IF;

  IF OLD.status = 'approved' AND NOT private.is_owner()
     AND coalesce(current_setting('brewsip.late_violation', true), '') <> OLD.id::text
     AND NOT flag_explain AND NOT flag_cancel THEN
    RAISE EXCEPTION 'Biên bản đã duyệt chỉ chủ thương hiệu được điều chỉnh';
  END IF;
  IF NEW.store_id <> OLD.store_id
     OR NEW.employee_id <> OLD.employee_id
     OR NEW.reported_by IS DISTINCT FROM OLD.reported_by THEN
    RAISE EXCEPTION 'Không được đổi nhân viên, cửa hàng hoặc người lập';
  END IF;
  IF NEW.status = 'approved' AND OLD.status <> 'approved' THEN
    NEW.approved_by := uid;
    NEW.approved_at := now();
  ELSIF NEW.status <> 'approved' THEN
    NEW.approved_by := NULL;
    NEW.approved_at := NULL;
  ELSE
    NEW.approved_by := OLD.approved_by;
    NEW.approved_at := OLD.approved_at;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_performance_colleagues(_store uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, full_name text, store_id uuid, own boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT e.id,e.full_name,e.store_id,coalesce(e.user_id=auth.uid(),false) FROM public.employees e WHERE (_store IS NULL OR e.store_id=_store) AND private.v1_store_active(e.store_id) AND (private.has_store_role(e.store_id,ARRAY['partner','manager','shift_leader']::public.app_role[]) OR e.user_id=auth.uid()) ORDER BY e.full_name,e.id LIMIT 501
$function$;

DROP FUNCTION IF EXISTS private.v1_kpi_people(uuid,text,uuid), private.v1_mark_temp_password(uuid);
DROP TABLE IF EXISTS private.login_temp_marks;
COMMIT;
