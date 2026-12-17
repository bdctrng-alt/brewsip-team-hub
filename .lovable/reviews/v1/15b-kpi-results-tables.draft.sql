-- V1 DRAFT 15b — correction to 15, found by the Staging test right after 15 ran (2026-12-17).
-- Existing checklist history rules (private.v1_guard_history) make a run read-only once it is
-- closed, allow no other run fields to change, and stamp performed_by with whoever last edited
-- an item. Verifying results or entering shift revenue on those rows would therefore either be
-- refused or overwrite who did the task. So the KPI data moves to two NEW tables layered on top
-- of a run (allowed after the shift closes), and the columns 15 added to the existing checklist
-- and violation tables are removed again. Existing tables end exactly as before 15, except
-- employees.is_probation and violation_rules.disqualifies_bonus (kept).
-- "No violation in the shift" = no approved violation for that person on the run date.
BEGIN;
DROP TRIGGER trg_checklist_kpi_guard ON public.checklist_item_responses;
DROP TRIGGER trg_run_kpi_guard ON public.checklist_shift_runs;
DROP FUNCTION private.v1_checklist_kpi_guard(), private.v1_run_kpi_guard();
DROP INDEX public.checklist_responses_assignee;
ALTER TABLE public.checklist_item_responses DROP COLUMN assigned_to, DROP COLUMN result,
  DROP COLUMN result_reason, DROP COLUMN verified_by, DROP COLUMN verified_at;
ALTER TABLE public.checklist_shift_runs DROP COLUMN staff_ids, DROP COLUMN shift_revenue;
ALTER TABLE public.violation_records DROP COLUMN shift_run_id;

-- Who worked a shift and the shift's revenue (entered by a Trưởng ca or above).
CREATE TABLE public.shift_run_details (
  run_id uuid PRIMARY KEY REFERENCES public.checklist_shift_runs(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  staff_ids uuid[] NOT NULL DEFAULT '{}',
  shift_revenue numeric(14,0) CHECK (shift_revenue IS NULL OR shift_revenue >= 0),
  entered_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
-- Per task in a run: who is responsible (NULL = everyone on the shift), the verified result.
CREATE TABLE public.checklist_task_results (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  run_id uuid NOT NULL REFERENCES public.checklist_shift_runs(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  item_id uuid NOT NULL,
  assigned_to uuid REFERENCES public.employees(id) ON DELETE RESTRICT,
  result text CHECK (result IS NULL OR result IN ('done','failed','missed','exempt')),
  result_reason text CHECK (result_reason IS NULL OR length(result_reason) <= 1000),
  verified_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  verified_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (run_id, item_id),
  CHECK (result <> 'exempt' OR length(btrim(coalesce(result_reason,''))) > 0)
);
CREATE INDEX checklist_task_results_assignee ON public.checklist_task_results(assigned_to) WHERE assigned_to IS NOT NULL;
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['shift_run_details','checklist_task_results'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated, service_role', t);
    EXECUTE format('CREATE TRIGGER trg_audit_%s AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.write_audit_log()', t, t);
  END LOOP;
END $$;
COMMIT;
