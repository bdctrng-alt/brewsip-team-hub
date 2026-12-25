-- 81: Sinh nhật hôm nay on Tổng quan, for everybody at every store (Owner 2026-12-25).
-- brewsip_birthdays_today: name and home store of the people still working whose birthday is today in Vietnam.
--   No date or year of birth, no money. Born on 29/02: shown on 28/02 in years without that day.
-- New function only; no data and no existing function is changed.
-- Rollback: 81-birthdays-today.rollback.draft.sql
BEGIN;
CREATE FUNCTION public.brewsip_birthdays_today() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE today date := private.v1_now_vn()::date; days text[] := ARRAY[to_char(today,'MMDD')];
BEGIN
  -- An account that has not been given a store yet sees nobody.
  IF NOT coalesce(private.is_active_user() AND private.has_any_access(), false) THEN
    RETURN '[]'::jsonb;
  END IF;
  IF days[1]='0228' AND to_char(today+1,'MMDD')='0301' THEN days := days || '0229'::text; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'full_name',e.full_name,'store_name',s.store_name,
      'is_me',e.user_id IS NOT DISTINCT FROM auth.uid()) ORDER BY s.store_name, e.full_name)
    FROM public.employees e JOIN public.stores s ON s.id=e.store_id
    WHERE e.status='active' AND to_char(e.date_of_birth,'MMDD') = ANY(days)), '[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION public.brewsip_birthdays_today() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_birthdays_today() TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
