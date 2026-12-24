-- 65: Sổ pha chế (Owner 2026-12-25). What is made ahead (kem mặn, cà phê phin, cold brew "câu"): how much, when, by whom, how
-- long it keeps, how much was used and how much was thrown away. Per store. Needs 61.
--  * Each item may have "mức cần có". Whoever makes it types what is left; the app says how much to make = level - left
--    (Owner: 2 lít left -> make 8, 5 lít left -> make 5).
--  * Typing what is left also gives the amount used since the last entry. The oldest batch is used first.
--  * An item can be tied to tasks of the checklist ("Ủ cold"): ticking the task records the batch in the same step.
--  * Nobody edits or deletes an entry. The latest entry of an item can be taken back (own: 30 minutes, Quản lý: 2 days) and stays visible.
-- Only new tables and functions; nothing that exists is changed. Rollback: 65-prep-book.rollback.draft.sql
BEGIN;
CREATE TABLE public.prep_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id),
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 80),
  unit text NOT NULL CHECK (length(btrim(unit)) BETWEEN 1 AND 20),
  target_qty numeric(10,2) CHECK (target_qty > 0),
  shelf_hours numeric(6,1) CHECK (shelf_hours BETWEEN 0.5 AND 2000),
  recipe text NOT NULL DEFAULT '' CHECK (length(recipe) <= 1000),
  task_items uuid[] NOT NULL DEFAULT '{}',
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX prep_items_name ON public.prep_items(store_id, lower(btrim(name)));
CREATE TABLE public.prep_batches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seq bigint GENERATED ALWAYS AS IDENTITY,
  store_id uuid NOT NULL REFERENCES public.stores(id),
  item_id uuid NOT NULL REFERENCES public.prep_items(id),
  qty numeric(10,2) NOT NULL CHECK (qty > 0),
  left_qty numeric(10,2) NOT NULL CHECK (left_qty >= 0),
  -- Empty for stock found when counting, whose batch nobody wrote down.
  made_at timestamptz,
  made_by uuid,
  expires_at timestamptz,
  voided boolean NOT NULL DEFAULT false
);
CREATE INDEX prep_batches_open ON public.prep_batches(item_id, seq) WHERE left_qty > 0 AND NOT voided;
CREATE TABLE public.prep_events (
  id uuid PRIMARY KEY,
  seq bigint GENERATED ALWAYS AS IDENTITY,
  store_id uuid NOT NULL REFERENCES public.stores(id),
  item_id uuid NOT NULL REFERENCES public.prep_items(id),
  action text NOT NULL CHECK (action IN ('make','count','finish','discard')),
  at timestamptz NOT NULL DEFAULT now(),
  actor_id uuid NOT NULL,
  counted numeric(10,2) CHECK (counted >= 0),
  made numeric(10,2) NOT NULL DEFAULT 0,
  used numeric(10,2) NOT NULL DEFAULT 0,
  discarded numeric(10,2) NOT NULL DEFAULT 0,
  -- More than the book says: a batch nobody wrote down (or the stock on the first day).
  extra numeric(10,2) NOT NULL DEFAULT 0,
  first_count boolean NOT NULL DEFAULT false,
  suggested numeric(10,2),
  batch_id uuid REFERENCES public.prep_batches(id),
  reason text CHECK (reason IN ('expired','spoiled','wrong','spilled','other')),
  note text NOT NULL DEFAULT '' CHECK (length(note) <= 500),
  task_id uuid,
  -- What each open batch held before this entry, to take the entry back.
  before jsonb NOT NULL,
  undone_at timestamptz,
  undone_by uuid
);
CREATE INDEX prep_events_store ON public.prep_events(store_id, at);
CREATE INDEX prep_events_item ON public.prep_events(item_id, seq DESC);
CREATE TRIGGER v1_updated BEFORE UPDATE ON public.prep_items FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER v1_audit AFTER INSERT OR UPDATE OR DELETE ON public.prep_items FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
ALTER TABLE public.prep_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.prep_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.prep_events ENABLE ROW LEVEL SECURITY;
-- No policy and no grant: read and written only through the functions below.
REVOKE ALL ON public.prep_items, public.prep_batches, public.prep_events FROM PUBLIC, anon, authenticated;

