-- 65: Kho hôm nay (Owner 2026-12-25). Replaces the paper stock book and the in/out book; FABi stays the place for debts and recipes.
--  * "Ghi nhanh": batches made (one tap), goods received, thrown away, sent to the other store, last bottle/pack opened.
--    Moving something from the shelf to the bar is NOT written down. A batch does not take ingredients off: Rich and Whip go into many items.
--  * "Kiểm hàng": what is left at closing, every daily item each night, the others once a week. Box weight is taken off by the app.
--  * Used = left last time + received - thrown away - sent away - left now. Compared with the store's own usual use, never with a recipe.
--  * Staff never see earlier numbers when counting. Corrections are made by Quản lý and above, with a reason, and the old number stays.
-- Only new tables and functions; nothing that exists is changed. Rollback: 65-stock.rollback.draft.sql
BEGIN;
CREATE TABLE public.stock_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id),
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 80),
  -- made = the store makes it itself (kem mặn, phin); bought = comes from a supplier.
  kind text NOT NULL DEFAULT 'bought' CHECK (kind IN ('bought','made')),
  area text NOT NULL DEFAULT '' CHECK (length(area) <= 40),
  sort_order int NOT NULL DEFAULT 0,
  -- Counted as "4 gói + 120 g": unit = gói, sub_unit = g, sub_per_unit = how many g in one gói.
  unit text NOT NULL CHECK (length(btrim(unit)) BETWEEN 1 AND 20),
  sub_unit text CHECK (length(btrim(sub_unit)) BETWEEN 1 AND 20),
  sub_per_unit numeric(12,2) CHECK (sub_per_unit > 0),
  -- Weight of the empty box, taken off what the scale shows.
  tare numeric(12,2) CHECK (tare > 0),
  count_every text NOT NULL DEFAULT 'week' CHECK (count_every IN ('day','week')),
  level_qty numeric(12,2) CHECK (level_qty > 0),
  -- Only for made items: what one tap writes down.
  batch_unit text CHECK (length(btrim(batch_unit)) BETWEEN 1 AND 20),
  tap text CHECK (tap IN ('one','pick','type')),
  shelf_hours numeric(6,1) CHECK (shelf_hours BETWEEN 0.5 AND 2000),
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (kind = 'bought' OR (batch_unit IS NOT NULL AND tap IS NOT NULL)),
  CHECK (sub_per_unit IS NULL OR sub_unit IS NOT NULL)
);
CREATE UNIQUE INDEX stock_items_name ON public.stock_items(store_id, lower(btrim(name)));
CREATE TABLE public.stock_orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id),
  item_id uuid NOT NULL REFERENCES public.stock_items(id),
  qty numeric(12,2) NOT NULL CHECK (qty > 0),
  unit text NOT NULL,
  ordered_at timestamptz NOT NULL DEFAULT now(),
  ordered_by uuid NOT NULL,
  closed_at timestamptz,
  cancelled boolean NOT NULL DEFAULT false
);
CREATE INDEX stock_orders_open ON public.stock_orders(store_id) WHERE closed_at IS NULL;
CREATE TABLE public.stock_moves (
  id uuid PRIMARY KEY,
  seq bigint GENERATED ALWAYS AS IDENTITY,
  store_id uuid NOT NULL REFERENCES public.stores(id),
  item_id uuid NOT NULL REFERENCES public.stock_items(id),
  action text NOT NULL CHECK (action IN ('make','in','waste','out','last')),
  work_date date NOT NULL,
  at timestamptz NOT NULL DEFAULT now(),
  actor_id uuid NOT NULL,
  qty numeric(12,2) NOT NULL DEFAULT 0 CHECK (qty >= 0),
  sub numeric(12,2) NOT NULL DEFAULT 0 CHECK (sub >= 0),
  unit text NOT NULL,
  sub_unit text,
  reason text CHECK (reason IN ('expired','spoiled','wrong','spilled','other')),
  note text NOT NULL DEFAULT '' CHECK (length(note) <= 500),
  order_id uuid REFERENCES public.stock_orders(id),
  expires_at timestamptz,
  -- A batch is over: used up, thrown away, or counted as nothing left.
  finished_at timestamptz,
  voided_at timestamptz,
  voided_by uuid
);
CREATE INDEX stock_moves_day ON public.stock_moves(store_id, work_date);
CREATE INDEX stock_moves_item ON public.stock_moves(item_id, at);
CREATE TABLE public.stock_counts (
  id uuid PRIMARY KEY,
  store_id uuid NOT NULL REFERENCES public.stores(id),
  work_date date NOT NULL,
  at timestamptz NOT NULL DEFAULT now(),
  actor_id uuid NOT NULL,
  voided_at timestamptz,
  voided_by uuid
);
CREATE UNIQUE INDEX stock_counts_day ON public.stock_counts(store_id, work_date) WHERE voided_at IS NULL;
CREATE TABLE public.stock_count_lines (
  count_id uuid NOT NULL REFERENCES public.stock_counts(id),
  item_id uuid NOT NULL REFERENCES public.stock_items(id),
  -- As typed (with the box); total = in the item's unit, without the box. NULL total: "1 dây = bao nhiêu cái" is not set yet.
  qty numeric(12,2) NOT NULL CHECK (qty >= 0),
  sub numeric(12,2) NOT NULL DEFAULT 0 CHECK (sub >= 0),
  tare numeric(12,2) NOT NULL DEFAULT 0,
  unit text NOT NULL,
  sub_unit text,
  total numeric(14,4),
  PRIMARY KEY (count_id, item_id)
);
CREATE INDEX stock_count_lines_item ON public.stock_count_lines(item_id);
CREATE TABLE public.stock_changes (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  store_id uuid NOT NULL REFERENCES public.stores(id),
  work_date date NOT NULL,
  item_id uuid REFERENCES public.stock_items(id),
  what text NOT NULL CHECK (what IN ('move_fix','move_undo','count_fix','count_reopen')),
  old_value text NOT NULL DEFAULT '',
  new_value text NOT NULL DEFAULT '',
  reason text NOT NULL DEFAULT '',
  at timestamptz NOT NULL DEFAULT now(),
  actor_id uuid NOT NULL
);
CREATE INDEX stock_changes_day ON public.stock_changes(store_id, work_date);
CREATE TRIGGER v1_updated BEFORE UPDATE ON public.stock_items FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER v1_audit AFTER INSERT OR UPDATE OR DELETE ON public.stock_items FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
ALTER TABLE public.stock_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_moves ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_counts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_count_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_changes ENABLE ROW LEVEL SECURITY;
-- No policy and no grant: read and written only through the functions below.
REVOKE ALL ON public.stock_items, public.stock_orders, public.stock_moves, public.stock_counts, public.stock_count_lines, public.stock_changes FROM PUBLIC, anon, authenticated;

