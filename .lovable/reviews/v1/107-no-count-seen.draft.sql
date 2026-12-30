-- 107: "Chưa kiểm hàng cuối ngày" can be put away, and the evenings without a count can be looked up later (Owner 2026-12-31). Runs after 99.
-- * "Đã biết" on the notice hides those evenings for the person who tapped it only: others still see it, and a new evening shows again.
--   Nothing else changes: the evening can still be counted, and it stays in the list below.
-- * brewsip_stock_missed: the evenings of the last 60 days without a closing count, with the last one out; "skipped" = that person was reminded
--   and chose "Vẫn ra ca". It starts on the first day the store used Kho hàng; days nobody worked are left out.
-- Rollback: 107-no-count-seen.rollback.draft.sql
BEGIN;
CREATE TABLE private.stock_no_count_seen (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  store_id uuid NOT NULL REFERENCES public.stores(id),
  work_date date NOT NULL,
  at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, store_id, work_date)
);
ALTER TABLE private.stock_no_count_seen ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.stock_no_count_seen FROM PUBLIC, anon, authenticated;

-- _days = the evenings named in the notice the person looked at.
CREATE FUNCTION public.brewsip_stock_no_count_seen(_store uuid, _days date[]) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.v1_stock_admin(_store);
  INSERT INTO private.stock_no_count_seen(user_id, store_id, work_date)
    SELECT DISTINCT auth.uid(), _store, d FROM unnest(_days) d WHERE d BETWEEN private.v1_stock_today() - 3 AND private.v1_stock_today()
    ON CONFLICT DO NOTHING;
END $$;

CREATE FUNCTION public.brewsip_stock_missed(_store uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE today date := private.v1_stock_today(); since date;
BEGIN
  PERFORM private.v1_stock_admin(_store);
  since := greatest(today - 60, least(
    (SELECT min(c.work_date) FROM public.stock_counts c WHERE c.store_id = _store),
    (SELECT min((x.at AT TIME ZONE 'Asia/Ho_Chi_Minh' - interval '5 hours')::date) FROM public.stock_out_checks x WHERE x.store_id = _store)));
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('date', z.day, 'by', z.who, 'at', z.at, 'skipped', z.skipped) ORDER BY z.day DESC)
    FROM (SELECT g.day, coalesce(k.who, l.who) AS who, coalesce(k.at, l.at) AS at, k.at IS NOT NULL AS skipped
      FROM (SELECT x::date AS day FROM generate_series(since::timestamp, today::timestamp, interval '1 day') x) g
      LEFT JOIN LATERAL (SELECT private.v1_person_label(x.actor_id) AS who, x.at FROM public.stock_out_checks x
        WHERE x.store_id = _store AND x.no_count IS NOT NULL AND (x.at AT TIME ZONE 'Asia/Ho_Chi_Minh' - interval '5 hours')::date = g.day ORDER BY x.at DESC LIMIT 1) k ON true
      LEFT JOIN LATERAL (SELECT e.full_name AS who, r.check_out_at AS at FROM public.attendance_records r JOIN public.employees e ON e.id = r.employee_id
        WHERE r.store_id = _store AND r.work_date = g.day AND r.check_in_at IS NOT NULL ORDER BY r.check_out_at DESC NULLS LAST LIMIT 1) l ON true
      -- Tonight is only missed once the last one out has said so.
      WHERE (k.at IS NOT NULL OR g.day < today AND l.who IS NOT NULL)
        AND NOT EXISTS (SELECT 1 FROM public.stock_counts c WHERE c.store_id = _store AND c.work_date = g.day AND c.voided_at IS NULL)) z), '[]');
END $$;
REVOKE ALL ON FUNCTION public.brewsip_stock_no_count_seen(uuid, date[]), public.brewsip_stock_missed(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_stock_no_count_seen(uuid, date[]), public.brewsip_stock_missed(uuid) TO authenticated;

DO $do$ DECLARE r record; d text := pg_get_functiondef('public.brewsip_approval_inbox()'::regprocedure); BEGIN
  FOR r IN SELECT * FROM (VALUES
    ($a$string_agg(z.txt, '; ' ORDER BY z.day DESC) INTO n, who FROM$a$, $a$string_agg(z.txt, '; ' ORDER BY z.day DESC), jsonb_agg(z.day ORDER BY z.day DESC) INTO n, who, add_row FROM$a$),
    ($a$c.work_date = y.day AND c.voided_at IS NULL)
        ORDER BY$a$, $a$c.work_date = y.day AND c.voided_at IS NULL)
          AND NOT EXISTS (SELECT 1 FROM private.stock_no_count_seen k WHERE k.user_id = uid AND k.store_id = s.id AND k.work_date = y.day)
        ORDER BY$a$),
    ($a$'no_count','store_id',s.id,'store_name',s.store_name,'count',n,'note',who)$a$, $a$'no_count','store_id',s.id,'store_name',s.store_name,'count',n,'note',who,'days',add_row)$a$)) v(a, b) LOOP
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '107: brewsip_approval_inbox is not the expected version'; END IF;
    d := replace(d, r.a, r.b);
  END LOOP;
  EXECUTE d;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
