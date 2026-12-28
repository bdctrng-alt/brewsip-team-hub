-- Rollback for 88: the functions and levels as after 87. Settings the Owner changed since are lost.
BEGIN;
DO $do$ DECLARE x record; d text; BEGIN
  FOR x IN SELECT * FROM (VALUES
    (1, 'public.brewsip_raise_settings_save(jsonb)', $a$'max_violations', (l->>'max_violations')::int,
      'max_late', (l->>'max_late')::int, 'max_self', (l->>'max_self')::int,$a$, $b$'max_violations', (l->>'max_violations')::int,$b$),
    (2, 'public.brewsip_raise_settings_save(jsonb)', $a$AND coalesce((l->>'max_violations')::int, 0) BETWEEN 0 AND 100
      AND coalesce((l->>'max_late')::int, 0) BETWEEN 0 AND 100 AND coalesce((l->>'max_self')::int, 0) BETWEEN 0 AND 100)$a$, $b$AND coalesce((l->>'max_violations')::int, 0) BETWEEN 0 AND 100)$b$),
    (3, 'public.brewsip_raise_settings_save(jsonb)', $a$WHERE x->>'key'=k;
    -- 88: an app without the new limits leaves them as they are.
    SELECT x INTO old FROM public.raise_settings s, jsonb_array_elements(s.levels) x WHERE x->>'key'=k;
    l := jsonb_build_object('max_late', old->'max_late', 'max_self', old->'max_self') || l;$a$, $b$WHERE x->>'key'=k;$b$),
    (4, 'public.brewsip_raise_settings_save(jsonb)', $a$DECLARE l jsonb; old jsonb; clean$a$, $b$DECLARE l jsonb; clean$b$),
    (5, 'private.v1_raise_level(jsonb,date,boolean,jsonb)', $a$    IF late > (l->>'max_late')::int THEN
      miss := miss || format('Có tháng đi muộn %s lần, chỉ cho phép %s', late, l->>'max_late'); END IF;
    IF own > (l->>'max_self')::int THEN
      miss := miss || format('Có tháng tự báo %s lỗi với khách, chỉ cho phép %s', own, l->>'max_self'); END IF;
    IF cardinality(miss) = 0 THEN$a$, $b$    IF cardinality(miss) = 0 THEN$b$),
    (6, 'private.v1_raise_level(jsonb,date,boolean,jsonb)', $a$(x->>'violations')::int AS vio, (x->>'late')::int AS late, (x->>'self_mistakes')::int AS own,$a$, $b$(x->>'violations')::int AS vio,$b$),
    (7, 'private.v1_raise_level(jsonb,date,boolean,jsonb)', $a$coalesce(sum(q.vio) FILTER (WHERE q.ok), 0),
      coalesce(max(q.late) FILTER (WHERE q.ok), 0), coalesce(max(q.own) FILTER (WHERE q.ok), 0)
    INTO fresh, scored, av, lo, hrs, vio, late, own$a$, $b$coalesce(sum(q.vio) FILTER (WHERE q.ok), 0)
    INTO fresh, scored, av, lo, hrs, vio$b$),
    (8, 'private.v1_raise_level(jsonb,date,boolean,jsonb)', $a$vio int; late int; own int; miss text[];$a$, $b$vio int; miss text[];$b$),
    (9, 'private.v1_raise_months(uuid,uuid)', $a$AND v.incident_date >= m.d0 AND v.incident_date < m.d1),
      -- 88: late more than 10 minutes, asked ahead or not, but not with a genuine reason.
      'late', (SELECT count(*) FROM public.attendance_records r WHERE r.employee_id=ppl.id
                 AND r.work_date >= m.d0 AND r.work_date < m.d1 AND private.v1_att_late(r) > 10
                 AND NOT (r.late_status IS NOT DISTINCT FROM 'excused'
                   AND (r.late_asked IS DISTINCT FROM 'early' OR r.late_violation_id IS NOT NULL))),
      'self_mistakes', (SELECT q.self FROM private.v1_mistakes_month(ppl.id, m.month) q)) ORDER BY m.n)$a$, $b$AND v.incident_date >= m.d0 AND v.incident_date < m.d1)) ORDER BY m.n)$b$)
  ) AS t(o, fn, a, b) ORDER BY o LOOP
    d := pg_get_functiondef(x.fn::regprocedure);
    IF length(d) - length(replace(d, x.a, '')) <> length(x.a) THEN RAISE EXCEPTION '88 rollback: % is not the expected version', x.fn; END IF;
    EXECUTE replace(d, x.a, x.b);
  END LOOP;
END $do$;
UPDATE public.raise_settings SET levels='[
  {"key":"excellent","months":2,"avg_min":98,"month_min":98,"max_violations":0,"hourly_add":3000,"base_pct":12},
  {"key":"very_good","months":3,"avg_min":95,"month_min":90,"max_violations":null,"hourly_add":2000,"base_pct":8},
  {"key":"good","months":4,"avg_min":92,"month_min":85,"max_violations":null,"hourly_add":1000,"base_pct":4}
]', updated_at=now() WHERE id IS NOT NULL;
NOTIFY pgrst, 'reload schema';
COMMIT;
