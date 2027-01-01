-- Quản lý make their own schedule, so nobody has to approve their overtime or pick a level for their late arrivals (Owner 2027-01-01).
-- The role counts at the store of the punch: Quản lý here, staff there = staff rules there. Marks and overtime decided before stay as they are.
-- Pay does not change: time outside the shift beyond 10 minutes is paid only when somebody approved it. Runs after 88, 103, 116; before or after 118. No table or data changes.
BEGIN;
CREATE FUNCTION private.v1_att_own(r public.attendance_records) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT EXISTS (SELECT 1 FROM public.employees e WHERE e.id = r.employee_id
    AND private.v1_role_rank(private.v1_user_role_at(e.user_id, r.store_id)) >= 30) $function$;
REVOKE ALL ON FUNCTION private.v1_att_own(public.attendance_records) FROM PUBLIC, anon, authenticated;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_att_outside_at(public.attendance_records,timestamptz)', 1, $a$o.sched_start IS NULL THEN RETURN 0;$a$, $a$o.sched_start IS NULL OR private.v1_att_own(o) THEN RETURN 0;$a$),
    ('private.v1_att_json(public.attendance_records)', 1, $a$'late_status', r.late_status,$a$, $a$'own_hours', private.v1_att_own(r), 'late_status', r.late_status,$a$),
    ('public.brewsip_approval_inbox()', 1, $a$r.late_status IS NULL AND private.v1_att_late(r) > 10)$a$, $a$r.late_status IS NULL AND private.v1_att_late(r) > 10 AND NOT private.v1_att_own(r))$a$),
    ('public.brewsip_approval_inbox()', 1, $a$- private.v1_att_ot(r) > 10)$a$, $a$- private.v1_att_ot(r) > 10 AND NOT private.v1_att_own(r))$a$),
    ('public.brewsip_timesheet_from_attendance(uuid,text)', 2, $a$private.v1_att_late(r) > 10 AND r.late_status IS DISTINCT FROM 'excused')$a$, $a$private.v1_att_late(r) > 10 AND r.late_status IS DISTINCT FROM 'excused' AND NOT (r.late_status IS NULL AND private.v1_att_own(r)))$a$),
    ('public.brewsip_store_overview(text)', 1, $a$private.v1_att_late(r) > 10)$a$, $a$private.v1_att_late(r) > 10 AND NOT (r.late_status IS NULL AND private.v1_att_own(r)))$a$),
    ('private.v1_raise_months(uuid,uuid)', 1, $a$private.v1_att_late(r) > 10
$a$, $a$private.v1_att_late(r) > 10 AND NOT (r.late_status IS NULL AND private.v1_att_own(r))
$a$)) v(f, n, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> r.n * length(r.a) THEN RAISE EXCEPTION '119: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
COMMIT;
