-- Inverse of 72-stock-late.draft.sql. Run it before 71's. Entries written later stay on the day they happened; when they were typed is lost.
BEGIN;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_day(uuid,date)', $a$    'late', coalesce((SELECT jsonb_agg(private.v1_stock_move_json(m) ORDER BY m.seq DESC) FROM public.stock_moves m WHERE m.store_id = _store AND m.work_date = d - 1 AND m.voided_at IS NULL
        AND (m.entered_at AT TIME ZONE 'Asia/Ho_Chi_Minh' - interval '5 hours')::date = d), '[]'),
    'expiring', coalesce($a$, $a$    'expiring', coalesce($a$),
    ('public.brewsip_stock_day(uuid,date)', $a$(b.work_date = d OR mgr AND b.done_at IS NULL OR (b.entered_at AT TIME ZONE 'Asia/Ho_Chi_Minh' - interval '5 hours')::date = d)$a$, $a$(b.work_date = d OR mgr AND b.done_at IS NULL)$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$coalesce(b.entered_at, b.at) > now()$a$, $a$b.at > now()$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$'at', b.at, 'entered_at', b.entered_at,$a$, $a$'at', b.at,$a$),
    ('private.v1_stock_move_json(public.stock_moves)', $a$'at', m.at, 'entered_at', m.entered_at,$a$, $a$'at', m.at,$a$),
    ('public.brewsip_stock_bill_void(uuid)', $a$coalesce(b.entered_at, b.at) > now()$a$, $a$b.at > now()$a$),
    ('private.v1_stock_can_undo(public.stock_moves)', $a$coalesce(m.entered_at, m.at) > now()$a$, $a$m.at > now()$a$),
    ('public.brewsip_stock_log(uuid,uuid,jsonb)', $a$CASE WHEN act = 'make' THEN coalesce(back, now()) + i.shelf_hours * interval '1 hour' END, coalesce(back, now()), CASE WHEN back IS NOT NULL THEN now() END,
      -- A count since then found nothing left: that batch is over already.
      CASE WHEN act = 'make' AND back IS NOT NULL THEN (SELECT min(c.at) FROM public.stock_counts c JOIN public.stock_count_lines l ON l.count_id = c.id
        WHERE l.item_id = i.id AND l.total = 0 AND c.voided_at IS NULL AND c.at > back) END);$a$, $a$CASE WHEN act = 'make' THEN now() + i.shelf_hours * interval '1 hour' END);$a$),
    ('public.brewsip_stock_log(uuid,uuid,jsonb)', $a$VALUES (_id, _store, i.id, act, private.v1_stock_today() - CASE WHEN back IS NULL THEN 0 ELSE (_data->'back'->>'days')::int END, auth.uid()$a$, $a$VALUES (_id, _store, i.id, act, private.v1_stock_today(), auth.uid()$a$),
    ('public.brewsip_stock_log(uuid,uuid,jsonb)', $a$reason, note, order_id, expires_at, at, entered_at, finished_at)$a$, $a$reason, note, order_id, expires_at)$a$),
    ('public.brewsip_stock_log(uuid,uuid,jsonb)', $a$batch uuid := (_data->>'batch')::uuid; back timestamptz := private.v1_stock_back(_data->'back');$a$, $a$batch uuid := (_data->>'batch')::uuid;$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '72 rollback: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DROP FUNCTION public.brewsip_stock_bill_add(uuid, uuid, text[], jsonb);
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
REVOKE ALL ON FUNCTION public.brewsip_stock_bill_add(uuid, uuid, text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_stock_bill_add(uuid, uuid, text[]) TO authenticated;
DROP FUNCTION private.v1_stock_back(jsonb);
ALTER TABLE public.stock_moves DROP COLUMN entered_at;
ALTER TABLE public.stock_bills DROP COLUMN entered_at;
NOTIFY pgrst, 'reload schema';
COMMIT;