-- Closing work after midnight still belongs to the evening before.
CREATE FUNCTION private.v1_stock_today() RETURNS date LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$ SELECT (private.v1_now_vn() - interval '5 hours')::date $$;
CREATE FUNCTION private.v1_stock_view(_store uuid) RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF _store IS NULL OR NOT private.v1_store_active(_store) OR NOT private.has_store_access(_store) THEN
    RAISE EXCEPTION 'Bạn không có quyền xem kho của cửa hàng này' USING ERRCODE = '42501'; END IF;
END $$;
CREATE FUNCTION private.v1_stock_admin(_store uuid) RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.v1_stock_view(_store);
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên làm được việc này' USING ERRCODE = '42501'; END IF;
END $$;
-- Same rule as ticking the checklist: where the store has a counter QR, staff must have checked in.
CREATE FUNCTION private.v1_stock_must_punch(_store uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT NOT private.v1_sched_admin(_store) AND NOT private.v1_on_shift(_store)
    AND EXISTS (SELECT 1 FROM public.kiosk_devices v WHERE v.store_id = _store AND v.revoked_at IS NULL) $$;
CREATE FUNCTION private.v1_stock_worker(_store uuid) RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.v1_stock_view(_store);
  IF private.v1_stock_must_punch(_store) THEN RAISE EXCEPTION 'Bạn cần quét QR ở quầy và bấm Vào ca trước khi ghi' USING ERRCODE = '42501'; END IF;
END $$;
CREATE FUNCTION private.v1_stock_num(_v numeric) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
BEGIN
  IF _v IS NULL THEN RETURN 0; END IF;
  IF _v < 0 OR _v > 1000000 OR _v::text = 'NaN' THEN RAISE EXCEPTION 'Số lượng không hợp lệ'; END IF;
  RETURN round(_v, 2);
END $$;
CREATE FUNCTION private.v1_stock_text(_qty numeric, _unit text, _sub numeric, _sub_unit text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE WHEN _sub > 0 THEN CASE WHEN _qty > 0 THEN trim_scale(_qty) || ' ' || _unit || ' + ' ELSE '' END || trim_scale(_sub) || ' ' || coalesce(_sub_unit, '')
    ELSE trim_scale(_qty) || ' ' || _unit END $$;
-- Everything in the item's unit. NULL when it cannot be worked out.
CREATE FUNCTION private.v1_stock_total(i public.stock_items, _qty numeric, _sub numeric, _tare numeric) RETURNS numeric LANGUAGE sql STABLE SET search_path = '' AS $$
  SELECT CASE WHEN i.sub_unit IS NULL THEN greatest(0, _qty - _tare) WHEN _sub = 0 THEN _qty
    WHEN i.sub_per_unit IS NULL THEN NULL ELSE _qty + greatest(0, _sub - _tare) / i.sub_per_unit END $$;

-- One line of "Ghi nhanh".
CREATE FUNCTION public.brewsip_stock_log(_id uuid, _store uuid, _data jsonb) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE i public.stock_items; o public.stock_orders; act text := _data->>'action'; q numeric := private.v1_stock_num((_data->>'qty')::numeric);
  s numeric := private.v1_stock_num((_data->>'sub')::numeric); note text := left(btrim(coalesce(_data->>'note','')), 500); why text := nullif(_data->>'reason','');
  batch uuid := (_data->>'batch')::uuid;
BEGIN
  PERFORM private.v1_stock_worker(_store);
  -- The same tap sent twice.
  IF EXISTS (SELECT 1 FROM public.stock_moves m WHERE m.id = _id AND m.store_id = _store AND m.actor_id = auth.uid()) THEN RETURN; END IF;
  SELECT * INTO i FROM public.stock_items x WHERE x.id = (_data->>'item')::uuid AND x.store_id = _store FOR UPDATE;
  IF i.id IS NULL OR NOT i.is_active THEN RAISE EXCEPTION 'Món này không còn trong danh sách. Hãy tải lại trang.'; END IF;
  IF act IS NULL OR act NOT IN ('make','in','waste','out','last') THEN RAISE EXCEPTION 'Không rõ cần ghi gì'; END IF;
  IF act = 'make' AND i.kind <> 'made' OR act IN ('in','last') AND i.kind <> 'bought' THEN RAISE EXCEPTION 'Món này không ghi kiểu đó được'; END IF;
  IF act = 'make' OR i.sub_unit IS NULL THEN s := 0; END IF;
  IF act = 'last' THEN q := 0; s := 0;
    IF EXISTS (SELECT 1 FROM public.stock_moves m WHERE m.item_id = i.id AND m.action = 'last' AND m.voided_at IS NULL
        AND NOT EXISTS (SELECT 1 FROM public.stock_moves n WHERE n.item_id = i.id AND n.action = 'in' AND n.qty + n.sub > 0 AND n.voided_at IS NULL AND n.at > m.at)) THEN
      RAISE EXCEPTION 'Món này đã có người báo rồi'; END IF;
  END IF;
  IF (_data->>'order') IS NOT NULL THEN
    SELECT * INTO o FROM public.stock_orders x WHERE x.id = (_data->>'order')::uuid AND x.item_id = i.id FOR UPDATE;
    IF act <> 'in' OR o.id IS NULL THEN RAISE EXCEPTION 'Không tìm thấy món đã đặt. Hãy tải lại trang.'; END IF;
    IF o.closed_at IS NOT NULL THEN RAISE EXCEPTION 'Món này vừa có người nhận rồi'; END IF;
    UPDATE public.stock_orders SET closed_at = now() WHERE id = o.id;
  ELSIF act <> 'last' AND q = 0 AND s = 0 THEN RAISE EXCEPTION 'Nhập số lượng'; END IF;
  IF act = 'waste' THEN
    IF why IS NULL THEN RAISE EXCEPTION 'Chọn lý do đổ bỏ'; END IF;
    IF why = 'other' AND note = '' THEN RAISE EXCEPTION 'Ghi rõ lý do khác là gì'; END IF;
  ELSE why := NULL; END IF;
  INSERT INTO public.stock_moves(id, store_id, item_id, action, work_date, actor_id, qty, sub, unit, sub_unit, reason, note, order_id, expires_at)
    VALUES (_id, _store, i.id, act, private.v1_stock_today(), auth.uid(), q, s, CASE WHEN act = 'make' THEN i.batch_unit ELSE i.unit END,
      CASE WHEN act <> 'make' THEN i.sub_unit END, why, note, o.id, CASE WHEN act = 'make' THEN now() + i.shelf_hours * interval '1 hour' END);
  IF act = 'waste' AND batch IS NOT NULL THEN
    UPDATE public.stock_moves SET finished_at = now() WHERE id = batch AND item_id = i.id AND action = 'make' AND finished_at IS NULL; END IF;
END $$;
-- "Đã dùng hết" on a batch that is about to expire.
CREATE FUNCTION public.brewsip_stock_batch_done(_move uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.v1_stock_worker((SELECT m.store_id FROM public.stock_moves m WHERE m.id = _move));
  UPDATE public.stock_moves SET finished_at = now() WHERE id = _move AND action = 'make' AND finished_at IS NULL;
END $$;
CREATE FUNCTION private.v1_stock_can_undo(m public.stock_moves) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT m.voided_at IS NULL AND m.actor_id = auth.uid() AND m.at > now() - interval '10 minutes' $$;
-- _qty NULL = take the entry back; otherwise write the right number. Own entry: 10 minutes, back only. Later: Quản lý and above, with a reason.
CREATE FUNCTION public.brewsip_stock_fix(_move uuid, _reason text DEFAULT '', _qty numeric DEFAULT NULL, _sub numeric DEFAULT NULL) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE m public.stock_moves; why text := left(btrim(coalesce(_reason,'')), 500); q numeric := private.v1_stock_num(_qty); s numeric := private.v1_stock_num(_sub);
BEGIN
  SELECT * INTO m FROM public.stock_moves WHERE id = _move FOR UPDATE;
  PERFORM private.v1_stock_view(m.store_id);
  IF m.voided_at IS NOT NULL THEN RAISE EXCEPTION 'Lần ghi này đã bỏ rồi'; END IF;
  IF _qty IS NOT NULL OR NOT private.v1_stock_can_undo(m) THEN
    IF NOT private.v1_sched_admin(m.store_id) THEN RAISE EXCEPTION 'Quá 10 phút hoặc không phải bạn ghi. Nhờ quản lý sửa giúp.' USING ERRCODE = '42501'; END IF;
    IF why = '' THEN RAISE EXCEPTION 'Ghi lý do sửa'; END IF;
  END IF;
  IF _qty IS NULL THEN
    UPDATE public.stock_moves SET voided_at = now(), voided_by = auth.uid() WHERE id = m.id;
    UPDATE public.stock_orders SET closed_at = NULL WHERE id = m.order_id AND NOT cancelled;
  ELSE
    IF m.action = 'last' THEN RAISE EXCEPTION 'Mục này không có số lượng để sửa'; END IF;
    IF m.sub_unit IS NULL THEN s := 0; END IF;
    IF q = 0 AND s = 0 AND m.order_id IS NULL THEN RAISE EXCEPTION 'Nhập số lượng, hoặc bấm Bỏ lần ghi này'; END IF;
    UPDATE public.stock_moves SET qty = q, sub = s WHERE id = m.id;
  END IF;
  INSERT INTO public.stock_changes(store_id, work_date, item_id, what, old_value, new_value, reason, actor_id)
    VALUES (m.store_id, m.work_date, m.item_id, CASE WHEN _qty IS NULL THEN 'move_undo' ELSE 'move_fix' END, private.v1_stock_text(m.qty, m.unit, m.sub, m.sub_unit),
      CASE WHEN _qty IS NOT NULL THEN private.v1_stock_text(q, m.unit, s, m.sub_unit) ELSE '' END, why, auth.uid());
END $$;

CREATE FUNCTION private.v1_stock_moved(_item uuid, _from timestamptz, _to timestamptz, _actions text[]) RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce(sum(m.qty + CASE WHEN m.sub > 0 THEN m.sub / i.sub_per_unit ELSE 0 END), 0)
  FROM public.stock_moves m JOIN public.stock_items i ON i.id = m.item_id
  WHERE m.item_id = _item AND m.action = ANY(_actions) AND m.voided_at IS NULL AND m.at > _from AND m.at <= _to AND m.unit = i.unit $$;
-- What one count says about one item: used since the count before. Made items have no "used": batches are not weighed.
CREATE FUNCTION private.v1_stock_used(_item uuid, _before timestamptz) RETURNS TABLE(at timestamptz, work_date date, total numeric, prev numeric, came numeric, gone numeric, used numeric, days int)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT x.at, x.work_date, x.total, x.prev, v.came, v.gone, CASE WHEN i.kind = 'bought' AND x.unit = x.prev_unit THEN x.prev + v.came - v.gone - x.total END, x.work_date - x.prev_date
  FROM (SELECT c.at, c.work_date, l.total, l.unit, lag(l.total) OVER w AS prev, lag(l.unit) OVER w AS prev_unit, lag(c.at) OVER w AS prev_at, lag(c.work_date) OVER w AS prev_date
      FROM public.stock_count_lines l JOIN public.stock_counts c ON c.id = l.count_id WHERE l.item_id = _item AND c.voided_at IS NULL AND c.at <= _before WINDOW w AS (ORDER BY c.at)
      ORDER BY c.at DESC LIMIT 8) x
    JOIN public.stock_items i ON i.id = _item
    CROSS JOIN LATERAL (SELECT private.v1_stock_moved(_item, x.prev_at, x.at, ARRAY['in']) AS came, private.v1_stock_moved(_item, x.prev_at, x.at, ARRAY['waste','out']) AS gone) v
  ORDER BY x.at DESC $$;
-- Weekly items are due when nobody counted them in the last 7 days; so the first night everything is counted.
CREATE FUNCTION private.v1_stock_due(i public.stock_items) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT i.is_active AND (i.count_every = 'day' OR NOT EXISTS (SELECT 1 FROM public.stock_count_lines l JOIN public.stock_counts c ON c.id = l.count_id
    WHERE l.item_id = i.id AND c.voided_at IS NULL AND c.work_date > private.v1_stock_today() - 7)) $$;
CREATE FUNCTION private.v1_stock_line(i public.stock_items, _qty numeric, _sub numeric) RETURNS public.stock_count_lines LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE l public.stock_count_lines; weighed numeric;
BEGIN
  l.item_id := i.id; l.unit := i.unit; l.sub_unit := i.sub_unit; l.qty := private.v1_stock_num(_qty);
  l.sub := CASE WHEN i.sub_unit IS NULL THEN 0 ELSE private.v1_stock_num(_sub) END;
  weighed := CASE WHEN i.sub_unit IS NULL THEN l.qty ELSE l.sub END;
  l.tare := CASE WHEN weighed > 0 THEN coalesce(i.tare, 0) ELSE 0 END;
  IF weighed > 0 AND weighed < l.tare THEN RAISE EXCEPTION '%: % nhẹ hơn cả vỏ hộp (%). Đặt cả hộp lên cân, hết thì gõ 0.', i.name, trim_scale(weighed), trim_scale(l.tare); END IF;
  l.total := private.v1_stock_total(i, l.qty, l.sub, l.tare);
  RETURN l;
END $$;
-- The closing count. Answers {"check": [item ids]} instead of saving when a number looks mistyped, until _sure.
CREATE FUNCTION public.brewsip_stock_count(_id uuid, _store uuid, _lines jsonb, _sure boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE i public.stock_items; l public.stock_count_lines; x jsonb; p record; odd uuid[] := '{}'; n int := 0; all_lines public.stock_count_lines[] := '{}'; today date := private.v1_stock_today();
BEGIN
  PERFORM private.v1_stock_worker(_store);
  PERFORM pg_advisory_xact_lock(hashtextextended('brewsip-stock:' || _store, 0));
  IF EXISTS (SELECT 1 FROM public.stock_counts c WHERE c.id = _id AND c.store_id = _store AND c.actor_id = auth.uid()) THEN RETURN jsonb_build_object('ok', true); END IF;
  IF EXISTS (SELECT 1 FROM public.stock_counts c WHERE c.store_id = _store AND c.work_date = today AND c.voided_at IS NULL) THEN RAISE EXCEPTION 'Tối nay đã có người gửi kiểm hàng rồi. Cần sửa thì nhờ quản lý.'; END IF;
  IF NOT private.v1_sched_admin(_store) AND private.v1_now_vn() < today + time '17:00' THEN RAISE EXCEPTION 'Kiểm hàng cuối ngày gửi được từ 17 giờ'; END IF;
  FOR i IN SELECT * FROM public.stock_items s WHERE s.store_id = _store AND private.v1_stock_due(s) ORDER BY s.sort_order, s.created_at LOOP
    x := _lines->(i.id::text); n := n + 1;
    IF x IS NULL OR x->>'qty' IS NULL AND x->>'sub' IS NULL THEN RAISE EXCEPTION 'Chưa nhập “%”. Hết thì gõ 0.', i.name; END IF;
    l := private.v1_stock_line(i, (x->>'qty')::numeric, (x->>'sub')::numeric); l.count_id := _id;
    all_lines := all_lines || l;
    SELECT u.total, private.v1_stock_moved(i.id, u.at, now(), ARRAY['in']) AS came, private.v1_stock_moved(i.id, u.at, now(), ARRAY['waste','out']) AS gone, today - u.work_date AS days,
        (SELECT avg(a.used / a.days) FROM private.v1_stock_used(i.id, now()) a WHERE a.used IS NOT NULL AND a.days > 0) AS usual,
        (SELECT count(a.used) FROM private.v1_stock_used(i.id, now()) a) AS known
      INTO p FROM private.v1_stock_used(i.id, now()) u LIMIT 1;
    IF i.kind = 'bought' AND (l.total > (p.total + p.came) * 1.05 + 0.5 OR (p.known >= 3 AND p.total + p.came - p.gone - l.total > 2 * p.usual * greatest(p.days, 1) + 1)) THEN odd := odd || i.id; END IF;
  END LOOP;
  IF n = 0 THEN RAISE EXCEPTION 'Danh sách kiểm hàng chưa có món nào'; END IF;
  IF cardinality(odd) > 0 AND NOT coalesce(_sure, false) THEN RETURN jsonb_build_object('check', to_jsonb(odd)); END IF;
  INSERT INTO public.stock_counts(id, store_id, work_date, actor_id) VALUES (_id, _store, today, auth.uid());
  INSERT INTO public.stock_count_lines SELECT * FROM unnest(all_lines);
  -- Nothing left: its batches are over, no more expiry warning.
  UPDATE public.stock_moves m SET finished_at = now() FROM unnest(all_lines) z WHERE m.item_id = z.item_id AND m.action = 'make' AND m.finished_at IS NULL AND z.total = 0;
  RETURN jsonb_build_object('ok', true);
END $$;
CREATE FUNCTION public.brewsip_stock_count_fix(_count uuid, _item uuid, _qty numeric, _sub numeric, _reason text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE c public.stock_counts; o public.stock_count_lines; l public.stock_count_lines; i public.stock_items; why text := left(btrim(coalesce(_reason,'')), 500);
BEGIN
  SELECT * INTO c FROM public.stock_counts WHERE id = _count FOR UPDATE;
  PERFORM private.v1_stock_admin(c.store_id);
  IF why = '' THEN RAISE EXCEPTION 'Ghi lý do sửa'; END IF;
  IF _qty IS NULL AND _sub IS NULL THEN RAISE EXCEPTION 'Nhập số lượng, hết thì gõ 0'; END IF;
  SELECT * INTO o FROM public.stock_count_lines WHERE count_id = c.id AND item_id = _item;
  IF o.item_id IS NULL OR c.voided_at IS NOT NULL THEN RAISE EXCEPTION 'Không tìm thấy số đã kiểm. Hãy tải lại trang.'; END IF;
  SELECT * INTO i FROM public.stock_items WHERE id = _item;
  l := private.v1_stock_line(i, _qty, _sub);
  UPDATE public.stock_count_lines SET qty = l.qty, sub = l.sub, tare = l.tare, unit = l.unit, sub_unit = l.sub_unit, total = l.total WHERE count_id = c.id AND item_id = _item;
  INSERT INTO public.stock_changes(store_id, work_date, item_id, what, old_value, new_value, reason, actor_id)
    VALUES (c.store_id, c.work_date, _item, 'count_fix', private.v1_stock_text(o.qty, o.unit, o.sub, o.sub_unit), private.v1_stock_text(l.qty, l.unit, l.sub, l.sub_unit), why, auth.uid());
END $$;
-- The whole count was wrong (sent too early): the old one stays in the history, staff can count again. Today only.
CREATE FUNCTION public.brewsip_stock_count_reopen(_count uuid, _reason text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE c public.stock_counts; why text := left(btrim(coalesce(_reason,'')), 500);
BEGIN
  SELECT * INTO c FROM public.stock_counts WHERE id = _count FOR UPDATE;
  PERFORM private.v1_stock_admin(c.store_id);
  IF why = '' THEN RAISE EXCEPTION 'Ghi lý do kiểm lại'; END IF;
  IF c.voided_at IS NOT NULL OR c.work_date <> private.v1_stock_today() THEN RAISE EXCEPTION 'Chỉ cho kiểm lại được trong ngày. Ngày cũ thì sửa từng món.'; END IF;
  UPDATE public.stock_counts SET voided_at = now(), voided_by = auth.uid() WHERE id = c.id;
  INSERT INTO public.stock_changes(store_id, work_date, what, reason, actor_id) VALUES (c.store_id, c.work_date, 'count_reopen', why, auth.uid());
END $$;

CREATE FUNCTION public.brewsip_stock_order(_store uuid, _lines jsonb) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE x jsonb; i public.stock_items; q numeric;
BEGIN
  PERFORM private.v1_stock_admin(_store);
  PERFORM pg_advisory_xact_lock(hashtextextended('brewsip-stock:' || _store, 0));
  IF jsonb_typeof(_lines) <> 'array' OR jsonb_array_length(_lines) = 0 THEN RAISE EXCEPTION 'Chọn ít nhất một món'; END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(_lines) LOOP
    SELECT * INTO i FROM public.stock_items s WHERE s.id = (x->>'item')::uuid AND s.store_id = _store AND s.is_active AND s.kind = 'bought';
    IF i.id IS NULL THEN RAISE EXCEPTION 'Món này không còn trong danh sách. Hãy tải lại trang.'; END IF;
    q := private.v1_stock_num((x->>'qty')::numeric);
    IF q = 0 THEN RAISE EXCEPTION 'Nhập số lượng đặt cho “%”', i.name; END IF;
    IF EXISTS (SELECT 1 FROM public.stock_orders o WHERE o.item_id = i.id AND o.closed_at IS NULL) THEN RAISE EXCEPTION '“%” đã đặt rồi, đang chờ hàng về', i.name; END IF;
    INSERT INTO public.stock_orders(store_id, item_id, qty, unit, ordered_by) VALUES (_store, i.id, q, i.unit, auth.uid());
  END LOOP;
END $$;
CREATE FUNCTION public.brewsip_stock_order_cancel(_order uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.v1_stock_admin((SELECT o.store_id FROM public.stock_orders o WHERE o.id = _order));
  UPDATE public.stock_orders SET closed_at = now(), cancelled = true WHERE id = _order AND closed_at IS NULL;
END $$;

CREATE FUNCTION private.v1_stock_move_json(m public.stock_moves) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('id', m.id, 'item_id', m.item_id, 'item', i.name, 'action', m.action, 'at', m.at, 'by', private.v1_person_label(m.actor_id), 'qty', m.qty, 'sub', m.sub,
    'unit', m.unit, 'sub_unit', m.sub_unit, 'reason', m.reason, 'note', m.note, 'ordered', (SELECT o.qty FROM public.stock_orders o WHERE o.id = m.order_id), 'expires_at', m.expires_at,
    'finished', m.finished_at IS NOT NULL, 'can_undo', private.v1_stock_can_undo(m)) FROM public.stock_items i WHERE i.id = m.item_id $$;
-- What everybody at the store sees: buttons, goods on the way, batches near expiry, what is written down today, what to count.
CREATE FUNCTION public.brewsip_stock_day(_store uuid, _date date DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE mgr boolean; today date := private.v1_stock_today(); d date;
BEGIN
  PERFORM private.v1_stock_view(_store);
  mgr := private.v1_sched_admin(_store);
  d := CASE WHEN mgr THEN least(coalesce(_date, today), today) ELSE today END;
  RETURN jsonb_build_object('date', d, 'today', today, 'can_manage', mgr, 'must_punch', private.v1_stock_must_punch(_store),
    'items', coalesce((SELECT jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'kind', i.kind, 'area', i.area, 'unit', i.unit, 'sub_unit', i.sub_unit, 'sub_per_unit', i.sub_per_unit,
        'tare', i.tare, 'count_every', i.count_every, 'level_qty', i.level_qty, 'batch_unit', i.batch_unit, 'tap', i.tap, 'shelf_hours', i.shelf_hours, 'sort_order', i.sort_order,
        'is_active', i.is_active, 'due', private.v1_stock_due(i)) ORDER BY i.sort_order, i.created_at) FROM public.stock_items i WHERE i.store_id = _store AND (i.is_active OR mgr)), '[]'),
    'orders', coalesce((SELECT jsonb_agg(jsonb_build_object('id', o.id, 'item_id', o.item_id, 'item', i.name, 'qty', o.qty, 'unit', o.unit, 'at', o.ordered_at, 'by', private.v1_person_label(o.ordered_by))
        ORDER BY i.sort_order, i.created_at) FROM public.stock_orders o JOIN public.stock_items i ON i.id = o.item_id WHERE o.store_id = _store AND o.closed_at IS NULL), '[]'),
    'moves', coalesce((SELECT jsonb_agg(private.v1_stock_move_json(m) ORDER BY m.seq DESC) FROM public.stock_moves m WHERE m.store_id = _store AND m.work_date = d AND m.voided_at IS NULL), '[]'),
    'expiring', coalesce((SELECT jsonb_agg(private.v1_stock_move_json(m) ORDER BY m.expires_at) FROM public.stock_moves m WHERE m.store_id = _store AND m.action = 'make' AND m.voided_at IS NULL
        AND m.finished_at IS NULL AND m.expires_at BETWEEN now() - interval '7 days' AND now() + interval '12 hours'), '[]'),
    'count', (SELECT jsonb_build_object('id', c.id, 'at', c.at, 'by', private.v1_person_label(c.actor_id), 'lines', (SELECT count(*) FROM public.stock_count_lines l WHERE l.count_id = c.id))
        FROM public.stock_counts c WHERE c.store_id = _store AND c.work_date = d AND c.voided_at IS NULL));
END $$;
-- For Quản lý and above: the count of a day with what was used, what to order now, and every correction of that day.
CREATE FUNCTION public.brewsip_stock_report(_store uuid, _date date DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE d date := coalesce(_date, private.v1_stock_today()); c public.stock_counts;
BEGIN
  PERFORM private.v1_stock_admin(_store);
  SELECT * INTO c FROM public.stock_counts x WHERE x.store_id = _store AND x.work_date = d AND x.voided_at IS NULL;
  RETURN jsonb_build_object('date', d, 'count_id', c.id, 'counted_at', c.at, 'counted_by', private.v1_person_label(c.actor_id),
    'last_count', (SELECT jsonb_build_object('at', x.at, 'date', x.work_date, 'by', private.v1_person_label(x.actor_id)) FROM public.stock_counts x WHERE x.store_id = _store AND x.voided_at IS NULL ORDER BY x.at DESC LIMIT 1),
    'lines', coalesce((SELECT jsonb_agg(jsonb_build_object('item_id', i.id, 'item', i.name, 'kind', i.kind, 'area', i.area, 'qty', l.qty, 'sub', l.sub, 'tare', l.tare, 'unit', l.unit, 'sub_unit', l.sub_unit,
        'total', l.total, 'used', u.used, 'days', u.days, 'came', u.came, 'gone', u.gone, 'usual', a.usual * u.days,
        'odd', CASE WHEN u.used < -(coalesce(u.prev, 0) * 0.05 + 0.5) THEN 'more' WHEN a.known >= 3 AND u.used > 2 * a.usual * u.days + 1 THEN 'much' END) ORDER BY i.sort_order, i.created_at)
      FROM public.stock_count_lines l JOIN public.stock_items i ON i.id = l.item_id
        LEFT JOIN LATERAL (SELECT * FROM private.v1_stock_used(i.id, c.at) z LIMIT 1) u ON true
        LEFT JOIN LATERAL (SELECT avg(z.used / z.days) FILTER (WHERE z.days > 0) AS usual, count(z.used) AS known FROM private.v1_stock_used(i.id, c.at) z WHERE z.at < c.at) a ON true
      WHERE l.count_id = c.id), '[]'),
    'need', coalesce((SELECT jsonb_agg(jsonb_build_object('item_id', n.id, 'item', n.name, 'unit', n.unit, 'left', n.have, 'level', n.level_qty, 'why', n.why, 'last_at', n.last_at, 'last_by', n.last_by,
        'suggest', CASE WHEN n.level_qty > coalesce(n.have, 0) THEN ceil(n.level_qty - coalesce(n.have, 0)) END) ORDER BY n.sort_order, n.created_at)
      FROM (SELECT i.*, h.have, z.at AS last_at, private.v1_person_label(z.actor_id) AS last_by,
          CASE WHEN h.have <= 0 THEN 'out' WHEN z.at IS NOT NULL THEN 'last' WHEN h.have < i.level_qty THEN 'low' END AS why
        FROM public.stock_items i
          LEFT JOIN LATERAL (SELECT coalesce(l.total, l.qty) + private.v1_stock_moved(i.id, k.at, now(), ARRAY['in']) - private.v1_stock_moved(i.id, k.at, now(), ARRAY['waste','out']) AS have
            FROM public.stock_count_lines l JOIN public.stock_counts k ON k.id = l.count_id WHERE l.item_id = i.id AND k.voided_at IS NULL ORDER BY k.at DESC LIMIT 1) h ON true
          LEFT JOIN LATERAL (SELECT m.at, m.actor_id FROM public.stock_moves m WHERE m.item_id = i.id AND m.action = 'last' AND m.voided_at IS NULL
            AND NOT EXISTS (SELECT 1 FROM public.stock_moves y WHERE y.item_id = i.id AND y.action = 'in' AND y.qty + y.sub > 0 AND y.voided_at IS NULL AND y.at > m.at) ORDER BY m.at DESC LIMIT 1) z ON true
        WHERE i.store_id = _store AND i.is_active AND i.kind = 'bought' AND NOT EXISTS (SELECT 1 FROM public.stock_orders o WHERE o.item_id = i.id AND o.closed_at IS NULL)) n
      WHERE n.why IS NOT NULL), '[]'),
    'changes', coalesce((SELECT jsonb_agg(jsonb_build_object('id', x.id, 'what', x.what, 'item', i.name, 'old', x.old_value, 'new', x.new_value, 'reason', x.reason, 'at', x.at, 'by', private.v1_person_label(x.actor_id)) ORDER BY x.id DESC)
      FROM public.stock_changes x LEFT JOIN public.stock_items i ON i.id = x.item_id WHERE x.store_id = _store AND x.work_date = d), '[]'));
END $$;
CREATE FUNCTION public.brewsip_stock_item_save(_id uuid, _store uuid, _data jsonb) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE old public.stock_items; nm text := btrim(coalesce(_data->>'name','')); made boolean := _data->>'kind' = 'made';
BEGIN
  PERFORM private.v1_stock_admin(_store);
  PERFORM pg_advisory_xact_lock(hashtextextended('brewsip-stock:' || _store, 0));
  IF nm = '' OR length(nm) > 80 THEN RAISE EXCEPTION 'Nhập tên món, tối đa 80 ký tự'; END IF;
  IF btrim(coalesce(_data->>'unit','')) = '' OR made AND btrim(coalesce(_data->>'batch_unit','')) = '' THEN RAISE EXCEPTION 'Nhập đơn vị, ví dụ hộp, g, âu'; END IF;
  SELECT * INTO old FROM public.stock_items WHERE id = _id FOR UPDATE;
  IF old.id IS NOT NULL AND old.store_id <> _store THEN RAISE EXCEPTION 'Món này thuộc cửa hàng khác' USING ERRCODE = '42501'; END IF;
  IF EXISTS (SELECT 1 FROM public.stock_items i WHERE i.store_id = _store AND i.id <> _id AND lower(btrim(i.name)) = lower(nm)) THEN RAISE EXCEPTION 'Cửa hàng đã có món “%”', nm; END IF;
  INSERT INTO public.stock_items(id, store_id, name, kind, area, sort_order, unit, sub_unit, sub_per_unit, tare, count_every, level_qty, batch_unit, tap, shelf_hours, is_active, created_by)
    VALUES (_id, _store, nm, CASE WHEN made THEN 'made' ELSE 'bought' END, btrim(coalesce(_data->>'area','')),
      coalesce((_data->>'sort_order')::int, (SELECT max(i.sort_order) + 1 FROM public.stock_items i WHERE i.store_id = _store), 1), btrim(_data->>'unit'),
      nullif(btrim(_data->>'sub_unit'), ''), CASE WHEN nullif(btrim(_data->>'sub_unit'), '') IS NOT NULL THEN (_data->>'sub_per_unit')::numeric END, (_data->>'tare')::numeric,
      CASE WHEN _data->>'count_every' = 'day' THEN 'day' ELSE 'week' END, (_data->>'level_qty')::numeric,
      CASE WHEN made THEN btrim(_data->>'batch_unit') END, CASE WHEN made THEN coalesce(_data->>'tap', 'one') END, CASE WHEN made THEN (_data->>'shelf_hours')::numeric END,
      coalesce((_data->>'is_active')::boolean, true), auth.uid())
    ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name, kind = EXCLUDED.kind, area = EXCLUDED.area, sort_order = coalesce((_data->>'sort_order')::int, public.stock_items.sort_order),
      unit = EXCLUDED.unit, sub_unit = EXCLUDED.sub_unit, sub_per_unit = EXCLUDED.sub_per_unit, tare = EXCLUDED.tare, count_every = EXCLUDED.count_every, level_qty = EXCLUDED.level_qty,
      batch_unit = EXCLUDED.batch_unit, tap = EXCLUDED.tap, shelf_hours = EXCLUDED.shelf_hours, is_active = EXCLUDED.is_active;
END $$;

DO $do$ DECLARE r record; BEGIN
  FOR r IN SELECT p.oid::regprocedure AS f, n.nspname FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE (n.nspname = 'private' AND p.proname LIKE 'v1\_stock\_%') OR (n.nspname = 'public' AND p.proname LIKE 'brewsip\_stock\_%') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', r.f);
    IF r.nspname = 'public' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.f); END IF;
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
