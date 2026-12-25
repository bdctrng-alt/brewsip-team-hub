-- Inverse of 70-stock-sort.draft.sql. Run it before 69's. The order chosen so far stays.
BEGIN;
DROP FUNCTION public.brewsip_stock_sort(uuid, uuid[]);
NOTIFY pgrst, 'reload schema';
COMMIT;
