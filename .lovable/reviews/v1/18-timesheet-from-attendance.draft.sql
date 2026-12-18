-- 18 — Bảng công tháng từ chấm công + checklist theo ca (phase 3). Runs after 17.
-- Owner spec (2026-12-17):
--   • Month-end hours, late count/minutes, absences come from QR attendance instead of typing.
--     The manager still reviews and saves them through the existing brewsip_timesheet_save (15c),
--     so the bonus sheet flow (save → submit → approve → lock) is unchanged.
--   • Paid hours stay clipped to shift times; extra time counts only as OT a Quản lý trở lên
--     approves (minutes + reason, kept in the correction history).
--   • A published shift that ended with no check-in = nghỉ không phép, unless a Quản lý trở lên
--     marks it "nghỉ có phép" (reason kept) → counted as approved leave days.
--   • Only people who are on shift (checked in today, not yet out) may tick checklist items.
--     Quản lý trở lên are exempt. Stores without an active counter link are exempt, so a store
--     that has not started using QR keeps working as before.
--   • Auto-open of the day's shift checklists happens in the app after "Vào ca" (no SQL).
-- No change to RLS policies, roles or salary tables.

-- ───────────── columns ─────────────
ALTER TABLE public.attendance_records
  ADD COLUMN ot_minutes int NOT NULL DEFAULT 0 CHECK (ot_minutes BETWEEN 0 AND 720),
  ADD COLUMN ot_reason text CHECK (ot_reason IS NULL OR length(ot_reason) <= 500),
  ADD COLUMN ot_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  ADD COLUMN ot_at timestamptz;
ALTER TABLE public.schedule_assignments
  ADD COLUMN leave_reason text CHECK (leave_reason IS NULL OR length(btrim(leave_reason)) BETWEEN 1 AND 500),
  ADD COLUMN leave_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  ADD COLUMN leave_at timestamptz;

-- ───────────── record JSON: + store, OT ─────────────
CREATE OR REPLACE FUNCTION private.v1_att_json(r public.attendance_records) RETURNS jsonb
LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT jsonb_build_object('id', r.id, 'store_id', r.store_id, 'employee_id', r.employee_id, 'date', r.work_date, 'assignment_id', r.assignment_id,
    'shift_name', r.shift_name, 'start', to_char(r.sched_start,'HH24:MI'), 'end', to_char(r.sched_end,'HH24:MI'),
    'check_in', r.check_in_at, 'check_out', r.check_out_at, 'in_source', r.in_source, 'out_source', r.out_source,
    'late_minutes', private.v1_att_late(r),
    'late', private.v1_att_late(r) > 10,
    'paid_minutes', private.v1_att_minutes(r),
    'ot_minutes', r.ot_minutes, 'ot_reason', r.ot_reason,
    'forgot_out', r.check_out_at IS NULL AND r.sched_end IS NOT NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end),
    'corrections', coalesce((SELECT jsonb_agg(jsonb_build_object('old_in',c.old_in,'old_out',c.old_out,'new_in',c.new_in,'new_out',c.new_out,
        'reason',c.reason,'by',c.corrected_by,'at',c.corrected_at) ORDER BY c.corrected_at)
        FROM public.attendance_corrections c WHERE c.record_id = r.id), '[]'::jsonb))
$$;

-- ───────────── day view: + leave ─────────────
CREATE OR REPLACE FUNCTION public.brewsip_attendance_day(_store uuid, _date date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên xem được chấm công' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object(
    'date', _date,
    'shifts', coalesce((SELECT jsonb_agg(jsonb_build_object('assignment_id',a.id,'employee_id',a.employee_id,'name',e.full_name,
        'shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI'),
        'started', now() >= private.v1_vn_ts(a.work_date, a.start_time),
        'ended', now() >= private.v1_vn_ts(a.work_date, a.end_time),
        'leave_reason', a.leave_reason,
        'record', (SELECT private.v1_att_json(r) FROM public.attendance_records r WHERE r.assignment_id=a.id))
        ORDER BY a.start_time, e.full_name)
      FROM public.schedule_assignments a JOIN public.employees e ON e.id=a.employee_id
      WHERE a.store_id=_store AND a.work_date=_date), '[]'::jsonb),
    'unscheduled', coalesce((SELECT jsonb_agg(private.v1_att_json(r) || jsonb_build_object('name', e.full_name) ORDER BY r.check_in_at)
      FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id
      WHERE r.store_id=_store AND r.work_date=_date AND r.assignment_id IS NULL), '[]'::jsonb),
    'employees', coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name) ORDER BY e.full_name)
      FROM public.employees e WHERE e.store_id=_store AND e.status='active'), '[]'::jsonb));
END $$;

