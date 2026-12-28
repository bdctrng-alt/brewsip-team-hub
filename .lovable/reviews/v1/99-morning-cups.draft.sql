-- 99: ca sáng counts the loose cups on the bar shelf again, compared with the loose cups ca tối counted (Owner 2026-12-29). Needs 98 (95 for the phone notice).
-- Only the loose pieces ("cái lẻ"): full dây are left out, so nobody has to say how many cups one dây holds.
-- Tables of its own: the closing count, "đã dùng" and Sắp hết do not change. Staff never get the evening number or the difference.
BEGIN;
SET LOCAL check_function_bodies = off;
CREATE TABLE public.stock_mornings (
  id uuid PRIMARY KEY, store_id uuid NOT NULL REFERENCES public.stores(id), work_date date NOT NULL, at timestamptz NOT NULL DEFAULT now(),
  actor_id uuid NOT NULL, voided_at timestamptz);
CREATE UNIQUE INDEX stock_mornings_one ON public.stock_mornings(store_id, work_date) WHERE voided_at IS NULL;
CREATE TABLE public.stock_morning_lines (
  count_id uuid NOT NULL REFERENCES public.stock_mornings(id), item_id uuid NOT NULL REFERENCES public.stock_items(id), sub numeric NOT NULL CHECK (sub >= 0), sub_unit text NOT NULL,
  PRIMARY KEY (count_id, item_id));
ALTER TABLE public.stock_mornings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_morning_lines ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.stock_mornings, public.stock_morning_lines FROM PUBLIC, anon, authenticated;

-- Counted as "dây + cái": whatever has loose whole pieces. Grams and litres are not.
CREATE FUNCTION private.v1_stock_loose(i public.stock_items) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO '' AS $f$
  SELECT i.is_active AND i.counted AND i.kind = 'bought' AND i.sub_unit IS NOT NULL AND btrim(i.sub_unit) !~* '^(g|gr|gam|gram|kg|l|lít|ml)$' $f$;
CREATE FUNCTION private.v1_stock_morning_open() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT private.v1_now_vn()::time >= time '05:00' AND private.v1_now_vn()::time < time '12:00' $f$;
-- Whoever sent it corrects a slip for 10 minutes; Quản lý and up count again until 12:00.
CREATE FUNCTION private.v1_stock_morning_redo(m public.stock_mornings) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT private.v1_stock_morning_open() AND m.work_date = private.v1_stock_today() AND (private.v1_sched_admin(m.store_id) OR m.actor_id = auth.uid() AND m.at > now() - interval '10 minutes') $f$;

CREATE FUNCTION public.brewsip_stock_morning(_id uuid, _store uuid, _lines jsonb) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE i public.stock_items; m public.stock_mornings; v numeric; n int := 0;
BEGIN
  PERFORM private.v1_stock_worker(_store);
  PERFORM pg_advisory_xact_lock(hashtextextended('brewsip-stock:' || _store, 0));
  IF EXISTS (SELECT 1 FROM public.stock_mornings x WHERE x.id = _id AND x.store_id = _store AND x.actor_id = auth.uid()) THEN RETURN; END IF;
  IF NOT private.v1_stock_morning_open() THEN RAISE EXCEPTION 'Đếm cốc đầu ngày chỉ gửi được từ 5 giờ đến 12 giờ trưa'; END IF;
  SELECT * INTO m FROM public.stock_mornings x WHERE x.store_id = _store AND x.work_date = private.v1_stock_today() AND x.voided_at IS NULL;
  IF m.id IS NOT NULL THEN
    IF NOT private.v1_stock_morning_redo(m) THEN RAISE EXCEPTION 'Sáng nay đã đếm cốc rồi. Cần sửa thì nhờ quản lý.'; END IF;
    UPDATE public.stock_mornings SET voided_at = now() WHERE id = m.id;
  END IF;
  INSERT INTO public.stock_mornings(id, store_id, work_date, actor_id) VALUES (_id, _store, private.v1_stock_today(), auth.uid());
  FOR i IN SELECT * FROM public.stock_items s WHERE s.store_id = _store AND private.v1_stock_loose(s) LOOP
    v := (_lines->>(i.id::text))::numeric;
    CONTINUE WHEN v IS NULL; -- left blank = not counted, never 0
    v := private.v1_stock_num(v);
    IF v <> trunc(v) THEN RAISE EXCEPTION '%: chỉ đếm số nguyên', i.name; END IF;
    INSERT INTO public.stock_morning_lines VALUES (_id, i.id, v, i.sub_unit); n := n + 1;
  END LOOP;
  IF n = 0 THEN RAISE EXCEPTION 'Chưa nhập số của loại cốc nào'; END IF;
END $f$;

