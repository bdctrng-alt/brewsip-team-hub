-- 68: Kho, taking a bill in quickly (Owner 2026-12-25: staff photograph the bill, Quản lý enters it from the photo, it must be easy and fast).
-- Needs 67. The bill keeps who delivered it, items without a supplier learn it from the first bill, and Quản lý sees how much came last time.
-- Rollback: 68-stock-bill-entry.rollback.draft.sql
BEGIN;
ALTER TABLE public.stock_bills ADD COLUMN supplier text NOT NULL DEFAULT '' CHECK (length(supplier) <= 60);
DROP FUNCTION public.brewsip_stock_bill_done(uuid,jsonb);
CREATE FUNCTION public.brewsip_stock_bill_done(_bill uuid, _lines jsonb, _supplier text DEFAULT '') RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE b public.stock_bills; x jsonb; i public.stock_items; o public.stock_orders; q numeric; s numeric; sup text := btrim(coalesce(_supplier, ''));
BEGIN
  SELECT * INTO b FROM public.stock_bills WHERE id = _bill FOR UPDATE;
  PERFORM private.v1_stock_admin(b.store_id);
  IF b.voided_at IS NOT NULL OR b.done_at IS NOT NULL THEN RAISE EXCEPTION 'Bill này đã có người nhập hoặc đã bỏ. Hãy tải lại trang.'; END IF;
  IF jsonb_typeof(_lines) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Danh sách món không hợp lệ'; END IF;
  IF length(sup) > 60 THEN RAISE EXCEPTION 'Tên chỗ giao tối đa 60 ký tự'; END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(_lines) LOOP
    SELECT * INTO i FROM public.stock_items z WHERE z.id = (x->>'item')::uuid AND z.store_id = b.store_id AND z.kind = 'bought';
    IF i.id IS NULL THEN RAISE EXCEPTION 'Món này không còn trong danh sách. Hãy tải lại trang.'; END IF;
    q := private.v1_stock_num((x->>'qty')::numeric); s := CASE WHEN i.sub_unit IS NULL THEN 0 ELSE private.v1_stock_num((x->>'sub')::numeric) END;
    o := NULL;
    IF x->>'order' IS NOT NULL THEN
      SELECT * INTO o FROM public.stock_orders z WHERE z.id = (x->>'order')::uuid AND z.item_id = i.id FOR UPDATE;
      IF o.id IS NULL OR o.closed_at IS NOT NULL THEN RAISE EXCEPTION '“%” đã có người nhận rồi. Hãy tải lại trang.', i.name; END IF;
      UPDATE public.stock_orders SET closed_at = now() WHERE id = o.id;
    ELSIF q = 0 AND s = 0 THEN RAISE EXCEPTION 'Nhập số lượng cho “%”', i.name; END IF;
    INSERT INTO public.stock_moves(id, store_id, item_id, action, work_date, at, actor_id, qty, sub, unit, sub_unit, order_id, bill_id)
      VALUES (gen_random_uuid(), b.store_id, i.id, 'in', b.work_date, b.at, auth.uid(), q, s, i.unit, i.sub_unit, o.id, b.id);
    -- Nobody fills in suppliers by hand: the first bill tells where an item is bought.
    IF sup <> '' AND q + s > 0 THEN UPDATE public.stock_items SET supplier = sup WHERE id = i.id AND supplier = ''; END IF;
  END LOOP;
  UPDATE public.stock_bills SET done_at = now(), done_by = auth.uid(), supplier = sup WHERE id = b.id;
END $$;
REVOKE ALL ON FUNCTION public.brewsip_stock_bill_done(uuid,jsonb,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_stock_bill_done(uuid,jsonb,text) TO authenticated;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_day(uuid,date)', $a$'level_qty', i.level_qty,$a$, $a$'level_qty', i.level_qty, 'last_in', CASE WHEN mgr THEN (SELECT m.qty FROM public.stock_moves m WHERE m.item_id = i.id AND m.action = 'in' AND m.qty > 0 AND m.voided_at IS NULL ORDER BY m.at DESC LIMIT 1) END,$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$'paths', b.paths,$a$, $a$'paths', b.paths, 'supplier', b.supplier,$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '68: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
