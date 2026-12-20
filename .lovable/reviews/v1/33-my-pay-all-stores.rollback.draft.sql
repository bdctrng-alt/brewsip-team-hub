-- Rollback for 33: remove the new RPC (nothing else changed).
DROP FUNCTION IF EXISTS public.brewsip_my_pay_month(text);
