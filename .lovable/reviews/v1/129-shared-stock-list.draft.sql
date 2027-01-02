-- 129: one stock item list for the whole chain (Owner 2027-01-02: "tại sao không gộp lại?… khi chỉnh thì ta sẽ chỉ cần chỉnh một bên").
-- What an item IS lives once in public.stock_catalog: name, kind, unit, sub_unit, sub_per_unit, tare, decimals, batch_unit, tap, picks, shelf_hours.
-- What a store DOES with it stays on public.stock_items: is_active, area, sort_order, count_every, counted, level_qty, order_min, supplier, made_only, recipes.
-- stock_items keeps a copy of the catalog fields, kept equal by triggers, so every function that reads stock_items works unchanged
-- and counts, moves, orders and morning lines keep pointing at the same item id with the units they recorded.
-- Who changes the shared fields (Owner 2027-01-02): only the Owner, once two stores use the item. Quản lý only their own store.
-- Seed: one catalog row per item name (case and spaces ignored); where the stores differ, the most recently changed row wins.

-- The two functions replaced below, as they were, for 129-shared-stock-list.rollback.draft.sql.
CREATE TABLE private.v1_129_before AS SELECT p.oid::regprocedure::text AS fn, pg_get_functiondef(p.oid) AS def FROM pg_proc p
  WHERE p.oid IN ('public.brewsip_stock_item_save(uuid,uuid,jsonb)'::regprocedure, 'public.brewsip_stock_day(uuid,date)'::regprocedure);
REVOKE ALL ON private.v1_129_before FROM PUBLIC, anon, authenticated;

CREATE TABLE public.stock_catalog (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 80),
  kind text NOT NULL DEFAULT 'bought' CHECK (kind IN ('bought', 'made')),
  unit text NOT NULL CHECK (length(btrim(unit)) BETWEEN 1 AND 20),
  sub_unit text CHECK (length(btrim(sub_unit)) BETWEEN 1 AND 20),
  sub_per_unit numeric CHECK (sub_per_unit > 0),
  tare numeric CHECK (tare > 0),
  decimals boolean NOT NULL DEFAULT true,
  batch_unit text CHECK (length(btrim(batch_unit)) BETWEEN 1 AND 20),
  tap text CHECK (tap IN ('one', 'pick', 'type')),
  picks numeric[] CHECK (cardinality(picks) BETWEEN 1 AND 12 AND array_position(picks, NULL) IS NULL AND 0 < ALL (picks) AND 1000 >= ALL (picks)),
  shelf_hours numeric CHECK (shelf_hours BETWEEN 0.5 AND 2000),
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (kind = 'bought' OR (batch_unit IS NOT NULL AND tap IS NOT NULL)),
  CHECK (sub_per_unit IS NULL OR sub_unit IS NOT NULL)
);
CREATE UNIQUE INDEX stock_catalog_name ON public.stock_catalog (lower(btrim(name)));
ALTER TABLE public.stock_catalog ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.stock_catalog FROM anon, authenticated;
CREATE TRIGGER v1_audit AFTER INSERT OR DELETE OR UPDATE ON public.stock_catalog FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER v1_updated BEFORE UPDATE ON public.stock_catalog FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

ALTER TABLE public.stock_items ADD COLUMN catalog_id uuid REFERENCES public.stock_catalog(id);

