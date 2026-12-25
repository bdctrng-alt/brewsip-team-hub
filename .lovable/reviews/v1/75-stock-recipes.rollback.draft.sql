-- Undoes 75. The recipes and the mark made_only stay in their table and column, unused (drop both by hand before running 75 again).
BEGIN;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_day(uuid,date)', $a$'counted', i.counted,$a$, $a$'counted', i.counted, 'made_only', mgr AND i.made_only,
        'recipe', CASE WHEN mgr THEN (SELECT jsonb_agg(jsonb_build_object('item', w.item_id, 'qty', w.qty, 'unit', w.unit, 'per', w.per_unit) ORDER BY w.created_at, w.id) FROM public.stock_recipes w WHERE w.made_id = i.id AND w.ended_at IS NULL) END,$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$'usual', a.usual * u.days,$a$, $a$'usual', a.usual * u.days, 'per', i.sub_per_unit, 'made_only', i.made_only, 'recipe', CASE WHEN l.unit = i.unit THEN private.v1_stock_recipe_used(i, c.at) END,$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$AND counted <> (_data->>'counted')::boolean;$a$, $a$AND counted <> (_data->>'counted')::boolean;
  PERFORM private.v1_stock_recipe_save(_id, _store, _data->'recipe');$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.b, '')) <> length(r.b) THEN RAISE EXCEPTION '75 rollback: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.b, r.a);
  END LOOP;
END $do$;
DROP FUNCTION private.v1_stock_recipe_save(uuid, uuid, jsonb);
DROP FUNCTION private.v1_stock_recipe_used(public.stock_items, timestamptz);
NOTIFY pgrst, 'reload schema';
COMMIT;
