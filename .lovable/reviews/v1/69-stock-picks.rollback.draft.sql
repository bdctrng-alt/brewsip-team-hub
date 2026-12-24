-- Inverse of 69-stock-picks.draft.sql. Run it before 68's.
BEGIN;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_day(uuid,date)', $a$'tap', i.tap, 'picks', i.picks,$a$, $a$'tap', i.tap,$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$batch_unit, tap, picks, shelf_hours, is_active, created_by)$a$, $a$batch_unit, tap, shelf_hours, is_active, created_by)$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$CASE WHEN made THEN coalesce(_data->>'tap', 'one') END, CASE WHEN made AND jsonb_typeof(_data->'picks') = 'array' THEN ARRAY(SELECT z.v::numeric FROM jsonb_array_elements_text(_data->'picks') z(v)) END,$a$, $a$CASE WHEN made THEN coalesce(_data->>'tap', 'one') END,$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$tap = EXCLUDED.tap, picks = CASE WHEN _data ? 'picks' THEN EXCLUDED.picks ELSE public.stock_items.picks END,$a$, $a$tap = EXCLUDED.tap,$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '69 rollback: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
ALTER TABLE public.stock_items DROP COLUMN picks;
NOTIFY pgrst, 'reload schema';
COMMIT;
