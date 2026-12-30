-- Undoes 105: whole numbers only again. Counts already sent keep their numbers.
BEGIN;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_day(uuid,date)', $a$'counted', i.counted,$a$, $a$'counted', i.counted, 'decimals', i.decimals,$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$AND counted <> (_data->>'counted')::boolean;$a$, $a$AND counted <> (_data->>'counted')::boolean;
  UPDATE public.stock_items SET decimals = (_data->>'decimals')::boolean WHERE id = _id AND decimals <> (_data->>'decimals')::boolean;$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.b, '')) <> length(r.b) THEN RAISE EXCEPTION '105 rollback: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.b, r.a);
  END LOOP;
END $do$;
ALTER TABLE public.stock_items DROP COLUMN decimals;
NOTIFY pgrst, 'reload schema';
COMMIT;
