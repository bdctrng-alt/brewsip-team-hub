-- V1 DRAFT 13 — CHECKLIST THEO CA (Owner workflow 2026-12-11). Order: … → 12 → 13. Staging first.
-- Fits the store's real sheets: one checklist per shift (Ca sáng / Ca chiều / Ca tối), each task may
-- have a target time ("15h30") and weekdays (e.g. lau kính thứ 2 & thứ 5), and each shift run has
-- "Khách đông" and "Ghi chú".
-- * templates/runs: new kind 'shift' ("Ca làm việc"); opening/handover/closing stay valid.
-- * items: optional "time" (text ≤ 20) and "weekdays" (ISO 1=Mon … 7=Sun; missing/empty = every day).
-- * a run only snapshots the items scheduled for its run_date weekday, so the completion rule and
--   response checks apply to exactly the tasks of that day.
-- * runs: busy (Khách đông) and note (Ghi chú), editable by the shift while the run is open.
BEGIN;
DO $$ BEGIN
  IF to_regprocedure('private.v1_can_approve(uuid)') IS NULL THEN RAISE EXCEPTION 'Run 11b first'; END IF;
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='checklist_shift_runs' AND column_name='busy') THEN
    RAISE EXCEPTION '13 already applied';
  END IF;
END $$;

ALTER TABLE public.checklist_templates DROP CONSTRAINT checklist_templates_kind_check;
ALTER TABLE public.checklist_templates ADD CONSTRAINT checklist_templates_kind_check
  CHECK (kind IN ('shift','opening','handover','closing'));
ALTER TABLE public.checklist_shift_runs DROP CONSTRAINT checklist_shift_runs_kind_check;
ALTER TABLE public.checklist_shift_runs ADD CONSTRAINT checklist_shift_runs_kind_check
  CHECK (kind IN ('shift','opening','handover','closing'));
ALTER TABLE public.checklist_shift_runs
  ADD COLUMN busy boolean NOT NULL DEFAULT false,
  ADD COLUMN note text CHECK (note IS NULL OR length(note) <= 2000);

DO $$ DECLARE d text; a text; b text; BEGIN
  -- Item validation: optional time and weekdays.
  d := pg_get_functiondef('private.v1_guard_content()'::regprocedure);
  a := $q$jsonb_typeof(x->'evidence_required') IS DISTINCT FROM 'boolean') THEN RAISE EXCEPTION 'Invalid checklist item'$q$;
  IF position(a IN d) = 0 THEN RAISE EXCEPTION 'v1_guard_content changed; review 13'; END IF;
  b := $q$jsonb_typeof(x->'evidence_required') IS DISTINCT FROM 'boolean'
    OR (x ? 'time' AND (jsonb_typeof(x->'time') <> 'string' OR length(x->>'time') > 20))
    OR (x ? 'weekdays' AND (jsonb_typeof(x->'weekdays') <> 'array' OR jsonb_array_length(x->'weekdays') > 7
        OR EXISTS (SELECT 1 FROM jsonb_array_elements(x->'weekdays') w WHERE w::text NOT IN ('1','2','3','4','5','6','7'))))) THEN RAISE EXCEPTION 'Invalid checklist item'$q$;
  EXECUTE replace(d, a, b);

  -- Run snapshot keeps only the tasks of that weekday; busy/note editable while open.
  d := pg_get_functiondef('private.v1_guard_history()'::regprocedure);
  a := $q$NEW.template_snapshot:=to_jsonb(t);$q$;
  IF position(a IN d) = 0 THEN RAISE EXCEPTION 'v1_guard_history changed; review 13'; END IF;
  d := replace(d, a, $q$NEW.template_snapshot:=jsonb_set(to_jsonb(t), '{items}', coalesce((
     SELECT jsonb_agg(x ORDER BY o) FROM jsonb_array_elements(t.items) WITH ORDINALITY AS i(x, o)
     WHERE NOT (x ? 'weekdays') OR jsonb_array_length(x->'weekdays') = 0
        OR (x->'weekdays') @> to_jsonb(extract(isodow FROM NEW.run_date)::int)), '[]'::jsonb));$q$);
  a := $q$(to_jsonb(NEW)-'status'-'completed_at'-'updated_at') IS DISTINCT FROM (to_jsonb(OLD)-'status'-'completed_at'-'updated_at')$q$;
  IF position(a IN d) = 0 THEN RAISE EXCEPTION 'v1_guard_history run diff changed; review 13'; END IF;
  d := replace(d, a, $q$(to_jsonb(NEW)-'status'-'completed_at'-'updated_at'-'busy'-'note') IS DISTINCT FROM (to_jsonb(OLD)-'status'-'completed_at'-'updated_at'-'busy'-'note')$q$);
  EXECUTE d;
END $$;

CREATE OR REPLACE FUNCTION public.brewsip_checklist_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 13 $$;
REVOKE ALL ON FUNCTION public.brewsip_checklist_contract() FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_checklist_contract() TO authenticated;
COMMIT;
