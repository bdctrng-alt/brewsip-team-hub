-- 89: Tái phạm tự ý bỏ ca = no bonus that month (Owner 2026-12-28, "Cách sửa cũng ok đấy" on the 7-staff test).
-- Runs after 85 and 87 (patches the text they leave in private.v1_bonus_compute; each patch must match once).
--  * A month with an APPROVED violation named "Tự ý bỏ ca (tái phạm)" (SQL 84: name contains "bỏ ca" and
--    "tái phạm"; excused/cancelled ones are 'rejected') at any store: no share of the revenue fund, of the
--    hiệu suất + chuyên cần fund, of the old attendance fund, and no 50.000đ shift bonuses
--    (reason "Tái phạm tự ý bỏ ca trong tháng"). Their hours stay in the totals, so the money is kept, not shared.
--  * A first no-show stays as in 85 (loses only the hiệu suất + chuyên cần share). Birthday 100.000đ unchanged.
-- Approved sheets keep their stored figures. Rollback: 89-repeat-no-show-no-bonus.rollback.draft.sql
BEGIN;
CREATE FUNCTION private.v1_no_show_repeat_month(_employee uuid, _from date, _to date) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.violation_records v
    WHERE v.employee_id = _employee AND v.status = 'approved' AND v.incident_date >= _from AND v.incident_date < _to
      AND lower(v.rule_snapshot->>'violation_name') LIKE '%bỏ ca%' AND lower(v.rule_snapshot->>'violation_name') LIKE '%tái phạm%') $$;
REVOKE ALL ON FUNCTION private.v1_no_show_repeat_month(uuid, date, date) FROM PUBLIC, anon, authenticated, service_role;

DO $do$
DECLARE d text := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure); p text[]; i int;
BEGIN
  p := ARRAY[
    $a$private.v1_no_show_month((p->>'employee_id')::uuid, d0, d1))) FROM$a$,
    $a$private.v1_no_show_month((p->>'employee_id')::uuid, d0, d1), 'no_show_repeat', private.v1_no_show_repeat_month((p->>'employee_id')::uuid, d0, d1))) FROM$a$,
    $a$'coef', p->'coef', 'eligible', p->'eligible')) FROM$a$,
    $a$'coef', p->'coef', 'eligible', (p->>'eligible')::boolean AND NOT (p->>'no_show_repeat')::boolean)) FROM$a$,
    $a$'eligible', p->'attendance_ok')) FROM$a$,
    $a$'eligible', coalesce((p->>'attendance_ok')::boolean, false) AND NOT (p->>'no_show_repeat')::boolean)) FROM$a$,
    $a$      WHEN NOT per.reached THEN 'Ca chưa đạt doanh thu'$a$,
    $a$      WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(people) p WHERE p->>'employee_id'=per.who::text AND (p->>'no_show_repeat')::boolean) THEN 'Tái phạm tự ý bỏ ca trong tháng'
      WHEN NOT per.reached THEN 'Ca chưa đạt doanh thu'$a$];
  IF position('no_show_repeat' in d) > 0 THEN RAISE EXCEPTION '89 already applied'; END IF;
  FOR i IN 1..array_length(p, 1) BY 2 LOOP
    IF length(d) - length(replace(d, p[i], '')) <> length(p[i]) THEN RAISE EXCEPTION '89: v1_bonus_compute is not the expected version (patch %)', (i + 1) / 2; END IF;
    d := replace(d, p[i], p[i + 1]);
  END LOOP;
  EXECUTE d;
END $do$;
COMMIT;
