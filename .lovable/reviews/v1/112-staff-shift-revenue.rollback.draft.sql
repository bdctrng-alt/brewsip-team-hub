-- Removes 112. Figures typed by staff stay (waiting ones can still be approved one by one, 96b).
BEGIN;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_push_tick()', $a$    BEGIN PERFORM private.v1_sr_push();
    EXCEPTION WHEN OTHERS THEN RAISE WARNING 'push revenue: %', SQLERRM; END;
$a$, ''),
    ('private.v1_push_inbox_run()', $a$('violation','shift_request','shift_revenue')$a$, $a$('violation','shift_request')$a$),
    ('public.brewsip_bonus_sheet_save(uuid,text,boolean)', $a$
  IF _submit AND EXISTS (SELECT 1 FROM public.store_shift_revenue r WHERE r.store_id = _store AND to_char(r.work_date, 'YYYY-MM') = _month AND r.status = 'pending' AND r.revenue IS NOT NULL) THEN
    RAISE EXCEPTION 'Tháng này còn doanh thu ca chờ duyệt. Duyệt ở tab Doanh thu ca trước, rồi gửi bảng thưởng'; END IF;$a$, ''),
    ('public.brewsip_bonus_sheet_save(uuid,text,boolean)', $a$
  WHERE s->>'run_id' IS NOT NULL;$a$, ';')) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '112 rollback: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DROP FUNCTION public.brewsip_my_revenue_due(boolean), public.brewsip_my_revenue_save(uuid,date,text,numeric), public.brewsip_shift_revenue_approve_many(uuid,jsonb), public.brewsip_my_revenue_waiting(text);
DROP FUNCTION private.v1_sr_push(), private.v1_sr_due(public.attendance_records,timestamptz,interval), private.v1_sr_open(), private.v1_sr_people(uuid,date,text,timestamptz);
COMMIT;
