-- ROLLBACK for V1 DRAFT 15. Removes only what 15 added; data entered in those new tables and
-- columns (hours, bonus sheets, checklist results) is lost, so take a backup first.
BEGIN;
DROP TRIGGER IF EXISTS trg_bonus_lines_lock ON public.monthly_bonus_lines;
DROP FUNCTION IF EXISTS private.v1_bonus_lock_guard();
DROP TABLE IF EXISTS public.shift_bonus_awards, public.monthly_bonus_lines, public.monthly_bonus_sheets,
  public.monthly_timesheets, public.bonus_settings;
ALTER TABLE public.violation_records DROP COLUMN IF EXISTS shift_run_id;
ALTER TABLE public.checklist_item_responses DROP COLUMN IF EXISTS assigned_to, DROP COLUMN IF EXISTS result,
  DROP COLUMN IF EXISTS result_reason, DROP COLUMN IF EXISTS verified_by, DROP COLUMN IF EXISTS verified_at;
ALTER TABLE public.checklist_shift_runs DROP COLUMN IF EXISTS staff_ids, DROP COLUMN IF EXISTS shift_revenue;
ALTER TABLE public.violation_rules DROP COLUMN IF EXISTS disqualifies_bonus;
ALTER TABLE public.employees DROP COLUMN IF EXISTS is_probation;
COMMIT;
