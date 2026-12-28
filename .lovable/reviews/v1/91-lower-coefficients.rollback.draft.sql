-- Rollback of 91: the old coefficients count for every month again. A scale edited by hand since then stays.
BEGIN;
DO $do$ DECLARE d text; r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_kpi_people(uuid,text,uuid)', 'private.v1_bonus_settings(_store, _month)', 'private.v1_bonus_settings(_store)'),
    ('private.v1_bonus_compute(uuid,text)', 'private.v1_bonus_settings(_store, _month)', 'private.v1_bonus_settings(_store)'),
    ('public.brewsip_my_kpi_month(text)', 'private.v1_bonus_settings(s.id, _month)', 'private.v1_bonus_settings(s.id)')) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 THEN RAISE EXCEPTION '91 rollback: % does not match once', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DROP FUNCTION private.v1_bonus_settings(uuid, text);
UPDATE public.bonus_settings SET updated_at = now(), coef_bands =
  '[{"min": 105, "coef": 1.1}, {"min": 95, "coef": 1}, {"min": 90, "coef": 0.95}, {"min": 80, "coef": 0.85}, {"min": 70, "coef": 0.7}, {"min": 60, "coef": 0.5}]'
  WHERE coef_bands = '[{"min": 105, "coef": 1.1}, {"min": 95, "coef": 1}, {"min": 90, "coef": 0.95}, {"min": 80, "coef": 0.75}, {"min": 70, "coef": 0.55}, {"min": 60, "coef": 0.35}]'::jsonb;
ALTER TABLE public.bonus_settings ALTER COLUMN coef_bands SET DEFAULT
  '[{"min": 105, "coef": 1.1}, {"min": 95, "coef": 1}, {"min": 90, "coef": 0.95}, {"min": 80, "coef": 0.85}, {"min": 70, "coef": 0.7}, {"min": 60, "coef": 0.5}]';
COMMIT;
