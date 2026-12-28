-- Rollback of 92: back to 91 (one merged 1.000.000đ fund from 2027).
BEGIN;
DO $do$
DECLARE d text := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure); s int; e int;
BEGIN
  s := position('  -- 92: from 2027 chuyên cần' in d);
  e := position('  END IF;' || chr(10) || '  SELECT coalesce(sum((p->>''hours'')::numeric), 0) INTO total_hours' in d);
  IF s = 0 OR e = 0 OR e < s THEN RAISE EXCEPTION '92 rollback: block not found'; END IF;
  EXECUTE left(d, s - 1) || substr(d, e + length('  END IF;' || chr(10)));
END $do$;
CREATE OR REPLACE FUNCTION private.v1_bonus_settings(_store uuid, _month text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT private.v1_bonus_settings(_store) || CASE WHEN _month < '2027-01' THEN jsonb_build_object('coef_bands',
    '[{"min": 105, "coef": 1.1}, {"min": 95, "coef": 1}, {"min": 90, "coef": 0.95}, {"min": 80, "coef": 0.85}, {"min": 70, "coef": 0.7}, {"min": 60, "coef": 0.5}]'::jsonb,
    'attendance_fund', 1000000)
    ELSE '{}'::jsonb END $$;
REVOKE ALL ON FUNCTION private.v1_bonus_settings(uuid, text) FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION private.v1_month_hours_all(uuid, text);
UPDATE public.bonus_settings SET performance_fund = 1000000, attendance_fund = 0, updated_at = now()
WHERE performance_fund = 500000 AND attendance_fund = 500000;
COMMIT;
