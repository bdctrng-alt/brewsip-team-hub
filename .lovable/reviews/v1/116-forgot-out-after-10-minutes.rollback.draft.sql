-- Back to "Quên Ra ca" from the minute the shift ends.
BEGIN;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_att_pending(public.attendance_records)'),
    ('private.v1_att_json(public.attendance_records)'),
    ('public.brewsip_timesheet_from_attendance(uuid,text)')) v(f) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF position($a$r.sched_end) + interval '10 minutes'$a$ IN d) = 0 THEN RAISE EXCEPTION '116: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, $a$r.sched_end) + interval '10 minutes'$a$, 'r.sched_end)');
  END LOOP;
END $do$;
COMMIT;
