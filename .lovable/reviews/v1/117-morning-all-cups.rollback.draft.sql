-- Undoes 117. The number of full dây of every morning goes too: export stock_morning_lines first if it is wanted.
BEGIN;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_cup_handle(uuid,date,text)', $a$z WHERE z.txt IS NOT NULL)$a$, $a$z WHERE z.diff <> 0)$a$),
    ('public.brewsip_stock_cup_days(uuid)', $a$z WHERE z.txt IS NOT NULL)$a$, $a$z WHERE z.diff <> 0)$a$),
    ('public.brewsip_stock_cup_days(uuid)', $a$'diff', z.diff, 'unit', z.unit, 'diff_qty', z.diff_qty)$a$, $a$'diff', z.diff)$a$),
    ('public.brewsip_approval_inbox()', $a$z WHERE z.txt IS NOT NULL AND$a$, $a$z WHERE z.diff <> 0 AND$a$),
    ('public.brewsip_approval_inbox()', $a$string_agg(z.item || ' ' || z.txt, '; ' ORDER BY z.ord)$a$, $a$string_agg(z.item || CASE WHEN z.diff < 0 THEN ' thiếu ' ELSE ' dư ' END || trim_scale(abs(z.diff)), ', ' ORDER BY z.ord)$a$),
    ('private.v1_stock_morning_report(uuid,date)', $a$'gone', x.gone, 'diff', x.diff,
        'unit', x.unit, 'morning_qty', x.morning_qty, 'evening_qty', x.evening_qty, 'gone_qty', x.gone_qty, 'came', x.came, 'came_qty', x.came_qty, 'diff_qty', x.diff_qty)$a$, $a$'gone', x.gone, 'diff', x.diff)$a$),
    ('private.v1_stock_morning_day(uuid)', $a$l.count_id = m.id) END,
        'mine_qty', CASE WHEN m.actor_id = auth.uid() THEN (SELECT jsonb_object_agg(l.item_id, l.qty) FROM public.stock_morning_lines l WHERE l.count_id = m.id) END)$a$, $a$l.count_id = m.id) END)$a$),
    ('public.brewsip_stock_morning(uuid,uuid,jsonb)', $a$    cup := _lines->(i.id::text);
    CONTINUE WHEN cup IS NULL OR jsonb_typeof(cup) = 'null'; -- left blank = not counted, never 0
    w := NULL;
    IF jsonb_typeof(cup) = 'object' THEN -- 117: every cup, {"qty": full dây, "sub": loose}
      IF cup->>'qty' IS NULL OR cup->>'sub' IS NULL THEN RAISE EXCEPTION '%: gõ cả số % và số %, hết thì gõ 0', i.name, i.unit, i.sub_unit; END IF;
      w := private.v1_stock_num((cup->>'qty')::numeric); v := (cup->>'sub')::numeric;
    ELSE v := (_lines->>(i.id::text))::numeric; END IF;
    v := private.v1_stock_num(v);
    IF v <> trunc(v) OR w <> trunc(w) THEN RAISE EXCEPTION '%: chỉ đếm số nguyên', i.name; END IF;
    INSERT INTO public.stock_morning_lines(count_id, item_id, sub, sub_unit, qty, unit) VALUES (_id, i.id, v, i.sub_unit, w, CASE WHEN w IS NOT NULL THEN i.unit END); n := n + 1;$a$, $a$    v := (_lines->>(i.id::text))::numeric;
    CONTINUE WHEN v IS NULL; -- left blank = not counted, never 0
    v := private.v1_stock_num(v);
    IF v <> trunc(v) THEN RAISE EXCEPTION '%: chỉ đếm số nguyên', i.name; END IF;
    INSERT INTO public.stock_morning_lines VALUES (_id, i.id, v, i.sub_unit); n := n + 1;$a$),
    ('public.brewsip_stock_morning(uuid,uuid,jsonb)', $a$v numeric; w numeric; cup jsonb; n int := 0;$a$, $a$v numeric; n int := 0;$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '117: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DROP FUNCTION private.v1_stock_morning_lines(uuid, date);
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
REVOKE ALL ON FUNCTION private.v1_stock_morning_lines(uuid, date) FROM PUBLIC, anon, authenticated;
ALTER TABLE public.stock_morning_lines DROP COLUMN qty, DROP COLUMN unit;
NOTIFY pgrst, 'reload schema';
COMMIT;
