-- Undoes 107. Put back the app from before 107 first. What people had put away shows again.
BEGIN;
DO $do$ DECLARE r record; d text := pg_get_functiondef('public.brewsip_approval_inbox()'::regprocedure); BEGIN
  FOR r IN SELECT * FROM (VALUES
    ($a$string_agg(z.txt, '; ' ORDER BY z.day DESC) INTO n, who FROM$a$, $a$string_agg(z.txt, '; ' ORDER BY z.day DESC), jsonb_agg(z.day ORDER BY z.day DESC) INTO n, who, add_row FROM$a$),
    ('', $a$          AND NOT EXISTS (SELECT 1 FROM private.stock_no_count_seen k WHERE k.user_id = uid AND k.store_id = s.id AND k.work_date = y.day)
$a$),
    ($a$'count',n,'note',who)$a$, $a$'count',n,'note',who,'days',add_row)$a$)) v(a, b) LOOP
    IF length(d) - length(replace(d, r.b, '')) <> length(r.b) THEN RAISE EXCEPTION '107: brewsip_approval_inbox is not the expected version'; END IF;
    d := replace(d, r.b, r.a);
  END LOOP;
  EXECUTE d;
END $do$;
DROP FUNCTION public.brewsip_stock_no_count_seen(uuid, date[]);
DROP FUNCTION public.brewsip_stock_missed(uuid);
DROP TABLE private.stock_no_count_seen;
NOTIFY pgrst, 'reload schema';
COMMIT;