-- Same rule as ticking the checklist: works at the store and, where the store has a counter QR, has checked in.
CREATE FUNCTION private.v1_prep_require_worker(_store uuid) RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF _store IS NULL OR NOT private.v1_store_active(_store) OR NOT private.has_store_role(_store, ARRAY['manager','shift_leader','staff']::public.app_role[]) THEN
    RAISE EXCEPTION 'Bạn không có quyền ghi sổ pha chế của cửa hàng này' USING ERRCODE = '42501'; END IF;
  IF NOT private.v1_sched_admin(_store) AND NOT private.v1_on_shift(_store)
     AND EXISTS (SELECT 1 FROM public.kiosk_devices v WHERE v.store_id = _store AND v.revoked_at IS NULL) THEN
    RAISE EXCEPTION 'Bạn cần quét QR ở quầy và bấm Vào ca trước khi ghi sổ pha chế' USING ERRCODE = '42501'; END IF;
END $$;
-- Locks the item, so two people never write on the same numbers.
CREATE FUNCTION private.v1_prep_item(_item uuid) RETURNS public.prep_items LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE i public.prep_items;
BEGIN
  SELECT * INTO i FROM public.prep_items WHERE id = _item FOR UPDATE;
  PERFORM private.v1_prep_require_worker(i.store_id);
  IF NOT i.is_active THEN RAISE EXCEPTION 'Món này đã ngừng dùng trong sổ pha chế'; END IF;
  RETURN i;
