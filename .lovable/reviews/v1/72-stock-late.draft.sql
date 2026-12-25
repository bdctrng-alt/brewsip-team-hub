-- 72: Kho hàng, "Ghi bù" for something forgotten (Owner 2026-12-25: "nếu hnay nhân viên quên nhập thì sao"). Needs 71.
-- "at" is when it happened, today or yesterday, never later than now; "entered_at" is when it was really written (NULL = at once).
-- Goods of yesterday that were already in last night's count so stand before that count, and "đã dùng" is right again by itself.
-- Rollback: 72-stock-late.rollback.draft.sql
BEGIN;
ALTER TABLE public.stock_moves ADD COLUMN entered_at timestamptz;
ALTER TABLE public.stock_bills ADD COLUMN entered_at timestamptz;
-- {"days": 0 or 1, "time": "HH:MM"} as a moment; the day of the shop runs from 05:00 to 05:00. NULL stays NULL.
CREATE FUNCTION private.v1_stock_back(_back jsonb) RETURNS timestamptz LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE h time; r timestamptz;
BEGIN
  IF _back IS NULL OR jsonb_typeof(_back) = 'null' THEN RETURN NULL; END IF;
  IF coalesce(_back->>'days', '') NOT IN ('0','1') OR coalesce(_back->>'time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' THEN RAISE EXCEPTION 'Chọn ngày và giờ đã làm'; END IF;
  h := (_back->>'time')::time;
  r := (private.v1_stock_today() - (_back->>'days')::int + CASE WHEN h < '05:00' THEN 1 ELSE 0 END + h) AT TIME ZONE 'Asia/Ho_Chi_Minh';
  IF r > now() THEN RAISE EXCEPTION 'Giờ này chưa tới. Chọn lại giờ, hoặc chọn Hôm qua.'; END IF;
  RETURN r;
END $$;
REVOKE ALL ON FUNCTION private.v1_stock_back(jsonb) FROM PUBLIC, anon, authenticated;

SET LOCAL check_function_bodies = off;
DROP FUNCTION public.brewsip_stock_bill_add(uuid, uuid, text[]);
CREATE FUNCTION public.brewsip_stock_bill_add(_id uuid, _store uuid, _paths text[], _back jsonb DEFAULT NULL) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE back timestamptz := private.v1_stock_back(_back);
BEGIN
  PERFORM private.v1_stock_worker(_store);
  -- The same tap sent twice.
  IF EXISTS (SELECT 1 FROM public.stock_bills b WHERE b.id = _id AND b.store_id = _store AND b.actor_id = auth.uid()) THEN RETURN; END IF;
  IF coalesce(cardinality(_paths), 0) NOT BETWEEN 1 AND 6 THEN RAISE EXCEPTION 'Chụp từ 1 đến 6 ảnh cho một bill'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(_paths) p WHERE p IS NULL OR p !~ ('^' || _store || '/bills/' || _id || '/[a-f0-9-]{36}\.(jpg|png|webp)$')
      OR NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id = 'brewsip-checklists' AND o.name = p)) THEN RAISE EXCEPTION 'Ảnh bill chưa tải lên được. Chụp lại giúp.'; END IF;
  INSERT INTO public.stock_bills(id, store_id, work_date, actor_id, paths, at, entered_at)
    VALUES (_id, _store, private.v1_stock_today() - CASE WHEN back IS NULL THEN 0 ELSE (_back->>'days')::int END, auth.uid(), _paths, coalesce(back, now()), CASE WHEN back IS NOT NULL THEN now() END);
END $$;
REVOKE ALL ON FUNCTION public.brewsip_stock_bill_add(uuid, uuid, text[], jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_stock_bill_add(uuid, uuid, text[], jsonb) TO authenticated;

DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_log(uuid,uuid,jsonb)', $a$batch uuid := (_data->>'batch')::uuid;$a$, $a$batch uuid := (_data->>'batch')::uuid; back timestamptz := private.v1_stock_back(_data->'back');$a$),
    ('public.brewsip_stock_log(uuid,uuid,jsonb)', $a$reason, note, order_id, expires_at)$a$, $a$reason, note, order_id, expires_at, at, entered_at, finished_at)$a$),
    ('public.brewsip_stock_log(uuid,uuid,jsonb)', $a$VALUES (_id, _store, i.id, act, private.v1_stock_today(), auth.uid()$a$, $a$VALUES (_id, _store, i.id, act, private.v1_stock_today() - CASE WHEN back IS NULL THEN 0 ELSE (_data->'back'->>'days')::int END, auth.uid()$a$),
    ('public.brewsip_stock_log(uuid,uuid,jsonb)', $a$CASE WHEN act = 'make' THEN now() + i.shelf_hours * interval '1 hour' END);$a$, $a$CASE WHEN act = 'make' THEN coalesce(back, now()) + i.shelf_hours * interval '1 hour' END, coalesce(back, now()), CASE WHEN back IS NOT NULL THEN now() END,
      -- A count since then found nothing left: that batch is over already.
      CASE WHEN act = 'make' AND back IS NOT NULL THEN (SELECT min(c.at) FROM public.stock_counts c JOIN public.stock_count_lines l ON l.count_id = c.id
        WHERE l.item_id = i.id AND l.total = 0 AND c.voided_at IS NULL AND c.at > back) END);$a$),
    ('private.v1_stock_can_undo(public.stock_moves)', $a$m.at > now()$a$, $a$coalesce(m.entered_at, m.at) > now()$a$),
    ('public.brewsip_stock_bill_void(uuid)', $a$b.at > now()$a$, $a$coalesce(b.entered_at, b.at) > now()$a$),
    ('private.v1_stock_move_json(public.stock_moves)', $a$'at', m.at,$a$, $a$'at', m.at, 'entered_at', m.entered_at,$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$'at', b.at,$a$, $a$'at', b.at, 'entered_at', b.entered_at,$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$b.at > now()$a$, $a$coalesce(b.entered_at, b.at) > now()$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$(b.work_date = d OR mgr AND b.done_at IS NULL)$a$, $a$(b.work_date = d OR mgr AND b.done_at IS NULL OR (b.entered_at AT TIME ZONE 'Asia/Ho_Chi_Minh' - interval '5 hours')::date = d)$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$    'expiring', coalesce($a$, $a$    'late', coalesce((SELECT jsonb_agg(private.v1_stock_move_json(m) ORDER BY m.seq DESC) FROM public.stock_moves m WHERE m.store_id = _store AND m.work_date = d - 1 AND m.voided_at IS NULL
        AND (m.entered_at AT TIME ZONE 'Asia/Ho_Chi_Minh' - interval '5 hours')::date = d), '[]'),
    'expiring', coalesce($a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '72: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
