-- Rollback of 61: the eleven changed functions go back to their text before 61, new functions and triggers are removed.
-- Kept on purpose, so no work record is lost: checklist_tasks, checklist_task_transfers, checklist_task_events,
-- initiative_points and checklist_templates.slot. Drop those by hand before running 61 again.
-- Publish the app version before 61 first: the new Checklist ca page needs these functions.
BEGIN;
DROP TRIGGER v1_to_task ON public.checklist_item_responses;
DROP TRIGGER v1_make_tasks ON public.checklist_shift_runs;
DROP TRIGGER v1_task_fields ON public.checklist_templates;
DO $do$ DECLARE d text; r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_guard_content()', $a$   IF EXISTS(SELECT 1 FROM public.checklist_shift_runs r CROSS JOIN LATERAL jsonb_array_elements(r.template_snapshot->'items') i WHERE r.template_id=OLD.id AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(NEW.items) n WHERE n->>'id'=i->>'id')) THEN RAISE EXCEPTION 'Cannot delete previously used item'; END IF;
$a$, $a$   -- 61: a used task may be removed; past days keep their own snapshot and the old version stays in checklist_template_versions.
$a$),
    ('private.v1_asset_access(text,text,boolean)', '/(materials|runs)/', '/(materials|runs|initiative)/'),
    ('private.v1_asset_access(text,text,boolean)', $a$r.id=record_id AND r.store_id=s AND r.status='open'); END IF;$a$,
      $a$r.id=record_id AND r.store_id=s AND (r.status='open' OR EXISTS(SELECT 1 FROM public.checklist_tasks c WHERE c.run_id=r.id AND private.v1_cl_open(c.status)))); END IF;$a$),
    ('private.v1_asset_access(text,text,boolean)', $a$ END IF;
 RETURN false;$a$, $a$ ELSIF _bucket='brewsip-checklists' AND split_part(_path,'/',2)='initiative' AND _path ~ '\.(jpg|png|webp)$' THEN
  IF _write THEN RETURN private.v1_sched_admin(s) AND NOT EXISTS(SELECT 1 FROM public.initiative_points p WHERE p.id=record_id); END IF;
  RETURN private.v1_sched_admin(s) AND EXISTS(SELECT 1 FROM public.initiative_points p WHERE p.id=record_id AND p.store_id=s);
 END IF;
 RETURN false;$a$),
    ('private.v1_kpi_people(uuid,text,uuid)', $a$coalesce(tr.result, CASE WHEN q.completed THEN 'done' WHEN run.status='completed' THEN 'missed' END) AS result$a$,
      $a$coalesce(CASE WHEN ct.review_status='none' OR ct.id IS NULL THEN tr.result END, CASE WHEN ct.id IS NOT NULL THEN nullif(nullif(private.v1_cl_result(ct), 'open'), 'pending') WHEN q.completed THEN 'done' WHEN run.status='completed' THEN 'missed' END) AS result$a$),
    ('private.v1_kpi_people(uuid,text,uuid)', $a$    CROSS JOIN LATERAL unnest(CASE WHEN tr.assigned_to$a$,
      $a$    LEFT JOIN public.checklist_tasks ct ON ct.run_id=run.id AND ct.item_id=(x->>'id')::uuid
    CROSS JOIN LATERAL unnest(CASE WHEN tr.assigned_to$a$),
    ('private.v1_bonus_compute(uuid,text)', $a$q.item_id=(x->>'id')::uuid
        WHERE$a$, $a$q.item_id=(x->>'id')::uuid
        LEFT JOIN public.checklist_tasks ct ON ct.run_id=run.id AND ct.item_id=(x->>'id')::uuid
        WHERE$a$),
    ('private.v1_bonus_compute(uuid,text)', $a$coalesce(tr.result, CASE WHEN q.completed THEN 'done' ELSE 'missed' END) NOT IN ('done','exempt')$a$,
      $a$coalesce(CASE WHEN ct.review_status='none' OR ct.id IS NULL THEN tr.result END, CASE WHEN ct.id IS NOT NULL THEN private.v1_cl_result(ct) WHEN q.completed THEN 'done' ELSE 'missed' END) NOT IN ('done','exempt','pending')$a$),
    ('public.brewsip_task_result_save(uuid,uuid,uuid,text,text)', $a$  INSERT INTO public.checklist_task_results(run_id, store_id$a$, $a$  -- 61: one place to decide about work a shift did not finish
  IF _result IS DISTINCT FROM (SELECT t.result FROM public.checklist_task_results t WHERE t.run_id=_run AND t.item_id=_item) THEN
    IF EXISTS (SELECT 1 FROM public.checklist_tasks c WHERE c.run_id=_run AND c.item_id=_item AND c.review_status<>'none') THEN
      RAISE EXCEPTION 'Ca này chưa làm xong việc đó. Hãy chọn Tính lỗi hay Không tính lỗi ở tab Việc tồn đọng.'; END IF;
    IF _result IN ('failed','missed') AND reason IS NULL THEN RAISE EXCEPTION 'Ghi lý do không đạt hoặc không làm'; END IF;
  END IF;
  INSERT INTO public.checklist_task_results(run_id, store_id$a$),
    ('public.brewsip_operational_progress(uuid)', $a$r.status='completed'$a$, $a$private.v1_cl_run_done(r.id, r.status)$a$),
    ('public.brewsip_performance(uuid,uuid,date,date,integer)', $a$r.status='completed'$a$, $a$private.v1_cl_run_done(r.id, r.status)$a$),
    ('public.brewsip_store_overview(text)', $a$FILTER (WHERE r.status = 'completed') AS done$a$, $a$FILTER (WHERE private.v1_cl_run_done(r.id, r.status)) AS done$a$),
    ('public.brewsip_attendance_scan(text)', $a$    'note_after', private.v1_ot_auto_max(),$a$, $a$    'note_after', private.v1_ot_auto_max(), 'leaving', private.v1_cl_leaving(o),$a$),
    ('public.brewsip_attendance_punch(text,text,text)', 'private.v1_att_punch(_code, _action, _note, true)', 'private.v1_cl_punch(_code, _action, _note, NULL, false)'),
    ('public.brewsip_approval_inbox()', $a$    IF private.v1_pay_approver(s.id) THEN
$a$, $a$    -- 61: checklist
    IF private.has_store_role(s.id, ARRAY['manager']::public.app_role[]) THEN
      SELECT count(*) INTO n FROM public.checklist_tasks c WHERE c.store_id = s.id AND (c.review_status = 'pending' OR c.review_again);
      IF n > 0 THEN out := out || jsonb_build_object('kind','checklist_review','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
    END IF;
    IF private.v1_sched_admin(s.id) THEN
      SELECT count(*) INTO n FROM public.checklist_tasks c WHERE c.store_id = s.id AND private.v1_cl_stuck(c) AND c.transferable
        AND EXISTS (SELECT 1 FROM public.checklist_task_transfers m WHERE m.task_id = c.id AND m.seq = 1 AND m.transferred_at < now() - interval '24 hours');
      IF n > 0 THEN out := out || jsonb_build_object('kind','checklist_stuck','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      SELECT count(*) INTO n FROM private.v1_cl_helped(s.id, private.v1_now_vn()::date - 6, private.v1_now_vn()::date) c;
      IF n > 0 THEN out := out || jsonb_build_object('kind','initiative','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
    END IF;
    IF private.v1_pay_approver(s.id) THEN
$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF position(r.b IN d) = 0 THEN RAISE EXCEPTION '61 rollback: text not found in %', r.f; END IF;
    EXECUTE replace(d, r.b, r.a);
  END LOOP;
END $do$;
CREATE OR REPLACE FUNCTION public.brewsip_checklist_contract() RETURNS integer LANGUAGE sql IMMUTABLE SET search_path = '' AS $$ SELECT 13 $$;
DROP FUNCTION public.brewsip_attendance_punch(text, text, text, jsonb);
DO $do$ DECLARE r record; BEGIN
  FOR r IN SELECT p.oid::regprocedure AS f FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE (n.nspname = 'private' AND p.proname LIKE 'v1\_cl\_%')
       OR (n.nspname = 'public' AND p.proname IN ('brewsip_checklist_day','brewsip_checklist_task_history','brewsip_checklist_act','brewsip_checklist_backlog','brewsip_checklist_report','brewsip_checklist_crew_save',
         'brewsip_initiative_award','brewsip_initiative_list','brewsip_initiative_revoke')) LOOP
    EXECUTE format('DROP FUNCTION %s', r.f);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
