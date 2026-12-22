-- Rollback of 55: puts the previous function bodies back and removes what 55 added.
-- Columns/tables with pay history are kept on purpose (dropping them would lose the change history).
BEGIN;
DROP TRIGGER IF EXISTS trg_employee_home_history ON public.employees;
DROP TRIGGER IF EXISTS trg_store_link_pay_history ON public.employee_store_links;
CREATE OR REPLACE FUNCTION public.brewsip_attendance_fix(_record uuid, _assignment uuid, _store uuid, _employee uuid, _date date, _in timestamp with time zone, _out timestamp with time zone, _reason text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.attendance_records; a public.schedule_assignments; id_ uuid;
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được sửa chấm công' USING ERRCODE='42501'; END IF;
  IF length(btrim(coalesce(_reason,''))) = 0 THEN RAISE EXCEPTION 'Cần ghi lý do sửa'; END IF;
  IF _in IS NULL THEN RAISE EXCEPTION 'Cần giờ vào ca'; END IF;
  IF _out IS NOT NULL AND _out <= _in THEN RAISE EXCEPTION 'Giờ ra phải sau giờ vào'; END IF;
  IF _in > now() + interval '5 minutes' OR _out > now() + interval '5 minutes' THEN RAISE EXCEPTION 'Không nhập giờ trong tương lai'; END IF;
  IF _record IS NOT NULL THEN
    SELECT * INTO r FROM public.attendance_records WHERE id=_record AND store_id=_store FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy bản chấm công'; END IF;
    PERFORM private.v1_not_self(r.employee_id);
    INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
    VALUES (r.id, r.check_in_at, r.check_out_at, _in, _out, btrim(_reason), auth.uid());
    UPDATE public.attendance_records SET
      check_in_at=_in, check_out_at=_out,
      in_source = CASE WHEN _in IS DISTINCT FROM r.check_in_at THEN 'manual' ELSE in_source END,
      out_source = CASE WHEN _out IS DISTINCT FROM r.check_out_at THEN (CASE WHEN _out IS NULL THEN NULL ELSE 'manual' END) ELSE out_source END,
      updated_by=auth.uid(), updated_at=now()
    WHERE id=r.id;
    PERFORM private.v1_att_pay_by_fix(r.id);
    RETURN r.id;
  END IF;
  IF _assignment IS NOT NULL THEN
    SELECT * INTO a FROM public.schedule_assignments WHERE id=_assignment AND store_id=_store;
    IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy ca'; END IF;
    IF EXISTS (SELECT 1 FROM public.attendance_records WHERE assignment_id=a.id) THEN RAISE EXCEPTION 'Ca này đã có chấm công, hãy sửa bản đó'; END IF;
  ELSIF NOT coalesce(private.v1_works_at(_employee, _store), false) OR _date IS NULL THEN
    RAISE EXCEPTION 'Chọn nhân viên và ngày';
  END IF;
  PERFORM private.v1_not_self(coalesce(a.employee_id, _employee));
  INSERT INTO public.attendance_records(store_id, employee_id, work_date, assignment_id, shift_name, sched_start, sched_end,
    check_in_at, check_out_at, in_source, out_source, updated_by)
  VALUES (_store, coalesce(a.employee_id, _employee), coalesce(a.work_date, _date), a.id, a.shift_name, a.start_time, a.end_time,
    _in, _out, 'manual', CASE WHEN _out IS NULL THEN NULL ELSE 'manual' END, auth.uid())
  RETURNING id INTO id_;
  INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
  VALUES (id_, NULL, NULL, _in, _out, btrim(_reason), auth.uid());
  PERFORM private.v1_att_pay_by_fix(id_);
  RETURN id_;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_late(_record uuid, _status text, _reason text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.attendance_records; e public.employees; rule public.violation_rules; vid uuid; late int; why text;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id = _record FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy lần chấm công này'; END IF;
  IF NOT private.v1_sched_admin(r.store_id) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được đánh dấu đi muộn' USING ERRCODE = '42501';
  END IF;
  PERFORM private.v1_not_self(r.employee_id);
  IF _status NOT IN ('excused', 'unexcused', 'clear') THEN RAISE EXCEPTION 'Lựa chọn không hợp lệ'; END IF;
  why := nullif(btrim(coalesce(_reason, '')), '');
  IF length(coalesce(why, '')) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
  late := private.v1_att_late(r);
  IF _status <> 'clear' AND late <= 10 THEN RAISE EXCEPTION 'Lần chấm công này không đi muộn quá 10 phút'; END IF;
  IF _status = r.late_status THEN RETURN private.v1_att_json(r); END IF;
  -- Changing or clearing the mark cancels the violation created by an earlier "Không phép".
  IF r.late_violation_id IS NOT NULL THEN
    PERFORM set_config('brewsip.late_violation', r.late_violation_id::text, true);
    UPDATE public.violation_records SET status = 'rejected',
      decision_reason = 'Hủy: quản lý đổi đánh giá đi muộn' || coalesce(' (' || why || ')', '')
    WHERE id = r.late_violation_id AND status = 'approved';
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  IF _status = 'unexcused' THEN
    SELECT * INTO e FROM public.employees WHERE id = r.employee_id;
    -- The violation belongs to the person's home store and uses that store's "Đi làm muộn" rule.
    -- SQL 38: first the tier rule whose name covers the minutes ("Đi muộn 11–15 phút", "Đi muộn trên 60 phút"),
    -- else a plain "Đi làm muộn" rule without numbers.
    SELECT * INTO rule FROM public.violation_rules v
     WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND private.v1_late_tier_match(v.violation_name, late)
     ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
    IF NOT FOUND THEN
      SELECT * INTO rule FROM public.violation_rules v
       WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND lower(v.violation_name) LIKE '%muộn%'
         AND v.violation_name !~ '[0-9]'
       ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
    END IF;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Cửa hàng chính của nhân viên này chưa có lỗi "Đi làm muộn". Vào Vi phạm → Quy định để thêm.';
    END IF;
    vid := gen_random_uuid();
    PERFORM set_config('brewsip.late_violation', vid::text, true);
    INSERT INTO public.violation_records(id, employee_id, store_id, violation_rule_id, incident_date, description, evidence_urls, decision_reason)
    VALUES (vid, e.id, e.store_id, rule.id, r.work_date,
      format('Đi muộn %s phút, không phép: %s, vào lúc %s (ca bắt đầu %s).', late, coalesce(r.shift_name, 'ca làm'),
        to_char(r.check_in_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI'), to_char(r.sched_start, 'HH24:MI'))
        || coalesce(' Ghi chú: ' || why, ''),
      ARRAY[]::text[], 'Tự duyệt khi quản lý đánh dấu đi muộn không phép');
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  UPDATE public.attendance_records SET
    late_status = CASE WHEN _status = 'clear' THEN NULL ELSE _status END,
    late_reason = CASE WHEN _status = 'clear' THEN NULL ELSE why END,
    late_by = CASE WHEN _status = 'clear' THEN NULL ELSE auth.uid() END,
    late_at = CASE WHEN _status = 'clear' THEN NULL ELSE now() END,
    late_violation_id = vid,
    updated_at = now()
  WHERE id = r.id RETURNING * INTO r;
  RETURN private.v1_att_json(r);
END
$function$;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_early(_record uuid, _status text, _reason text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.attendance_records; e public.employees; rule public.violation_rules; vid uuid; early int; why text;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id = _record FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy lần chấm công này'; END IF;
  IF NOT private.v1_sched_admin(r.store_id) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được cho phép / không cho phép về sớm' USING ERRCODE = '42501';
  END IF;
  PERFORM private.v1_not_self(r.employee_id);
  IF _status NOT IN ('excused', 'unexcused', 'clear') THEN RAISE EXCEPTION 'Lựa chọn không hợp lệ'; END IF;
  why := nullif(btrim(coalesce(_reason, '')), '');
  IF length(coalesce(why, '')) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
  early := private.v1_att_early(r);
  IF _status <> 'clear' AND early <= private.v1_ot_auto_max() THEN
    RAISE EXCEPTION 'Lần chấm công này không về sớm quá % phút', private.v1_ot_auto_max();
  END IF;
  IF _status = r.early_status THEN RETURN private.v1_att_json(r); END IF;
  -- Changing or clearing the mark cancels the violation created by an earlier "Không cho phép".
  IF r.early_violation_id IS NOT NULL THEN
    PERFORM set_config('brewsip.late_violation', r.early_violation_id::text, true);
    UPDATE public.violation_records SET status = 'rejected',
      decision_reason = 'Hủy: quản lý đổi đánh giá về sớm' || coalesce(' (' || why || ')', '')
    WHERE id = r.early_violation_id AND status = 'approved';
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  IF _status = 'unexcused' THEN
    SELECT * INTO e FROM public.employees WHERE id = r.employee_id;
    -- Home store's "Về sớm" tier rule covering the minutes, else a plain "Về sớm" rule without numbers.
    SELECT * INTO rule FROM public.violation_rules v
     WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND private.v1_early_tier_match(v.violation_name, early)
     ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
    IF NOT FOUND THEN
      SELECT * INTO rule FROM public.violation_rules v
       WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND lower(v.violation_name) LIKE '%về sớm%'
         AND v.violation_name !~ '[0-9]'
       ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
    END IF;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Cửa hàng chính của nhân viên này chưa có lỗi "Về sớm". Vào Vi phạm → Quy định để thêm.';
    END IF;
    vid := gen_random_uuid();
    PERFORM set_config('brewsip.late_violation', vid::text, true);
    INSERT INTO public.violation_records(id, employee_id, store_id, violation_rule_id, incident_date, description, evidence_urls, decision_reason)
    VALUES (vid, e.id, e.store_id, rule.id, r.work_date,
      format('Về sớm %s phút, không cho phép: %s, ra lúc %s (ca hết %s).', early, coalesce(r.shift_name, 'ca làm'),
        to_char(r.check_out_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI'), to_char(r.sched_end, 'HH24:MI'))
        || coalesce(' Lý do nhân viên: ' || r.early_note || '.', '') || coalesce(' Ghi chú: ' || why, ''),
      ARRAY[]::text[], 'Tự duyệt khi quản lý không cho phép về sớm');
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  UPDATE public.attendance_records SET
    early_status = CASE WHEN _status = 'clear' THEN NULL ELSE _status END,
    early_reason = CASE WHEN _status = 'clear' THEN NULL ELSE why END,
    early_by = CASE WHEN _status = 'clear' THEN NULL ELSE auth.uid() END,
    early_at = CASE WHEN _status = 'clear' THEN NULL ELSE now() END,
    early_violation_id = vid,
    updated_at = now()
  WHERE id = r.id RETURNING * INTO r;
  RETURN private.v1_att_json(r);
END
$function$;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_ot(_record uuid, _minutes integer, _reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.attendance_records;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id=_record FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_sched_admin(r.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được duyệt tăng ca' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_not_self(r.employee_id);
  IF r.assignment_id IS NULL THEN RAISE EXCEPTION 'Chấm công ngoài lịch: hãy dùng "Duyệt giờ"'; END IF;
  IF _minutes IS NULL OR _minutes < 0 OR _minutes > 720 THEN RAISE EXCEPTION 'Số phút tăng ca không hợp lệ (0–720)'; END IF;
  IF length(btrim(coalesce(_reason,''))) = 0 THEN RAISE EXCEPTION 'Cần ghi lý do tăng ca'; END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=r.store_id AND b.month=to_char(r.work_date,'YYYY-MM') AND b.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
  END IF;
  UPDATE public.attendance_records SET ot_minutes=_minutes, ot_reason=btrim(_reason), ot_by=auth.uid(), ot_at=now(),
    updated_by=auth.uid(), updated_at=now() WHERE id=r.id;
  INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
  VALUES (r.id, r.check_in_at, r.check_out_at, r.check_in_at, r.check_out_at,
          left('Tăng ca ' || _minutes || ' phút: ' || btrim(_reason), 500), auth.uid());
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_leave(_assignment uuid, _reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a public.schedule_assignments;
BEGIN
  SELECT * INTO a FROM public.schedule_assignments WHERE id=_assignment FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_sched_admin(a.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được ghi nghỉ có phép' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_not_self(a.employee_id);
  IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL) THEN
    RAISE EXCEPTION 'Ca này đã có giờ vào ca, không ghi nghỉ được';
  END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=a.store_id AND b.month=to_char(a.work_date,'YYYY-MM') AND b.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
  END IF;
  UPDATE public.schedule_assignments SET leave_reason=nullif(btrim(coalesce(_reason,'')),''),
    leave_by=CASE WHEN nullif(btrim(coalesce(_reason,'')),'') IS NULL THEN NULL ELSE auth.uid() END,
    leave_at=CASE WHEN nullif(btrim(coalesce(_reason,'')),'') IS NULL THEN NULL ELSE now() END
  WHERE id=a.id;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_timesheet_save(_store uuid, _month text, _rows jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE x jsonb;
BEGIN
  IF NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý, Partner hoặc Owner được nhập giờ làm' USING ERRCODE='42501';
  END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets WHERE store_id=_store AND month=_month AND status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa giờ làm được';
  END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(_rows) LOOP
    IF NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id::text=x->>'employee_id' AND private.v1_at_store(e.id, _store)) THEN
      RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này';
    END IF;
    PERFORM private.v1_not_self((x->>'employee_id')::uuid);
    IF x->>'hours' IS NULL THEN RAISE EXCEPTION 'Chưa nhập giờ làm của %', (SELECT e.full_name FROM public.employees e WHERE e.id::text=x->>'employee_id'); END IF;
    INSERT INTO public.monthly_timesheets(store_id, employee_id, month, hours, ot_hours, late_count, late_minutes,
      unexcused_absences, abandoned_shifts, approved_leave_days, note, entered_by)
    VALUES (_store, (x->>'employee_id')::uuid, _month, coalesce((x->>'hours')::numeric,0), coalesce((x->>'ot_hours')::numeric,0),
      coalesce((x->>'late_count')::int,0), coalesce((x->>'late_minutes')::int,0), coalesce((x->>'unexcused_absences')::int,0),
      coalesce((x->>'abandoned_shifts')::int,0), coalesce((x->>'approved_leave_days')::numeric,0), nullif(btrim(coalesce(x->>'note','')),''), auth.uid())
    ON CONFLICT (store_id, employee_id, month) DO UPDATE SET hours=EXCLUDED.hours, ot_hours=EXCLUDED.ot_hours,
      late_count=EXCLUDED.late_count, late_minutes=EXCLUDED.late_minutes, unexcused_absences=EXCLUDED.unexcused_absences,
      abandoned_shifts=EXCLUDED.abandoned_shifts, approved_leave_days=EXCLUDED.approved_leave_days, note=EXCLUDED.note,
      entered_by=auth.uid(), updated_at=now()
    WHERE (public.monthly_timesheets.hours, public.monthly_timesheets.ot_hours, public.monthly_timesheets.late_count,
           public.monthly_timesheets.late_minutes, public.monthly_timesheets.unexcused_absences, public.monthly_timesheets.abandoned_shifts,
           public.monthly_timesheets.approved_leave_days, public.monthly_timesheets.note)
      IS DISTINCT FROM (EXCLUDED.hours, EXCLUDED.ot_hours, EXCLUDED.late_count, EXCLUDED.late_minutes, EXCLUDED.unexcused_absences,
           EXCLUDED.abandoned_shifts, EXCLUDED.approved_leave_days, EXCLUDED.note);
  END LOOP;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_schedule_save(_store uuid, _week date, _items jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE wid uuid; x jsonb; bad record;
BEGIN
  PERFORM private.v1_check_week(_week);
  IF NOT private.v1_sched_admin(_store) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được xếp lịch' USING ERRCODE='42501';
  END IF;
  IF jsonb_typeof(coalesce(_items,'[]'::jsonb)) <> 'array' OR jsonb_array_length(coalesce(_items,'[]'::jsonb)) > 1000 THEN
    RAISE EXCEPTION 'Lịch không hợp lệ';
  END IF;
  INSERT INTO public.schedule_weeks(store_id, week_start, updated_by) VALUES (_store, _week, auth.uid())
  ON CONFLICT (store_id, week_start) DO UPDATE SET updated_by=auth.uid(), updated_at=now()
  RETURNING id INTO wid;
  CREATE TEMP TABLE IF NOT EXISTS _sch_new(employee_id uuid, work_date date, shift_type_id uuid) ON COMMIT DROP;
  TRUNCATE _sch_new;
  FOR x IN SELECT * FROM jsonb_array_elements(coalesce(_items,'[]'::jsonb)) LOOP
    INSERT INTO _sch_new VALUES ((x->>'employee_id')::uuid, (x->>'date')::date, (x->>'shift_type_id')::uuid);
  END LOOP;
  IF EXISTS (SELECT 1 FROM _sch_new WHERE work_date NOT BETWEEN _week AND _week+6) THEN
    RAISE EXCEPTION 'Ngày không thuộc tuần này';
  END IF;
  IF EXISTS (SELECT 1 FROM _sch_new n WHERE NOT EXISTS (SELECT 1 FROM public.employees e
       WHERE e.id=n.employee_id AND private.v1_works_at(e.id, _store))) THEN
    RAISE EXCEPTION 'Có người không thuộc cửa hàng này hoặc đã nghỉ việc';
  END IF;
  IF EXISTS (SELECT 1 FROM _sch_new n LEFT JOIN public.shift_types t ON t.id=n.shift_type_id AND t.store_id=_store
       WHERE t.id IS NULL OR (NOT t.is_active AND NOT EXISTS (SELECT 1 FROM public.schedule_assignments a
         WHERE a.week_id=wid AND a.employee_id=n.employee_id AND a.work_date=n.work_date AND a.shift_type_id=n.shift_type_id))) THEN
    RAISE EXCEPTION 'Có ca không còn dùng ở cửa hàng này';
  END IF;
  DELETE FROM public.schedule_assignments a WHERE a.week_id=wid
    AND NOT EXISTS (SELECT 1 FROM _sch_new n WHERE n.employee_id=a.employee_id AND n.work_date=a.work_date AND n.shift_type_id=a.shift_type_id);
  INSERT INTO public.schedule_assignments(week_id, store_id, employee_id, work_date, shift_type_id, shift_name, start_time, end_time, assigned_by)
  SELECT DISTINCT wid, _store, n.employee_id, n.work_date, t.id, t.name, t.start_time, t.end_time, auth.uid()
  FROM _sch_new n JOIN public.shift_types t ON t.id=n.shift_type_id
  ON CONFLICT (employee_id, work_date, shift_type_id) DO NOTHING;
  SELECT e.full_name AS who, a.work_date AS d, a.shift_name AS s1, b.shift_name AS s2 INTO bad
  FROM public.schedule_assignments a
  JOIN public.schedule_assignments b ON b.employee_id=a.employee_id AND b.work_date=a.work_date AND b.id<>a.id
    AND a.start_time < b.end_time AND b.start_time < a.end_time AND a.id < b.id
  JOIN public.employees e ON e.id=a.employee_id
  WHERE a.work_date BETWEEN _week AND _week+6 AND (a.week_id=wid OR b.week_id=wid)
  LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION '% bị xếp 2 ca trùng giờ ngày %: % và %', bad.who, to_char(bad.d,'DD/MM'), bad.s1, bad.s2;
  END IF;
  -- SQL 28 (Owner 2026-12-19): a check-in made with no shift ("ngoài lịch") is attached to a shift the manager
  -- now schedules for that person on that day, when their times overlap, so the hours count. One record per
  -- shift and one shift per record (earliest check-in / earliest shift). Records already on a shift never move.
  UPDATE public.attendance_records r
     SET assignment_id = m.aid, shift_name = m.sname, sched_start = m.st, sched_end = m.en,
         updated_by = auth.uid(), updated_at = now()
  FROM (
    SELECT DISTINCT ON (c.aid) c.*
    FROM (
      SELECT DISTINCT ON (r2.id) r2.id AS rid, a.id AS aid, a.shift_name AS sname, a.start_time AS st, a.end_time AS en,
             r2.check_in_at AS cin
      FROM public.schedule_assignments a
      JOIN public.attendance_records r2
        ON r2.employee_id = a.employee_id AND r2.work_date = a.work_date AND r2.store_id = a.store_id
       AND r2.assignment_id IS NULL AND r2.check_in_at IS NOT NULL
       AND r2.check_in_at < private.v1_vn_ts(a.work_date, a.end_time)
       AND coalesce(r2.check_out_at, now()) > private.v1_vn_ts(a.work_date, a.start_time)
      WHERE a.week_id = wid
        AND NOT EXISTS (SELECT 1 FROM public.attendance_records x WHERE x.assignment_id = a.id)
      ORDER BY r2.id, a.start_time
    ) c
    ORDER BY c.aid, c.cin
  ) m
  WHERE r.id = m.rid;
  PERFORM private.v1_mark_extra(wid);
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_schedule_publish(_store uuid, _week date, _publish boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  PERFORM private.v1_check_week(_week);
  IF NOT private.v1_sched_admin(_store) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được công bố lịch' USING ERRCODE='42501';
  END IF;
  INSERT INTO public.schedule_weeks(store_id, week_start, updated_by) VALUES (_store, _week, auth.uid())
  ON CONFLICT (store_id, week_start) DO NOTHING;
  UPDATE public.schedule_weeks SET
    status = CASE WHEN _publish THEN 'published' ELSE 'draft' END,
    published_by = CASE WHEN _publish THEN auth.uid() ELSE published_by END,
    published_at = CASE WHEN _publish THEN now() ELSE published_at END,
    updated_by = auth.uid(), updated_at = now()
  WHERE store_id=_store AND week_start=_week;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_shift_request_decide(_id uuid, _approve boolean, _note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.shift_requests; a public.schedule_assignments; b public.schedule_assignments; c public.employees;
BEGIN
  SELECT * INTO q FROM public.shift_requests WHERE id=_id FOR UPDATE;
  IF q.id IS NULL OR NOT private.v1_sched_admin(q.store_id) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được duyệt' USING ERRCODE='42501';
  END IF;
  IF q.status <> 'pending' THEN RAISE EXCEPTION 'Yêu cầu này không còn chờ duyệt'; END IF;
  IF NOT private.is_owner() AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id IN (q.requester_id, q.cover_id) AND e.user_id=auth.uid()) THEN
    RAISE EXCEPTION 'Không tự duyệt yêu cầu có tên mình; nhờ quản lý khác duyệt';
  END IF;
  IF length(coalesce(_note,'')) > 500 THEN RAISE EXCEPTION 'Ghi chú dài quá 500 ký tự'; END IF;
  IF _approve THEN
    SELECT * INTO a FROM public.schedule_assignments WHERE id=q.assignment_id FOR UPDATE;
    IF a.id IS NULL OR a.employee_id <> q.requester_id THEN RAISE EXCEPTION 'Ca này đã bị đổi hoặc xóa khỏi lịch'; END IF;
    IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id) THEN RAISE EXCEPTION 'Ca này đã có chấm công'; END IF;
    IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets bs WHERE bs.store_id=a.store_id AND bs.month=to_char(a.work_date,'YYYY-MM') AND bs.status IN ('submitted','approved')) THEN
      RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
    END IF;
    IF q.kind = 'leave' THEN
      UPDATE public.schedule_assignments SET leave_reason=left('Xin nghỉ: ' || q.reason, 500), leave_by=auth.uid(), leave_at=now()
      WHERE id=a.id;
    ELSE
      SELECT * INTO c FROM public.employees WHERE id=q.cover_id;
      IF NOT private.v1_works_at(c.id, a.store_id) THEN RAISE EXCEPTION '% không còn làm ở cửa hàng này', c.full_name; END IF;
      IF q.kind = 'swap' THEN
        SELECT * INTO b FROM public.schedule_assignments WHERE id=q.cover_assignment_id FOR UPDATE;
        IF b.id IS NULL OR b.employee_id <> c.id THEN RAISE EXCEPTION 'Ca của % đã bị đổi hoặc xóa khỏi lịch', c.full_name; END IF;
        IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=b.id) THEN RAISE EXCEPTION 'Ca của % đã có chấm công', c.full_name; END IF;
        IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets s2 WHERE s2.store_id=b.store_id AND s2.month=to_char(b.work_date,'YYYY-MM') AND s2.status IN ('submitted','approved')) THEN
          RAISE EXCEPTION 'Bảng thưởng tháng của ca đổi đã gửi duyệt hoặc đã chốt, không sửa được';
        END IF;
      END IF;
      IF NOT private.v1_req_free(c.id, a.work_date, a.start_time, a.end_time, b.id)
         OR EXISTS (SELECT 1 FROM public.schedule_assignments x WHERE x.employee_id=c.id AND x.work_date=a.work_date
                      AND x.shift_type_id=a.shift_type_id AND x.id IS DISTINCT FROM b.id) THEN
        RAISE EXCEPTION '% đã có ca trùng giờ hôm đó', c.full_name;
      END IF;
      IF b.id IS NOT NULL AND (NOT private.v1_req_free(q.requester_id, b.work_date, b.start_time, b.end_time, a.id)
         OR EXISTS (SELECT 1 FROM public.schedule_assignments x WHERE x.employee_id=q.requester_id AND x.work_date=b.work_date
                      AND x.shift_type_id=b.shift_type_id AND x.id <> a.id)) THEN
        RAISE EXCEPTION 'Người gửi đã có ca trùng giờ với ca đổi';
      END IF;
      UPDATE public.schedule_assignments SET employee_id=c.id, extra=false, seen_at=now(), leave_reason=NULL, leave_by=NULL, leave_at=NULL
      WHERE id=a.id;
      IF b.id IS NOT NULL THEN
        UPDATE public.schedule_assignments SET employee_id=q.requester_id, extra=false, seen_at=now(), leave_reason=NULL, leave_by=NULL, leave_at=NULL
        WHERE id=b.id;
      END IF;
    END IF;
  END IF;
  UPDATE public.shift_requests SET status = CASE WHEN _approve THEN 'approved' ELSE 'rejected' END,
    decided_by=auth.uid(), decided_at=now(), decision_note=nullif(btrim(coalesce(_note,'')),''), updated_at=now()
  WHERE id=q.id RETURNING * INTO q;
  RETURN private.v1_req_json(q);
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_bonus_sheet_save(_store uuid, _month text, _submit boolean)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c jsonb; sh public.monthly_bonus_sheets%ROWTYPE; p jsonb; own boolean := private.is_owner();
BEGIN
  IF NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý, Partner hoặc Owner được lập bảng thưởng' USING ERRCODE='42501';
  END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  SELECT * INTO sh FROM public.monthly_bonus_sheets WHERE store_id=_store AND month=_month FOR UPDATE;
  IF FOUND AND sh.status IN ('submitted','approved') THEN RAISE EXCEPTION 'Bảng thưởng đã gửi duyệt hoặc đã chốt'; END IF;
  c := private.v1_bonus_compute(_store, _month);
  IF _submit AND jsonb_array_length(c->'people') = 0 THEN RAISE EXCEPTION 'Chưa có nhân viên nào trong bảng thưởng'; END IF;
  IF sh.id IS NULL THEN
    INSERT INTO public.monthly_bonus_sheets(store_id, month, settings_snapshot) VALUES (_store, _month, c->'settings') RETURNING * INTO sh;
  END IF;
  DELETE FROM public.monthly_bonus_lines WHERE sheet_id=sh.id;
  UPDATE public.monthly_bonus_sheets SET status=CASE WHEN _submit THEN 'submitted' ELSE 'draft' END,
    settings_snapshot=c->'settings', total_hours=(c->>'total_hours')::numeric, revenue_actual=(c->>'revenue_actual')::numeric,
    revenue_reached=(c->>'revenue_reached')::boolean, performance_paid=(c->>'performance_paid')::numeric,
    revenue_paid=(c->>'revenue_paid')::numeric, shift_paid=(c->>'shift_paid')::numeric, attendance_paid=(c->>'attendance_paid')::numeric,
    prepared_by=auth.uid(), prepared_at=now(), decided_by=NULL, decided_at=NULL, decided_role=NULL, decision_note=NULL, updated_at=now()
  WHERE id=sh.id;
  FOR p IN SELECT * FROM jsonb_array_elements(c->'people') LOOP
    INSERT INTO public.monthly_bonus_lines(sheet_id, employee_id, employee_name, kind, hours, ot_hours, tasks_assigned, tasks_done,
      checklist_score, violation_count, violation_points, kpi_score, coef, eligible, ineligible_reason, attendance_ok,
      performance_bonus, revenue_bonus, shift_bonus, attendance_bonus, birthday_bonus, total, detail)
    VALUES (sh.id, (p->>'employee_id')::uuid, p->>'full_name', p->>'kind', (p->>'hours')::numeric, (p->>'ot_hours')::numeric,
      (p->>'tasks_assigned')::numeric, (p->>'tasks_done')::numeric, (p->>'checklist_score')::numeric, (p->>'violation_count')::int,
      (p->>'violation_points')::int, (p->>'kpi_score')::numeric, (p->>'coef')::numeric, (p->>'eligible')::boolean, p->>'ineligible_reason',
      (p->>'attendance_ok')::boolean, (p->>'performance_bonus')::numeric, (p->>'revenue_bonus')::numeric, (p->>'shift_bonus')::numeric,
      (p->>'attendance_bonus')::numeric, (p->>'birthday_bonus')::numeric, (p->>'total')::numeric, p);
  END LOOP;
  DELETE FROM public.shift_bonus_awards a USING public.checklist_shift_runs r
    WHERE a.run_id=r.id AND r.store_id=_store AND to_char(r.run_date,'YYYY-MM')=_month;
  INSERT INTO public.shift_bonus_awards(run_id, store_id, employee_id, run_date, shift, amount, eligible, reason)
  SELECT (s->>'run_id')::uuid, _store, (s->>'employee_id')::uuid, (s->>'date')::date, s->>'shift', (s->>'amount')::numeric,
    (s->>'reason') IS NULL, s->>'reason'
  FROM jsonb_array_elements(c->'people') pp, jsonb_array_elements(pp->'shift_awards') s;
  RETURN sh.id;
END $function$;

CREATE OR REPLACE FUNCTION private.v1_require_no_pending(_store uuid, _month text)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE n int; who text;
BEGIN
  SELECT count(*), string_agg(DISTINCT e.full_name || ' ' || to_char(r.work_date, 'DD/MM'), ', ') INTO n, who
  FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id
  WHERE r.store_id=_store AND to_char(r.work_date, 'YYYY-MM')=_month AND private.v1_att_pending(r);
  IF n > 0 THEN
    RAISE EXCEPTION 'Còn % lượt chấm công chưa được duyệt nên chưa gửi được bảng lương: %. Vào Lịch làm → Chấm công để duyệt.', n, left(who, 400);
  END IF;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_bonus_sheet_reopen(_id uuid, _reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE reason text := nullif(btrim(coalesce(_reason,'')),'');
BEGIN
  PERFORM private.v1_require_owner();
  IF reason IS NULL THEN RAISE EXCEPTION 'Cần lý do mở lại bảng thưởng đã chốt'; END IF;
  UPDATE public.monthly_bonus_sheets SET status='changes_requested', reopened_by=auth.uid(), reopened_at=now(),
    reopen_reason=reason, updated_at=now() WHERE id=_id AND status='approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Bảng thưởng chưa chốt'; END IF;
END $function$;

CREATE OR REPLACE FUNCTION private.v1_guard_violation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.violation_rules%ROWTYPE;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Violation history cannot be deleted'; END IF;
 IF NOT private.v1_store_active(NEW.store_id) THEN RAISE EXCEPTION 'Inactive store or account'; END IF;
 IF TG_OP='INSERT' THEN
  IF NOT private.has_store_role(NEW.store_id,ARRAY['manager','shift_leader']::public.app_role[]) THEN RAISE EXCEPTION 'Report permission required'; END IF;
  IF private.v1_employee_rank(NEW.employee_id) > private.v1_my_rank(NEW.store_id) THEN RAISE EXCEPTION 'Cấp dưới không được lập biên bản vi phạm đối với cấp trên'; END IF;
  SELECT * INTO r FROM public.violation_rules WHERE id=NEW.violation_rule_id AND active AND (store_id IS NULL OR store_id=NEW.store_id) FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Rule is inactive or belongs to another store'; END IF;
  NEW.rule_snapshot:=jsonb_build_object('violation_code',r.violation_code,'violation_name',r.violation_name,'category',r.category,'severity',r.severity,'point_deduction',r.point_deduction);
  NEW.decision_reason:=CASE WHEN coalesce(current_setting('brewsip.late_violation', true), '') = NEW.id::text THEN NEW.decision_reason ELSE NULL END;
 ELSE
  -- SQL 37: undo of a late-check-in violation (approved -> rejected), only through brewsip_attendance_late.
  IF coalesce(current_setting('brewsip.late_violation', true), '') = OLD.id::text THEN
   IF NOT (OLD.status='approved' AND NEW.status='rejected') OR NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot
      OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date
      OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls
      OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN
    RAISE EXCEPTION 'Invalid late-violation undo';
   END IF;
   RETURN NEW;
  END IF;
  -- SQL 42: explanation on an approved record, only through brewsip_explain_violation.
  IF coalesce(current_setting('brewsip.violation_explain', true), '') = OLD.id::text THEN
   IF NOT private.is_own_employee(OLD.employee_id) OR OLD.status::text NOT IN ('pending','approved')
      OR NEW.status<>OLD.status OR NEW.decision_reason IS DISTINCT FROM OLD.decision_reason
      OR NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot OR NEW.violation_rule_id<>OLD.violation_rule_id
      OR NEW.incident_date<>OLD.incident_date OR NEW.description IS DISTINCT FROM OLD.description
      OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls THEN
    RAISE EXCEPTION 'Invalid explanation';
   END IF;
   RETURN NEW;
  END IF;
  -- SQL 42: "Hủy trừ điểm" (approved -> rejected), only through brewsip_violation_cancel.
  IF coalesce(current_setting('brewsip.violation_cancel', true), '') = OLD.id::text THEN
   IF NOT (OLD.status='approved' AND NEW.status='rejected') OR NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot
      OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date
      OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls
      OR NEW.employee_explanation IS DISTINCT FROM OLD.employee_explanation
      OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN
    RAISE EXCEPTION 'Invalid cancel';
   END IF;
   RETURN NEW;
  END IF;
  IF OLD.status<>'pending' THEN RAISE EXCEPTION 'Processed violation is immutable'; END IF;
  IF NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls THEN RAISE EXCEPTION 'Report facts and snapshot are immutable'; END IF;
  IF NEW.employee_explanation IS DISTINCT FROM OLD.employee_explanation AND NOT private.is_own_employee(OLD.employee_id) THEN RAISE EXCEPTION 'Only affected employee may explain'; END IF;
  IF NEW.status<>OLD.status THEN
   IF NOT (private.is_owner() OR private.v1_role_exact(OLD.store_id,ARRAY['manager']::public.app_role[]) OR private.v1_can_approve(OLD.store_id)) THEN RAISE EXCEPTION 'Cần Quản lý, Owner hoặc người được ủy quyền để duyệt biên bản'; END IF;
   IF OLD.reported_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt biên bản do chính mình lập'; END IF;
   IF NEW.status::text NOT IN ('approved','rejected') OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN RAISE EXCEPTION 'Manager permission and decision reason required'; END IF;
  ELSIF NEW.decision_reason IS DISTINCT FROM OLD.decision_reason THEN RAISE EXCEPTION 'Reason may change only with decision'; END IF;
 END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_approval_inbox()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  uid uuid := auth.uid();
  own boolean := private.is_owner();
  s record;
  out jsonb := '[]'::jsonb;
  n int;
  add_row jsonb;
BEGIN
  IF uid IS NULL OR NOT private.is_active_user() THEN RETURN jsonb_build_object('items', '[]'::jsonb); END IF;
  FOR s IN SELECT st.id, st.store_name FROM public.stores st
           WHERE private.v1_store_active(st.id) AND private.has_store_access(st.id) ORDER BY st.store_name LOOP
    -- biên bản vi phạm
    IF own OR private.v1_role_exact(s.id, ARRAY['manager']::public.app_role[]) OR private.v1_can_approve(s.id) THEN
      SELECT count(*) INTO n FROM public.violation_records v
       WHERE v.store_id = s.id AND v.status = 'pending' AND (own OR v.reported_by IS DISTINCT FROM uid);
      IF n > 0 THEN out := out || jsonb_build_object('kind','violation','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
    END IF;
    IF private.v1_sched_admin(s.id) THEN
      -- xin nghỉ / đổi ca
      SELECT count(*) INTO n FROM public.shift_requests q
       WHERE q.store_id = s.id AND q.status = 'pending'
         AND (own OR NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id IN (q.requester_id, q.cover_id) AND e.user_id = uid));
      IF n > 0 THEN out := out || jsonb_build_object('kind','shift_request','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      -- chấm công cần xử lý (31 ngày qua)
      SELECT count(*) INTO n FROM (
        SELECT 1 FROM public.attendance_records r
         CROSS JOIN LATERAL (SELECT private.v1_att_json(r) j) x
         WHERE r.store_id = s.id AND r.work_date BETWEEN (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date - 30
                                                     AND (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date
           AND r.check_in_at IS NOT NULL AND NOT private.v1_is_self(r.employee_id)
           AND (
             (r.assignment_id IS NOT NULL AND coalesce((x.j->>'late')::boolean, false) AND r.late_status IS NULL)
             OR (r.assignment_id IS NOT NULL AND coalesce((x.j->>'early')::boolean, false) AND r.early_status IS NULL)
             OR private.v1_att_pending(r)
             OR (r.assignment_id IS NULL AND r.check_out_at IS NULL AND r.work_date < (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date)
             OR (r.assignment_id IS NOT NULL AND r.check_out_at IS NOT NULL AND r.ot_reason IS NULL
                 AND round(extract(epoch FROM (r.check_out_at - r.check_in_at)) / 60)
                     - coalesce((x.j->>'paid_minutes')::numeric, 0) - coalesce((x.j->>'ot_minutes')::numeric, 0) > 10)
           )
        UNION ALL
        SELECT 1 FROM public.schedule_assignments a
         JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published'
         WHERE a.store_id = s.id AND a.leave_reason IS NULL AND NOT private.v1_is_self(a.employee_id)
           AND a.work_date BETWEEN (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date - 30 AND (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date
           AND ((a.work_date + a.end_time) AT TIME ZONE 'Asia/Ho_Chi_Minh') < now()
           AND NOT EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id = a.id AND r.check_in_at IS NOT NULL)
      ) z;
      IF n > 0 THEN out := out || jsonb_build_object('kind','attendance','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
    END IF;
    IF private.v1_pay_approver(s.id) THEN
      SELECT count(*) INTO n FROM public.salary_advances a
       WHERE a.store_id = s.id AND a.status = 'pending'
         AND (own OR NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id = a.employee_id AND e.user_id = uid));
      IF n > 0 THEN out := out || jsonb_build_object('kind','advance','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      SELECT count(*) INTO n FROM public.payroll_sheets p
       WHERE p.store_id = s.id AND p.status = 'submitted' AND (own OR p.prepared_by IS DISTINCT FROM uid);
      IF n > 0 THEN out := out || jsonb_build_object('kind','payroll','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
    END IF;
    IF private.v1_can_approve(s.id) THEN
      SELECT count(*) INTO n FROM public.monthly_bonus_sheets b
       WHERE b.store_id = s.id AND b.status = 'submitted' AND (own OR b.prepared_by IS DISTINCT FROM uid);
      IF n > 0 THEN out := out || jsonb_build_object('kind','bonus_sheet','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      SELECT count(*) INTO n FROM public.revenue_kpis k
       WHERE k.store_id = s.id AND k.target_status = 'pending' AND (own OR k.set_by IS DISTINCT FROM uid);
      IF n > 0 THEN out := out || jsonb_build_object('kind','kpi_target','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      SELECT count(*) INTO n FROM public.revenue_kpis k
       WHERE k.store_id = s.id AND k.split_status = 'submitted' AND (own OR k.split_by IS DISTINCT FROM uid);
      IF n > 0 THEN out := out || jsonb_build_object('kind','kpi_split','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      SELECT count(*) INTO n FROM public.training_materials m
       WHERE m.store_id = s.id AND m.status = 'review' AND (own OR m.submitted_by IS DISTINCT FROM uid);
      IF n > 0 THEN out := out || jsonb_build_object('kind','training','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
    END IF;
    SELECT count(*) INTO n FROM public.raise_proposals p
     WHERE p.store_id = s.id AND p.status = 'pending' AND private.v1_can_decide_raise(p.store_id, p.employee_id)
       AND (own OR p.proposed_by IS DISTINCT FROM uid);
    IF n > 0 THEN out := out || jsonb_build_object('kind','raise','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
  END LOOP;
  IF own THEN
    SELECT count(*) INTO n FROM public.training_materials m WHERE m.store_id IS NULL AND m.status = 'review';
    IF n > 0 THEN out := out || jsonb_build_object('kind','training','store_id',NULL,'store_name','Mọi cửa hàng','count',n); END IF;
  END IF;
  RETURN jsonb_build_object('items', out);
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_payroll_save(_store uuid, _month text, _adjust jsonb, _submit boolean)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE sh public.payroll_sheets; c record; a jsonb; adj numeric; why text;
BEGIN
  IF NOT private.v1_pay_admin(_store) THEN RAISE EXCEPTION 'Chỉ người được xem lương của cửa hàng mới lập được bảng lương' USING ERRCODE='42501'; END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  SELECT * INTO sh FROM public.payroll_sheets WHERE store_id=_store AND month=_month FOR UPDATE;
  IF sh.id IS NOT NULL AND sh.status IN ('submitted','approved') THEN
    RAISE EXCEPTION 'Bảng lương đang chờ duyệt hoặc đã chốt, không sửa được';
  END IF;
  IF _submit AND EXISTS (SELECT 1 FROM public.salary_advances v WHERE v.store_id=_store AND v.month=_month AND v.status='pending') THEN
    RAISE EXCEPTION 'Còn yêu cầu ứng lương đang chờ duyệt trong tháng này; duyệt hoặc từ chối trước khi gửi bảng lương';
  END IF;
  IF _submit THEN PERFORM private.v1_require_no_pending(_store, _month); END IF;
  IF sh.id IS NULL THEN
    INSERT INTO public.payroll_sheets(store_id, month, settings_snapshot, prepared_by)
    VALUES (_store, _month, '{}'::jsonb, auth.uid()) RETURNING * INTO sh;
  END IF;
  FOR c IN SELECT * FROM private.v1_payroll_compute(_store, _month) LOOP
    a := (SELECT x FROM jsonb_array_elements(coalesce(_adjust,'[]'::jsonb)) x WHERE x->>'employee_id' = c.employee_id::text LIMIT 1);
    IF a IS NOT NULL THEN
      adj := round(coalesce((a->>'adjust')::numeric, 0)); why := nullif(btrim(coalesce(a->>'reason','')),'');
      IF adj <> 0 AND why IS NULL THEN RAISE EXCEPTION 'Cần ghi lý do cho khoản cộng/trừ của %', c.employee_name; END IF;
    ELSE
      SELECT l.adjust, l.adjust_reason INTO adj, why FROM public.payroll_lines l WHERE l.sheet_id=sh.id AND l.employee_id=c.employee_id;
      adj := coalesce(adj, 0);
    END IF;
    INSERT INTO public.payroll_lines AS l (sheet_id, employee_id, employee_name, pay_type, hourly_rate, base_salary, hours, ot_hours,
      base_pay, ot_pay, meal_count, meal_pay, bonus, advance, adjust, adjust_reason, total)
    VALUES (sh.id, c.employee_id, c.employee_name, c.pay_type, c.hourly_rate, c.base_salary, c.hours, c.ot_hours,
      c.base_pay, c.ot_pay, c.meal_count, c.meal_pay, c.bonus, c.advance, adj, CASE WHEN adj = 0 THEN NULL ELSE why END,
      c.base_pay + c.ot_pay + c.meal_pay + c.bonus - c.advance + adj)
    ON CONFLICT (sheet_id, employee_id) DO UPDATE SET employee_name=EXCLUDED.employee_name, pay_type=EXCLUDED.pay_type,
      hourly_rate=EXCLUDED.hourly_rate, base_salary=EXCLUDED.base_salary, hours=EXCLUDED.hours, ot_hours=EXCLUDED.ot_hours,
      base_pay=EXCLUDED.base_pay, ot_pay=EXCLUDED.ot_pay, meal_count=EXCLUDED.meal_count, meal_pay=EXCLUDED.meal_pay,
      bonus=EXCLUDED.bonus, advance=EXCLUDED.advance, adjust=EXCLUDED.adjust, adjust_reason=EXCLUDED.adjust_reason, total=EXCLUDED.total;
  END LOOP;
  UPDATE public.payroll_sheets SET
    settings_snapshot=(SELECT to_jsonb(s) - 'id' - 'updated_by' - 'updated_at' FROM public.payroll_settings s),
    bonus_status=(SELECT status FROM public.monthly_bonus_sheets WHERE store_id=_store AND month=_month),
    status=CASE WHEN _submit THEN 'submitted' ELSE 'draft' END,
    prepared_by=auth.uid(), prepared_at=now(), updated_at=now()
  WHERE id=sh.id;
  RETURN sh.id;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_payroll_month(_store uuid, _month text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE sh public.payroll_sheets; adm boolean := private.v1_pay_admin(_store); lines jsonb;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF NOT private.has_store_access(_store) AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không có quyền xem cửa hàng này' USING ERRCODE='42501'; END IF;
  SELECT * INTO sh FROM public.payroll_sheets WHERE store_id=_store AND month=_month;
  IF sh.id IS NOT NULL AND (adm OR sh.status='approved') THEN
    SELECT coalesce(jsonb_agg(private.v1_pay_line_json(l) ORDER BY l.employee_name), '[]') INTO lines
    FROM public.payroll_lines l WHERE l.sheet_id=sh.id AND private.v1_pay_visible_at(l.employee_id, _store)
      AND (adm OR EXISTS (SELECT 1 FROM public.employees e WHERE e.id=l.employee_id AND e.user_id=auth.uid()));
  ELSIF adm THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('employee_id', c.employee_id, 'full_name', c.employee_name, 'pay_type', c.pay_type,
      'hourly_rate', c.hourly_rate, 'base_salary', c.base_salary, 'hours', c.hours, 'ot_hours', c.ot_hours,
      'base_pay', c.base_pay, 'ot_pay', c.ot_pay, 'meal_count', c.meal_count, 'meal_pay', c.meal_pay, 'bonus', c.bonus,
      'advance', c.advance, 'adjust', 0, 'adjust_reason', NULL,
      'total', c.base_pay + c.ot_pay + c.meal_pay + c.bonus - c.advance) ORDER BY c.employee_name), '[]')
    INTO lines FROM private.v1_payroll_compute(_store, _month) c WHERE private.v1_pay_visible_at(c.employee_id, _store);
  ELSE
    lines := '[]';
  END IF;
  RETURN jsonb_build_object(
    'store_id', _store, 'month', _month, 'can_prepare', adm, 'can_approve', private.v1_pay_approver(_store),
    'settings', (SELECT jsonb_build_object('meal_allowance', meal_allowance, 'meal_min_hours', meal_min_hours, 'ot_multiplier', ot_multiplier) FROM public.payroll_settings),
    'bonus_status', (SELECT status FROM public.monthly_bonus_sheets WHERE store_id=_store AND month=_month),
    'sheet', CASE WHEN sh.id IS NULL OR NOT (adm OR sh.status='approved') THEN NULL ELSE jsonb_build_object(
      'id', sh.id, 'status', sh.status, 'settings', sh.settings_snapshot, 'bonus_status', sh.bonus_status,
      'prepared_by_name', private.v1_person_label(sh.prepared_by), 'prepared_at', sh.prepared_at,
      'decided_by_name', private.v1_person_label(sh.decided_by), 'decided_at', sh.decided_at, 'decision_note', sh.decision_note,
      'reopened_by_name', private.v1_person_label(sh.reopened_by), 'reopened_at', sh.reopened_at, 'reopen_reason', sh.reopen_reason) END,
    'lines', lines);
END $function$;

CREATE OR REPLACE FUNCTION private.v1_advance_quote(_employee uuid, _store uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE today date := private.v1_now_vn()::date; d0 date; dim int; st public.payroll_settings;
  rate numeric; salary numeric; mins numeric; ot numeric; earned numeric; lim numeric; used int; why text;
BEGIN
  SELECT * INTO st FROM public.payroll_settings LIMIT 1;
  d0 := date_trunc('month', today)::date;
  dim := extract(day FROM (d0 + interval '1 month' - interval '1 day'))::int;
  SELECT coalesce(c.hourly_rate,0), coalesce(c.base_salary,0) INTO rate, salary FROM private.v1_store_pay(_employee, _store) c;
  rate := coalesce(rate,0); salary := coalesce(salary,0);
  SELECT coalesce(sum(private.v1_att_minutes(r)),0), coalesce(sum(private.v1_att_ot(r)),0) INTO mins, ot
  FROM public.attendance_records r WHERE r.employee_id=_employee AND r.store_id=_store AND r.work_date BETWEEN d0 AND today AND r.check_in_at IS NOT NULL;
  earned := round(salary * extract(day FROM today) / dim) + round(mins / 60.0 * rate) + round(ot / 60.0 * rate * st.ot_multiplier);
  lim := floor(earned * st.advance_percent / 100 / 1000) * 1000;
  SELECT count(*) INTO used FROM public.salary_advances a WHERE a.employee_id=_employee AND a.store_id=_store AND a.month=to_char(today,'YYYY-MM') AND a.status IN ('pending','approved');
  why := CASE
    WHEN extract(day FROM today) < st.advance_from_day THEN 'Chỉ ứng lương được từ ngày ' || st.advance_from_day || ' hằng tháng'
    WHEN used >= st.advance_per_month THEN 'Tháng này bạn đã gửi yêu cầu ứng lương rồi (tối đa ' || st.advance_per_month || ' lần/tháng)'
    WHEN EXISTS (SELECT 1 FROM public.payroll_sheets p WHERE p.store_id=_store AND p.month=to_char(today,'YYYY-MM') AND p.status IN ('submitted','approved'))
      THEN 'Bảng lương tháng này đã gửi duyệt hoặc đã chốt'
    WHEN lim < 1000 THEN 'Lương đã làm được tháng này chưa đủ để ứng'
    ELSE NULL END;
  RETURN jsonb_build_object('month', to_char(today,'YYYY-MM'), 'today', today, 'earned', earned, 'limit', lim,
    'percent', st.advance_percent, 'from_day', st.advance_from_day, 'per_month', st.advance_per_month,
    'hours', round(mins / 60.0, 2), 'can_request', why IS NULL, 'blocked_reason', why);
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_set_compensation(_employee uuid, _base numeric, _hourly numeric, _effective date, _note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e public.employees%ROWTYPE; c public.employee_compensation%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF NOT FOUND OR NOT private.can_edit_compensation(_employee) THEN
    RAISE EXCEPTION 'Chỉ Owner, Operating Partner hoặc Partner của cửa hàng được nhập/sửa lương (không sửa lương của chính mình hoặc cấp trên)' USING ERRCODE='42501';
  END IF;
  IF e.status='resigned' THEN RAISE EXCEPTION 'Nhân viên đã nghỉ việc'; END IF;
  IF _base IS NULL AND _hourly IS NULL THEN RAISE EXCEPTION 'Nhập lương theo giờ hoặc lương tháng'; END IF;
  IF coalesce(_base,0) < 0 OR coalesce(_base,0) > 1000000000 OR coalesce(_hourly,0) < 0 OR coalesce(_hourly,0) > 10000000 THEN
    RAISE EXCEPTION 'Mức lương không hợp lệ'; END IF;
  IF _effective IS NOT NULL AND _effective > current_date + 366 THEN RAISE EXCEPTION 'Ngày áp dụng quá xa'; END IF;
  -- 32: same amounts + a chosen date = only the start date changes. The history trigger skips
  -- rows whose amounts did not change, so write that history row here (amounts old = new).
  SELECT * INTO c FROM public.employee_compensation WHERE employee_id=_employee;
  IF FOUND AND c.base_salary IS NOT DISTINCT FROM round(_base) AND c.hourly_rate IS NOT DISTINCT FROM round(_hourly) THEN
    IF _effective IS NULL THEN RAISE EXCEPTION 'Lương không thay đổi. Muốn đổi ngày áp dụng thì chọn ngày ở ô "Áp dụng từ ngày".'; END IF;
    INSERT INTO public.employee_compensation_history(employee_id, store_id, old_base_salary, old_hourly_rate,
      base_salary, hourly_rate, effective_date, source, note, changed_by, changed_by_role)
    VALUES (_employee, e.store_id, c.base_salary, c.hourly_rate, c.base_salary, c.hourly_rate, _effective, 'manual',
      coalesce(nullif(left(btrim(coalesce(_note,'')), 2000), ''), 'Đổi ngày áp dụng'),
      auth.uid(), private.v1_user_role_at(auth.uid(), e.store_id));
    RETURN;
  END IF;
  PERFORM set_config('brewsip.comp_source', CASE WHEN EXISTS (SELECT 1 FROM public.employee_compensation WHERE employee_id=_employee) THEN 'manual' ELSE 'initial' END, true);
  PERFORM set_config('brewsip.comp_effective', coalesce(_effective, current_date)::text, true);
  PERFORM set_config('brewsip.comp_note', left(btrim(coalesce(_note,'')), 2000), true);
  PERFORM set_config('brewsip.comp_raise', '', true);
  INSERT INTO public.employee_compensation(employee_id, base_salary, hourly_rate)
  VALUES (_employee, round(_base), round(_hourly))
  ON CONFLICT (employee_id) DO UPDATE SET base_salary=EXCLUDED.base_salary, hourly_rate=EXCLUDED.hourly_rate;
  PERFORM set_config('brewsip.comp_source', '', true);
  PERFORM set_config('brewsip.comp_effective', '', true);
  PERFORM set_config('brewsip.comp_note', '', true);
END $function$;

CREATE OR REPLACE FUNCTION private.v1_comp_history()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE src text := nullif(current_setting('brewsip.comp_source', true), '');
BEGIN
  IF TG_OP='UPDATE' AND NEW.base_salary IS NOT DISTINCT FROM OLD.base_salary
     AND NEW.hourly_rate IS NOT DISTINCT FROM OLD.hourly_rate THEN RETURN NEW; END IF;
  INSERT INTO public.employee_compensation_history(employee_id, store_id, old_base_salary, old_hourly_rate,
    base_salary, hourly_rate, effective_date, source, raise_id, note, changed_by, changed_by_role)
  SELECT NEW.employee_id, e.store_id,
    CASE WHEN TG_OP='UPDATE' THEN OLD.base_salary END, CASE WHEN TG_OP='UPDATE' THEN OLD.hourly_rate END,
    NEW.base_salary, NEW.hourly_rate,
    coalesce(nullif(current_setting('brewsip.comp_effective', true), '')::date, current_date),
    coalesce(src, CASE WHEN TG_OP='INSERT' THEN 'initial' ELSE 'manual' END),
    nullif(current_setting('brewsip.comp_raise', true), '')::uuid,
    nullif(current_setting('brewsip.comp_note', true), ''),
    auth.uid(), private.v1_user_role_at(auth.uid(), e.store_id)
  FROM public.employees e WHERE e.id=NEW.employee_id;
  RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_decide_raise(_id uuid, _action text, _note text, _effective date)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE p public.raise_proposals%ROWTYPE; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO p FROM public.raise_proposals WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_decide_raise(p.store_id, p.employee_id) THEN
    RAISE EXCEPTION 'Chỉ Owner hoặc Partner của cửa hàng được duyệt tăng lương' USING ERRCODE='42501';
  END IF;
  IF p.status<>'pending' THEN RAISE EXCEPTION 'Đề xuất không còn chờ duyệt'; END IF;
  IF p.proposed_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt đề xuất của chính mình'; END IF;
  IF _action NOT IN ('approve','reject','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  IF _action<>'approve' AND note IS NULL THEN RAISE EXCEPTION 'Cần lý do khi từ chối hoặc yêu cầu chỉnh sửa'; END IF;
  IF _action='approve' THEN
    PERFORM 1 FROM public.employees WHERE id=p.employee_id AND status='active' FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Nhân viên không còn làm việc'; END IF;
    PERFORM set_config('brewsip.comp_source', 'raise', true);
    PERFORM set_config('brewsip.comp_effective', coalesce(_effective, current_date)::text, true);
    PERFORM set_config('brewsip.comp_note', coalesce(note, 'Duyệt đề xuất tăng lương'), true);
    PERFORM set_config('brewsip.comp_raise', p.id::text, true);
    INSERT INTO public.employee_compensation(employee_id, base_salary, hourly_rate)
    VALUES (p.employee_id, p.proposed_base_salary, p.proposed_hourly_rate)
    ON CONFLICT (employee_id) DO UPDATE SET
      base_salary=coalesce(EXCLUDED.base_salary, public.employee_compensation.base_salary),
      hourly_rate=coalesce(EXCLUDED.hourly_rate, public.employee_compensation.hourly_rate);
    PERFORM set_config('brewsip.comp_source', '', true);
    PERFORM set_config('brewsip.comp_effective', '', true);
    PERFORM set_config('brewsip.comp_note', '', true);
    PERFORM set_config('brewsip.comp_raise', '', true);
  END IF;
  UPDATE public.raise_proposals SET
    status=CASE _action WHEN 'approve' THEN 'approved' WHEN 'reject' THEN 'rejected' ELSE 'changes_requested' END,
    decided_by=auth.uid(), decided_at=now(), decision_note=note,
    decided_role=CASE WHEN private.is_owner() THEN 'owner' ELSE 'partner' END,
    effective_date=CASE WHEN _action='approve' THEN coalesce(_effective, current_date) END
  WHERE id=_id;
END $function$;

CREATE OR REPLACE FUNCTION private.v1_raise_facts(_employee uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT jsonb_build_object(
    'start_date', e.start_date,
    'months_worked', CASE WHEN e.start_date IS NULL THEN NULL ELSE (extract(year FROM age(current_date, e.start_date))*12 + extract(month FROM age(current_date, e.start_date)))::int END,
    'last_raise_date', private.v1_last_raise(e.id),
    'training_assigned', (m->>'training_assigned')::int,
    'training_completed', (m->>'training_completed')::int,
    'checklist_contributions_90d', (m->>'checklist_completed_contributions')::int,
    'latest_review', (SELECT jsonb_build_object('month', p.month, 'note', left(p.note, 500)) FROM public.performance_reviews p WHERE p.employee_id=e.id ORDER BY p.month DESC, p.revision DESC LIMIT 1))
  FROM public.employees e, LATERAL private.v1_employee_metrics(e.id, current_date-90, current_date) m
  WHERE e.id=_employee
$function$;

CREATE OR REPLACE FUNCTION private.v1_att_punch(_code text, _action text, _note text, _require_note boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE k public.kiosk_devices; me uuid; t timestamptz; nowvn timestamp; today date;
  o public.attendance_records; a public.schedule_assignments; r public.attendance_records;
  n text := nullif(btrim(coalesce(_note, '')), '');
  outside int; early int;
BEGIN
  k := private.v1_qr_check(_code);
  t := private.v1_qr_time(_code);
  nowvn := t AT TIME ZONE 'Asia/Ho_Chi_Minh';
  today := nowvn::date;
  me := private.v1_my_employee(k.store_id);
  IF me IS NULL THEN RAISE EXCEPTION 'Tài khoản của bạn không thuộc cửa hàng này'; END IF;
  -- Back-to-back shifts (39): move an open punch on to the next shift before anything else.
  PERFORM private.v1_att_roll(me);
  SELECT * INTO o FROM public.attendance_records WHERE employee_id=me AND check_in_at IS NOT NULL AND check_out_at IS NULL
    AND work_date >= today - 1 ORDER BY check_in_at DESC LIMIT 1 FOR UPDATE;
  IF _action = 'in' THEN
    IF o.id IS NOT NULL THEN
      RAISE EXCEPTION 'Bạn đang trong ca % (vào lúc %). Bấm Ra ca trước.', coalesce(o.shift_name,'ngoài lịch'),
        to_char(o.check_in_at AT TIME ZONE 'Asia/Ho_Chi_Minh','HH24:MI');
    END IF;
    -- 48: an earlier punch of this person must not end after the scanned time.
    IF EXISTS (SELECT 1 FROM public.attendance_records y WHERE y.employee_id=me AND y.check_out_at > t) THEN
      t := now(); nowvn := t AT TIME ZONE 'Asia/Ho_Chi_Minh'; today := nowvn::date;
    END IF;
    -- The published shift that day whose window (60 min before start → end) contains the scan time, not yet used.
    SELECT x.* INTO a FROM public.schedule_assignments x JOIN public.schedule_weeks w ON w.id=x.week_id AND w.status='published'
    WHERE x.employee_id=me AND x.store_id=k.store_id AND x.work_date=today
      AND nowvn::time >= x.start_time - interval '60 minutes' AND nowvn::time < x.end_time
      AND NOT EXISTS (SELECT 1 FROM public.attendance_records y WHERE y.assignment_id=x.id)
    ORDER BY x.start_time LIMIT 1;
    INSERT INTO public.attendance_records(store_id, employee_id, work_date, assignment_id, shift_name, sched_start, sched_end,
      check_in_at, in_source, in_device, updated_by)
    VALUES (k.store_id, me, today, a.id, a.shift_name, a.start_time, a.end_time, t, 'qr', k.id, auth.uid())
    RETURNING * INTO r;
  ELSIF _action = 'out' THEN
    IF o.id IS NULL THEN RAISE EXCEPTION 'Bạn chưa bấm Vào ca, nên chưa Ra ca được. Báo Quản lý nếu quên.'; END IF;
    IF o.store_id <> k.store_id THEN RAISE EXCEPTION 'Bạn vào ca ở cửa hàng khác. Quét mã ở cửa hàng đó.'; END IF;
    outside := private.v1_att_outside_at(o, t);
    early := private.v1_att_early_at(o, t);
    -- 51: leaving more than 10 minutes before the shift end needs the reason too.
    IF _require_note AND n IS NULL AND early > private.v1_ot_auto_max() THEN
      RAISE EXCEPTION 'Bạn về sớm % phút so với giờ hết ca. Ghi lý do rồi bấm Ra ca.', early;
    END IF;
    -- 50: more than 10 minutes outside the shift needs the staff member's reason.
    IF _require_note AND n IS NULL AND outside > private.v1_ot_auto_max() THEN
      RAISE EXCEPTION 'Bạn làm ngoài giờ ca quá % phút. Ghi lý do rồi bấm Ra ca.', private.v1_ot_auto_max();
    END IF;
    IF n IS NOT NULL AND length(n) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
    UPDATE public.attendance_records SET check_out_at=greatest(t, o.check_in_at), out_source='qr', out_device=k.id,
      ot_note=CASE WHEN n IS NOT NULL AND ot_reason IS NULL AND (early <= private.v1_ot_auto_max() OR outside > private.v1_ot_auto_max()) THEN n ELSE ot_note END,
      ot_note_at=CASE WHEN n IS NOT NULL AND ot_reason IS NULL AND (early <= private.v1_ot_auto_max() OR outside > private.v1_ot_auto_max()) THEN now() ELSE ot_note_at END,
      early_note=CASE WHEN n IS NOT NULL AND early > private.v1_ot_auto_max() THEN n ELSE early_note END,
      early_note_at=CASE WHEN n IS NOT NULL AND early > private.v1_ot_auto_max() THEN now() ELSE early_note_at END,
      updated_by=auth.uid(), updated_at=now()
    WHERE id=o.id RETURNING * INTO r;
  ELSE
    RAISE EXCEPTION 'Thao tác không hợp lệ';
  END IF;
  RETURN private.v1_att_json(r);
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_punch(_code text, _action text)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT private.v1_att_punch(_code, _action, NULL, false) $function$;

CREATE OR REPLACE FUNCTION public.brewsip_advance_cancel(_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  UPDATE public.salary_advances a SET status='cancelled', decided_at=now()
  WHERE a.id=_id AND a.status='pending'
    AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id=a.employee_id AND e.user_id=auth.uid());
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ hủy được yêu cầu đang chờ duyệt của chính bạn'; END IF;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_shift_request_cancel(_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.shift_requests;
BEGIN
  SELECT * INTO q FROM public.shift_requests WHERE id=_id FOR UPDATE;
  IF q.id IS NULL OR NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=q.requester_id AND e.user_id=auth.uid()) THEN
    RAISE EXCEPTION 'Chỉ người gửi mới hủy được' USING ERRCODE='42501';
  END IF;
  IF q.status NOT IN ('waiting_cover','pending') THEN RAISE EXCEPTION 'Yêu cầu đã xong, không hủy được'; END IF;
  UPDATE public.shift_requests SET status='cancelled', updated_at=now() WHERE id=q.id RETURNING * INTO q;
  RETURN private.v1_req_json(q);
END $function$;

CREATE OR REPLACE FUNCTION private.is_active_user()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid() AND is_active = true
  );
$function$;

CREATE OR REPLACE FUNCTION private.can_view_compensation(_employee_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT private.is_owner()
     OR (private.is_active_user() AND EXISTS (
       SELECT 1 FROM public.employees e
       WHERE e.id = _employee_id AND (
         e.user_id = auth.uid()
         OR EXISTS (SELECT 1 FROM public.user_store_access usa
           WHERE usa.store_id = e.store_id AND usa.user_id = auth.uid()
             AND (usa.role IN ('operating_partner','partner')
                  OR (usa.role = 'manager' AND usa.can_view_compensation))))));
$function$;

CREATE OR REPLACE FUNCTION private.v1_pay_visible_at(_employee uuid, _store uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT private.v1_pay_visible(_employee) OR (
    EXISTS (SELECT 1 FROM public.employee_store_links l JOIN public.employees e ON e.id=l.employee_id
      WHERE l.employee_id=_employee AND l.store_id=_store AND e.store_id<>_store)
    AND (private.v1_pay_admin(_store) OR private.v1_pay_approver(_store))) $function$;

CREATE OR REPLACE FUNCTION public.brewsip_my_pay_month(_month text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE me public.employees; st public.payroll_settings; today date := private.v1_now_vn()::date;
  d0 date; d1 date; upto date; dim int; passed int;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  SELECT * INTO me FROM public.employees WHERE user_id = auth.uid() LIMIT 1;
  IF me.id IS NULL THEN RETURN '[]'::jsonb; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD'); d1 := (d0 + interval '1 month')::date - 1;
  IF d0 > today THEN RETURN '[]'::jsonb; END IF;
  upto := least(d1, today); dim := d1 - d0 + 1; passed := upto - d0 + 1;
  SELECT * INTO st FROM public.payroll_settings LIMIT 1;
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
        'store_id', s.id, 'store_name', s.store_name, 'home', s.id = me.store_id,
        'position', private.v1_position_at(me.id, s.id),
        'base_salary', p.salary, 'hourly_rate', p.rate, 'up_to', upto, 'days', passed, 'days_in_month', dim,
        'base_earned', round(p.salary * passed / dim),
        'hours', round(q.mins / 60.0, 2), 'hour_pay', round(q.mins / 60.0 * p.rate),
        'ot_hours', round(q.ot / 60.0, 2), 'ot_pay', round(q.ot / 60.0 * p.rate * st.ot_multiplier),
        'earned', round(p.salary * passed / dim) + round(q.mins / 60.0 * p.rate) + round(q.ot / 60.0 * p.rate * st.ot_multiplier),
        'advance', (SELECT coalesce(sum(v.amount), 0) FROM public.salary_advances v
                    WHERE v.employee_id = me.id AND v.store_id = s.id AND v.month = _month AND v.status = 'approved'))
      ORDER BY (s.id = me.store_id) DESC, s.store_name)
    FROM public.stores s
    LEFT JOIN LATERAL (SELECT coalesce(c.hourly_rate, 0) AS rate, coalesce(c.base_salary, 0) AS salary
                       FROM private.v1_store_pay(me.id, s.id) c) p0 ON true
    CROSS JOIN LATERAL (SELECT coalesce(p0.rate, 0) AS rate, coalesce(p0.salary, 0) AS salary) p
    CROSS JOIN LATERAL (SELECT coalesce(sum(private.v1_att_minutes(r)), 0) AS mins, coalesce(sum(private.v1_att_ot(r)), 0) AS ot
                        FROM public.attendance_records r
                        WHERE r.employee_id = me.id AND r.store_id = s.id AND r.work_date BETWEEN d0 AND upto
                          AND r.check_in_at IS NOT NULL) q
    WHERE (s.id = me.store_id OR private.v1_works_at(me.id, s.id))
      AND (p.salary > 0 OR p.rate > 0 OR q.mins > 0)
  ), '[]'::jsonb);
END
$function$;

CREATE OR REPLACE FUNCTION private.v1_payroll_compute(_store uuid, _month text)
 RETURNS TABLE(employee_id uuid, employee_name text, pay_type text, hourly_rate numeric, base_salary numeric, hours numeric, ot_hours numeric, base_pay numeric, ot_pay numeric, meal_count integer, meal_pay numeric, bonus numeric, advance numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH st AS (SELECT * FROM public.payroll_settings LIMIT 1),
  d AS (SELECT to_date(_month || '-01','YYYY-MM-DD') AS d0, (to_date(_month || '-01','YYYY-MM-DD') + interval '1 month')::date - 1 AS d1),
  ppl AS (
    SELECT e.id, e.full_name FROM public.employees e
    WHERE private.v1_at_store(e.id, _store) AND (private.v1_works_at(e.id, _store)
      OR EXISTS (SELECT 1 FROM public.monthly_timesheets t WHERE t.employee_id=e.id AND t.store_id=_store AND t.month=_month)
      OR EXISTS (SELECT 1 FROM public.attendance_records r, d WHERE r.employee_id=e.id AND r.store_id=_store
                   AND r.work_date BETWEEN d.d0 AND d.d1 AND r.check_in_at IS NOT NULL)
      OR EXISTS (SELECT 1 FROM public.salary_advances v WHERE v.employee_id=e.id AND v.store_id=_store AND v.month=_month AND v.status='approved'))
  ), qr AS (
    -- Same numbers as "Lấy từ chấm công QR" (brewsip_timesheet_from_attendance).
    SELECT r.employee_id, round(coalesce(sum(private.v1_att_minutes(r)),0) / 60.0, 2) AS hours,
      round(coalesce(sum(private.v1_att_ot(r)),0) / 60.0, 2) AS ot_hours
    FROM public.attendance_records r, d
    WHERE r.store_id=_store AND r.work_date BETWEEN d.d0 AND d.d1 AND r.check_in_at IS NOT NULL
    GROUP BY r.employee_id
  ), blk AS (
    -- Meal allowance (40): published shifts with a check-in, joined into blocks of back-to-back shifts
    -- (next start at most 15 min after the previous end). Each full meal_min_hours of a block = 1 meal.
    SELECT g.employee_id, sum(g.mins) AS mins FROM (
      SELECT s.employee_id, s.work_date, s.mins,
        sum(s.brk) OVER (PARTITION BY s.employee_id, s.work_date ORDER BY s.start_time) AS grp
      FROM (
        SELECT a.employee_id, a.work_date, a.start_time, extract(epoch FROM a.end_time - a.start_time) / 60.0 AS mins,
          CASE WHEN a.start_time <= lag(a.end_time) OVER w + interval '15 minutes' THEN 0 ELSE 1 END AS brk
        FROM public.schedule_assignments a JOIN public.schedule_weeks wk ON wk.id=a.week_id AND wk.status='published', d
        WHERE a.store_id=_store AND a.work_date BETWEEN d.d0 AND d.d1
          AND EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL)
        WINDOW w AS (PARTITION BY a.employee_id, a.work_date ORDER BY a.start_time)
      ) s
    ) g GROUP BY g.employee_id, g.work_date, g.grp
  ), meal AS (
    SELECT b.employee_id, sum(CASE WHEN (SELECT meal_min_hours FROM st) <= 0 THEN 1
      ELSE floor(b.mins / 60.0 / (SELECT meal_min_hours FROM st)) END)::int AS meals
    FROM blk b GROUP BY b.employee_id
  ), x AS (
    SELECT p.id, p.full_name,
      coalesce(c.hourly_rate,0) AS rate, coalesce(c.base_salary,0) AS salary,
      -- Saved "Nhập giờ làm" (checked by a manager) wins; otherwise hours come straight from QR check-in.
      CASE WHEN t.employee_id IS NOT NULL THEN coalesce(t.hours,0) ELSE coalesce(q.hours,0) END AS hours,
      CASE WHEN t.employee_id IS NOT NULL THEN coalesce(t.ot_hours,0) ELSE coalesce(q.ot_hours,0) END AS ot_hours,
      coalesce(m.meals, 0) AS meals,
      coalesce((SELECT l.total FROM public.monthly_bonus_lines l JOIN public.monthly_bonus_sheets b ON b.id=l.sheet_id
        WHERE b.store_id=_store AND b.month=_month AND b.status='approved' AND l.employee_id=p.id), 0) AS bonus,
      coalesce((SELECT sum(v.amount) FROM public.salary_advances v
        WHERE v.employee_id=p.id AND v.store_id=_store AND v.month=_month AND v.status='approved'), 0) AS advance
    FROM ppl p
    LEFT JOIN LATERAL private.v1_store_pay(p.id, _store) c ON true
    LEFT JOIN public.monthly_timesheets t ON t.employee_id=p.id AND t.store_id=_store AND t.month=_month
    LEFT JOIN qr q ON q.employee_id=p.id
    LEFT JOIN meal m ON m.employee_id=p.id
  )
  SELECT x.id, x.full_name,
    CASE WHEN x.rate > 0 AND x.salary > 0 THEN 'mixed' WHEN x.rate > 0 THEN 'hourly' WHEN x.salary > 0 THEN 'monthly' ELSE 'none' END,
    x.rate, x.salary, x.hours, x.ot_hours,
    x.salary + round(x.hours * x.rate),
    round(x.ot_hours * x.rate * (SELECT ot_multiplier FROM st)),
    x.meals, x.meals * (SELECT meal_allowance FROM st), x.bonus, x.advance
  FROM x
$function$;

CREATE OR REPLACE FUNCTION private.v1_pay_line_json(l payroll_lines)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT jsonb_build_object('employee_id', l.employee_id, 'full_name', l.employee_name, 'pay_type', l.pay_type,
    'hourly_rate', l.hourly_rate, 'base_salary', l.base_salary, 'hours', l.hours, 'ot_hours', l.ot_hours,
    'base_pay', l.base_pay, 'ot_pay', l.ot_pay, 'meal_count', l.meal_count, 'meal_pay', l.meal_pay, 'bonus', l.bonus,
    'advance', l.advance, 'adjust', l.adjust, 'adjust_reason', l.adjust_reason, 'total', l.total)
$function$;

DROP FUNCTION IF EXISTS public.brewsip_schedule_save_checked(uuid,date,jsonb,timestamptz), public.brewsip_store_link_save_from(uuid,uuid,text,numeric,numeric,boolean,text,date), public.brewsip_attendance_range(uuid,date,date), public.brewsip_admin_audit_changes(uuid);
DROP FUNCTION IF EXISTS private.v1_home_history(), private.v1_link_pay_history(), private.v1_pay_segments(uuid,uuid), private.v1_pay_days(uuid,uuid,date,date), private.v1_money(numeric), private.v1_pay_calc(uuid,uuid,date,date), private.v1_payroll_people(uuid,text), private.v1_payroll_rows(uuid,text), private.v1_month_locked(uuid,date), private.v1_require_open(uuid,date), private.v1_att_remark(uuid,timestamptz,timestamptz);
ALTER TABLE public.violation_records ALTER COLUMN incident_date SET DEFAULT CURRENT_DATE;
ALTER TABLE public.employee_compensation_history ALTER COLUMN effective_date SET DEFAULT CURRENT_DATE;
COMMIT;