-- ───────────── OT approval (Quản lý trở lên) ─────────────
CREATE FUNCTION public.brewsip_attendance_ot(_record uuid, _minutes int, _reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r public.attendance_records;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id=_record FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_sched_admin(r.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được duyệt tăng ca' USING ERRCODE='42501'; END IF;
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
END $$;

-- ───────────── approved leave for a scheduled shift (Quản lý trở lên); NULL reason clears ─────────────
CREATE FUNCTION public.brewsip_attendance_leave(_assignment uuid, _reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE a public.schedule_assignments;
BEGIN
  SELECT * INTO a FROM public.schedule_assignments WHERE id=_assignment FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_sched_admin(a.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được ghi nghỉ có phép' USING ERRCODE='42501'; END IF;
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
END $$;

-- ───────────── month summary from attendance (Quản lý trở lên) ─────────────
-- One row per active employee of the store (plus anyone with records there that month).
-- hours = paid minutes (clipped to shift) / 60; ot_hours = approved OT; late = check-in > 10 min
-- after start; absences = published shifts already over with no check-in and no approved leave;
-- leave days = distinct days with an approved-leave shift. Read-only: the manager saves it.
CREATE FUNCTION public.brewsip_timesheet_from_attendance(_store uuid, _month text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE d0 date; d1 date;
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên xem được bảng công' USING ERRCODE='42501'; END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD'); d1 := (d0 + interval '1 month')::date - 1;
  RETURN coalesce((
    WITH ppl AS (
      SELECT e.id FROM public.employees e WHERE e.store_id=_store AND e.status='active'
      UNION SELECT r.employee_id FROM public.attendance_records r WHERE r.store_id=_store AND r.work_date BETWEEN d0 AND d1
    ), rec AS (
      SELECT r.employee_id, sum(private.v1_att_minutes(r)) AS mins, sum(r.ot_minutes) AS ot,
        count(*) FILTER (WHERE private.v1_att_late(r) > 10) AS late_n,
        coalesce(sum(private.v1_att_late(r)) FILTER (WHERE private.v1_att_late(r) > 10), 0) AS late_m,
        count(*) FILTER (WHERE r.check_out_at IS NULL AND r.sched_end IS NOT NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end)) AS forgot,
        count(*) AS n
      FROM public.attendance_records r WHERE r.store_id=_store AND r.work_date BETWEEN d0 AND d1 AND r.check_in_at IS NOT NULL
      GROUP BY r.employee_id
    ), sch AS (
      SELECT a.employee_id,
        count(*) AS shifts,
        count(*) FILTER (WHERE a.leave_reason IS NULL AND now() >= private.v1_vn_ts(a.work_date, a.end_time)
          AND NOT EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL)) AS absent,
        count(DISTINCT a.work_date) FILTER (WHERE a.leave_reason IS NOT NULL) AS leave_days
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE a.store_id=_store AND a.work_date BETWEEN d0 AND d1
      GROUP BY a.employee_id
    )
    SELECT jsonb_agg(jsonb_build_object('employee_id', p.id, 'full_name', e.full_name,
        'hours', round(coalesce(rec.mins,0) / 60.0, 2), 'ot_hours', round(coalesce(rec.ot,0) / 60.0, 2),
        'late_count', coalesce(rec.late_n,0), 'late_minutes', coalesce(rec.late_m,0),
        'unexcused_absences', coalesce(sch.absent,0), 'approved_leave_days', coalesce(sch.leave_days,0),
        'forgot_out', coalesce(rec.forgot,0), 'records', coalesce(rec.n,0), 'shifts', coalesce(sch.shifts,0))
      ORDER BY e.full_name)
    FROM ppl p JOIN public.employees e ON e.id=p.id
    LEFT JOIN rec ON rec.employee_id=p.id LEFT JOIN sch ON sch.employee_id=p.id
  ), '[]'::jsonb);
END $$;

-- ───────────── only on-shift people tick checklist items ─────────────
CREATE FUNCTION private.v1_on_shift(_store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id AND e.user_id=auth.uid()
    WHERE r.store_id=_store AND r.work_date BETWEEN private.v1_now_vn()::date - 1 AND private.v1_now_vn()::date
      AND r.check_in_at IS NOT NULL AND r.check_in_at <= now() + interval '5 minutes'
      AND ((r.check_out_at IS NULL AND (r.sched_end IS NULL OR now() <= private.v1_vn_ts(r.work_date, r.sched_end) + interval '60 minutes')
            AND r.check_in_at > now() - interval '16 hours')
           OR r.check_out_at > now() - interval '30 minutes'))
$$;
CREATE FUNCTION private.v1_checklist_on_shift_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF auth.uid() IS NULL OR private.v1_sched_admin(NEW.store_id) THEN RETURN NEW; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.kiosk_devices k WHERE k.store_id=NEW.store_id AND k.revoked_at IS NULL) THEN RETURN NEW; END IF;
  IF NOT private.v1_on_shift(NEW.store_id) THEN
    RAISE EXCEPTION 'Bạn cần quét QR ở quầy và bấm Vào ca trước khi tick checklist.' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER v1_on_shift BEFORE INSERT OR UPDATE ON public.checklist_item_responses
  FOR EACH ROW EXECUTE FUNCTION private.v1_checklist_on_shift_guard();

-- Whether the caller is on shift at a store (Chấm công/Checklist pages show a hint).
CREATE FUNCTION public.brewsip_on_shift(_store uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT jsonb_build_object('on_shift', private.v1_on_shift(_store),
    'required', NOT private.v1_sched_admin(_store) AND EXISTS (SELECT 1 FROM public.kiosk_devices k WHERE k.store_id=_store AND k.revoked_at IS NULL))
  WHERE private.is_active_user()
$$;

CREATE OR REPLACE FUNCTION public.brewsip_schedule_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 18 $$;

REVOKE ALL ON FUNCTION private.v1_on_shift(uuid), private.v1_checklist_on_shift_guard() FROM PUBLIC, anon, authenticated, service_role;
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['brewsip_attendance_ot(uuid,int,text)','brewsip_attendance_leave(uuid,text)',
    'brewsip_timesheet_from_attendance(uuid,text)','brewsip_on_shift(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $$;
