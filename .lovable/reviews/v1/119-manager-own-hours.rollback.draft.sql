-- Inverse of 119.
BEGIN;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_att_outside_at(public.attendance_records,timestamptz)', 1, $a$o.sched_start IS NULL OR private.v1_att_own(o) THEN RETURN 0;$a$, $a$o.sched_start IS NULL THEN RETURN 0;$a$),
    ('private.v1_att_json(public.attendance_records)', 1, $a$'own_hours', private.v1_att_own(r), 'late_status', r.late_status,$a$, $a$'late_status', r.late_status,$a$),
    ('public.brewsip_approval_inbox()', 1, $a$r.late_status IS NULL AND private.v1_att_late(r) > 10 AND NOT private.v1_att_own(r))$a$, $a$r.late_status IS NULL AND private.v1_att_late(r) > 10)$a$),
    ('public.brewsip_approval_inbox()', 1, $a$- private.v1_att_ot(r) > 10 AND NOT private.v1_att_own(r))$a$, $a$- private.v1_att_ot(r) > 10)$a$),
    ('public.brewsip_timesheet_from_attendance(uuid,text)', 2, $a$private.v1_att_late(r) > 10 AND r.late_status IS DISTINCT FROM 'excused' AND NOT (r.late_status IS NULL AND private.v1_att_own(r)))$a$, $a$private.v1_att_late(r) > 10 AND r.late_status IS DISTINCT FROM 'excused')$a$),
    ('public.brewsip_store_overview(text)', 1, $a$private.v1_att_late(r) > 10 AND NOT (r.late_status IS NULL AND private.v1_att_own(r)))$a$, $a$private.v1_att_late(r) > 10)$a$),
    ('private.v1_raise_months(uuid,uuid)', 1, $a$private.v1_att_late(r) > 10 AND NOT (r.late_status IS NULL AND private.v1_att_own(r))
$a$, $a$private.v1_att_late(r) > 10
$a$)) v(f, n, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> r.n * length(r.a) THEN RAISE EXCEPTION '119: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DROP FUNCTION private.v1_att_own(public.attendance_records);
COMMIT;
