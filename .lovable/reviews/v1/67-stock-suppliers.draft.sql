-- 67: Kho, what to order (Owner 2026-12-25). Needs 66. Each bought item gets a supplier and "each time order at least":
-- milk with a level of 15 and 7 or 6 left both say "order 10", because nobody delivers odd small numbers. When one item of a supplier is needed
-- the list also shows that supplier's other items, so one delivery carries them all. Rollback: 67-stock-suppliers.rollback.draft.sql
BEGIN;
ALTER TABLE public.stock_items ADD COLUMN supplier text NOT NULL DEFAULT '' CHECK (length(supplier) <= 60), ADD COLUMN order_min numeric(12,2) CHECK (order_min > 0);
-- The report is changed in steps that only parse together.
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_day(uuid,date)', $a$'level_qty', i.level_qty,$a$, $a$'level_qty', i.level_qty, 'supplier', i.supplier, 'order_min', i.order_min,$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$count_every, level_qty, batch_unit, tap, shelf_hours, is_active, created_by)$a$, $a$count_every, level_qty, supplier, order_min, batch_unit, tap, shelf_hours, is_active, created_by)$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$(_data->>'level_qty')::numeric,$a$, $a$(_data->>'level_qty')::numeric, btrim(coalesce(_data->>'supplier','')), CASE WHEN NOT made THEN (_data->>'order_min')::numeric END,$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$level_qty = EXCLUDED.level_qty,$a$, $a$level_qty = EXCLUDED.level_qty, supplier = EXCLUDED.supplier, order_min = EXCLUDED.order_min,$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$'suggest', CASE WHEN n.level_qty > coalesce(n.have, 0) THEN ceil(n.level_qty - coalesce(n.have, 0)) END)$a$,
      $a$'supplier', n.supplier, 'suggest', CASE WHEN n.why IS NOT NULL THEN greatest(CASE WHEN n.level_qty > coalesce(n.have, 0) THEN ceil(n.level_qty - coalesce(n.have, 0)) END, n.order_min) END)$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$FROM (SELECT i.*, h.have,$a$, $a$FROM (SELECT w.*, w.supplier <> '' AND bool_or(w.why IS NOT NULL) OVER (PARTITION BY lower(w.supplier)) AS together FROM (SELECT i.*, h.have,$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$o.closed_at IS NULL)) n
      WHERE n.why IS NOT NULL)$a$, $a$o.closed_at IS NULL)) w) n
      WHERE n.why IS NOT NULL OR n.together)$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '67: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
