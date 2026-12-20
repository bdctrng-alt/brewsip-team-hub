-- Rollback of 44: the inbox is read-only; dropping it changes no data.
DROP FUNCTION IF EXISTS public.brewsip_approval_inbox();
