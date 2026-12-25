-- 78: Kiểm hàng, whoever sent the count corrects single items until their own Ra ca (Owner 2026-12-25 "Tao nghĩ là cho sửa trước khi ra ca"). Needs 76.
-- No reason is asked ("chả cần hiện pop-up có đơn muộn hay là đếm nhầm"); who, when, the old and the new number stay in stock_changes. After Ra ca, on another day or for somebody else's count: Quản lý and up.
-- counted_at: the sender types what is left now, so the number is as of that moment, so deliveries and waste written down in between belong before it.
-- Rollback: 78-stock-count-own-fix.rollback.draft.sql
BEGIN;
ALTER TABLE public.stock_count_lines ADD COLUMN counted_at timestamptz;
CREATE FUNCTION private.v1_stock_count_latest(c public.stock_counts) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT c.voided_at IS NULL AND (c.at AT TIME ZONE 'Asia/Ho_Chi_Minh' - interval '5 hours')::date = private.v1_stock_today()
    AND NOT EXISTS (SELECT 1 FROM public.stock_counts x WHERE x.store_id = c.store_id AND x.voided_at IS NULL AND x.at > c.at) $$;
CREATE FUNCTION private.v1_stock_count_mine(c public.stock_counts) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT c.actor_id = auth.uid() AND private.v1_stock_count_latest(c) AND (NOT private.v1_stock_must_punch(c.store_id) AND NOT private.v1_on_shift(c.store_id)
    -- Not v1_on_shift alone: that one stays true for 30 minutes after Ra ca.
    OR EXISTS (SELECT 1 FROM public.attendance_records r JOIN public.employees e ON e.id = r.employee_id AND e.user_id = auth.uid()
      WHERE r.store_id = c.store_id AND r.check_in_at > now() - interval '16 hours' AND r.check_out_at IS NULL)) $$;
REVOKE ALL ON FUNCTION private.v1_stock_count_latest(public.stock_counts), private.v1_stock_count_mine(public.stock_counts) FROM PUBLIC, anon, authenticated;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_count_fix(uuid,uuid,numeric,numeric,text)', $a$why text := left(btrim(coalesce(_reason,'')), 500);$a$, $a$why text := left(btrim(coalesce(_reason,'')), 500); upto timestamptz; own boolean;$a$),
    ('public.brewsip_stock_count_fix(uuid,uuid,numeric,numeric,text)', $a$  PERFORM private.v1_stock_admin(c.store_id);$a$, $a$  own := coalesce(private.v1_stock_count_mine(c), false);
  IF own THEN PERFORM private.v1_stock_view(c.store_id);
  ELSIF c.actor_id = auth.uid() AND NOT private.v1_sched_admin(c.store_id) THEN RAISE EXCEPTION 'Chỉ tự sửa được trước khi Ra ca. Giờ cần sửa thì nhờ quản lý.' USING ERRCODE = '42501';
  ELSE PERFORM private.v1_stock_admin(c.store_id); END IF;$a$),
    ('public.brewsip_stock_count_fix(uuid,uuid,numeric,numeric,text)', $a$  IF why = '' THEN RAISE$a$, $a$  IF why = '' AND NOT own THEN RAISE$a$),
    ('public.brewsip_stock_count_fix(uuid,uuid,numeric,numeric,text)', $a$  UPDATE public.stock_count_lines SET qty = l.qty,$a$, $a$  -- The sender types what is left now, no reason asked. With a reason (Quản lý): still the time of the count.
  l.counted_at := CASE WHEN own AND why = '' THEN now() ELSE o.counted_at END; upto := coalesce(l.counted_at, c.at);
  IF l.total = 0 THEN UPDATE public.stock_moves m SET finished_at = upto WHERE m.item_id = _item AND m.action = 'make' AND m.finished_at IS NULL AND m.at <= upto;
  ELSIF o.total = 0 THEN UPDATE public.stock_moves m SET finished_at = NULL WHERE m.item_id = _item AND m.action = 'make' AND m.finished_at IN (c.at, o.counted_at); END IF;
  UPDATE public.stock_count_lines SET counted_at = l.counted_at, qty = l.qty,$a$),
    ('private.v1_stock_used(uuid,timestamptz)', $a$(SELECT c.at, c.work_date,$a$, $a$(SELECT coalesce(l.counted_at, c.at) AS at, c.work_date,$a$),
    ('private.v1_stock_used(uuid,timestamptz)', $a$lag(c.at) OVER w AS prev_at$a$, $a$lag(coalesce(l.counted_at, c.at)) OVER w AS prev_at$a$),
    ('private.v1_stock_recipe_used(public.stock_items,timestamptz)', $a$m.at > p.at AND m.at <= _at)$a$, $a$m.at > p.at AND m.at <= coalesce((SELECT l.counted_at FROM public.stock_count_lines l JOIN public.stock_counts c ON c.id = l.count_id WHERE l.item_id = i.id AND c.at = _at AND c.voided_at IS NULL), _at))$a$),
    ('private.v1_stock_recipe_used(public.stock_items,timestamptz)', $a$SELECT max(c.at) AS at$a$, $a$SELECT max(coalesce(l.counted_at, c.at)) AS at$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$private.v1_stock_moved(i.id, k.at, now(), ARRAY['in']) - private.v1_stock_moved(i.id, k.at, now(), ARRAY['waste','out'])$a$, $a$private.v1_stock_moved(i.id, coalesce(l.counted_at, k.at), now(), ARRAY['in']) - private.v1_stock_moved(i.id, coalesce(l.counted_at, k.at), now(), ARRAY['waste','out'])$a$),
    ('public.brewsip_stock_log(uuid,uuid,jsonb)', $a$(SELECT min(c.at) FROM$a$, $a$(SELECT min(coalesce(l.counted_at, c.at)) FROM$a$),
    ('public.brewsip_stock_log(uuid,uuid,jsonb)', $a$c.voided_at IS NULL AND c.at > back)$a$, $a$c.voided_at IS NULL AND coalesce(l.counted_at, c.at) > back)$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$FROM public.stock_count_lines l WHERE l.count_id = c.id))
$a$, $a$FROM public.stock_count_lines l WHERE l.count_id = c.id),
        'mine', CASE WHEN private.v1_stock_count_mine(c) THEN (SELECT jsonb_agg(jsonb_build_object('item_id', i.id, 'item', i.name, 'qty', l.qty, 'sub', l.sub, 'tare', l.tare, 'unit', l.unit, 'sub_unit', l.sub_unit) ORDER BY i.sort_order, i.created_at)
          FROM public.stock_count_lines l JOIN public.stock_items i ON i.id = l.item_id WHERE l.count_id = c.id) END)
$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '78: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
