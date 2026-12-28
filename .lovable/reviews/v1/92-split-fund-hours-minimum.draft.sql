-- 92: from 01/2027 the 1.000.000đ fund is two halves (Owner 2026-12-28, card "Chỉ mất phần chuyên cần"):
--  * 500.000đ hiệu suất: hours × KPI coefficient, no hour minimum (performance_fund).
--  * 500.000đ chuyên cần: the same split (hours × KPI coefficient), only for people with at least 100 hours that
--    month (part-time) or 200 hours (full-time) (attendance_fund; bonus_settings.part_time_min_hours /
--    full_time_hours). Hours at all stores of that month count together for the minimum; each store still pays
--    by the hours worked there. No −10% per late arrival (late arrivals already cost KPI points).
--  * A no-show in the month loses both halves (85 and this); a repeat no-show loses everything (89).
--    Their hours stay in the totals, so a lost share stays with the store.
--  * Revenue fund 2.000.000đ unchanged, no hour minimum.
--  * 2026 months keep the old rules: v1_bonus_settings(store, month) gives performance 1.000.000đ and the old
--    attendance fund 1.000.000đ (attendance coefficient, −10% per late arrival) before 2027-01.
-- Runs after 91. Approved sheets keep their stored figures. Rollback: 92-split-fund-hours-minimum.rollback.draft.sql
BEGIN;
DO $do$ BEGIN
  IF position($a$'attendance_fund', 1000000)$a$ in pg_get_functiondef('private.v1_bonus_settings(uuid,text)'::regprocedure)) = 0
    THEN RAISE EXCEPTION '92: run 91 first'; END IF;
  IF position('hours_all' in pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure)) > 0 THEN RAISE EXCEPTION '92 already applied'; END IF;
END $do$;

-- Only rows still in 85's merged state (1.000.000 + 0) change; a row the Owner set differently stays.
UPDATE public.bonus_settings SET performance_fund = 500000, attendance_fund = 500000, updated_at = now()
WHERE performance_fund = 1000000 AND attendance_fund = 0;

CREATE OR REPLACE FUNCTION private.v1_bonus_settings(_store uuid, _month text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT private.v1_bonus_settings(_store) || CASE WHEN _month < '2027-01' THEN jsonb_build_object('coef_bands',
    '[{"min": 105, "coef": 1.1}, {"min": 95, "coef": 1}, {"min": 90, "coef": 0.95}, {"min": 80, "coef": 0.85}, {"min": 70, "coef": 0.7}, {"min": 60, "coef": 0.5}]'::jsonb,
    'attendance_fund', 1000000, 'performance_fund', 1000000)
    ELSE '{}'::jsonb END $$;
REVOKE ALL ON FUNCTION private.v1_bonus_settings(uuid, text) FROM PUBLIC, anon, authenticated, service_role;

-- Hours of a person in a month at all stores (the timesheets the bonus uses).
CREATE FUNCTION private.v1_month_hours_all(_employee uuid, _month text) RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT coalesce(sum(ts.hours), 0) FROM public.monthly_timesheets ts WHERE ts.employee_id = _employee AND ts.month = _month $$;
REVOKE ALL ON FUNCTION private.v1_month_hours_all(uuid, text) FROM PUBLIC, anon, authenticated, service_role;

DO $do$
DECLARE d text := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure);
  a text := $a$  SELECT coalesce(sum((p->>'hours')::numeric), 0) INTO total_hours$a$;
BEGIN
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION '92: v1_bonus_compute is not the expected version'; END IF;
  EXECUTE replace(d, a, $b$  -- 92: from 2027 chuyên cần = same split as hiệu suất, from 100 h (part-time) / 200 h (full-time), all stores together.
  IF d0 >= DATE '2027-01-01' THEN
    people := coalesce((SELECT jsonb_agg(p || jsonb_build_object('hours_all', h.hours_all, 'hours_needed', h.need,
        'attendance_ok', h.ok, 'attendance_coef', CASE WHEN h.ok THEN p->'coef' ELSE to_jsonb(0) END,
        'attendance_reason', CASE WHEN h.ok THEN NULL
          WHEN p->>'kind'='probation' THEN 'Thử việc'
          WHEN (p->>'no_show')::boolean THEN 'Tự ý bỏ ca'
          WHEN NOT (p->>'eligible')::boolean THEN coalesce(p->>'ineligible_reason', 'Không đủ điều kiện')
          ELSE 'Chưa đủ ' || trim(to_char(h.need, 'FM999990.##')) || ' giờ' END))
      FROM jsonb_array_elements(people) p
      CROSS JOIN LATERAL (SELECT x.hours_all, x.need, (p->>'eligible')::boolean AND NOT (p->>'no_show')::boolean AND x.hours_all >= x.need AS ok
        FROM (SELECT private.v1_month_hours_all((p->>'employee_id')::uuid, _month) AS hours_all,
          CASE WHEN p->>'kind'='full_time' THEN (cfg->>'full_time_hours')::numeric ELSE (cfg->>'part_time_min_hours')::numeric END AS need) x) h), '[]'::jsonb);
  END IF;
$b$ || a);
END $do$;
COMMIT;