INSERT INTO public.stock_catalog(name, kind, unit, sub_unit, sub_per_unit, tare, decimals, batch_unit, tap, picks, shelf_hours, created_by, created_at)
SELECT DISTINCT ON (lower(btrim(i.name))) btrim(i.name), i.kind, i.unit, i.sub_unit, i.sub_per_unit, i.tare, i.decimals, i.batch_unit, i.tap, i.picks, i.shelf_hours, i.created_by, i.created_at
FROM public.stock_items i ORDER BY lower(btrim(i.name)), i.updated_at DESC, i.created_at, i.id;
UPDATE public.stock_items i SET catalog_id = c.id FROM public.stock_catalog c WHERE lower(btrim(c.name)) = lower(btrim(i.name));
-- The rows that differed take the shared definition. Their old counts keep the unit they were written in.
UPDATE public.stock_items i SET name = c.name, kind = c.kind, unit = c.unit, sub_unit = c.sub_unit, sub_per_unit = c.sub_per_unit, tare = c.tare, decimals = c.decimals,
    batch_unit = c.batch_unit, tap = c.tap, picks = c.picks, shelf_hours = c.shelf_hours
  FROM public.stock_catalog c WHERE c.id = i.catalog_id
  AND (i.name, i.kind, i.unit, i.sub_unit, i.sub_per_unit, i.tare, i.decimals, i.batch_unit, i.tap, i.picks, i.shelf_hours)
    IS DISTINCT FROM (c.name, c.kind, c.unit, c.sub_unit, c.sub_per_unit, c.tare, c.decimals, c.batch_unit, c.tap, c.picks, c.shelf_hours);
ALTER TABLE public.stock_items ALTER COLUMN catalog_id SET NOT NULL;
CREATE UNIQUE INDEX stock_items_catalog ON public.stock_items (store_id, catalog_id);

-- A new stock_items row takes its definition from the catalog (found by name, or made from the row).
CREATE FUNCTION private.v1_stock_item_link() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE c public.stock_catalog;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF NEW.catalog_id IS DISTINCT FROM OLD.catalog_id THEN RAISE EXCEPTION 'Không đổi được món chung của một món'; END IF;
    RETURN NEW;
  END IF;
  IF NEW.catalog_id IS NULL THEN
    SELECT * INTO c FROM public.stock_catalog s WHERE lower(btrim(s.name)) = lower(btrim(NEW.name));
    IF c.id IS NULL THEN
      INSERT INTO public.stock_catalog(name, kind, unit, sub_unit, sub_per_unit, tare, decimals, batch_unit, tap, picks, shelf_hours, created_by)
        VALUES (btrim(NEW.name), NEW.kind, NEW.unit, NEW.sub_unit, NEW.sub_per_unit, NEW.tare, NEW.decimals, NEW.batch_unit, NEW.tap, NEW.picks, NEW.shelf_hours, NEW.created_by)
        RETURNING * INTO c;
    END IF;
    NEW.catalog_id := c.id;
  ELSE
    SELECT * INTO c FROM public.stock_catalog s WHERE s.id = NEW.catalog_id;
  END IF;
  NEW.name := c.name; NEW.kind := c.kind; NEW.unit := c.unit; NEW.sub_unit := c.sub_unit; NEW.sub_per_unit := c.sub_per_unit; NEW.tare := c.tare;
  NEW.decimals := c.decimals; NEW.batch_unit := c.batch_unit; NEW.tap := c.tap; NEW.picks := c.picks; NEW.shelf_hours := c.shelf_hours;
  RETURN NEW;
END $function$;
CREATE TRIGGER v1_link BEFORE INSERT OR UPDATE OF catalog_id ON public.stock_items FOR EACH ROW EXECUTE FUNCTION private.v1_stock_item_link();

-- A shared field changed on one store's row (e.g. "1 gói = 1000 g" from a recipe) goes to the catalog, and from there to every store.
CREATE FUNCTION private.v1_stock_item_push() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF pg_trigger_depth() > 1 THEN RETURN NULL; END IF; -- the copy made by v1_stock_catalog_push itself
  UPDATE public.stock_catalog c SET name = NEW.name, kind = NEW.kind, unit = NEW.unit, sub_unit = NEW.sub_unit, sub_per_unit = NEW.sub_per_unit, tare = NEW.tare,
      decimals = NEW.decimals, batch_unit = NEW.batch_unit, tap = NEW.tap, picks = NEW.picks, shelf_hours = NEW.shelf_hours
    WHERE c.id = NEW.catalog_id AND (c.name, c.kind, c.unit, c.sub_unit, c.sub_per_unit, c.tare, c.decimals, c.batch_unit, c.tap, c.picks, c.shelf_hours)
      IS DISTINCT FROM (NEW.name, NEW.kind, NEW.unit, NEW.sub_unit, NEW.sub_per_unit, NEW.tare, NEW.decimals, NEW.batch_unit, NEW.tap, NEW.picks, NEW.shelf_hours);
  RETURN NULL;
