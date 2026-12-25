-- Rollback of 79. The numbers the managers entered are lost with the table; schedules already saved stay.
BEGIN;
DROP FUNCTION public.brewsip_schedule_plan(uuid, date);
DROP FUNCTION public.brewsip_staffing_save(uuid, jsonb);
DROP TABLE public.staffing_needs;
NOTIFY pgrst, 'reload schema';
COMMIT;