-- For everybody in the store: is there something to count, who has done it. Numbers only for whoever typed them.
CREATE FUNCTION private.v1_stock_morning_day(_store uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT jsonb_build_object('open', private.v1_stock_morning_open(), 'items', x.items,
    'sent', (SELECT jsonb_build_object('at', m.at, 'by', private.v1_person_label(m.actor_id), 'redo', private.v1_stock_morning_redo(m),
        'mine', CASE WHEN m.actor_id = auth.uid() THEN (SELECT jsonb_object_agg(l.item_id, l.sub) FROM public.stock_morning_lines l WHERE l.count_id = m.id) END)
      FROM public.stock_mornings m WHERE m.store_id = _store AND m.work_date = private.v1_stock_today() AND m.voided_at IS NULL))
  FROM (SELECT jsonb_agg(i.id ORDER BY i.sort_order, i.created_at) AS items FROM public.stock_items i WHERE i.store_id = _store AND private.v1_stock_loose(i)) x WHERE x.items IS NOT NULL $f$;

-- The comparison, for Quản lý and up. gone = loose cups written down as thrown away or sent to the other store in between; what comes in is whole dây.
CREATE FUNCTION private.v1_stock_morning_lines(_store uuid, _date date)
RETURNS TABLE(morning_at timestamptz, morning_by uuid, evening_at timestamptz, evening_by uuid, item_id uuid, item text, sub_unit text, morning numeric, evening numeric, gone numeric, diff numeric, ord bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT m.at, m.actor_id, e.at, e.actor_id, i.id, i.name, l.sub_unit, l.sub, z.sub, g.gone, l.sub - (z.sub - g.gone), row_number() OVER (ORDER BY i.sort_order, i.created_at)
  FROM public.stock_mornings m JOIN public.stock_morning_lines l ON l.count_id = m.id JOIN public.stock_items i ON i.id = l.item_id
    -- A closing count made up in the morning after the cups were counted is nothing to compare with.
    LEFT JOIN public.stock_counts e ON e.store_id = m.store_id AND e.work_date = m.work_date - 1 AND e.voided_at IS NULL AND e.at < m.at
    LEFT JOIN public.stock_count_lines z ON z.count_id = e.id AND z.item_id = l.item_id AND z.sub_unit = l.sub_unit
    CROSS JOIN LATERAL (SELECT coalesce(sum(v.sub), 0) AS gone FROM public.stock_moves v WHERE v.item_id = l.item_id AND v.action IN ('waste','out') AND v.voided_at IS NULL AND v.sub_unit = l.sub_unit
      AND v.at > coalesce(z.counted_at, e.at) AND v.at <= m.at) g
  WHERE m.store_id = _store AND m.work_date = _date AND m.voided_at IS NULL $f$;
CREATE FUNCTION private.v1_stock_morning_report(_store uuid, _date date) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT CASE WHEN count(*) > 0 THEN jsonb_build_object('at', min(x.morning_at), 'by', private.v1_person_label((array_agg(x.morning_by))[1]),
      'evening_at', min(x.evening_at), 'evening_by', private.v1_person_label((array_agg(x.evening_by))[1]),
      'lines', jsonb_agg(jsonb_build_object('item_id', x.item_id, 'item', x.item, 'sub_unit', x.sub_unit, 'morning', x.morning, 'evening', x.evening, 'gone', x.gone, 'diff', x.diff) ORDER BY x.ord))
    WHEN EXISTS (SELECT 1 FROM public.stock_items i WHERE i.store_id = _store AND private.v1_stock_loose(i)) THEN '{"at": null, "lines": []}'::jsonb END
  FROM private.v1_stock_morning_lines(_store, _date) x $f$;

DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_day(uuid,date)', $a$    'count_day', private.v1_stock_count_day(_store),$a$, $a$    'count_day', private.v1_stock_count_day(_store), 'morning', private.v1_stock_morning_day(_store),$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$    'outs', coalesce(($a$, $a$    'morning', private.v1_stock_morning_report(_store, d),
    'outs', coalesce(($a$),
    ('public.brewsip_approval_inbox()', $a$      -- xin nghỉ / đổi ca$a$, $a$      -- 99: cốc lẻ ca sáng đếm khác ca tối; waits until the 10 minutes for a slip are over
      SELECT count(*), string_agg(z.item || CASE WHEN z.diff < 0 THEN ' thiếu ' ELSE ' dư ' END || trim_scale(abs(z.diff)), ', ' ORDER BY z.ord) || ' (tối: ' || private.v1_person_label((array_agg(z.evening_by))[1])
          || ', sáng: ' || private.v1_person_label((array_agg(z.morning_by))[1]) || ')' INTO n, who
        FROM private.v1_stock_morning_lines(s.id, private.v1_stock_today()) z WHERE z.diff <> 0 AND z.morning_at < now() - interval '10 minutes';
      IF n > 0 THEN out := out || jsonb_build_object('kind','cup_diff','store_id',s.id,'store_name',s.store_name,'count',1,'note',who); END IF;
      -- xin nghỉ / đổi ca$a$),
    ('private.v1_push_inbox_run()', $a$WHEN 'attendance' THEN 'Chấm công cần xử lý'$a$, $a$WHEN 'cup_diff' THEN 'Cốc ca sáng đếm lệch với ca tối' WHEN 'attendance' THEN 'Chấm công cần xử lý'$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '99: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
REVOKE ALL ON FUNCTION private.v1_stock_loose(public.stock_items), private.v1_stock_morning_open(), private.v1_stock_morning_redo(public.stock_mornings), private.v1_stock_morning_day(uuid),
  private.v1_stock_morning_lines(uuid, date), private.v1_stock_morning_report(uuid, date), public.brewsip_stock_morning(uuid, uuid, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_stock_morning(uuid, uuid, jsonb) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
