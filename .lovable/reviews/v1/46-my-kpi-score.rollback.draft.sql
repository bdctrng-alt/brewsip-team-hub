-- Rollback of 46: read-only function, dropping it changes no data.
DROP FUNCTION IF EXISTS public.brewsip_my_kpi_month(text);
