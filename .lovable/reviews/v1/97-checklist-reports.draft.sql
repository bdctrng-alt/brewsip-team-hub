-- 97: checklist and biên bản in one step (Owner 2026-12-28: a task was ticked but the manager finds it was not done; "Cũng đề xuất OK đó").
-- * "Không đạt" on a ticked task may file "Tick xong nhưng chưa làm" (5 points) for the person who ticked.
-- * "Tính lỗi" on work a shift left undone may file "Không làm xong việc trong checklist" (3 points) for one person the manager picks.
-- * Filed by Quản lý / Operating Partner / Owner and approved at once, through the same door as 37, 84 and 87. Never without the manager asking for it.
-- * 100 − 5 = 95: a task with a report that stands takes only the points of the report. It does not lower the checklist part of the KPI, for nobody.
--   Report cancelled = the ordinary "Tính lỗi" counts again; for a false tick it is the person who ticked, not the whole shift.
-- * Shift bonus: the person reported loses it for that shift only (any other violation still counts for the whole day).
-- * Conclusion changed to "Không tính lỗi" or "Đã làm, chỉ quên tick" = the reports of that task are cancelled, the points come back.
-- Run after 96 (needs v1_violation_hits_slot). No existing data is changed; the app before this keeps working.
-- Rollback: 97-checklist-reports.rollback.draft.sql
BEGIN;
ALTER TABLE public.violation_rules ADD COLUMN checklist_fault text CHECK (checklist_fault IN ('ticked','undone'));

