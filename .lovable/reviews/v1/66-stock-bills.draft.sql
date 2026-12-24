-- 66: Kho, goods that come with a bill (Owner 2026-12-25: "có bill thì không bắt nhân viên nhập vào sổ"). Needs 65.
-- Staff tick the paper as always and photograph it; Quản lý and above open the photo and take the goods in, usually with one tap on what
-- they had ordered. The goods count from the moment of the photo, so a bill taken in the next morning still belongs before last night's count.
-- Changes private.v1_asset_access (photos in brewsip-checklists/<store>/bills/<bill>/) and three functions of 65. Rollback: 66-stock-bills.rollback.draft.sql
BEGIN;
CREATE TABLE public.stock_bills (
  id uuid PRIMARY KEY,
  store_id uuid NOT NULL REFERENCES public.stores(id),
  work_date date NOT NULL,
  at timestamptz NOT NULL DEFAULT now(),
  actor_id uuid NOT NULL,
  paths text[] NOT NULL CHECK (cardinality(paths) BETWEEN 1 AND 6),
  done_at timestamptz,
  done_by uuid,
  voided_at timestamptz,
  voided_by uuid
);
CREATE INDEX stock_bills_day ON public.stock_bills(store_id, work_date);
CREATE INDEX stock_bills_open ON public.stock_bills(store_id) WHERE done_at IS NULL AND voided_at IS NULL;
ALTER TABLE public.stock_bills ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.stock_bills FROM PUBLIC, anon, authenticated;
ALTER TABLE public.stock_moves ADD COLUMN bill_id uuid REFERENCES public.stock_bills(id);

CREATE FUNCTION public.brewsip_stock_bill_add(_id uuid, _store uuid, _paths text[]) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.v1_stock_worker(_store);
  -- The same tap sent twice.
  IF EXISTS (SELECT 1 FROM public.stock_bills b WHERE b.id = _id AND b.store_id = _store AND b.actor_id = auth.uid()) THEN RETURN; END IF;
  IF coalesce(cardinality(_paths), 0) NOT BETWEEN 1 AND 6 THEN RAISE EXCEPTION 'Chụp từ 1 đến 6 ảnh cho một bill'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(_paths) p WHERE p IS NULL OR p !~ ('^' || _store || '/bills/' || _id || '/[a-f0-9-]{36}\.(jpg|png|webp)$')
      OR NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id = 'brewsip-checklists' AND o.name = p)) THEN RAISE EXCEPTION 'Ảnh bill chưa tải lên được. Chụp lại giúp.'; END IF;
  INSERT INTO public.stock_bills(id, store_id, work_date, actor_id, paths) VALUES (_id, _store, private.v1_stock_today(), auth.uid(), _paths);
END $$;
-- _lines: [{item, qty, sub, order}]. Empty = nothing on this bill is on the list (for example a repair).
CREATE FUNCTION public.brewsip_stock_bill_done(_bill uuid, _lines jsonb) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE b public.stock_bills; x jsonb; i public.stock_items; o public.stock_orders; q numeric; s numeric;
BEGIN
  SELECT * INTO b FROM public.stock_bills WHERE id = _bill FOR UPDATE;
  PERFORM private.v1_stock_admin(b.store_id);
  IF b.voided_at IS NOT NULL OR b.done_at IS NOT NULL THEN RAISE EXCEPTION 'Bill này đã có người nhập hoặc đã bỏ. Hãy tải lại trang.'; END IF;
  IF jsonb_typeof(_lines) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Danh sách món không hợp lệ'; END IF;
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
  END LOOP;
  UPDATE public.stock_bills SET done_at = now(), done_by = auth.uid() WHERE id = b.id;
END $$;
CREATE FUNCTION public.brewsip_stock_bill_void(_bill uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE b public.stock_bills;
BEGIN
  SELECT * INTO b FROM public.stock_bills WHERE id = _bill FOR UPDATE;
  PERFORM private.v1_stock_view(b.store_id);
  IF b.done_at IS NOT NULL THEN RAISE EXCEPTION 'Bill này đã nhập rồi, không bỏ được. Sửa từng món ở mục Hàng về.'; END IF;
  IF NOT private.v1_sched_admin(b.store_id) AND NOT (b.actor_id = auth.uid() AND b.at > now() - interval '10 minutes') THEN
    RAISE EXCEPTION 'Quá 10 phút hoặc không phải bạn chụp. Nhờ quản lý bỏ giúp.' USING ERRCODE = '42501'; END IF;
  UPDATE public.stock_bills SET voided_at = now(), voided_by = auth.uid() WHERE id = b.id AND voided_at IS NULL;
END $$;

DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_asset_access(text,text,boolean)', $a$/(materials|runs|initiative)/$a$, $a$/(materials|runs|initiative|bills)/$a$),
    ('private.v1_asset_access(text,text,boolean)', $a$ END IF;
 RETURN false;$a$, $a$ ELSIF _bucket='brewsip-checklists' AND split_part(_path,'/',2)='bills' AND _path ~ '\.(jpg|png|webp)$' THEN
  IF _write THEN RETURN private.has_store_access(s) AND NOT EXISTS(SELECT 1 FROM public.stock_bills b WHERE b.id=record_id); END IF;
  RETURN private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.stock_bills b WHERE b.id=record_id AND b.store_id=s AND (b.actor_id=auth.uid() OR private.v1_sched_admin(s)));
 END IF;
 RETURN false;$a$),
    ('public.brewsip_stock_count(uuid,uuid,jsonb,boolean)', $a$(l.total > (p.total + p.came) * 1.05 + 0.5 OR$a$,
      $a$(l.total > (p.total + p.came) * 1.05 + 0.5 AND NOT EXISTS (SELECT 1 FROM public.stock_bills b WHERE b.store_id = _store AND b.done_at IS NULL AND b.voided_at IS NULL) OR$a$),
    ('private.v1_stock_move_json(public.stock_moves)', $a$'finished', m.finished_at IS NOT NULL,$a$, $a$'finished', m.finished_at IS NOT NULL, 'by_bill', m.bill_id IS NOT NULL,$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$    'expiring', coalesce($a$, $a$    'bills', coalesce((SELECT jsonb_agg(jsonb_build_object('id', b.id, 'date', b.work_date, 'at', b.at, 'by', private.v1_person_label(b.actor_id), 'paths', b.paths, 'done', b.done_at IS NOT NULL,
        'done_by', private.v1_person_label(b.done_by), 'can_undo', b.done_at IS NULL AND (mgr OR b.actor_id = auth.uid() AND b.at > now() - interval '10 minutes')) ORDER BY b.at DESC)
        FROM public.stock_bills b WHERE b.store_id = _store AND b.voided_at IS NULL AND (b.work_date = d OR mgr AND b.done_at IS NULL)), '[]'),
    'expiring', coalesce($a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '66: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DO $do$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['brewsip_stock_bill_add(uuid,uuid,text[])','brewsip_stock_bill_done(uuid,jsonb)','brewsip_stock_bill_void(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
