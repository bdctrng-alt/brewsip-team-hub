-- 91: Lower bonus coefficients below 90 points from 01/2027 (Owner 2026-12-28, "Hạ hệ số").
--  * 80–89: 0,85 → 0,75; 70–79: 0,7 → 0,55; 60–69: 0,5 → 0,35. From 90 points up nothing changes.
--  * bonus_settings is one row for every month, so months before 2027-01 keep the old scale through
--    private.v1_bonus_settings(store, month): December 2026 is computed as before even if its sheet is still open.
--    The separate attendance fund of 1.000.000đ that 85 merges away stays for those months as well.
--    Cài đặt shows and saves the scale that counts from 01/2027.
-- Approved sheets keep their own settings snapshot. Run after 85. Rollback: 91-lower-coefficients.rollback.draft.sql
BEGIN;
DO $do$ BEGIN
  IF to_regprocedure('private.v1_bonus_settings(uuid,text)') IS NOT NULL THEN RAISE EXCEPTION '91 already applied'; END IF;
  -- A scale changed by hand meanwhile must be looked at first, not overwritten.
  IF EXISTS (SELECT 1 FROM public.bonus_settings WHERE coef_bands <>
    '[{"min": 105, "coef": 1.1}, {"min": 95, "coef": 1}, {"min": 90, "coef": 0.95}, {"min": 80, "coef": 0.85}, {"min": 70, "coef": 0.7}, {"min": 60, "coef": 0.5}]'::jsonb)
    THEN RAISE EXCEPTION '91: the coefficient scale is not the expected one'; END IF;
END $do$;

CREATE FUNCTION private.v1_bonus_settings(_store uuid, _month text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT private.v1_bonus_settings(_store) || CASE WHEN _month < '2027-01' THEN jsonb_build_object('coef_bands',
    '[{"min": 105, "coef": 1.1}, {"min": 95, "coef": 1}, {"min": 90, "coef": 0.95}, {"min": 80, "coef": 0.85}, {"min": 70, "coef": 0.7}, {"min": 60, "coef": 0.5}]'::jsonb,
    'attendance_fund', 1000000)
    ELSE '{}'::jsonb END $$;
REVOKE ALL ON FUNCTION private.v1_bonus_settings(uuid, text) FROM PUBLIC, anon, authenticated, service_role;

DO $do$ DECLARE d text; r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_kpi_people(uuid,text,uuid)', 'private.v1_bonus_settings(_store)', 'private.v1_bonus_settings(_store, _month)'),
    ('private.v1_bonus_compute(uuid,text)', 'private.v1_bonus_settings(_store)', 'private.v1_bonus_settings(_store, _month)'),
    ('public.brewsip_my_kpi_month(text)', 'private.v1_bonus_settings(s.id)', 'private.v1_bonus_settings(s.id, _month)')) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 THEN RAISE EXCEPTION '91: % does not match once', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;

UPDATE public.bonus_settings SET updated_at = now(), coef_bands =
  '[{"min": 105, "coef": 1.1}, {"min": 95, "coef": 1}, {"min": 90, "coef": 0.95}, {"min": 80, "coef": 0.75}, {"min": 70, "coef": 0.55}, {"min": 60, "coef": 0.35}]' WHERE true;
ALTER TABLE public.bonus_settings ALTER COLUMN coef_bands SET DEFAULT
  '[{"min": 105, "coef": 1.1}, {"min": 95, "coef": 1}, {"min": 90, "coef": 0.95}, {"min": 80, "coef": 0.75}, {"min": 70, "coef": 0.55}, {"min": 60, "coef": 0.35}]';
COMMIT;
