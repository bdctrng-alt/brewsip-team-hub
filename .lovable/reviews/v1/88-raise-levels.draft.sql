-- 88 — Xét tăng lương: "Xuất sắc" only for the truly excellent, normal good work every 4–6 months.
-- Owner 2026-12-28: "2 tháng một lần chỉ dành cho những bạn thật sự xuất sắc", "bình thường 4 tháng hoặc 5 tháng thì tăng 2.000",
-- then "6 tháng tăng 1.000 một giờ".
-- Runs after 84 (no-show pause), 86 (late_asked) and 87 (v1_mistakes_month).
--  * Xuất sắc: 2 months, every month from 100 points, no violation, at most 2 late arrivals a month (asked ahead or
--    not) and at most 1 own-reported mistake with a customer a month. +3.000đ/giờ, as before.
--  * Rất tốt: 4 months (was 3), +2.000đ. Tốt: 6 months (was 4), +1.000đ and 4% as before.
--  * Two new optional limits per level: max_late, max_self (per month, null = no limit). A month with more fails.
-- A late arrival with a genuine reason (marked Có phép without "xin trước", or an accepted explanation) does not count.
-- The app before this one still works: when it saves the settings without the new limits, the stored ones stay.
-- Rollback: 88-raise-levels.rollback.draft.sql
BEGIN;
DO $do$
DECLARE x record; d text;
BEGIN
  IF (SELECT levels FROM public.raise_settings) <> '[
    {"key":"excellent","months":2,"avg_min":98,"month_min":98,"max_violations":0,"hourly_add":3000,"base_pct":12},
    {"key":"very_good","months":3,"avg_min":95,"month_min":90,"max_violations":null,"hourly_add":2000,"base_pct":8},
    {"key":"good","months":4,"avg_min":92,"month_min":85,"max_violations":null,"hourly_add":1000,"base_pct":4}]'::jsonb THEN
    RAISE EXCEPTION '88: the Owner has changed the raise settings, set the new levels by hand'; END IF;
  FOR x IN SELECT * FROM (VALUES
    (1, 'private.v1_raise_months(uuid,uuid)',
      $a$AND v.incident_date >= m.d0 AND v.incident_date < m.d1)) ORDER BY m.n)$a$,
      $b$AND v.incident_date >= m.d0 AND v.incident_date < m.d1),
      -- 88: late more than 10 minutes, asked ahead or not, but not with a genuine reason.
      'late', (SELECT count(*) FROM public.attendance_records r WHERE r.employee_id=ppl.id
                 AND r.work_date >= m.d0 AND r.work_date < m.d1 AND private.v1_att_late(r) > 10
                 AND NOT (r.late_status IS NOT DISTINCT FROM 'excused'
                   AND (r.late_asked IS DISTINCT FROM 'early' OR r.late_violation_id IS NOT NULL))),
      'self_mistakes', (SELECT q.self FROM private.v1_mistakes_month(ppl.id, m.month) q)) ORDER BY m.n)$b$),
    (2, 'private.v1_raise_level(jsonb,date,boolean,jsonb)', $a$vio int; miss text[];$a$, $b$vio int; late int; own int; miss text[];$b$),
    (3, 'private.v1_raise_level(jsonb,date,boolean,jsonb)',
      $a$coalesce(sum(q.vio) FILTER (WHERE q.ok), 0)
    INTO fresh, scored, av, lo, hrs, vio$a$,
      $b$coalesce(sum(q.vio) FILTER (WHERE q.ok), 0),
      coalesce(max(q.late) FILTER (WHERE q.ok), 0), coalesce(max(q.own) FILTER (WHERE q.ok), 0)
    INTO fresh, scored, av, lo, hrs, vio, late, own$b$),
    (4, 'private.v1_raise_level(jsonb,date,boolean,jsonb)', $a$(x->>'violations')::int AS vio,$a$,
      $b$(x->>'violations')::int AS vio, (x->>'late')::int AS late, (x->>'self_mistakes')::int AS own,$b$),
    (5, 'private.v1_raise_level(jsonb,date,boolean,jsonb)', $a$    IF cardinality(miss) = 0 THEN$a$,
      $b$    IF late > (l->>'max_late')::int THEN
      miss := miss || format('Có tháng đi muộn %s lần, chỉ cho phép %s', late, l->>'max_late'); END IF;
    IF own > (l->>'max_self')::int THEN
      miss := miss || format('Có tháng tự báo %s lỗi với khách, chỉ cho phép %s', own, l->>'max_self'); END IF;
    IF cardinality(miss) = 0 THEN$b$),
    (6, 'public.brewsip_raise_settings_save(jsonb)', $a$DECLARE l jsonb; clean$a$, $b$DECLARE l jsonb; old jsonb; clean$b$),
    (7, 'public.brewsip_raise_settings_save(jsonb)', $a$WHERE x->>'key'=k;$a$,
      $b$WHERE x->>'key'=k;
    -- 88: an app without the new limits leaves them as they are.
    SELECT x INTO old FROM public.raise_settings s, jsonb_array_elements(s.levels) x WHERE x->>'key'=k;
    l := jsonb_build_object('max_late', old->'max_late', 'max_self', old->'max_self') || l;$b$),
    (8, 'public.brewsip_raise_settings_save(jsonb)', $a$AND coalesce((l->>'max_violations')::int, 0) BETWEEN 0 AND 100)$a$,
      $b$AND coalesce((l->>'max_violations')::int, 0) BETWEEN 0 AND 100
      AND coalesce((l->>'max_late')::int, 0) BETWEEN 0 AND 100 AND coalesce((l->>'max_self')::int, 0) BETWEEN 0 AND 100)$b$),
    (9, 'public.brewsip_raise_settings_save(jsonb)', $a$'max_violations', (l->>'max_violations')::int,$a$,
      $b$'max_violations', (l->>'max_violations')::int,
      'max_late', (l->>'max_late')::int, 'max_self', (l->>'max_self')::int,$b$)
  ) AS t(o, fn, a, b) ORDER BY o LOOP
    d := pg_get_functiondef(x.fn::regprocedure);
    IF length(d) - length(replace(d, x.a, '')) <> length(x.a) THEN RAISE EXCEPTION '88: % is not the expected version (step %)', x.fn, x.o; END IF;
    EXECUTE replace(d, x.a, x.b);
  END LOOP;
END $do$;
UPDATE public.raise_settings SET levels='[
  {"key":"excellent","months":2,"avg_min":100,"month_min":100,"max_violations":0,"max_late":2,"max_self":1,"hourly_add":3000,"base_pct":12},
  {"key":"very_good","months":4,"avg_min":95,"month_min":90,"max_violations":null,"max_late":null,"max_self":null,"hourly_add":2000,"base_pct":8},
  {"key":"good","months":6,"avg_min":92,"month_min":85,"max_violations":null,"max_late":null,"max_self":null,"hourly_add":1000,"base_pct":4}
]', updated_at=now() WHERE id IS NOT NULL;
NOTIFY pgrst, 'reload schema';
COMMIT;
