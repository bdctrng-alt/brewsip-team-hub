-- 77: nhắc "Bạn đang nghỉ … ngày liên tiếp, hãy báo trước với Quản lý" và trừ điểm khi hết hạn mà không đăng ký ca nào (Owner 2026-12-25:
-- "nó chỉ là cái thông báo để nhắc nhở… các cái lịch mà bạn ấy đăng ký thì vẫn lưu", "hết ngày thứ 6 mà không đăng ký thì sẽ bị trừ điểm").
-- 1. The app shows a notice after saving when 3 or more days in a row have no registered shift: tell Quản lý. The registration
--    is saved all the same and nothing is stored about it. brewsip_schedule_week gives the form what it needs: days
--    registered at the person's other store, and where to start counting in the week before.
-- 2. After Friday 23:59, a Nhân viên or Trưởng ca who registered no shift for next week at any store gets a violation from
--    the rule "Không đăng ký ca đúng hạn" of their own store, already approved.
--   * One rule per store, 5 points for now, changed or switched off in Vi phạm → Quy định. No active rule = no points.
--   * Once per person and week, never twice for two stores. Explaining and "Hủy trừ điểm" work as for every violation.
--   * Only people whose account existed on Thursday 00:00 of that week and who have started working by that Monday.
--   * Nothing backwards: the first deadline that counts is the first Friday after the day this is run.
--   * pg_cron runs private.v1_reg_miss_run() hourly in the night of Friday to Saturday and on Saturday; repeating it does nothing.
--   * The guards on violations need a signed-in person, so it files in the name of the Owner, through the same door as
--     "Đi muộn không phép" (37); the text of the violation starts with "Hệ thống tự ghi". No guard is changed.
-- No data is changed; the previous app keeps working.
-- Rollback: 77-registration-notice.rollback.draft.sql
BEGIN;
-- How many days in a row bring the notice.
CREATE FUNCTION private.v1_off_min() RETURNS int LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$ SELECT 3 $$;

