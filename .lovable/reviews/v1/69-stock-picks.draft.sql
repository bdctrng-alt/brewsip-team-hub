-- 69: Kho, the numbers on the buttons of a made item (Owner 2026-12-25: "chỗ này nên cho chỉnh linh động"). Needs 68.
-- NULL = 1 to 6 as before. An app version that does not send "picks" leaves them as they are. Rollback: 69-stock-picks.rollback.draft.sql
BEGIN;
ALTER TABLE public.stock_items ADD COLUMN picks numeric(6,1)[] CHECK (cardinality(picks) BETWEEN 1 AND 12 AND array_position(picks, NULL) IS NULL AND 0 < ALL(picks) AND 1000 >= ALL(picks));
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_day(uuid,date)', $a$'tap', i.tap,$a$, $a$'tap', i.tap, 'picks', i.picks,$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$batch_unit, tap, shelf_hours, is_active, created_by)$a$, $a$batch_unit, tap, picks, shelf_hours, is_active, created_by)$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$CASE WHEN made THEN coalesce(_data->>'tap', 'one') END,$a$,
      $a$CASE WHEN made THEN coalesce(_data->>'tap', 'one') END, CASE WHEN made AND jsonb_typeof(_data->'picks') = 'array' THEN ARRAY(SELECT z.v::numeric FROM jsonb_array_elements_text(_data->'picks') z(v)) END,$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$tap = EXCLUDED.tap,$a$,
      $a$tap = EXCLUDED.tap, picks = CASE WHEN _data ? 'picks' THEN EXCLUDED.picks ELSE public.stock_items.picks END,$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '69: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
SET LOCAL check_function_bodies = on;
NOTIFY pgrst, 'reload schema';
COMMIT;
