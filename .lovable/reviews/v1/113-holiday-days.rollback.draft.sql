-- Rollback of 113: the notices disappear, holiday pay (106) stays.
BEGIN;
DROP FUNCTION public.brewsip_holiday_days(date,date);
NOTIFY pgrst, 'reload schema';
COMMIT;