-- Nhân viên and Trưởng ca only: Quản lý and up do not register shifts.
CREATE FUNCTION private.v1_off_applies(_employee uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT private.v1_employee_rank(e.id) < 30 AND coalesce(e.position,'') NOT IN ('Quản lý','Partner','Operating Partner')
  FROM public.employees e WHERE e.id=_employee $$;

-- First day to count: the day after the last registered or scheduled day of the week before (Monday if there was none), never before the first working day.
CREATE FUNCTION private.v1_off_from(_employee uuid, _week date) RETURNS date LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT greatest(coalesce((SELECT max(x.d) + 1 FROM (
      SELECT r.work_date d FROM public.shift_registrations r WHERE r.employee_id=_employee AND r.work_date BETWEEN _week-7 AND _week-1
      UNION ALL
      SELECT a.work_date FROM public.schedule_assignments a WHERE a.employee_id=_employee AND a.work_date BETWEEN _week-7 AND _week-1) x), _week),
    (SELECT e.start_date FROM public.employees e WHERE e.id=_employee)) $$;

CREATE TABLE private.reg_miss_log (
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  week_start date NOT NULL,
  violation_id uuid NOT NULL REFERENCES public.violation_records(id) ON DELETE RESTRICT,
  PRIMARY KEY (employee_id, week_start)
);
-- First week that counts.
CREATE TABLE private.reg_miss_start (only_one boolean PRIMARY KEY DEFAULT true CHECK (only_one), first_week date NOT NULL);
INSERT INTO private.reg_miss_start(first_week)
SELECT private.v1_next_week() + CASE WHEN extract(isodow FROM private.v1_now_vn()) >= 5 THEN 7 ELSE 0 END;
REVOKE ALL ON private.reg_miss_log, private.reg_miss_start FROM PUBLIC, anon, authenticated;

CREATE FUNCTION private.v1_reg_miss_rule(_store uuid) RETURNS public.violation_rules LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT v FROM public.violation_rules v WHERE v.active AND (v.store_id=_store OR v.store_id IS NULL) AND lower(v.violation_name) LIKE '%không đăng ký ca%'
  ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1 $$;

-- Points lost for registering nothing for that week, NULL when it does not count (told on Đăng ký ca and in the reminder).
CREATE FUNCTION private.v1_reg_miss_points(_employee uuid, _week date) RETURNS int LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT nullif((private.v1_reg_miss_rule(e.store_id)).point_deduction, 0) FROM public.employees e
  WHERE e.id=_employee AND private.v1_off_applies(e.id) AND _week >= (SELECT s.first_week FROM private.reg_miss_start s) $$;

CREATE FUNCTION private.v1_reg_miss_run(_week date DEFAULT private.v1_next_week()) RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE e record; rule public.violation_rules; vid uuid; n int := 0; dl timestamptz := private.v1_reg_deadline(_week); own uuid;
BEGIN
  IF now() <= dl OR _week <> private.v1_next_week() OR _week < (SELECT s.first_week FROM private.reg_miss_start s) THEN RETURN 0; END IF;
  SELECT u.user_id INTO own FROM public.user_roles u JOIN public.profiles p ON p.id=u.user_id AND p.is_active WHERE u.role='owner' ORDER BY p.created_at LIMIT 1;
  IF own IS NULL THEN RETURN 0; END IF;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',own,'role','authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', own::text, true);
  FOR e IN SELECT p.id, p.store_id FROM public.employees p JOIN public.profiles a ON a.id=p.user_id AND a.is_active
      WHERE p.status='active' AND a.created_at < dl - interval '2 days' AND coalesce(p.start_date,_week) <= _week
        AND private.v1_store_active(p.store_id) AND private.v1_off_applies(p.id)
        AND EXISTS (SELECT 1 FROM public.shift_types t WHERE t.store_id=p.store_id AND t.is_active)
        AND NOT EXISTS (SELECT 1 FROM public.shift_registrations r WHERE r.employee_id=p.id AND r.work_date BETWEEN _week AND _week+6)
        AND NOT EXISTS (SELECT 1 FROM private.reg_miss_log l WHERE l.employee_id=p.id AND l.week_start=_week) LOOP
    rule := private.v1_reg_miss_rule(e.store_id);
    CONTINUE WHEN rule.id IS NULL;
    BEGIN
      vid := gen_random_uuid();
      PERFORM set_config('brewsip.late_violation', vid::text, true);
      INSERT INTO public.violation_records(id, employee_id, store_id, violation_rule_id, incident_date, description, evidence_urls, decision_reason)
      VALUES (vid, e.id, e.store_id, rule.id, (dl AT TIME ZONE 'Asia/Ho_Chi_Minh')::date,
        format('Hệ thống tự ghi: không đăng ký ca nào cho tuần %s–%s khi hết hạn (23:59 thứ Sáu %s).', to_char(_week,'DD/MM'), to_char(_week+6,'DD/MM'),
          to_char(dl AT TIME ZONE 'Asia/Ho_Chi_Minh','DD/MM')), ARRAY[]::text[], 'Hệ thống tự ghi khi hết hạn đăng ký ca');
      INSERT INTO private.reg_miss_log VALUES (e.id, _week, vid);
      n := n + 1;
    EXCEPTION WHEN raise_exception THEN
      -- e.g. the bonus sheet of the month is already closed: leave this person, go on with the others
      RAISE WARNING 'reg_miss % %: %', e.id, _week, SQLERRM;
    END;
    PERFORM set_config('brewsip.late_violation', '', true);
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  RETURN n;
END $$;
REVOKE ALL ON FUNCTION private.v1_reg_miss_rule(uuid), private.v1_reg_miss_points(uuid,date), private.v1_reg_miss_run(date) FROM PUBLIC, anon, authenticated;

-- For the Đăng ký ca form. _employee NULL = everyone of the store.
CREATE FUNCTION private.v1_off_context(_store uuid, _week date, _employee uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('employee_id',e.id,'from',private.v1_off_from(e.id,_week),'miss_points',private.v1_reg_miss_points(e.id,_week),
    'elsewhere',(SELECT coalesce(jsonb_agg(DISTINCT r.work_date),'[]'::jsonb) FROM public.shift_registrations r
      WHERE r.employee_id=e.id AND r.store_id<>_store AND r.work_date BETWEEN _week AND _week+6))),'[]'::jsonb)
  FROM public.employees e WHERE private.v1_works_at(e.id,_store) AND (_employee IS NULL OR e.id=_employee) AND private.v1_off_applies(e.id) $$;
