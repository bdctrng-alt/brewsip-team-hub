-- Removes 111. No data is lost: it only reads.
BEGIN;
DROP FUNCTION IF EXISTS public.brewsip_stock_in(uuid, date, date);
COMMIT;
