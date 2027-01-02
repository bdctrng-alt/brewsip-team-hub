-- 130: only the Owner makes stock items and puts them in a store; Quản lý keep their own store's settings (Owner 2027-01-02:
-- "Owner là người có quyền tạo thêm hàng hóa và set cho cơ sở nào kiểm"; "quản lý chỉ sửa được tối thiểu, chỗ để, nơi mua, bật tắt món ở quán mình phụ trách.
-- Món riêng của quán đó thì họ có thể cũng sửa được như trên thôi. Muốn tạo món riêng thì sẽ phải báo cho bên trên").
-- Runs after 129. Quản lý: minimum, place, supplier, order, on/off, counted or not. Owner: new items, name, unit, count way, tare, which store has an item,
-- and the list of both stores at once (brewsip_stock_chain).

-- Shared fields: the Owner only, whether one store or two have the item.
CREATE OR REPLACE FUNCTION private.v1_stock_shared_ok(_catalog uuid, _store uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT private.is_owner() $function$;

-- "1 gói = 1000 g" typed in a recipe fills the item only when the Owner types it.
DO $patch$
DECLARE d text := pg_get_functiondef('private.v1_stock_recipe_save(uuid,uuid,jsonb)'::regprocedure);
  a text := 'AND s.sub_per_unit IS NULL AND per IS NOT NULL;';
BEGIN
  IF position(a IN d) = 0 THEN RAISE EXCEPTION '130: v1_stock_recipe_save is not the version this draft patches'; END IF;
  EXECUTE replace(d, a, 'AND s.sub_per_unit IS NULL AND per IS NOT NULL AND private.is_owner();');
END $patch$;

CREATE OR REPLACE FUNCTION public.brewsip_stock_item_save(_id uuid, _store uuid, _data jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE old public.stock_items; c public.stock_catalog; nm text := btrim(coalesce(_data->>'name','')); made boolean := _data->>'kind' = 'made';
  n_kind text; n_unit text; n_sub text; n_per numeric; n_tare numeric; n_dec boolean; n_batch text; n_tap text; n_picks numeric[]; n_shelf numeric; cat uuid; also uuid[];
BEGIN
  PERFORM private.v1_stock_list_admin(_store);
  PERFORM pg_advisory_xact_lock(hashtextextended('brewsip-stock-catalog', 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('brewsip-stock:' || _store, 0));
  IF nm = '' OR length(nm) > 80 THEN RAISE EXCEPTION 'Nhập tên món, tối đa 80 ký tự'; END IF;
  IF btrim(coalesce(_data->>'unit','')) = '' OR made AND btrim(coalesce(_data->>'batch_unit','')) = '' THEN RAISE EXCEPTION 'Nhập đơn vị, ví dụ hộp, g, âu'; END IF;
  SELECT * INTO old FROM public.stock_items WHERE id = _id FOR UPDATE;
  IF old.id IS NOT NULL AND old.store_id <> _store THEN RAISE EXCEPTION 'Món này thuộc cửa hàng khác' USING ERRCODE = '42501'; END IF;
  IF old.id IS NULL AND NOT private.is_owner() THEN RAISE EXCEPTION 'Chỉ chủ thêm được món mới. Hãy báo chủ món cần thêm.' USING ERRCODE = '42501'; END IF;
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
    IF NOT private.is_owner() THEN
      RAISE EXCEPTION 'Tên, đơn vị, cách đếm và vỏ hộp của “%” chỉ chủ sửa được. Mức tối thiểu, chỗ để, nơi mua và bật tắt món thì bạn sửa được.', c.name USING ERRCODE = '42501';
    END IF;
    UPDATE public.stock_catalog SET name = nm, kind = n_kind, unit = n_unit, sub_unit = n_sub, sub_per_unit = n_per, tare = n_tare, decimals = n_dec,
      batch_unit = n_batch, tap = n_tap, picks = n_picks, shelf_hours = n_shelf WHERE id = cat;
  END IF;
  INSERT INTO public.stock_items(id, store_id, catalog_id, name, unit, area, sort_order, count_every, level_qty, supplier, order_min, is_active, created_by)
    VALUES (_id, _store, cat, nm, n_unit, btrim(coalesce(_data->>'area','')),
      coalesce((_data->>'sort_order')::int, (SELECT max(i.sort_order) + 1 FROM public.stock_items i WHERE i.store_id = _store), 1),
      CASE WHEN _data->>'count_every' = 'day' THEN 'day' ELSE 'week' END, (_data->>'level_qty')::numeric, btrim(coalesce(_data->>'supplier','')), CASE WHEN NOT made THEN (_data->>'order_min')::numeric END,
      coalesce((_data->>'is_active')::boolean, true), auth.uid())
    ON CONFLICT (id) DO UPDATE SET area = EXCLUDED.area, sort_order = coalesce((_data->>'sort_order')::int, public.stock_items.sort_order),
      count_every = EXCLUDED.count_every, level_qty = EXCLUDED.level_qty, supplier = EXCLUDED.supplier, order_min = EXCLUDED.order_min, is_active = EXCLUDED.is_active;
  UPDATE public.stock_items SET counted = (_data->>'counted')::boolean WHERE id = _id AND counted <> (_data->>'counted')::boolean;
  PERFORM private.v1_stock_recipe_save(_id, _store, _data->'recipe');
  -- A new item made from the list of both stores goes to the other stores the Owner ticked, with the same settings.
  IF old.id IS NULL AND jsonb_typeof(_data->'also') = 'array' THEN
    also := ARRAY(SELECT z.v::uuid FROM jsonb_array_elements_text(_data->'also') z(v) WHERE z.v::uuid <> _store);
    IF cardinality(also) > 0 THEN
      IF EXISTS (SELECT 1 FROM unnest(also) a(id) WHERE NOT EXISTS (SELECT 1 FROM public.stores s WHERE s.id = a.id AND s.is_active)) THEN
        RAISE EXCEPTION 'Cửa hàng không còn hoạt động'; END IF;
      INSERT INTO public.stock_items(store_id, catalog_id, name, unit, area, sort_order, count_every, counted, level_qty, supplier, order_min, is_active, created_by)
      SELECT a.id, cat, nm, n_unit, i.area, coalesce((SELECT max(x.sort_order) + 1 FROM public.stock_items x WHERE x.store_id = a.id), 1), i.count_every, i.counted,
          i.level_qty, i.supplier, i.order_min, i.is_active, auth.uid()
        FROM unnest(also) a(id) JOIN public.stock_items i ON i.id = _id
        WHERE NOT EXISTS (SELECT 1 FROM public.stock_items x WHERE x.store_id = a.id AND (x.catalog_id = cat OR lower(btrim(x.name)) = lower(nm)));
    END IF;
  END IF;
END $function$;

-- Putting an item of the list in a store is the Owner's.
DO $patch$
DECLARE d text := pg_get_functiondef('public.brewsip_stock_add_shared(uuid,uuid[])'::regprocedure);
  a text := 'PERFORM private.v1_stock_list_admin(_store);';
BEGIN
  IF position(a IN d) = 0 THEN RAISE EXCEPTION '130: brewsip_stock_add_shared is not the version this draft patches'; END IF;
  EXECUTE replace(d, a, a || E'\n  IF NOT private.is_owner() THEN RAISE EXCEPTION ''Chỉ chủ đưa món vào cửa hàng. Hãy báo chủ món cần thêm.'' USING ERRCODE = ''42501''; END IF;');
END $patch$;

-- Danh sách món of one store: can_add_items for the Owner; the items to take from the list only for the Owner.
DO $patch$
DECLARE d text := pg_get_functiondef('public.brewsip_stock_day(uuid,date)'::regprocedure);
  a text := $a$'can_edit_items', ed,$a$; b text := $a$'shared', CASE WHEN ed THEN$a$;
BEGIN
  IF position(a IN d) = 0 OR position(b IN d) = 0 THEN RAISE EXCEPTION '130: brewsip_stock_day is not the version this draft patches'; END IF;
  EXECUTE replace(replace(d, a, a || $a$ 'can_add_items', private.is_owner(),$a$), b, $a$'shared', CASE WHEN ed AND private.is_owner() THEN$a$);
END $patch$;

-- The Owner's list of both stores at once: each item of the chain and what each active store does with it.
CREATE FUNCTION public.brewsip_stock_chain() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF NOT private.is_owner() THEN RAISE EXCEPTION 'Chỉ chủ xem được danh sách món của cả chuỗi' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object(
    'stores', coalesce((SELECT jsonb_agg(jsonb_build_object('id', s.id, 'name', s.store_name) ORDER BY s.store_name) FROM public.stores s WHERE s.is_active), '[]'),
    'items', coalesce((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'kind', c.kind, 'unit', c.unit, 'sub_unit', c.sub_unit, 'sub_per_unit', c.sub_per_unit,
        'tare', c.tare, 'decimals', c.decimals, 'batch_unit', c.batch_unit, 'shelf_hours', c.shelf_hours,
        'at', coalesce((SELECT jsonb_object_agg(i.store_id, jsonb_build_object('item_id', i.id, 'is_active', i.is_active, 'counted', i.counted, 'level_qty', i.level_qty,
            'area', i.area, 'supplier', i.supplier)) FROM public.stock_items i JOIN public.stores s ON s.id = i.store_id AND s.is_active WHERE i.catalog_id = c.id), '{}'),
        'area', (SELECT i.area FROM public.stock_items i JOIN public.stores s ON s.id = i.store_id AND s.is_active WHERE i.catalog_id = c.id ORDER BY i.created_at, i.id LIMIT 1),
        'sort', (SELECT min(i.sort_order) FROM public.stock_items i WHERE i.catalog_id = c.id))
      ORDER BY c.kind DESC, (SELECT min(i.sort_order) FROM public.stock_items i WHERE i.catalog_id = c.id), c.name)
      FROM public.stock_catalog c WHERE EXISTS (SELECT 1 FROM public.stock_items i JOIN public.stores s ON s.id = i.store_id AND s.is_active WHERE i.catalog_id = c.id)), '[]'));
END $function$;
REVOKE ALL ON FUNCTION public.brewsip_stock_chain() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_stock_chain() TO authenticated;

-- From the list of both stores: the Owner puts an item in a store, or takes it out (kept, off, with its history).
CREATE FUNCTION public.brewsip_stock_chain_set(_item uuid, _store uuid, _on boolean) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE r uuid;
BEGIN
  IF NOT private.is_owner() THEN RAISE EXCEPTION 'Chỉ chủ đưa món vào cửa hàng' USING ERRCODE = '42501'; END IF;
  IF _on IS NULL OR NOT EXISTS (SELECT 1 FROM public.stock_catalog c WHERE c.id = _item) THEN RAISE EXCEPTION 'Danh sách chung vừa thay đổi. Hãy tải lại trang.'; END IF;
  SELECT i.id INTO r FROM public.stock_items i WHERE i.store_id = _store AND i.catalog_id = _item;
  IF r IS NULL AND _on THEN PERFORM public.brewsip_stock_add_shared(_store, ARRAY[_item]);
  ELSIF r IS NOT NULL THEN
    PERFORM private.v1_stock_list_admin(_store);
    UPDATE public.stock_items SET is_active = _on WHERE id = r AND is_active <> _on;
  END IF;
END $function$;
REVOKE ALL ON FUNCTION public.brewsip_stock_chain_set(uuid, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_stock_chain_set(uuid, uuid, boolean) TO authenticated;
