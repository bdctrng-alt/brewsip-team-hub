-- 113: staff see which days have holiday pay, on Tổng quan and Lịch làm (Owner 2026-12-31).
-- brewsip_holiday_days(from, to): store, day and multiplier of the holidays set in 106, for the stores the signed-in
--   person has access to or works at. No amounts of money. At most 62 days at once.
-- Runs after 106. New read-only function only; no data and no existing function is changed.
-- Rollback: 113-holiday-days.rollback.draft.sql
BEGIN;
CREATE FUNCTION public.brewsip_holiday_days(_from date, _to date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(private.is_active_user() AND private.has_any_access(), false)
     OR _from IS NULL OR _to IS NULL OR _to - _from > 62 THEN
    RETURN '[]'::jsonb;
  END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('store_id',h.store_id,'store_name',s.store_name,'day',h.day,
      'multiplier',h.multiplier) ORDER BY h.day, s.store_name)
    FROM private.store_holidays h JOIN public.stores s ON s.id=h.store_id
    WHERE h.day BETWEEN _from AND _to AND s.is_active
      AND (private.has_store_access(h.store_id) OR EXISTS (SELECT 1 FROM public.employees e
        WHERE e.user_id=auth.uid() AND private.v1_works_at(e.id, h.store_id)))), '[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION public.brewsip_holiday_days(date,date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_holiday_days(date,date) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
