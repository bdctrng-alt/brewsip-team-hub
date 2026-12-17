-- ROLLBACK for 16b only (back to plain 16). Re-run the three functions from the ORIGINAL 16
-- (git history before 16b) after this if the app build without 16b is kept.
BEGIN;
DROP FUNCTION IF EXISTS public.brewsip_shift_seen(uuid[]), private.v1_mark_extra(uuid), private.v1_reg_covers(uuid,date,time,time);
ALTER TABLE public.schedule_assignments DROP COLUMN IF EXISTS extra, DROP COLUMN IF EXISTS seen_at;
COMMIT;
