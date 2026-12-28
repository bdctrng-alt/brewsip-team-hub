-- Rollback of 94: no minimum time between two raises.
BEGIN;
DO $do$ DECLARE x record; d text; BEGIN
  FOR x IN SELECT * FROM (VALUES
    ('private.v1_raise_suggest(uuid,jsonb)', $b$         -- 94: too soon after the last raise.
         WHEN (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date < (lr.d + make_interval(months => (SELECT s.gap_months FROM public.raise_settings s)))::date
         THEN jsonb_build_object('level', 'none', 'missing', jsonb_build_array(
           format('Đã tăng lương ngày %s. Hai lần tăng cách nhau ít nhất %s tháng, xét lại từ %s', to_char(lr.d,'DD/MM/YYYY'),
             (SELECT s.gap_months FROM public.raise_settings s),
             to_char(lr.d + make_interval(months => (SELECT s.gap_months FROM public.raise_settings s)),'DD/MM/YYYY'))))
         ELSE private.v1_raise_level($b$, $a$         ELSE private.v1_raise_level($a$),
    ('public.brewsip_raise_settings_save(jsonb)', $b$no_show_months=coalesce((_s->>'no_show_months')::int, no_show_months), gap_months=coalesce((_s->>'gap_months')::int, gap_months),$b$,
     $a$no_show_months=coalesce((_s->>'no_show_months')::int, no_show_months),$a$)
  ) t(fn, a, b) LOOP
    d := pg_get_functiondef(x.fn::regprocedure);
    IF length(d) - length(replace(d, x.a, '')) <> length(x.a) THEN RAISE EXCEPTION '94 rollback: % is not the expected version', x.fn; END IF;
    EXECUTE replace(d, x.a, x.b);
  END LOOP;
END $do$;
ALTER TABLE public.raise_settings DROP COLUMN gap_months;
NOTIFY pgrst, 'reload schema';
COMMIT;
