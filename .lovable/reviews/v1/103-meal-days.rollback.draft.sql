-- Undoes 103. Put back the app from before 103 first.
BEGIN;
DROP FUNCTION public.brewsip_payroll_meals(uuid,text,uuid);
NOTIFY pgrst, 'reload schema';
COMMIT;
