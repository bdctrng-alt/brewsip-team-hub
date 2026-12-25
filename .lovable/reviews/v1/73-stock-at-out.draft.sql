-- 73: Kho hàng is complete before Ra ca (Owner 2026-12-25: "trước khi ra ca thì nhân viên phải nhập hết luôn"). Needs 72.
-- Ra ca needs a "đã ghi đủ" from the person; who said so and when is kept and never changed. A store without items is not asked.
-- The last person of the evening is also asked for the closing count, or for a reason why there is none, so nobody is ever stuck.
-- To stop asking for the count alone: make private.v1_stock_count_first return false.
-- The app version before 73 calls Ra ca without _stock and keeps working.
-- Rollback: 73-stock-at-out.rollback.draft.sql
BEGIN;
CREATE TABLE public.stock_out_checks (
  record_id uuid PRIMARY KEY REFERENCES public.attendance_records(id),
  store_id uuid NOT NULL REFERENCES public.stores(id),
  actor_id uuid NOT NULL,
  at timestamptz NOT NULL DEFAULT now(),
  -- Why the last person of the day left without the closing count.
  no_count text CHECK (length(no_count) BETWEEN 1 AND 500)
);
CREATE INDEX stock_out_checks_store ON public.stock_out_checks(store_id, at);
ALTER TABLE public.stock_out_checks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.stock_out_checks FROM PUBLIC, anon, authenticated;

CREATE FUNCTION private.v1_stock_asks(_store uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.stock_items i WHERE i.store_id = _store AND i.is_active) $$;
REVOKE ALL ON FUNCTION private.v1_stock_asks(uuid) FROM PUBLIC, anon, authenticated;
-- The evening a count sent now belongs to. A count that was skipped last night is made up for until 12:00 and stays last night's (Owner 2026-12-25).
CREATE FUNCTION private.v1_stock_count_day(_store uuid) RETURNS date LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT d - CASE WHEN private.v1_now_vn() < d + time '12:00' AND NOT EXISTS (SELECT 1 FROM public.stock_counts c WHERE c.store_id = _store AND c.work_date >= d - 1 AND c.voided_at IS NULL)
    AND (EXISTS (SELECT 1 FROM public.stock_counts c WHERE c.store_id = _store AND c.work_date >= d - 7 AND c.voided_at IS NULL)
      OR EXISTS (SELECT 1 FROM public.stock_out_checks x WHERE x.store_id = _store AND x.no_count IS NOT NULL AND (x.at AT TIME ZONE 'Asia/Ho_Chi_Minh' - interval '5 hours')::date = d - 1)) THEN 1 ELSE 0 END
  FROM private.v1_stock_today() d $$;
REVOKE ALL ON FUNCTION private.v1_stock_count_day(uuid) FROM PUBLIC, anon, authenticated;
-- From 17:00, nobody else in or still to come, and tonight's count is not there.
CREATE FUNCTION private.v1_stock_count_first(o public.attendance_records) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE d date := private.v1_stock_today();
BEGIN
  RETURN coalesce(o.id IS NOT NULL AND o.work_date = d AND private.v1_now_vn() >= d + time '17:00' AND private.v1_stock_asks(o.store_id)
    AND NOT EXISTS (SELECT 1 FROM public.stock_counts c WHERE c.store_id = o.store_id AND c.work_date = d AND c.voided_at IS NULL)
    AND private.v1_cl_last(o.store_id, o.employee_id, d, 'evening'), false);
EXCEPTION WHEN OTHERS THEN
  -- Trouble here never keeps anybody from Ra ca.
  RAISE WARNING 'count at Ra ca: %', SQLERRM;
  RETURN false;
END $$;
REVOKE ALL ON FUNCTION private.v1_stock_count_first(public.attendance_records) FROM PUBLIC, anon, authenticated;
-- _stock = {"done": true, "no_count": "why there is no closing count"}
CREATE FUNCTION public.brewsip_attendance_punch(_code text, _action text, _note text, _reasons jsonb, _stock jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r jsonb := private.v1_cl_punch(_code, _action, _note, _reasons, true); a public.attendance_records; why text := nullif(left(btrim(coalesce(_stock->>'no_count', '')), 500), '');
BEGIN
  IF _action IS DISTINCT FROM 'out' THEN RETURN r; END IF;
  SELECT * INTO a FROM public.attendance_records x WHERE x.id = (r->>'id')::uuid;
  IF private.v1_stock_asks(a.store_id) THEN
    -- Raising here takes the whole Ra ca back.
    IF coalesce(_stock->>'done', '') <> 'true' THEN RAISE EXCEPTION 'Xem lại Kho hàng đã ghi đủ chưa, rồi mới Ra ca.'; END IF;
    IF NOT private.v1_stock_count_first(a) THEN why := NULL;
    ELSIF why IS NULL THEN RAISE EXCEPTION 'Bạn là người ra ca cuối cùng. Gửi Kiểm hàng rồi mới Ra ca, hoặc ghi lý do chưa kiểm được.'; END IF;
    INSERT INTO public.stock_out_checks(record_id, store_id, actor_id, no_count) VALUES (a.id, a.store_id, auth.uid(), why) ON CONFLICT DO NOTHING;
  END IF;
  RETURN r;
END $$;
REVOKE ALL ON FUNCTION public.brewsip_attendance_punch(text, text, text, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_attendance_punch(text, text, text, jsonb, jsonb) TO authenticated;

DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_attendance_scan(text)', $a$'leaving', private.v1_cl_leaving(o),$a$, $a$'leaving', private.v1_cl_leaving(o), 'stock', o.id IS NOT NULL AND private.v1_stock_asks(k.store_id), 'count_first', private.v1_stock_count_first(o),$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$    'changes', coalesce($a$, $a$    'outs', coalesce((SELECT jsonb_agg(jsonb_build_object('id', x.record_id, 'by', private.v1_person_label(x.actor_id), 'at', x.at, 'no_count', x.no_count) ORDER BY x.at)
      FROM public.stock_out_checks x WHERE x.store_id = _store AND (x.at AT TIME ZONE 'Asia/Ho_Chi_Minh' - interval '5 hours')::date = d), '[]'),
    'changes', coalesce($a$),
    ('public.brewsip_stock_count(uuid,uuid,jsonb,boolean)', $a$today date := private.v1_stock_today();$a$, $a$today date := private.v1_stock_count_day(_store);$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$    'expiring', coalesce($a$, $a$    'count_day', private.v1_stock_count_day(_store),
    'expiring', coalesce($a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '73: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
