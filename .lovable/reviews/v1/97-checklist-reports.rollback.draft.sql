-- Rollback for 97. Reports already filed stay as they are; which task they belong to is lost, so those tasks count in the KPI again
-- and those reports cost the shift bonus of the whole day, like any other. The two rules stay, switched off.
BEGIN;
CREATE FUNCTION pg_temp.patch(f regprocedure, a text, b text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE d text := pg_get_functiondef(f); BEGIN
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION '97 rollback: % is not the expected version', f; END IF;
  EXECUTE replace(d, a, b); END $$;
SELECT pg_temp.patch('public.brewsip_checklist_backlog(uuid,date,date)', $q$c.id LIMIT 400) c LEFT JOIN private.v1_cl_crew(_store, _from, _to) cr ON cr.run_id = c.run_id)$q$,
  $q$c.id LIMIT 400) c)$q$);
SELECT pg_temp.patch('public.brewsip_checklist_backlog(uuid,date,date)', $q$'shift_note', (SELECT n.note FROM public.checklist_shift_runs n WHERE n.id = c.run_id),
        'crew', to_jsonb(coalesce(cr.people, '{}')),
        'reports', (SELECT coalesce(jsonb_agg(jsonb_build_object('name', e.full_name, 'points', (v.rule_snapshot->>'point_deduction')::int, 'status', v.status) ORDER BY r.created_at), '[]')
          FROM public.checklist_task_reports r JOIN public.violation_records v ON v.id = r.violation_id JOIN public.employees e ON e.id = r.employee_id WHERE r.task_id = c.id)) ORDER BY$q$,
  $q$'shift_note', (SELECT n.note FROM public.checklist_shift_runs n WHERE n.id = c.run_id)) ORDER BY$q$);
SELECT pg_temp.patch('public.brewsip_checklist_backlog(uuid,date,date)', $q$RETURN jsonb_build_object('can_manage', private.has_store_role(_store, ARRAY['manager']::public.app_role[]), 'report_rules', private.v1_cl_report_points(_store),
    'people', coalesce((SELECT jsonb_agg(jsonb_build_object('id', e.id, 'name', e.full_name) ORDER BY e.full_name, e.id) FROM public.employees e
      WHERE e.id IN (SELECT public.brewsip_reportable_employees(_store)) AND NOT private.v1_is_self(e.id)), '[]'::jsonb),$q$,
  $q$RETURN jsonb_build_object('can_manage', private.has_store_role(_store, ARRAY['manager']::public.app_role[]),$q$);
SELECT pg_temp.patch('public.brewsip_checklist_day(uuid,date)', $q$'can_report', private.v1_sched_admin(_store), 'report_rules', private.v1_cl_report_points(_store),$q$,
  $q$'can_report', private.v1_sched_admin(_store),$q$);
SELECT pg_temp.patch('public.brewsip_checklist_act(uuid,text,jsonb)', $q$review_note = txt, review_again = false WHERE id = k.id;
    IF was <> 'subjective' THEN PERFORM private.v1_cl_report_drop(k.id);
    ELSIF nullif(_data->>'report_employee','') IS NOT NULL THEN PERFORM private.v1_cl_report(k, 'undone', (_data->>'report_employee')::uuid, txt); END IF;
    UPDATE public.checklist_task_results SET result = CASE was$q$,
  $q$review_note = txt, review_again = false WHERE id = k.id;
    UPDATE public.checklist_task_results SET result = CASE was$q$);
SELECT pg_temp.patch('public.brewsip_checklist_act(uuid,text,jsonb)', $q$AND why IS NULL AND k.review_note = txt AND nullif(_data->>'report_employee','') IS NULL THEN$q$,
  $q$AND why IS NULL AND k.review_note = txt THEN$q$);
SELECT pg_temp.patch('public.brewsip_checklist_act(uuid,text,jsonb)', $q$'decision', CASE WHEN own AND was IN ('none','done') THEN 'subjective' END));
    -- 97: ticked but not done. Only this person is to blame, also if the report is cancelled later.
    IF coalesce((_data->>'report')::boolean, false) THEN
      SELECT e.id INTO who FROM public.employees e WHERE e.user_id = k.done_by;
      PERFORM private.v1_cl_report(k, 'ticked', who, txt);
      IF own AND was IN ('none','done') AND private.v1_role_rank(private.v1_user_role_at(k.done_by, k.store_id)) < 30 THEN
        INSERT INTO public.checklist_task_results(run_id, store_id, item_id, assigned_to) VALUES (k.run_id, k.store_id, k.item_id, who)
          ON CONFLICT (run_id, item_id) DO UPDATE SET assigned_to = EXCLUDED.assigned_to, updated_at = now();
      END IF;
    END IF;
    k := private.v1_cl_reopen(k);$q$,
  $q$'decision', CASE WHEN own AND was IN ('none','done') THEN 'subjective' END));
    k := private.v1_cl_reopen(k);$q$);
SELECT pg_temp.patch('private.v1_violation_hits_slot(uuid,uuid,text)', $q$OR m.slot <> _slot))
    AND NOT EXISTS (SELECT 1 FROM public.checklist_task_reports c WHERE c.violation_id = _violation AND (c.store_id <> _store OR c.slot <> _slot))$q$,
  'OR m.slot <> _slot))');
SELECT pg_temp.patch('private.v1_cl_result(public.checklist_tasks)', $q$WHEN 'subjective' THEN CASE WHEN private.v1_cl_reported(k.id) THEN 'exempt' ELSE 'missed' END$q$,
  $q$WHEN 'subjective' THEN 'missed'$q$);
SELECT pg_temp.patch('private.v1_cl_result(public.checklist_tasks)', 'STABLE',
  'IMMUTABLE');
DROP FUNCTION private.v1_cl_report_drop(uuid);
DROP FUNCTION private.v1_cl_report(public.checklist_tasks,text,uuid,text);
DROP FUNCTION private.v1_cl_report_points(uuid);
DROP FUNCTION private.v1_cl_reported(uuid);
DROP FUNCTION private.v1_cl_report_rule(uuid,text);
DROP TABLE public.checklist_task_reports;
DO $off$ DECLARE own uuid; BEGIN
  SELECT u.user_id INTO own FROM public.user_roles u JOIN public.profiles p ON p.id=u.user_id AND p.is_active WHERE u.role='owner' ORDER BY p.created_at LIMIT 1;
  IF own IS NOT NULL THEN
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',own,'role','authenticated')::text, true);
    PERFORM set_config('request.jwt.claim.sub', own::text, true);
    UPDATE public.violation_rules SET active = false WHERE checklist_fault IS NOT NULL;
    PERFORM set_config('request.jwt.claims', '', true);
    PERFORM set_config('request.jwt.claim.sub', '', true);
  END IF;
END $off$;
ALTER TABLE public.violation_rules DROP COLUMN checklist_fault;
NOTIFY pgrst, 'reload schema';
COMMIT;
