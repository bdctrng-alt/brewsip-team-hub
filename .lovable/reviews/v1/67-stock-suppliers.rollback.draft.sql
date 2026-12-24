-- Takes 67 back; run it before the rollback of 66. Suppliers and order sizes are lost: export stock_items first.
BEGIN;
-- The report is changed in steps that only parse together.
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_day(uuid,date)', $a$'level_qty', i.level_qty, 'supplier', i.supplier, 'order_min', i.order_min,$a$, $a$'level_qty', i.level_qty,$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$count_every, level_qty, supplier, order_min, batch_unit, tap, shelf_hours, is_active, created_by)$a$, $a$count_every, level_qty, batch_unit, tap, shelf_hours, is_active, created_by)$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$(_data->>'level_qty')::numeric, btrim(coalesce(_data->>'supplier','')), CASE WHEN NOT made THEN (_data->>'order_min')::numeric END,$a$, $a$(_data->>'level_qty')::numeric,$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$level_qty = EXCLUDED.level_qty, supplier = EXCLUDED.supplier, order_min = EXCLUDED.order_min,$a$, $a$level_qty = EXCLUDED.level_qty,$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$'supplier', n.supplier, 'suggest', CASE WHEN n.why IS NOT NULL THEN greatest(CASE WHEN n.level_qty > coalesce(n.have, 0) THEN ceil(n.level_qty - coalesce(n.have, 0)) END, n.order_min) END)$a$,
      $a$'suggest', CASE WHEN n.level_qty > coalesce(n.have, 0) THEN ceil(n.level_qty - coalesce(n.have, 0)) END)$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$FROM (SELECT w.*, w.supplier <> '' AND bool_or(w.why IS NOT NULL) OVER (PARTITION BY lower(w.supplier)) AS together FROM (SELECT i.*, h.have,$a$, $a$FROM (SELECT i.*, h.have,$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$o.closed_at IS NULL)) w) n
      WHERE n.why IS NOT NULL OR n.together)$a$, $a$o.closed_at IS NULL)) n
      WHERE n.why IS NOT NULL)$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '67: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
ALTER TABLE public.stock_items DROP COLUMN supplier, DROP COLUMN order_min;
NOTIFY pgrst, 'reload schema';
COMMIT;
