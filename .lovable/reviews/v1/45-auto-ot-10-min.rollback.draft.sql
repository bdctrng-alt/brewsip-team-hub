-- Rollback of 45: put back ot_minutes in the five functions, then drop the helpers.
DO $patch$
DECLARE f record; def text; n int;
BEGIN
  FOR f IN SELECT * FROM (VALUES
      ('private.v1_payroll_compute(uuid,text)', 'sum(private.v1_att_ot(r))', 'sum(r.ot_minutes)'),
      ('public.brewsip_my_pay_month(text)', 'sum(private.v1_att_ot(r))', 'sum(r.ot_minutes)'),
      ('private.v1_advance_quote(uuid,uuid)', 'sum(private.v1_att_ot(r))', 'sum(r.ot_minutes)'),
      ('public.brewsip_timesheet_from_attendance(uuid,text)', 'sum(private.v1_att_ot(r))', 'sum(r.ot_minutes)'),
      ('private.v1_att_json(public.attendance_records)',
       '''ot_minutes'', private.v1_att_ot(r), ''ot_auto'', r.ot_reason IS NULL AND private.v1_att_ot(r) > 0,',
       '''ot_minutes'', r.ot_minutes,')
    ) AS t(sig, old_txt, new_txt)
  LOOP
    SELECT pg_get_functiondef(p.oid) INTO def FROM pg_proc p WHERE p.oid = f.sig::regprocedure;
    n := (length(def) - length(replace(def, f.old_txt, ''))) / length(f.old_txt);
    IF n <> 1 THEN RAISE EXCEPTION 'rollback 45: % has % matches', f.sig, n; END IF;
    EXECUTE replace(def, f.old_txt, f.new_txt);
  END LOOP;
END $patch$;
DROP FUNCTION IF EXISTS private.v1_att_ot(public.attendance_records);
DROP FUNCTION IF EXISTS private.v1_ot_auto_max();