CREATE TABLE public.checklist_task_reports (
  violation_id uuid PRIMARY KEY REFERENCES public.violation_records(id),
  task_id uuid NOT NULL REFERENCES public.checklist_tasks(id) ON DELETE CASCADE,
  store_id uuid NOT NULL REFERENCES public.stores(id),
  employee_id uuid NOT NULL REFERENCES public.employees(id),
  kind text NOT NULL CHECK (kind IN ('ticked','undone')),
  slot text NOT NULL CHECK (slot IN ('morning','afternoon','evening')),
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX checklist_task_reports_task ON public.checklist_task_reports(task_id);
-- Read and written only by the functions below.
ALTER TABLE public.checklist_task_reports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.checklist_task_reports FROM PUBLIC, anon, authenticated;

CREATE FUNCTION private.v1_cl_report_rule(_store uuid, _kind text) RETURNS public.violation_rules LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT v FROM public.violation_rules v WHERE v.active AND v.checklist_fault = _kind AND (v.store_id = _store OR v.store_id IS NULL)
  ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1 $$;

-- A report that still stands.
CREATE FUNCTION private.v1_cl_reported(_task uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.checklist_task_reports r JOIN public.violation_records v ON v.id = r.violation_id
    WHERE r.task_id = _task AND v.status IN ('pending','approved')) $$;

-- What a manager may file from the checklist, with today's points. Empty for everybody else.
CREATE FUNCTION private.v1_cl_report_points(_store uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT CASE WHEN private.has_store_role(_store, ARRAY['manager']::public.app_role[]) THEN jsonb_build_object(
    'ticked', (private.v1_cl_report_rule(_store, 'ticked')).point_deduction, 'undone', (private.v1_cl_report_rule(_store, 'undone')).point_deduction) END $$;

-- k as it was before it is opened again: who ticked and when is still on it.
CREATE FUNCTION private.v1_cl_report(k public.checklist_tasks, _kind text, _employee uuid, _note text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE rule public.violation_rules; vid uuid := gen_random_uuid(); e public.employees; d date; s text;
BEGIN
  IF NOT private.has_store_role(k.store_id, ARRAY['manager']::public.app_role[]) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được lập biên bản ở đây' USING ERRCODE = '42501'; END IF;
  IF _employee IS NULL OR NOT private.v1_works_at(_employee, k.store_id) THEN
    RAISE EXCEPTION '%', CASE _kind WHEN 'ticked' THEN 'Người đã tick không phải nhân viên đang làm ở cửa hàng này nên không lập được biên bản' ELSE 'Chọn nhân viên đang làm ở cửa hàng này' END; END IF;
  PERFORM private.v1_not_self(_employee);
  -- One at a time per person, so a double tap cannot take the points twice.
  SELECT * INTO e FROM public.employees WHERE id = _employee FOR UPDATE;
  d := CASE _kind WHEN 'ticked' THEN k.done_date ELSE k.origin_date END;
  s := CASE _kind WHEN 'ticked' THEN k.done_slot ELSE k.origin_slot END;
  PERFORM private.v1_require_open(k.store_id, d);
  IF _kind = 'undone' AND EXISTS (SELECT 1 FROM public.checklist_task_reports r JOIN public.violation_records v ON v.id = r.violation_id
      WHERE r.task_id = k.id AND r.employee_id = _employee AND v.status IN ('pending','approved')) THEN
    RAISE EXCEPTION 'Đã có biên bản của % về việc này rồi', e.full_name; END IF;
  rule := private.v1_cl_report_rule(k.store_id, _kind);
  IF rule.id IS NULL THEN RAISE EXCEPTION 'Cửa hàng chưa có lỗi "%" đang áp dụng. Bật lại ở Vi phạm → Danh sách lỗi và điểm trừ.',
    CASE _kind WHEN 'ticked' THEN 'Tick xong nhưng chưa làm' ELSE 'Không làm xong việc trong checklist' END; END IF;
  PERFORM set_config('brewsip.late_violation', vid::text, true);
  INSERT INTO public.violation_records(id, employee_id, store_id, violation_rule_id, incident_date, description, evidence_urls, decision_reason)
  VALUES (vid, _employee, k.store_id, rule.id, d,
    format(CASE _kind WHEN 'ticked' THEN 'Đã tick xong việc "%s" lúc %s nhưng quản lý kiểm tra thấy chưa làm.' ELSE 'Không làm xong việc "%s" của ca %s.' END, k.label,
      CASE _kind WHEN 'ticked' THEN to_char(k.done_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM')
        ELSE CASE s WHEN 'morning' THEN 'sáng' WHEN 'afternoon' THEN 'chiều' ELSE 'tối' END || to_char(d, ' DD/MM') END) || ' Quản lý ghi: ' || _note,
    ARRAY[]::text[], 'Tự duyệt khi quản lý lập từ checklist');
  PERFORM set_config('brewsip.late_violation', '', true);
  INSERT INTO public.checklist_task_reports(violation_id, task_id, store_id, employee_id, kind, slot, created_by) VALUES (vid, k.id, k.store_id, _employee, _kind, s, auth.uid());
END $$;

CREATE FUNCTION private.v1_cl_report_drop(_task uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v record;
BEGIN
  FOR v IN SELECT x.id, x.store_id, x.incident_date FROM public.checklist_task_reports r JOIN public.violation_records x ON x.id = r.violation_id
      WHERE r.task_id = _task AND x.status = 'approved' FOR UPDATE OF x LOOP
    PERFORM private.v1_require_open(v.store_id, v.incident_date);
    PERFORM set_config('brewsip.late_violation', v.id::text, true);
    UPDATE public.violation_records SET status = 'rejected', decision_reason = 'Hủy: quản lý kết luận lại là không tính lỗi việc này' WHERE id = v.id;
    PERFORM set_config('brewsip.late_violation', '', true);
  END LOOP;
END $$;
REVOKE ALL ON FUNCTION private.v1_cl_report_rule(uuid,text), private.v1_cl_reported(uuid), private.v1_cl_report_points(uuid),
  private.v1_cl_report(public.checklist_tasks,text,uuid,text), private.v1_cl_report_drop(uuid) FROM PUBLIC, anon, authenticated;

-- Small additions to existing functions, by exact text; stops if one is not the expected version.
CREATE FUNCTION pg_temp.patch(f regprocedure, a text, b text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE d text := pg_get_functiondef(f); BEGIN
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION '97: % is not the expected version', f; END IF;
  EXECUTE replace(d, a, b); END $$;

-- KPI and shift bonus: with a report the task itself takes nothing (it reads a table now, so STABLE).
SELECT pg_temp.patch('private.v1_cl_result(public.checklist_tasks)', 'IMMUTABLE', 'STABLE');
SELECT pg_temp.patch('private.v1_cl_result(public.checklist_tasks)', $q$WHEN 'subjective' THEN 'missed'$q$, $q$WHEN 'subjective' THEN CASE WHEN private.v1_cl_reported(k.id) THEN 'exempt' ELSE 'missed' END$q$);
SELECT pg_temp.patch('private.v1_violation_hits_slot(uuid,uuid,text)', 'OR m.slot <> _slot))',
  $q$OR m.slot <> _slot))
    AND NOT EXISTS (SELECT 1 FROM public.checklist_task_reports c WHERE c.violation_id = _violation AND (c.store_id <> _store OR c.slot <> _slot))$q$);

SELECT pg_temp.patch('public.brewsip_checklist_act(uuid,text,jsonb)', $q$'decision', CASE WHEN own AND was IN ('none','done') THEN 'subjective' END));
    k := private.v1_cl_reopen(k);$q$, $q$'decision', CASE WHEN own AND was IN ('none','done') THEN 'subjective' END));
    -- 97: ticked but not done. Only this person is to blame, also if the report is cancelled later.
    IF coalesce((_data->>'report')::boolean, false) THEN
      SELECT e.id INTO who FROM public.employees e WHERE e.user_id = k.done_by;
      PERFORM private.v1_cl_report(k, 'ticked', who, txt);
      IF own AND was IN ('none','done') AND private.v1_role_rank(private.v1_user_role_at(k.done_by, k.store_id)) < 30 THEN
        INSERT INTO public.checklist_task_results(run_id, store_id, item_id, assigned_to) VALUES (k.run_id, k.store_id, k.item_id, who)
          ON CONFLICT (run_id, item_id) DO UPDATE SET assigned_to = EXCLUDED.assigned_to, updated_at = now();
      END IF;
    END IF;
    k := private.v1_cl_reopen(k);$q$);
