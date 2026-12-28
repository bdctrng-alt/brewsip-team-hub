-- Rollback of 96 and 96b: puts back the functions saved before 96 (and the approval list saved by 96b) and removes what 96 added.
-- Revenue typed after 96 stays readable in store_shift_revenue_96_kept (it is not copied back per checklist).
BEGIN;
DO $do$ DECLARE r record; BEGIN
  FOR r IN SELECT def FROM private.v1_96_backup LOOP EXECUTE r.def; END LOOP;
END $do$;
DROP FUNCTION IF EXISTS public.brewsip_shift_revenue_approve(uuid,date,text,numeric);
DROP FUNCTION IF EXISTS private.v1_shift_revenue_check(uuid,date,text,numeric);
DROP FUNCTION public.brewsip_shift_revenue_slot_save(uuid,date,text,numeric);
DROP FUNCTION public.brewsip_shift_revenue_range(uuid,date,date);
DROP FUNCTION private.v1_slot_crew(uuid,date,text);
DROP FUNCTION private.v1_violation_hits_slot(uuid,uuid,text);
DROP FUNCTION private.v1_slot_label(text);
ALTER TABLE public.store_shift_revenue RENAME TO store_shift_revenue_96_kept;
DROP TABLE private.v1_96_backup;
COMMIT;