END $function$;
CREATE TRIGGER v1_push AFTER UPDATE OF name, kind, unit, sub_unit, sub_per_unit, tare, decimals, batch_unit, tap, picks, shelf_hours ON public.stock_items
  FOR EACH ROW EXECUTE FUNCTION private.v1_stock_item_push();

CREATE FUNCTION private.v1_stock_catalog_push() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  UPDATE public.stock_items i SET name = NEW.name, kind = NEW.kind, unit = NEW.unit, sub_unit = NEW.sub_unit, sub_per_unit = NEW.sub_per_unit, tare = NEW.tare,
      decimals = NEW.decimals, batch_unit = NEW.batch_unit, tap = NEW.tap, picks = NEW.picks, shelf_hours = NEW.shelf_hours
    WHERE i.catalog_id = NEW.id AND (i.name, i.kind, i.unit, i.sub_unit, i.sub_per_unit, i.tare, i.decimals, i.batch_unit, i.tap, i.picks, i.shelf_hours)
      IS DISTINCT FROM (NEW.name, NEW.kind, NEW.unit, NEW.sub_unit, NEW.sub_per_unit, NEW.tare, NEW.decimals, NEW.batch_unit, NEW.tap, NEW.picks, NEW.shelf_hours);
  RETURN NULL;
END $function$;
CREATE TRIGGER v1_push AFTER UPDATE ON public.stock_catalog FOR EACH ROW EXECUTE FUNCTION private.v1_stock_catalog_push();