REVOKE ALL ON FUNCTION private.v1_off_min(), private.v1_off_applies(uuid), private.v1_off_from(uuid,date), private.v1_off_context(uuid,date,uuid) FROM PUBLIC;

DO $do$ DECLARE d text; o text; BEGIN
  o := pg_get_functiondef('public.brewsip_schedule_week(uuid,date)'::regprocedure);
  IF md5(o) <> '1ff6ac32e1735f12ffb3ae233b1a0605' THEN RAISE EXCEPTION '77: brewsip_schedule_week is not the expected version'; END IF;
  d := replace(o, $a$    'shift_types', public.brewsip_shift_types(_store),
$a$, $a$    'shift_types', public.brewsip_shift_types(_store),
    -- 77: for the notice "Bạn đang nghỉ … ngày liên tiếp"
    'off_min', private.v1_off_min(),
    'off_context', CASE WHEN adm THEN private.v1_off_context(_store,_week,NULL) WHEN me IS NOT NULL THEN private.v1_off_context(_store,_week,me) ELSE '[]'::jsonb END,
$a$);
  IF d = o THEN RAISE EXCEPTION '77: schedule_week not patched'; END IF;
  EXECUTE d;
END $do$;

-- One rule per active store (kept if one with such a name exists). Rules keep who made them: the Owner.
DO $seed$ DECLARE s record; own uuid; BEGIN
  SELECT u.user_id INTO own FROM public.user_roles u JOIN public.profiles p ON p.id=u.user_id AND p.is_active WHERE u.role='owner' ORDER BY p.created_at LIMIT 1;
  IF own IS NULL THEN RETURN; END IF;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',own,'role','authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', own::text, true);
  FOR s IN SELECT st.id FROM public.stores st WHERE private.v1_store_active(st.id)
      AND NOT EXISTS (SELECT 1 FROM public.violation_rules v WHERE v.store_id=st.id AND lower(v.violation_name) LIKE '%không đăng ký ca%') LOOP
    INSERT INTO public.violation_rules(violation_name, description, category, severity, point_deduction, store_id, active)
    VALUES ('Không đăng ký ca đúng hạn', 'Hết 23:59 thứ Sáu mà không đăng ký ca nào cho tuần sau. App tự ghi, mỗi tuần một lần. Muốn dừng thì tắt quy định này.', 'Chuyên cần',
      'V1'::public.violation_severity, 5, s.id, true);
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
END $seed$;

-- Saturday 00:05 in Vietnam = Friday 17:05 UTC, then hourly through Saturday in case the project was paused.
DO $cron$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_available_extensions WHERE name='pg_cron') THEN
    CREATE EXTENSION IF NOT EXISTS pg_cron;
    PERFORM cron.schedule('brewsip-no-registration-1', '5 17-23 * * 5', 'select private.v1_reg_miss_run()');
    PERFORM cron.schedule('brewsip-no-registration-2', '5 0-16 * * 6', 'select private.v1_reg_miss_run()');
  END IF;
END $cron$;
NOTIFY pgrst, 'reload schema';
COMMIT;
