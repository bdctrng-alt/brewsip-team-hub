-- Undoes 99. The morning counts themselves go too: export stock_mornings and stock_morning_lines first if they are wanted.
BEGIN;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_push_inbox_run()', $a$WHEN 'cup_diff' THEN 'Cốc ca sáng đếm lệch với ca tối' WHEN 'attendance' THEN 'Chấm công cần xử lý'$a$, $a$WHEN 'attendance' THEN 'Chấm công cần xử lý'$a$),
    ('public.brewsip_approval_inbox()', $a$      -- 99: cốc lẻ ca sáng đếm khác ca tối; waits until the 10 minutes for a slip are over
      SELECT count(*), string_agg(z.item || CASE WHEN z.diff < 0 THEN ' thiếu ' ELSE ' dư ' END || trim_scale(abs(z.diff)), ', ' ORDER BY z.ord) || ' (tối: ' || private.v1_person_label((array_agg(z.evening_by))[1])
          || ', sáng: ' || private.v1_person_label((array_agg(z.morning_by))[1]) || ')' INTO n, who
        FROM private.v1_stock_morning_lines(s.id, private.v1_stock_today()) z WHERE z.diff <> 0 AND z.morning_at < now() - interval '10 minutes';
      IF n > 0 THEN out := out || jsonb_build_object('kind','cup_diff','store_id',s.id,'store_name',s.store_name,'count',1,'note',who); END IF;
      -- xin nghỉ / đổi ca$a$, $a$      -- xin nghỉ / đổi ca$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$    'morning', private.v1_stock_morning_report(_store, d),
    'outs', coalesce(($a$, $a$    'outs', coalesce(($a$),
    ('public.brewsip_stock_day(uuid,date)', $a$    'count_day', private.v1_stock_count_day(_store), 'morning', private.v1_stock_morning_day(_store),$a$, $a$    'count_day', private.v1_stock_count_day(_store),$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '99: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DROP FUNCTION public.brewsip_stock_morning(uuid, uuid, jsonb);
DROP FUNCTION private.v1_stock_morning_report(uuid, date);
DROP FUNCTION private.v1_stock_morning_lines(uuid, date);
DROP FUNCTION private.v1_stock_morning_day(uuid);
DROP FUNCTION private.v1_stock_morning_redo(public.stock_mornings);
DROP FUNCTION private.v1_stock_morning_open();
DROP FUNCTION private.v1_stock_loose(public.stock_items);
DROP TABLE public.stock_morning_lines;
DROP TABLE public.stock_mornings;
NOTIFY pgrst, 'reload schema';
COMMIT;