-- Other active stores that have this item.
CREATE FUNCTION private.v1_stock_shared_with(_catalog uuid, _store uuid) RETURNS text[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT coalesce(array_agg(s.store_name ORDER BY s.store_name), '{}') FROM public.stock_items i JOIN public.stores s ON s.id = i.store_id
  WHERE i.catalog_id = _catalog AND i.store_id <> _store AND s.is_active $function$;

-- May the caller change name, unit… of this item from this store? Owner always; others only while no other store has it.
CREATE FUNCTION private.v1_stock_shared_ok(_catalog uuid, _store uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT private.is_owner() OR cardinality(private.v1_stock_shared_with(_catalog, _store)) = 0 $function$;

CREATE OR REPLACE FUNCTION public.brewsip_stock_item_save(_id uuid, _store uuid, _data jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE old public.stock_items; c public.stock_catalog; nm text := btrim(coalesce(_data->>'name','')); made boolean := _data->>'kind' = 'made';
  n_kind text; n_unit text; n_sub text; n_per numeric; n_tare numeric; n_dec boolean; n_batch text; n_tap text; n_picks numeric[]; n_shelf numeric; cat uuid;
BEGIN
  PERFORM private.v1_stock_list_admin(_store);
  PERFORM pg_advisory_xact_lock(hashtextextended('brewsip-stock-catalog', 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('brewsip-stock:' || _store, 0));
  IF nm = '' OR length(nm) > 80 THEN RAISE EXCEPTION 'Nhập tên món, tối đa 80 ký tự'; END IF;
  IF btrim(coalesce(_data->>'unit','')) = '' OR made AND btrim(coalesce(_data->>'batch_unit','')) = '' THEN RAISE EXCEPTION 'Nhập đơn vị, ví dụ hộp, g, âu'; END IF;
  SELECT * INTO old FROM public.stock_items WHERE id = _id FOR UPDATE;
  IF old.id IS NOT NULL AND old.store_id <> _store THEN RAISE EXCEPTION 'Món này thuộc cửa hàng khác' USING ERRCODE = '42501'; END IF;
  IF EXISTS (SELECT 1 FROM public.stock_items i WHERE i.store_id = _store AND i.id <> _id AND lower(btrim(i.name)) = lower(nm)) THEN RAISE EXCEPTION 'Cửa hàng đã có món “%”', nm; END IF;
  cat := coalesce(old.catalog_id, (SELECT s.id FROM public.stock_catalog s WHERE lower(btrim(s.name)) = lower(nm)));
  IF old.id IS NOT NULL AND EXISTS (SELECT 1 FROM public.stock_catalog s WHERE s.id <> cat AND lower(btrim(s.name)) = lower(nm)) THEN
    RAISE EXCEPTION 'Danh sách chung đã có món “%”. Đặt tên khác, hoặc thêm món đó từ danh sách chung.', nm; END IF;
  SELECT * INTO c FROM public.stock_catalog s WHERE s.id = cat FOR UPDATE;
  n_kind := CASE WHEN made THEN 'made' ELSE 'bought' END; n_unit := btrim(_data->>'unit'); n_sub := nullif(btrim(_data->>'sub_unit'), '');
  n_per := CASE WHEN n_sub IS NOT NULL THEN (_data->>'sub_per_unit')::numeric END; n_tare := (_data->>'tare')::numeric;
  n_dec := coalesce((_data->>'decimals')::boolean, c.decimals, true);
  n_batch := CASE WHEN made THEN btrim(_data->>'batch_unit') END; n_tap := CASE WHEN made THEN coalesce(_data->>'tap', 'one') END;
  n_picks := CASE WHEN _data ? 'picks' THEN CASE WHEN made AND jsonb_typeof(_data->'picks') = 'array' THEN ARRAY(SELECT z.v::numeric FROM jsonb_array_elements_text(_data->'picks') z(v)) END ELSE c.picks END;
  n_shelf := CASE WHEN made THEN (_data->>'shelf_hours')::numeric END;
  IF c.id IS NULL THEN
    INSERT INTO public.stock_catalog(name, kind, unit, sub_unit, sub_per_unit, tare, decimals, batch_unit, tap, picks, shelf_hours, created_by)
      VALUES (nm, n_kind, n_unit, n_sub, n_per, n_tare, n_dec, n_batch, n_tap, n_picks, n_shelf, auth.uid()) RETURNING id INTO cat;
  ELSIF (c.name, c.kind, c.unit, c.sub_unit, c.sub_per_unit, c.tare, c.decimals, c.batch_unit, c.tap, c.picks, c.shelf_hours)
      IS DISTINCT FROM (nm, n_kind, n_unit, n_sub, n_per, n_tare, n_dec, n_batch, n_tap, n_picks, n_shelf) THEN
    IF NOT private.v1_stock_shared_ok(cat, _store) THEN
      RAISE EXCEPTION '“%” dùng chung với %. Tên, đơn vị, cách đếm và vỏ hộp chỉ chủ sửa được. Mức tối thiểu, chỗ để, nơi mua thì bạn sửa được.',
        c.name, array_to_string(private.v1_stock_shared_with(cat, _store), ', ') USING ERRCODE = '42501';
    END IF;
    UPDATE public.stock_catalog SET name = nm, kind = n_kind, unit = n_unit, sub_unit = n_sub, sub_per_unit = n_per, tare = n_tare, decimals = n_dec,
      batch_unit = n_batch, tap = n_tap, picks = n_picks, shelf_hours = n_shelf WHERE id = cat;
  END IF;
  -- The definition comes from the catalog (trigger v1_link); only this store's settings are written here.
  INSERT INTO public.stock_items(id, store_id, catalog_id, name, unit, area, sort_order, count_every, level_qty, supplier, order_min, is_active, created_by)
    VALUES (_id, _store, cat, nm, n_unit, btrim(coalesce(_data->>'area','')),
      coalesce((_data->>'sort_order')::int, (SELECT max(i.sort_order) + 1 FROM public.stock_items i WHERE i.store_id = _store), 1),
      CASE WHEN _data->>'count_every' = 'day' THEN 'day' ELSE 'week' END, (_data->>'level_qty')::numeric, btrim(coalesce(_data->>'supplier','')), CASE WHEN NOT made THEN (_data->>'order_min')::numeric END,
      coalesce((_data->>'is_active')::boolean, true), auth.uid())
    ON CONFLICT (id) DO UPDATE SET area = EXCLUDED.area, sort_order = coalesce((_data->>'sort_order')::int, public.stock_items.sort_order),
      count_every = EXCLUDED.count_every, level_qty = EXCLUDED.level_qty, supplier = EXCLUDED.supplier, order_min = EXCLUDED.order_min, is_active = EXCLUDED.is_active;
  UPDATE public.stock_items SET counted = (_data->>'counted')::boolean WHERE id = _id AND counted <> (_data->>'counted')::boolean;
  PERFORM private.v1_stock_recipe_save(_id, _store, _data->'recipe');
END $function$;

-- Add items of the shared list to a store (a new store takes them all). This store's settings start as at the store that had the item first.
CREATE FUNCTION public.brewsip_stock_add_shared(_store uuid, _items uuid[]) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE n integer; x uuid;
BEGIN
  PERFORM private.v1_stock_list_admin(_store);
  PERFORM pg_advisory_xact_lock(hashtextextended('brewsip-stock:' || _store, 0));
  IF _items IS NULL OR cardinality(_items) = 0 OR cardinality(_items) > 500 THEN RAISE EXCEPTION 'Chọn ít nhất một món'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(_items) u(id) WHERE NOT EXISTS (SELECT 1 FROM public.stock_catalog c WHERE c.id = u.id)) THEN
    RAISE EXCEPTION 'Danh sách chung vừa thay đổi. Hãy tải lại trang.'; END IF;
  INSERT INTO public.stock_items(store_id, catalog_id, name, unit, area, sort_order, count_every, counted, level_qty, supplier, order_min, made_only, is_active, created_by)
  SELECT _store, c.id, c.name, c.unit, coalesce(f.area, ''), coalesce(f.sort_order, 0), coalesce(f.count_every, 'day'), coalesce(f.counted, true), f.level_qty,
    coalesce(f.supplier, ''), f.order_min, coalesce(f.made_only, false), true, auth.uid()
  FROM public.stock_catalog c LEFT JOIN LATERAL (SELECT i.* FROM public.stock_items i JOIN public.stores s ON s.id = i.store_id AND s.is_active
      WHERE i.catalog_id = c.id ORDER BY i.created_at, i.id LIMIT 1) f ON true
  WHERE c.id = ANY(_items) AND NOT EXISTS (SELECT 1 FROM public.stock_items i WHERE i.store_id = _store AND (i.catalog_id = c.id OR lower(btrim(i.name)) = lower(btrim(c.name))));
  GET DIAGNOSTICS n = ROW_COUNT;
  -- Recipes of the added made items, with this store's own ingredients.
  INSERT INTO public.stock_recipes(made_id, item_id, qty, unit, per_unit, created_by)
  SELECT m.id, g.id, r.qty, r.unit, r.per_unit, auth.uid()
  FROM public.stock_items m
    JOIN LATERAL (SELECT i.id FROM public.stock_items i JOIN public.stores s ON s.id = i.store_id AND s.is_active
      WHERE i.catalog_id = m.catalog_id AND i.store_id <> _store AND EXISTS (SELECT 1 FROM public.stock_recipes w WHERE w.made_id = i.id AND w.ended_at IS NULL)
      ORDER BY i.created_at, i.id LIMIT 1) src ON true
    JOIN public.stock_recipes r ON r.made_id = src.id AND r.ended_at IS NULL
    JOIN public.stock_items ri ON ri.id = r.item_id
    JOIN public.stock_items g ON g.store_id = _store AND g.catalog_id = ri.catalog_id
  WHERE m.store_id = _store AND m.kind = 'made' AND m.catalog_id = ANY(_items)
    AND NOT EXISTS (SELECT 1 FROM public.stock_recipes w WHERE w.made_id = m.id)
  ON CONFLICT DO NOTHING;
  RETURN n;
END $function$;
REVOKE ALL ON FUNCTION public.brewsip_stock_add_shared(uuid, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_stock_add_shared(uuid, uuid[]) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_stock_shared_with(uuid, uuid), private.v1_stock_shared_ok(uuid, uuid), private.v1_stock_item_link(), private.v1_stock_item_push(), private.v1_stock_catalog_push() FROM PUBLIC, anon, authenticated;

-- Danh sách món also shows, for those who edit it: the other stores that share each item, whether they may change its shared fields,
-- and the items of the shared list this store does not have yet.
CREATE OR REPLACE FUNCTION public.brewsip_stock_day(_store uuid, _date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE mgr boolean; take boolean; ed boolean; today date := private.v1_stock_today(); d date;
BEGIN
  PERFORM private.v1_stock_view(_store);
  mgr := private.v1_stock_manager(_store); take := private.v1_stock_bill_taker(_store); ed := private.v1_sched_admin(_store);
  d := CASE WHEN mgr THEN least(coalesce(_date, today), today) ELSE today END;
  RETURN jsonb_build_object('date', d, 'today', today, 'can_manage', mgr, 'can_edit_items', ed, 'can_take_bills', take, 'must_punch', private.v1_stock_must_punch(_store),
    'items', coalesce((SELECT jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'kind', i.kind, 'area', i.area, 'unit', i.unit, 'sub_unit', i.sub_unit, 'sub_per_unit', i.sub_per_unit,
        'tare', i.tare, 'count_every', i.count_every, 'counted', i.counted, 'decimals', i.decimals, 'made_only', mgr AND i.made_only,
        'recipe', CASE WHEN ed THEN (SELECT jsonb_agg(jsonb_build_object('item', w.item_id, 'qty', w.qty, 'unit', w.unit, 'per', w.per_unit) ORDER BY w.created_at, w.id) FROM public.stock_recipes w WHERE w.made_id = i.id AND w.ended_at IS NULL) END, 'level_qty', i.level_qty, 'last_in', CASE WHEN take THEN (SELECT m.qty FROM public.stock_moves m WHERE m.item_id = i.id AND m.action = 'in' AND m.qty > 0 AND m.voided_at IS NULL ORDER BY m.at DESC LIMIT 1) END, 'supplier', i.supplier, 'order_min', i.order_min, 'batch_unit', i.batch_unit, 'tap', i.tap, 'picks', i.picks, 'shelf_hours', i.shelf_hours, 'sort_order', i.sort_order,
        'is_active', i.is_active, 'due', private.v1_stock_due(i), 'last_make', (SELECT private.v1_stock_move_json(m) FROM public.stock_moves m
          WHERE m.item_id = i.id AND m.action = 'make' AND m.voided_at IS NULL AND m.work_date <= d ORDER BY m.at DESC, m.seq DESC LIMIT 1))
        || CASE WHEN ed THEN jsonb_build_object('shared_with', to_jsonb(private.v1_stock_shared_with(i.catalog_id, _store)), 'shared_ok', private.v1_stock_shared_ok(i.catalog_id, _store)) ELSE '{}' END
        ORDER BY i.sort_order, i.created_at) FROM public.stock_items i WHERE i.store_id = _store AND (i.is_active OR mgr)), '[]'),
    'shared', CASE WHEN ed THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'kind', c.kind, 'unit', c.unit, 'sub_unit', c.sub_unit, 'sub_per_unit', c.sub_per_unit,
        'tare', c.tare, 'decimals', c.decimals, 'batch_unit', c.batch_unit, 'tap', c.tap, 'picks', c.picks, 'shelf_hours', c.shelf_hours, 'stores', to_jsonb(private.v1_stock_shared_with(c.id, _store)))
        ORDER BY c.kind DESC, c.name) FROM public.stock_catalog c
        WHERE NOT EXISTS (SELECT 1 FROM public.stock_items i WHERE i.store_id = _store AND i.catalog_id = c.id) AND cardinality(private.v1_stock_shared_with(c.id, _store)) > 0), '[]') END,
    'orders', coalesce((SELECT jsonb_agg(jsonb_build_object('id', o.id, 'item_id', o.item_id, 'item', i.name, 'qty', o.qty, 'unit', o.unit, 'at', o.ordered_at, 'by', private.v1_person_label(o.ordered_by))
        ORDER BY i.sort_order, i.created_at) FROM public.stock_orders o JOIN public.stock_items i ON i.id = o.item_id WHERE o.store_id = _store AND o.closed_at IS NULL), '[]'),
    'moves', coalesce((SELECT jsonb_agg(private.v1_stock_move_json(m) ORDER BY m.seq DESC) FROM public.stock_moves m WHERE m.store_id = _store AND m.work_date = d AND m.voided_at IS NULL), '[]'),
    'bills', coalesce((SELECT jsonb_agg(jsonb_build_object('id', b.id, 'date', b.work_date, 'at', b.at, 'entered_at', b.entered_at, 'by', private.v1_person_label(b.actor_id), 'paths', b.paths, 'supplier', b.supplier, 'done', b.done_at IS NOT NULL,
        'done_by', private.v1_person_label(b.done_by), 'can_undo', b.done_at IS NULL AND (mgr OR b.actor_id = auth.uid() AND coalesce(b.entered_at, b.at) > now() - interval '10 minutes')) ORDER BY b.at DESC)
        FROM public.stock_bills b WHERE b.store_id = _store AND b.voided_at IS NULL AND (b.work_date = d OR take AND b.done_at IS NULL OR (b.entered_at AT TIME ZONE 'Asia/Ho_Chi_Minh' - interval '5 hours')::date = d)), '[]'),
    'late', coalesce((SELECT jsonb_agg(private.v1_stock_move_json(m) ORDER BY m.seq DESC) FROM public.stock_moves m WHERE m.store_id = _store AND m.work_date = d - 1 AND m.voided_at IS NULL
        AND (m.entered_at AT TIME ZONE 'Asia/Ho_Chi_Minh' - interval '5 hours')::date = d), '[]'),
    'count_day', private.v1_stock_count_day(_store), 'morning', private.v1_stock_morning_day(_store),
    'expiring', coalesce((SELECT jsonb_agg(private.v1_stock_move_json(m) ORDER BY m.expires_at) FROM public.stock_moves m WHERE m.store_id = _store AND m.action = 'make' AND m.voided_at IS NULL
        AND m.finished_at IS NULL AND m.expires_at BETWEEN now() - interval '7 days' AND now() + interval '12 hours'), '[]'),
    'count', (SELECT jsonb_build_object('id', c.id, 'at', c.at, 'by', private.v1_person_label(c.actor_id), 'lines', (SELECT count(*) FROM public.stock_count_lines l WHERE l.count_id = c.id),
        'mine', CASE WHEN private.v1_stock_count_mine(c) THEN (SELECT jsonb_agg(jsonb_build_object('item_id', i.id, 'item', i.name, 'qty', l.qty, 'sub', l.sub, 'tare', l.tare, 'unit', l.unit, 'sub_unit', l.sub_unit) ORDER BY i.sort_order, i.created_at)
          FROM public.stock_count_lines l JOIN public.stock_items i ON i.id = l.item_id WHERE l.count_id = c.id) END)
        FROM public.stock_counts c WHERE c.store_id = _store AND c.work_date = d AND c.voided_at IS NULL));
END $function$;