END $$;
CREATE FUNCTION private.v1_prep_before(_item uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce(jsonb_object_agg(b.id, b.left_qty), '{}') FROM public.prep_batches b WHERE b.item_id = _item AND b.left_qty > 0 AND NOT b.voided $$;
-- Brings the open batches to what is really left: the oldest is used first, a surplus becomes a batch without a known time.
CREATE FUNCTION private.v1_prep_settle(i public.prep_items, _left numeric, OUT used numeric, OUT extra numeric) LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE total numeric; rest numeric; b record;
BEGIN
  SELECT coalesce(sum(x.left_qty), 0) INTO total FROM public.prep_batches x WHERE x.item_id = i.id AND NOT x.voided;
  used := greatest(0, total - _left); extra := greatest(0, _left - total); rest := used;
  FOR b IN SELECT x.id, x.left_qty FROM public.prep_batches x WHERE x.item_id = i.id AND x.left_qty > 0 AND NOT x.voided ORDER BY x.made_at NULLS FIRST, x.seq LOOP
    EXIT WHEN rest <= 0;
    UPDATE public.prep_batches SET left_qty = left_qty - least(rest, b.left_qty) WHERE id = b.id;
    rest := rest - least(rest, b.left_qty);
  END LOOP;
  IF extra > 0 THEN INSERT INTO public.prep_batches(store_id, item_id, qty, left_qty) VALUES (i.store_id, i.id, extra, extra); END IF;
END $$;
CREATE FUNCTION private.v1_prep_qty(_v numeric, _what text) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
BEGIN
  IF _v IS NULL THEN RAISE EXCEPTION 'Nhập %', _what; END IF;
  IF _v < 0 OR _v > 1000000 OR _v::text = 'NaN' THEN RAISE EXCEPTION 'Số lượng không hợp lệ'; END IF;
  RETURN round(_v, 2);
END $$;

-- Makes a batch, or (nothing made) says there is enough. _task = ticked on the checklist in the same step, with _done as the tick's own data.
CREATE FUNCTION public.brewsip_prep_make(_id uuid, _item uuid, _left numeric, _qty numeric, _note text DEFAULT '', _task uuid DEFAULT NULL, _done jsonb DEFAULT '{}')
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE i public.prep_items; k public.checklist_tasks; b uuid; s record; old jsonb; l numeric; q numeric; need numeric; opening boolean; note text := left(btrim(coalesce(_note,'')), 500);
BEGIN
  i := private.v1_prep_item(_item);
  -- The same tap sent twice.
  IF EXISTS (SELECT 1 FROM public.prep_events e WHERE e.id = _id AND e.item_id = i.id AND e.actor_id = auth.uid()) THEN RETURN; END IF;
  l := private.v1_prep_qty(_left, 'số lượng còn lại'); q := private.v1_prep_qty(_qty, 'số lượng làm');
  need := greatest(0, i.target_qty - l);
  IF q = 0 AND need IS NULL THEN RAISE EXCEPTION 'Nhập số lượng làm'; END IF;
  IF q = 0 AND need > 0 AND note = '' THEN RAISE EXCEPTION 'Chưa đủ mức cần có. Ghi lý do vì sao không làm.'; END IF;
  IF _task IS NOT NULL THEN
    SELECT * INTO k FROM public.checklist_tasks WHERE id = _task;
    IF k.id IS NULL OR k.store_id <> i.store_id OR NOT k.item_id = ANY(i.task_items) THEN RAISE EXCEPTION 'Việc này không thuộc món đang ghi. Hãy tải lại trang.'; END IF;
  END IF;
  old := private.v1_prep_before(i.id);
  opening := NOT EXISTS (SELECT 1 FROM public.prep_events e WHERE e.item_id = i.id AND e.undone_at IS NULL);
  SELECT * INTO s FROM private.v1_prep_settle(i, l);
  IF q > 0 THEN
    INSERT INTO public.prep_batches(store_id, item_id, qty, left_qty, made_at, made_by, expires_at)
      VALUES (i.store_id, i.id, q, q, now(), auth.uid(), now() + i.shelf_hours * interval '1 hour') RETURNING id INTO b;
  END IF;
  INSERT INTO public.prep_events(id, store_id, item_id, action, actor_id, counted, made, used, extra, first_count, suggested, batch_id, note, task_id, before)
    VALUES (_id, i.store_id, i.id, 'make', auth.uid(), l, q, s.used, s.extra, opening, need, b, note, _task, old);
  IF _task IS NOT NULL THEN PERFORM public.brewsip_checklist_act(_task, 'done', coalesce(_done, '{}') || jsonb_build_object('note', btrim(concat_ws(' · ',
    CASE WHEN q > 0 THEN 'Làm ' || trim_scale(q) || ' ' || i.unit ELSE 'Không cần làm thêm' END, 'còn lại trước đó ' || trim_scale(l) || ' ' || i.unit, nullif(note, ''))))); END IF;
END $$;
CREATE FUNCTION public.brewsip_prep_count(_id uuid, _item uuid, _left numeric, _note text DEFAULT '') RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE i public.prep_items; s record; old jsonb; l numeric; opening boolean;
BEGIN
  i := private.v1_prep_item(_item);
  IF EXISTS (SELECT 1 FROM public.prep_events e WHERE e.id = _id AND e.item_id = i.id AND e.actor_id = auth.uid()) THEN RETURN; END IF;
  l := private.v1_prep_qty(_left, 'số lượng còn lại'); old := private.v1_prep_before(i.id);
  opening := NOT EXISTS (SELECT 1 FROM public.prep_events e WHERE e.item_id = i.id AND e.undone_at IS NULL);
  SELECT * INTO s FROM private.v1_prep_settle(i, l);
  INSERT INTO public.prep_events(id, store_id, item_id, action, actor_id, counted, used, extra, first_count, note, before)
    VALUES (_id, i.store_id, i.id, 'count', auth.uid(), l, s.used, s.extra, opening, left(btrim(coalesce(_note,'')), 500), old);
END $$;
-- Ends one batch: _discard = 0 used up; otherwise that much is thrown away and the rest of what the book says was used.
CREATE FUNCTION public.brewsip_prep_close(_id uuid, _batch uuid, _discard numeric, _reason text DEFAULT NULL, _note text DEFAULT '') RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE i public.prep_items; b public.prep_batches; q numeric; old jsonb; note text := left(btrim(coalesce(_note,'')), 500);
BEGIN
  i := private.v1_prep_item((SELECT x.item_id FROM public.prep_batches x WHERE x.id = _batch));
  IF EXISTS (SELECT 1 FROM public.prep_events e WHERE e.id = _id AND e.item_id = i.id AND e.actor_id = auth.uid()) THEN RETURN; END IF;
  SELECT * INTO b FROM public.prep_batches WHERE id = _batch;
  IF b.voided OR b.left_qty = 0 THEN RAISE EXCEPTION 'Mẻ này đã hết rồi. Hãy tải lại trang.'; END IF;
  q := private.v1_prep_qty(_discard, 'số lượng đổ bỏ');
  IF q > b.qty THEN RAISE EXCEPTION 'Mẻ này chỉ có % %', trim_scale(b.qty), i.unit; END IF;
  IF q > 0 AND (_reason IS NULL OR _reason NOT IN ('expired','spoiled','wrong','spilled','other')) THEN RAISE EXCEPTION 'Chọn lý do đổ bỏ'; END IF;
  IF q > 0 AND _reason = 'other' AND note = '' THEN RAISE EXCEPTION 'Ghi rõ lý do khác là gì'; END IF;
  old := private.v1_prep_before(i.id);
  UPDATE public.prep_batches SET left_qty = 0 WHERE id = b.id;
  INSERT INTO public.prep_events(id, store_id, item_id, action, actor_id, used, discarded, extra, batch_id, reason, note, before)
    VALUES (_id, i.store_id, i.id, CASE WHEN q > 0 THEN 'discard' ELSE 'finish' END, auth.uid(), greatest(0, b.left_qty - q), q, greatest(0, q - b.left_qty), b.id,
      CASE WHEN q > 0 THEN _reason END, note, old);
END $$;
CREATE FUNCTION private.v1_prep_can_undo(e public.prep_events) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT e.undone_at IS NULL AND NOT EXISTS (SELECT 1 FROM public.prep_events x WHERE x.item_id = e.item_id AND x.seq > e.seq AND x.undone_at IS NULL)
    AND ((e.actor_id = auth.uid() AND e.at > now() - interval '30 minutes') OR (private.has_store_role(e.store_id, ARRAY['manager']::public.app_role[]) AND e.at > now() - interval '2 days')) $$;
CREATE FUNCTION public.brewsip_prep_undo(_event uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE e public.prep_events; i public.prep_items;
BEGIN
  SELECT * INTO e FROM public.prep_events WHERE id = _event;
  i := private.v1_prep_item(e.item_id);
  SELECT * INTO e FROM public.prep_events WHERE id = _event;
  IF NOT private.v1_prep_can_undo(e) THEN
    RAISE EXCEPTION 'Chỉ bỏ được lần ghi mới nhất của chính bạn trong 30 phút. Quá giờ thì nhờ quản lý, hoặc bấm “Đếm lại”.' USING ERRCODE = '42501'; END IF;
  UPDATE public.prep_batches b SET left_qty = coalesce((e.before->>b.id::text)::numeric, 0), voided = b.voided OR NOT e.before ? b.id::text
    WHERE b.item_id = i.id AND NOT b.voided AND (b.left_qty > 0 OR e.before ? b.id::text OR b.id = e.batch_id);
  UPDATE public.prep_events SET undone_at = now(), undone_by = auth.uid() WHERE id = e.id;
END $$;

CREATE FUNCTION private.v1_prep_event_json(e public.prep_events) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('id', e.id, 'item_id', e.item_id, 'item', i.name, 'unit', i.unit, 'action', e.action, 'at', e.at, 'date', (e.at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date,
    'by', private.v1_person_label(e.actor_id), 'counted', e.counted, 'made', e.made, 'used', e.used, 'discarded', e.discarded, 'extra', e.extra, 'first_count', e.first_count,
    'suggested', e.suggested, 'reason', e.reason, 'note', e.note, 'made_at', (SELECT b.made_at FROM public.prep_batches b WHERE b.id = e.batch_id),
    'undone_by', private.v1_person_label(e.undone_by), 'can_undo', private.v1_prep_can_undo(e))
  FROM public.prep_items i WHERE i.id = e.item_id $$;
CREATE FUNCTION public.brewsip_prep_day(_store uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE mgr boolean;
BEGIN
  PERFORM private.v1_cl_require(_store);
  mgr := private.has_store_role(_store, ARRAY['manager']::public.app_role[]);
  RETURN jsonb_build_object('can_record', private.has_store_role(_store, ARRAY['manager','shift_leader','staff']::public.app_role[]),
    'must_punch', NOT private.v1_sched_admin(_store) AND NOT private.v1_on_shift(_store)
      AND EXISTS (SELECT 1 FROM public.kiosk_devices v WHERE v.store_id = _store AND v.revoked_at IS NULL),
    'can_manage', mgr, 'can_report', private.v1_sched_admin(_store),
    'items', coalesce((SELECT jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'unit', i.unit, 'target_qty', i.target_qty, 'shelf_hours', i.shelf_hours, 'recipe', i.recipe,
        'task_items', i.task_items, 'is_active', i.is_active, 'started', EXISTS (SELECT 1 FROM public.prep_events e WHERE e.item_id = i.id),
        'batches', coalesce((SELECT jsonb_agg(jsonb_build_object('id', b.id, 'qty', b.qty, 'left', b.left_qty, 'made_at', b.made_at, 'made_by', private.v1_person_label(b.made_by),
            'expires_at', b.expires_at) ORDER BY b.made_at NULLS FIRST, b.seq) FROM public.prep_batches b WHERE b.item_id = i.id AND b.left_qty > 0 AND NOT b.voided), '[]'::jsonb)) ORDER BY i.created_at)
      FROM public.prep_items i WHERE i.store_id = _store AND (i.is_active OR mgr)), '[]'::jsonb),
    'recent', coalesce((SELECT jsonb_agg(private.v1_prep_event_json(e) ORDER BY e.seq DESC) FROM (SELECT * FROM public.prep_events x WHERE x.store_id = _store
        AND x.at > now() - interval '2 days' ORDER BY x.seq DESC LIMIT 30) e), '[]'::jsonb),
    'tasks', CASE WHEN mgr THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id', x->>'id', 'label', x->>'label', 'list', t.name) ORDER BY t.name, o)
        FROM public.checklist_templates t, jsonb_array_elements(t.items) WITH ORDINALITY z(x, o) WHERE t.store_id = _store), '[]'::jsonb) ELSE '[]'::jsonb END);
