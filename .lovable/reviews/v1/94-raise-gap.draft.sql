-- 94: at least 4 months between two raises (decision table of the partner report 2026-12-28, "từ lần thứ hai ít nhất 4 tháng",
-- marked Đồng ý; Owner the same day: "Báo cáo như vậy là xong"). Runs after 84 and 88; independent of 85–87 and 89–93.
--  * The first raise is not touched: Xuất sắc still after 2 months. Counted from the day the last raise took effect
--    (private.v1_last_raise: an approved proposal or a higher pay entered by hand); before that day + gap the level is "none"
--    and the reason names the day. After it, the finished months since the last raise count as before.
--  * raise_settings.gap_months, 0 = no gap, changed in "Cài đặt xét tăng lương". An older app leaves it as it is.
--  * Only the suggestion waits; a person can still propose and approve a raise.
-- Rollback: 94-raise-gap.rollback.draft.sql
BEGIN;
ALTER TABLE public.raise_settings ADD COLUMN gap_months int NOT NULL DEFAULT 4 CHECK (gap_months BETWEEN 0 AND 12);
DO $do$ DECLARE x record; d text; BEGIN
  FOR x IN SELECT * FROM (VALUES
    ('private.v1_raise_suggest(uuid,jsonb)', $a$         ELSE private.v1_raise_level($a$,
     $b$         -- 94: too soon after the last raise.
         WHEN (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date < (lr.d + make_interval(months => (SELECT s.gap_months FROM public.raise_settings s)))::date
         THEN jsonb_build_object('level', 'none', 'missing', jsonb_build_array(
           format('Đã tăng lương ngày %s. Hai lần tăng cách nhau ít nhất %s tháng, xét lại từ %s', to_char(lr.d,'DD/MM/YYYY'),
             (SELECT s.gap_months FROM public.raise_settings s),
             to_char(lr.d + make_interval(months => (SELECT s.gap_months FROM public.raise_settings s)),'DD/MM/YYYY'))))
         ELSE private.v1_raise_level($b$),
    ('public.brewsip_raise_settings_save(jsonb)', $a$no_show_months=coalesce((_s->>'no_show_months')::int, no_show_months),$a$,
     $b$no_show_months=coalesce((_s->>'no_show_months')::int, no_show_months), gap_months=coalesce((_s->>'gap_months')::int, gap_months),$b$)
  ) t(fn, a, b) LOOP
    d := pg_get_functiondef(x.fn::regprocedure);
    IF length(d) - length(replace(d, x.a, '')) <> length(x.a) THEN RAISE EXCEPTION '94: % is not the expected version', x.fn; END IF;
    EXECUTE replace(d, x.a, x.b);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
