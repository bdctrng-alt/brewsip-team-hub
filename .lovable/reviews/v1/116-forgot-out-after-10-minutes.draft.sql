-- 116: "Quên Ra ca" only from 10 minutes after the shift end (Owner 2026-12-31; it was the minute the shift ended). Needs 54.
-- Until then the person is still "Đang làm": no notice, nothing to confirm, not in the inbox of Quản lý. No table or data changes.
BEGIN;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_att_pending(public.attendance_records)'),
    ('private.v1_att_json(public.attendance_records)'),
    ('public.brewsip_timesheet_from_attendance(uuid,text)')) v(f) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, $a$now() > private.v1_vn_ts(r.work_date, r.sched_end)$a$, '')) <> length($a$now() > private.v1_vn_ts(r.work_date, r.sched_end)$a$)
       OR position('sched_end) + interval' IN d) > 0 THEN RAISE EXCEPTION '116: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, $a$now() > private.v1_vn_ts(r.work_date, r.sched_end)$a$, $a$now() > private.v1_vn_ts(r.work_date, r.sched_end) + interval '10 minutes'$a$);
  END LOOP;
END $do$;
COMMIT;
