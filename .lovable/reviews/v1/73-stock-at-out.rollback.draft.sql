-- Undoes 73. The table with who confirmed at Ra ca stays, closed to the app (drop it by hand before running 73 again).
BEGIN;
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
    IF length(d) - length(replace(d, r.b, '')) <> length(r.b) THEN RAISE EXCEPTION '73 rollback: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.b, r.a);
  END LOOP;
END $do$;
DROP FUNCTION public.brewsip_attendance_punch(text, text, text, jsonb, jsonb);
DROP FUNCTION private.v1_stock_count_first(public.attendance_records);
DROP FUNCTION private.v1_stock_count_day(uuid);
DROP FUNCTION private.v1_stock_asks(uuid);
NOTIFY pgrst, 'reload schema';
COMMIT;