END $$;
-- For Quản lý and above: everything written down in a period; the app adds it up by day and item.
CREATE FUNCTION public.brewsip_prep_report(_store uuid, _from date, _to date) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.v1_cl_require(_store);
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được xem mục này' USING ERRCODE = '42501'; END IF;
  IF _from IS NULL OR _to IS NULL OR _to < _from OR _to - _from > 31 THEN RAISE EXCEPTION 'Chọn khoảng thời gian không quá 1 tháng'; END IF;
  RETURN coalesce((SELECT jsonb_agg(private.v1_prep_event_json(e) ORDER BY e.seq DESC) FROM public.prep_events e
    WHERE e.store_id = _store AND e.at >= private.v1_vn_ts(_from, '00:00') AND e.at < private.v1_vn_ts(_to + 1, '00:00')), '[]'::jsonb);
END $$;
CREATE FUNCTION public.brewsip_prep_item_save(_id uuid, _store uuid, _data jsonb) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE old public.prep_items; nm text := btrim(coalesce(_data->>'name','')); un text := btrim(coalesce(_data->>'unit',''));
  links uuid[] := coalesce((SELECT array_agg(DISTINCT x::uuid) FROM jsonb_array_elements_text(_data->'task_items') x), '{}');
BEGIN
  IF _store IS NULL OR NOT private.v1_store_active(_store) OR NOT private.has_store_role(_store, ARRAY['manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được sửa danh sách món' USING ERRCODE = '42501'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('brewsip-prep:' || _store, 0));
  IF nm = '' OR length(nm) > 80 THEN RAISE EXCEPTION 'Nhập tên món, tối đa 80 ký tự'; END IF;
  IF un = '' OR length(un) > 20 THEN RAISE EXCEPTION 'Nhập đơn vị, ví dụ lít, g, phin'; END IF;
  SELECT * INTO old FROM public.prep_items WHERE id = _id FOR UPDATE;
  IF old.id IS NOT NULL AND old.store_id <> _store THEN RAISE EXCEPTION 'Món này thuộc cửa hàng khác' USING ERRCODE = '42501'; END IF;
  IF old.unit <> un AND EXISTS (SELECT 1 FROM public.prep_events e WHERE e.item_id = old.id) THEN
    RAISE EXCEPTION 'Món này đã có số liệu theo “%” nên không đổi đơn vị được. Hãy thêm món mới.', old.unit; END IF;
  IF EXISTS (SELECT 1 FROM public.prep_items i WHERE i.store_id = _store AND i.id <> _id AND lower(btrim(i.name)) = lower(nm)) THEN RAISE EXCEPTION 'Cửa hàng đã có món “%”', nm; END IF;
  IF EXISTS (SELECT 1 FROM unnest(links) l WHERE NOT EXISTS (SELECT 1 FROM public.checklist_templates t, jsonb_array_elements(t.items) x WHERE t.store_id = _store AND x->>'id' = l::text)
      AND NOT l = ANY(coalesce(old.task_items, '{}'))) THEN RAISE EXCEPTION 'Việc trong checklist không còn. Hãy tải lại trang.'; END IF;
  IF EXISTS (SELECT 1 FROM public.prep_items i WHERE i.store_id = _store AND i.id <> _id AND i.task_items && links) THEN RAISE EXCEPTION 'Việc này đã gắn với món khác'; END IF;
  INSERT INTO public.prep_items(id, store_id, name, unit, target_qty, shelf_hours, recipe, task_items, is_active, created_by)
    VALUES (_id, _store, nm, un, (_data->>'target_qty')::numeric, (_data->>'shelf_hours')::numeric, btrim(coalesce(_data->>'recipe','')), links, coalesce((_data->>'is_active')::boolean, true), auth.uid())
    ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name, unit = EXCLUDED.unit, target_qty = EXCLUDED.target_qty, shelf_hours = EXCLUDED.shelf_hours, recipe = EXCLUDED.recipe,
      task_items = EXCLUDED.task_items, is_active = EXCLUDED.is_active;
END $$;

DO $do$ DECLARE r record; BEGIN
  FOR r IN SELECT p.oid::regprocedure AS f, n.nspname FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE (n.nspname = 'private' AND p.proname LIKE 'v1\_prep\_%') OR (n.nspname = 'public' AND p.proname LIKE 'brewsip\_prep\_%') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', r.f);
    IF r.nspname = 'public' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.f); END IF;
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
