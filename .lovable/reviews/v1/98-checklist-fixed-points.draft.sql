-- 98: a checklist fault costs fixed points instead of a percentage (Owner 2026-12-28: "không phải việc nào cũng như nhau").
-- * Every task has a level, set by the manager in Sửa mẫu (the weight that was there already): 1 Nhẹ, 2 Vừa (default), 3 Nặng.
-- * From 01/2027 the checklist part of the KPI = 100 − the points of the tasks found not done. Points per level: bonus_settings.checklist_points, 1 / 2 / 3,
--   changed by the Owner in Cài đặt thưởng. Months before 01/2027 keep the percentage.
-- * A report filed from the checklist (97) never takes fewer points than the task itself.
-- Run after 97. No existing data is changed; the app before this keeps working.
-- Rollback: 98-checklist-fixed-points.rollback.draft.sql
BEGIN;
ALTER TABLE public.bonus_settings ADD COLUMN checklist_points jsonb NOT NULL DEFAULT '[1, 2, 3]'
  CHECK (jsonb_typeof(checklist_points) = 'array' AND jsonb_array_length(checklist_points) = 3);

-- First month with fixed points.
CREATE FUNCTION private.v1_cl_levels_from() RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$ SELECT '2027-01' $$;

-- What this task costs when it is found not done; empty for a month that still uses the percentage.
CREATE FUNCTION private.v1_cl_task_cost(k public.checklist_tasks) RETURNS int LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT (private.v1_bonus_settings(k.store_id, to_char(k.origin_date, 'YYYY-MM'))->'checklist_points'->>(least(3, greatest(1, k.weight)) - 1))::int $$;
REVOKE ALL ON FUNCTION private.v1_cl_levels_from(), private.v1_cl_task_cost(public.checklist_tasks) FROM PUBLIC, anon, authenticated;

-- Small additions to existing functions, by exact text; stops if one is not the expected version.
CREATE FUNCTION pg_temp.patch(f regprocedure, a text, b text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE d text := pg_get_functiondef(f); BEGIN
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION '98: % is not the expected version', f; END IF;
  EXECUTE replace(d, a, b); END $$;

SELECT pg_temp.patch('private.v1_bonus_settings(uuid,text)', $q$ELSE '{}'::jsonb END$q$, $q$ELSE '{}'::jsonb END
    || CASE WHEN _month < private.v1_cl_levels_from() THEN '{"checklist_points": null}'::jsonb ELSE '{}'::jsonb END$q$);

SELECT pg_temp.patch('public.brewsip_bonus_settings_save(jsonb)', $q$  UPDATE public.bonus_settings SET$q$, $q$  -- An app from before 98 does not send this: keep what is there.
  IF _s ? 'checklist_points' AND (jsonb_typeof(_s->'checklist_points') <> 'array' OR jsonb_array_length(_s->'checklist_points') <> 3
     OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(_s->'checklist_points') b WHERE b !~ '^\d{1,2}$' OR b::int > 20)) THEN
    RAISE EXCEPTION 'Điểm trừ của việc nhẹ, vừa, nặng phải là số nguyên từ 0 đến 20';
  END IF;
  UPDATE public.bonus_settings SET checklist_points=coalesce(_s->'checklist_points', checklist_points),$q$);

SELECT pg_temp.patch('private.v1_kpi_people(uuid,text,uuid)', $q$      sum(weight) FILTER (WHERE result='done') AS w_done,$q$, $q$      sum(weight) FILTER (WHERE result='done') AS w_done,
      coalesce(sum((cfg->'checklist_points'->>(weight - 1))::int) FILTER (WHERE result IN ('missed','failed')), 0) AS lost,$q$);
SELECT pg_temp.patch('private.v1_kpi_people(uuid,text,uuid)', $q$'label', label, 'weight', weight,$q$, $q$'label', label, 'weight', weight,
        'lost', CASE WHEN result IN ('missed','failed') THEN (cfg->'checklist_points'->>(weight - 1))::int END,$q$);
SELECT pg_temp.patch('private.v1_kpi_people(uuid,text,uuid)', $q$CASE WHEN coalesce(ts.w_assigned, 0) > 0 THEN round(ts.w_done * 100.0 / ts.w_assigned, 2) END AS cl_score$q$,
  $q$CASE WHEN jsonb_typeof(cfg->'checklist_points') = 'array' THEN coalesce(ts.lost, 0) END AS cl_lost,
      CASE WHEN coalesce(ts.w_assigned, 0) <= 0 THEN NULL WHEN jsonb_typeof(cfg->'checklist_points') = 'array' THEN greatest(0, 100 - ts.lost)
        ELSE round(ts.w_done * 100.0 / ts.w_assigned, 2) END AS cl_score$q$);
SELECT pg_temp.patch('private.v1_kpi_people(uuid,text,uuid)', $q$'checklist_score', cl_score,$q$, $q$'checklist_score', cl_score, 'checklist_lost', cl_lost,$q$);
-- A task that counts through its report says so instead of only "Miễn".
SELECT pg_temp.patch('private.v1_kpi_people(uuid,text,uuid)', $q$      tr.result_reason, tr.verified_by$q$,
  $q$      coalesce(CASE WHEN ct.review_status = 'subjective' AND private.v1_cl_reported(ct.id) THEN 'đã tính ở biên bản' END, tr.result_reason) AS result_reason, tr.verified_by$q$);
SELECT pg_temp.patch('public.brewsip_my_kpi_month(text)', $q$'checklist_score', p->'checklist_score',$q$, $q$'checklist_score', p->'checklist_score', 'checklist_lost', p->'checklist_lost',$q$);

SELECT pg_temp.patch('private.v1_guard_violation()', $q$'point_deduction',r.point_deduction)$q$, $q$'point_deduction',
    -- 98: filed from the checklist, never less than the task itself.
    CASE WHEN coalesce(current_setting('brewsip.late_violation', true), '') = NEW.id::text
      THEN greatest(r.point_deduction, nullif(current_setting('brewsip.min_points', true), '')::int) ELSE r.point_deduction END)$q$);
SELECT pg_temp.patch('private.v1_cl_report(public.checklist_tasks,text,uuid,text)', $q$PERFORM set_config('brewsip.late_violation', vid::text, true);$q$,
  $q$PERFORM set_config('brewsip.late_violation', vid::text, true);
  PERFORM set_config('brewsip.min_points', coalesce(private.v1_cl_task_cost(k)::text, ''), true);$q$);
SELECT pg_temp.patch('private.v1_cl_report(public.checklist_tasks,text,uuid,text)', $q$PERFORM set_config('brewsip.late_violation', '', true);$q$,
  $q$PERFORM set_config('brewsip.late_violation', '', true);
  PERFORM set_config('brewsip.min_points', '', true);$q$);
SELECT pg_temp.patch('private.v1_cl_report_points(uuid)', $q$(private.v1_cl_report_rule(_store, 'undone')).point_deduction)$q$, $q$(private.v1_cl_report_rule(_store, 'undone')).point_deduction,
    'levels', private.v1_bonus_settings(_store)->'checklist_points', 'levels_from', private.v1_cl_levels_from() || '-01')$q$);
NOTIFY pgrst, 'reload schema';
COMMIT;
