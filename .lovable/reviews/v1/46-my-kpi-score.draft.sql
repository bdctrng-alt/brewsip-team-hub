-- 46: own KPI score on Tổng quan (Owner 2026-12-20 "Trang tổng quan của nhân viên hiện số điểm hiện có của
-- nhân viên để biết tầm quan trọng"). Read-only. For each store the person works at, takes their own line
-- from the live monthly bonus formula (private.v1_bonus_compute, same numbers as Bảng thưởng tháng) and
-- returns only points: KPI score, checklist score, violation points + list, bonus coefficient and the bands.
-- No money. People outside the bonus pool (Quản lý and above) get no row.
CREATE OR REPLACE FUNCTION public.brewsip_my_kpi_month(_month text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE me public.employees; s record; c jsonb; p jsonb; out jsonb := '[]'::jsonb;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' OR NOT private.is_active_user() THEN RETURN out; END IF;
  SELECT * INTO me FROM public.employees WHERE user_id = auth.uid() LIMIT 1;
  IF me.id IS NULL THEN RETURN out; END IF;
  FOR s IN SELECT st.id, st.store_name FROM public.stores st
           WHERE private.v1_store_active(st.id) AND (st.id = me.store_id OR private.v1_works_at(me.id, st.id))
           ORDER BY (st.id = me.store_id) DESC, st.store_name LOOP
    c := private.v1_bonus_compute(s.id, _month);
    SELECT x INTO p FROM jsonb_array_elements(coalesce(c->'people', '[]'::jsonb)) x WHERE x->>'employee_id' = me.id::text LIMIT 1;
    IF p IS NULL THEN CONTINUE; END IF;
    out := out || jsonb_build_object(
      'store_id', s.id, 'store_name', s.store_name, 'month', _month,
      'kpi_score', p->'kpi_score', 'checklist_score', p->'checklist_score',
      'tasks_done', p->'tasks_done', 'tasks_assigned', p->'tasks_assigned',
      'violation_points', p->'violation_points', 'violations', coalesce(p->'violations', '[]'::jsonb),
      'coef', p->'coef', 'coef_bands', c->'settings'->'coef_bands',
      'late_count', p->'late_count', 'eligible', p->'eligible', 'ineligible_reason', p->'ineligible_reason');
  END LOOP;
  RETURN out;
END $function$;

REVOKE ALL ON FUNCTION public.brewsip_my_kpi_month(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_my_kpi_month(text) TO authenticated;
