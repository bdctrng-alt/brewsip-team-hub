-- 47 — Staff write why they worked past the shift; the manager sees it when deciding overtime.
-- Owner 2026-12-20: "Lý do duyệt tăng ca nên để nhân viên giải thích tại sao check out muộn".
-- Adds attendance_records.ot_note / ot_note_at, RPC brewsip_attendance_ot_note, and ot_note in v1_att_json.
-- Pay is unchanged: only the manager's "Duyệt tăng ca" (ot_reason) decides overtime.
BEGIN;

ALTER TABLE public.attendance_records
  ADD COLUMN IF NOT EXISTS ot_note text,
  ADD COLUMN IF NOT EXISTS ot_note_at timestamptz;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_ot_note(_record uuid, _note text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r public.attendance_records; n text := btrim(coalesce(_note, ''));
BEGIN
  IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản không hoạt động' USING ERRCODE = '42501'; END IF;
  SELECT a.* INTO r FROM public.attendance_records a JOIN public.employees e ON e.id = a.employee_id
   WHERE a.id = _record AND e.user_id = auth.uid() FOR UPDATE OF a;
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ người chấm công mới ghi được lý do' USING ERRCODE = '42501'; END IF;
  IF r.check_in_at IS NULL OR r.check_out_at IS NULL THEN RAISE EXCEPTION 'Ra ca xong mới ghi được lý do'; END IF;
  IF r.ot_reason IS NOT NULL THEN RAISE EXCEPTION 'Quản lý đã duyệt tăng ca ca này, không sửa lý do được nữa'; END IF;
  IF r.work_date < (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date - 31 THEN RAISE EXCEPTION 'Chỉ ghi lý do cho ca trong 31 ngày gần đây'; END IF;
  IF length(n) = 0 THEN RAISE EXCEPTION 'Cần ghi lý do'; END IF;
  IF length(n) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
  UPDATE public.attendance_records SET ot_note = n, ot_note_at = now() WHERE id = r.id;
END $$;
REVOKE ALL ON FUNCTION public.brewsip_attendance_ot_note(uuid, text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_attendance_ot_note(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION private.v1_att_json(r attendance_records)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT jsonb_build_object('id', r.id, 'store_id', r.store_id, 'employee_id', r.employee_id, 'date', r.work_date, 'assignment_id', r.assignment_id,
    'shift_name', r.shift_name, 'start', to_char(r.sched_start,'HH24:MI'), 'end', to_char(r.sched_end,'HH24:MI'),
    'check_in', r.check_in_at, 'check_out', r.check_out_at, 'in_source', r.in_source, 'out_source', r.out_source,
    'auto_in', r.in_source = 'qr' AND r.in_device IS NULL AND r.check_in_at IS NOT NULL,
    'auto_out', r.out_source = 'qr' AND r.out_device IS NULL AND r.check_out_at IS NOT NULL,
    'late_minutes', private.v1_att_late(r),
    'late', private.v1_att_late(r) > 10,
    'late_status', r.late_status, 'late_reason', r.late_reason, 'late_at', r.late_at,
    'late_by_name', CASE WHEN r.late_by IS NULL THEN NULL ELSE private.v1_person_label(r.late_by) END,
    'late_violation_id', r.late_violation_id,
    'paid_minutes', private.v1_att_minutes(r),
    'ot_minutes', private.v1_att_ot(r), 'ot_auto', r.ot_reason IS NULL AND private.v1_att_ot(r) > 0, 'ot_reason', r.ot_reason,
    'ot_note', r.ot_note, 'ot_note_at', r.ot_note_at,
    'forgot_out', r.check_out_at IS NULL AND r.sched_end IS NOT NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end),
    'corrections', coalesce((SELECT jsonb_agg(jsonb_build_object('old_in',c.old_in,'old_out',c.old_out,'new_in',c.new_in,'new_out',c.new_out,
        'reason',c.reason,'by',c.corrected_by,'at',c.corrected_at) ORDER BY c.corrected_at)
        FROM public.attendance_corrections c WHERE c.record_id = r.id), '[]'::jsonb))
$function$;

COMMIT;
