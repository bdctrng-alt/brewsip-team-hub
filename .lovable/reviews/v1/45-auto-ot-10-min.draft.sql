-- 45: work outside the shift up to 10 minutes is approved automatically (Owner 2026-12-20:
-- "Dưới 10 phút thì tự động duyệt, sau 10 phút thì cần quản lý trở lên duyệt").
-- Derived, nothing stored: private.v1_att_ot(r) = overtime minutes that count for pay:
--   * a manager decided (ot_reason set via "Duyệt tăng ca")  -> ot_minutes as decided (0 = not paid)
--   * else, scheduled shift with Vào + Ra, minutes outside the shift 1..10 -> those minutes (auto)
--   * else 0 (more than 10 minutes waits for a manager, as before)
-- Every place that summed attendance_records.ot_minutes now sums v1_att_ot(r): payroll, "Lương tháng này
-- của bạn", Ứng lương limit and "Lấy từ chấm công QR". v1_att_json returns the effective ot_minutes plus
-- ot_auto. The four bodies are patched by exact text replacement, guarded by their current fingerprints.

CREATE OR REPLACE FUNCTION private.v1_ot_auto_max() RETURNS integer
LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$ SELECT 10 $$;

CREATE OR REPLACE FUNCTION private.v1_att_ot(r public.attendance_records) RETURNS integer
LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT CASE
    WHEN r.ot_reason IS NOT NULL THEN coalesce(r.ot_minutes, 0)
    WHEN r.assignment_id IS NULL OR r.sched_start IS NULL OR r.check_in_at IS NULL OR r.check_out_at IS NULL THEN 0
    ELSE (SELECT CASE WHEN x.extra BETWEEN 1 AND private.v1_ot_auto_max() THEN x.extra ELSE 0 END
          FROM (SELECT floor(extract(epoch FROM r.check_out_at - r.check_in_at) / 60)::int - private.v1_att_minutes(r) AS extra) x)
  END
$$;
REVOKE ALL ON FUNCTION private.v1_ot_auto_max() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_ot(public.attendance_records) FROM PUBLIC;

DO $patch$
DECLARE
  f record; src text; def text; n int;
BEGIN
  FOR f IN SELECT * FROM (VALUES
      ('private.v1_payroll_compute(uuid,text)', '19d0d41871719dec69e065e329123d77', 'sum(r.ot_minutes)', 'sum(private.v1_att_ot(r))'),
      ('public.brewsip_my_pay_month(text)', 'bd8482767993354ef3acf190b6d0b039', 'sum(r.ot_minutes)', 'sum(private.v1_att_ot(r))'),
      ('private.v1_advance_quote(uuid,uuid)', '58ec88f28b8d69d68d71ebb82f04a124', 'sum(r.ot_minutes)', 'sum(private.v1_att_ot(r))'),
      ('public.brewsip_timesheet_from_attendance(uuid,text)', '525128486471d35995ee96c806dbe3c7', 'sum(r.ot_minutes)', 'sum(private.v1_att_ot(r))'),
      ('private.v1_att_json(public.attendance_records)', 'f9f739826de2690f40c5b47c99ad51c2', '''ot_minutes'', r.ot_minutes,',
       '''ot_minutes'', private.v1_att_ot(r), ''ot_auto'', r.ot_reason IS NULL AND private.v1_att_ot(r) > 0,')
    ) AS t(sig, hash, old_txt, new_txt)
  LOOP
    SELECT p.prosrc, pg_get_functiondef(p.oid) INTO src, def FROM pg_proc p WHERE p.oid = f.sig::regprocedure;
    IF md5(regexp_replace(src, '\s+', '', 'g')) <> f.hash THEN
      RAISE EXCEPTION '45: % changed since this script was written', f.sig;
    END IF;
    n := (length(def) - length(replace(def, f.old_txt, ''))) / length(f.old_txt);
    IF n <> 1 THEN RAISE EXCEPTION '45: % has % matches of %', f.sig, n, f.old_txt; END IF;
    EXECUTE replace(def, f.old_txt, f.new_txt);
  END LOOP;
END $patch$;
