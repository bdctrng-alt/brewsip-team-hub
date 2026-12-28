-- Rollback of 81. The app then simply shows no birthday notice.
BEGIN;
DROP FUNCTION IF EXISTS public.brewsip_birthdays_today();
NOTIFY pgrst, 'reload schema';
COMMIT;
