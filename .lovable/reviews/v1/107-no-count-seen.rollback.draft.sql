-- Undoes 107. What managers wrote about cups (private.stock_cup_handlings) is lost: copy that table first. Put back the app from before 107 first. What people had put away shows again.
BEGIN;
DO $do$ DECLARE r record; d text := pg_get_functiondef('public.brewsip_approval_inbox()'::regprocedure); BEGIN
  FOR r IN SELECT * FROM (VALUES
    ($a$string_agg(z.txt, '; ' ORDER BY z.day DESC) INTO n, who FROM$a$, $a$string_agg(z.txt, '; ' ORDER BY z.day DESC), jsonb_agg(z.day ORDER BY z.day DESC) INTO n, who, add_row FROM$a$),
    ('', $a$          AND NOT EXISTS (SELECT 1 FROM private.inbox_seen k WHERE k.user_id = uid AND k.store_id = s.id AND k.kind = 'no_count' AND k.work_date = y.day AND k.at >= y.at)
$a$),
    ($a$'count',n,'note',who)$a$, $a$'count',n,'note',who,'days',add_row)$a$),
    ('', $a$
        AND NOT EXISTS (SELECT 1 FROM private.inbox_seen k WHERE k.user_id = uid AND k.store_id = s.id AND k.kind = 'cup_diff' AND k.work_date = private.v1_stock_today() AND k.at >= z.morning_at)
        AND NOT EXISTS (SELECT 1 FROM private.stock_cup_handlings h WHERE h.store_id = s.id AND h.work_date = private.v1_stock_today() AND h.at >= z.morning_at)$a$),
    ($a$'count',1,'note',who)$a$, $a$'count',1,'note',who,'days',jsonb_build_array(private.v1_stock_today()))$a$)) v(a, b) LOOP
    IF length(d) - length(replace(d, r.b, '')) <> length(r.b) THEN RAISE EXCEPTION '107: brewsip_approval_inbox is not the expected version'; END IF;
    d := replace(d, r.b, r.a);
  END LOOP;
  EXECUTE d;
END $do$;
DROP FUNCTION public.brewsip_inbox_seen(uuid, text, date[]);
DROP FUNCTION public.brewsip_stock_missed(uuid);
DROP FUNCTION public.brewsip_stock_cup_days(uuid);
DROP FUNCTION public.brewsip_stock_cup_handle(uuid, date, text);
DROP TABLE private.stock_cup_handlings;
DROP TABLE private.inbox_seen;
NOTIFY pgrst, 'reload schema';
COMMIT;
