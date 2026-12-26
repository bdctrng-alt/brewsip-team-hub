-- 83: Kiểm hàng can be sent with only some items filled in (Owner 2026-12-26 "Phải kiểm tất cả thì mới lưu được, mới gửi được. Sửa lại ra."). Needs 78.
-- A blank item gets no line: "chưa kiểm", never 0. "Đã dùng" of an item runs from the last time that item was counted. At least one item is needed.
-- What was left blank can be filled in later with the same rules as a correction: the sender until Ra ca, afterwards Quản lý and up with a reason. The report lists it as 'missing'.
-- Rollback: 83-stock-count-partial.rollback.draft.sql
BEGIN;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_count(uuid,uuid,jsonb,boolean)', $a$x := _lines->(i.id::text); n := n + 1;$a$, $a$x := _lines->(i.id::text);$a$),
    ('public.brewsip_stock_count(uuid,uuid,jsonb,boolean)', $a$THEN RAISE EXCEPTION 'Chưa nhập “%”. Hết thì gõ 0.', i.name; END IF;$a$, $a$THEN CONTINUE; END IF; -- left blank = not counted tonight, never 0
    n := n + 1;$a$),
    ('public.brewsip_stock_count(uuid,uuid,jsonb,boolean)', $a$RAISE EXCEPTION 'Danh sách kiểm hàng chưa có món nào'$a$, $a$RAISE EXCEPTION 'Chưa nhập số của món nào. Gõ ít nhất một món rồi gửi.'$a$),
    ('public.brewsip_stock_count_fix(uuid,uuid,numeric,numeric,text)', $a$IF o.item_id IS NULL OR c.voided_at IS NOT NULL THEN$a$, $a$IF c.id IS NULL OR c.voided_at IS NOT NULL OR o.item_id IS NULL AND NOT EXISTS (SELECT 1 FROM public.stock_items s WHERE s.id = _item AND s.store_id = c.store_id AND s.is_active AND s.counted) THEN$a$),
    ('public.brewsip_stock_count_fix(uuid,uuid,numeric,numeric,text)', $a$  UPDATE public.stock_count_lines SET counted_at$a$, $a$  -- An item left blank when the count was sent is filled in now.
  IF o.item_id IS NULL THEN l.count_id := c.id; INSERT INTO public.stock_count_lines SELECT l.*; END IF;
  UPDATE public.stock_count_lines SET counted_at$a$),
    ('public.brewsip_stock_count_fix(uuid,uuid,numeric,numeric,text)', $a$'count_fix', private.v1_stock_text(o.qty, o.unit, o.sub, o.sub_unit),$a$, $a$'count_fix', CASE WHEN o.item_id IS NULL THEN 'chưa kiểm' ELSE private.v1_stock_text(o.qty, o.unit, o.sub, o.sub_unit) END,$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$    'need', coalesce(($a$, $a$    'missing', coalesce((SELECT jsonb_agg(jsonb_build_object('item_id', i.id, 'item', i.name, 'unit', i.unit, 'sub_unit', i.sub_unit, 'tare', coalesce(i.tare, 0)) ORDER BY i.sort_order, i.created_at)
      FROM public.stock_items i WHERE i.store_id = c.store_id AND i.is_active AND i.counted AND i.count_every = 'day' AND i.created_at <= c.at AND NOT EXISTS (SELECT 1 FROM public.stock_count_lines l WHERE l.count_id = c.id AND l.item_id = i.id)), '[]'),
    'need', coalesce(($a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '83: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
