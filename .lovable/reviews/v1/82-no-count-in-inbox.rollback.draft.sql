-- Rollback of 82: takes the no_count row out of brewsip_approval_inbox again.
BEGIN;
DO $do$
DECLARE d text := pg_get_functiondef('public.brewsip_approval_inbox()'::regprocedure); a text := $a$      -- 82: người ra ca cuối bấm "Vẫn ra ca", tối đó chưa ai kiểm hàng
      SELECT count(*), string_agg(z.txt, '; ' ORDER BY z.day DESC) INTO n, who FROM (SELECT DISTINCT ON (y.day) y.day,
          CASE WHEN y.day = private.v1_stock_today() THEN 'Tối nay' ELSE 'Tối ' || to_char(y.day, 'DD/MM') END || ': '
            || private.v1_person_label(y.actor_id) || ' ra ca ' || to_char(y.at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI') AS txt
        FROM (SELECT x.actor_id, x.at, (x.at AT TIME ZONE 'Asia/Ho_Chi_Minh' - interval '5 hours')::date AS day
          FROM public.stock_out_checks x WHERE x.store_id = s.id AND x.no_count IS NOT NULL AND x.at > now() - interval '3 days') y
        WHERE y.day >= private.v1_stock_today() - 1
          AND NOT EXISTS (SELECT 1 FROM public.stock_counts c WHERE c.store_id = s.id AND c.work_date = y.day AND c.voided_at IS NULL)
        ORDER BY y.day, y.at DESC) z;
      IF n > 0 THEN out := out || jsonb_build_object('kind','no_count','store_id',s.id,'store_name',s.store_name,'count',n,'note',who); END IF;
$a$; b text := $b$$b$;
BEGIN
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION 'brewsip_approval_inbox is not the expected version'; END IF;
  EXECUTE replace(d, a, b);
END $do$;
COMMIT;
