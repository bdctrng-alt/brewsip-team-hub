-- Undoes 74: every item is counted again.
BEGIN;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_stock_due(public.stock_items)', $a$i.is_active AND ($a$, $a$i.is_active AND i.counted AND ($a$),
    ('public.brewsip_stock_day(uuid,date)', $a$'count_every', i.count_every,$a$, $a$'count_every', i.count_every, 'counted', i.counted,$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$i.is_active AND i.kind = 'bought' AND$a$, $a$i.is_active AND i.counted AND i.kind = 'bought' AND$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$is_active = EXCLUDED.is_active;$a$, $a$is_active = EXCLUDED.is_active;
  UPDATE public.stock_items SET counted = (_data->>'counted')::boolean WHERE id = _id AND counted <> (_data->>'counted')::boolean;$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.b, '')) <> length(r.b) THEN RAISE EXCEPTION '74 rollback: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.b, r.a);
  END LOOP;
END $do$;
ALTER TABLE public.stock_items DROP COLUMN counted;
NOTIFY pgrst, 'reload schema';
COMMIT;