SELECT pg_temp.patch('public.brewsip_checklist_act(uuid,text,jsonb)', $q$AND why IS NULL AND k.review_note = txt THEN$q$, $q$AND why IS NULL AND k.review_note = txt AND nullif(_data->>'report_employee','') IS NULL THEN$q$);
SELECT pg_temp.patch('public.brewsip_checklist_act(uuid,text,jsonb)', $q$review_note = txt, review_again = false WHERE id = k.id;
    UPDATE public.checklist_task_results SET result = CASE was$q$, $q$review_note = txt, review_again = false WHERE id = k.id;
    IF was <> 'subjective' THEN PERFORM private.v1_cl_report_drop(k.id);
    ELSIF nullif(_data->>'report_employee','') IS NOT NULL THEN PERFORM private.v1_cl_report(k, 'undone', (_data->>'report_employee')::uuid, txt); END IF;
    UPDATE public.checklist_task_results SET result = CASE was$q$);

SELECT pg_temp.patch('public.brewsip_checklist_day(uuid,date)', $q$'can_report', private.v1_sched_admin(_store),$q$, $q$'can_report', private.v1_sched_admin(_store), 'report_rules', private.v1_cl_report_points(_store),$q$);
SELECT pg_temp.patch('public.brewsip_checklist_backlog(uuid,date,date)', $q$RETURN jsonb_build_object('can_manage', private.has_store_role(_store, ARRAY['manager']::public.app_role[]),$q$,
  $q$RETURN jsonb_build_object('can_manage', private.has_store_role(_store, ARRAY['manager']::public.app_role[]), 'report_rules', private.v1_cl_report_points(_store),
    'people', coalesce((SELECT jsonb_agg(jsonb_build_object('id', e.id, 'name', e.full_name) ORDER BY e.full_name, e.id) FROM public.employees e
      WHERE e.id IN (SELECT public.brewsip_reportable_employees(_store)) AND NOT private.v1_is_self(e.id)), '[]'::jsonb),$q$);
SELECT pg_temp.patch('public.brewsip_checklist_backlog(uuid,date,date)', $q$'shift_note', (SELECT n.note FROM public.checklist_shift_runs n WHERE n.id = c.run_id)) ORDER BY$q$,
  $q$'shift_note', (SELECT n.note FROM public.checklist_shift_runs n WHERE n.id = c.run_id),
        'crew', to_jsonb(coalesce(cr.people, '{}')),
        'reports', (SELECT coalesce(jsonb_agg(jsonb_build_object('name', e.full_name, 'points', (v.rule_snapshot->>'point_deduction')::int, 'status', v.status) ORDER BY r.created_at), '[]')
          FROM public.checklist_task_reports r JOIN public.violation_records v ON v.id = r.violation_id JOIN public.employees e ON e.id = r.employee_id WHERE r.task_id = c.id)) ORDER BY$q$);
SELECT pg_temp.patch('public.brewsip_checklist_backlog(uuid,date,date)', $q$c.id LIMIT 400) c)$q$, $q$c.id LIMIT 400) c LEFT JOIN private.v1_cl_crew(_store, _from, _to) cr ON cr.run_id = c.run_id)$q$);

-- Two rules per active store. Rules keep who made them: the Owner.
DO $seed$ DECLARE s record; own uuid; BEGIN
  SELECT u.user_id INTO own FROM public.user_roles u JOIN public.profiles p ON p.id=u.user_id AND p.is_active WHERE u.role='owner' ORDER BY p.created_at LIMIT 1;
  IF own IS NULL THEN RETURN; END IF;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',own,'role','authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', own::text, true);
  FOR s IN SELECT st.id, r.* FROM public.stores st CROSS JOIN (VALUES
        ('ticked', 'Tick xong nhưng chưa làm', 5, 'V2', 'Đã tick xong trong checklist nhưng quản lý kiểm tra thấy chưa làm. Lập ở Checklist ca → Hôm nay → Chi tiết.'),
        ('undone', 'Không làm xong việc trong checklist', 3, 'V1', 'Quản lý lập kèm khi Tính lỗi ở Checklist ca → Việc tồn đọng, khi cố tình hoặc lặp lại.')
      ) AS r(kind, name, pts, sev, des)
      WHERE private.v1_store_active(st.id) ORDER BY st.store_code, r.kind DESC LOOP
    INSERT INTO public.violation_rules(violation_name, description, category, severity, point_deduction, store_id, active, checklist_fault)
    VALUES (s.name, s.des, 'Checklist', s.sev::public.violation_severity, s.pts, s.id, true, s.kind);
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
END $seed$;
NOTIFY pgrst, 'reload schema';
COMMIT;
