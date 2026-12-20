-- Rollback of 47: back to the SQL 45 v1_att_json (hash 31f8a61f), drop the RPC and the two columns.
BEGIN;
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
    'forgot_out', r.check_out_at IS NULL AND r.sched_end IS NOT NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end),
    'corrections', coalesce((SELECT jsonb_agg(jsonb_build_object('old_in',c.old_in,'old_out',c.old_out,'new_in',c.new_in,'new_out',c.new_out,
        'reason',c.reason,'by',c.corrected_by,'at',c.corrected_at) ORDER BY c.corrected_at)
        FROM public.attendance_corrections c WHERE c.record_id = r.id), '[]'::jsonb))
$function$;
DROP FUNCTION IF EXISTS public.brewsip_attendance_ot_note(uuid, text);
ALTER TABLE public.attendance_records DROP COLUMN IF EXISTS ot_note_at, DROP COLUMN IF EXISTS ot_note;
COMMIT;
