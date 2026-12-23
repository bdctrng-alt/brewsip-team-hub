-- Undo 58: back to the function bodies of 57 and before.
BEGIN;
DROP FUNCTION IF EXISTS public.brewsip_store_overview(text);
CREATE OR REPLACE FUNCTION private.v1_vn_ts(_d date, _t time without time zone)
 RETURNS timestamp with time zone
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  SELECT (_d + _t) AT TIME ZONE 'Asia/Ho_Chi_Minh'
$function$;

CREATE OR REPLACE FUNCTION private.v1_now_vn()
 RETURNS timestamp without time zone
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT now() AT TIME ZONE 'Asia/Ho_Chi_Minh'
$function$;

CREATE OR REPLACE FUNCTION private.v1_ot_auto_max()
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ SELECT 10 $function$;

CREATE OR REPLACE FUNCTION private.v1_att_late(r attendance_records)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE WHEN r.check_in_at IS NULL OR r.sched_start IS NULL THEN 0
    ELSE greatest(0, floor(extract(epoch FROM r.check_in_at - private.v1_vn_ts(r.work_date, r.sched_start)) / 60)::int) END
$function$;

CREATE OR REPLACE FUNCTION private.v1_att_early_at(o attendance_records, t timestamp with time zone)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE WHEN o.assignment_id IS NULL OR o.sched_end IS NULL OR o.check_in_at IS NULL OR t IS NULL THEN 0
    ELSE greatest(0, round(extract(epoch FROM private.v1_vn_ts(o.work_date, o.sched_end) - greatest(t, o.check_in_at)) / 60)::int) END
$function$;

CREATE OR REPLACE FUNCTION private.v1_att_early(r attendance_records)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE WHEN r.check_out_at IS NULL THEN 0 ELSE private.v1_att_early_at(r, r.check_out_at) END
$function$;

CREATE OR REPLACE FUNCTION private.v1_att_pending(r attendance_records)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT r.check_in_at IS NOT NULL AND CASE
    WHEN r.sched_start IS NOT NULL THEN r.check_out_at IS NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end)
    WHEN r.check_out_at IS NULL THEN r.work_date < private.v1_now_vn()::date
    ELSE r.pay_by IS NULL END
$function$;

CREATE OR REPLACE FUNCTION private.v1_att_pay_status(r attendance_records)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE WHEN private.v1_att_pending(r) THEN 'pending'
    WHEN r.sched_start IS NULL AND r.check_out_at IS NOT NULL THEN CASE WHEN r.pay_minutes > 0 THEN 'approved' ELSE 'refused' END END
$function$;

CREATE OR REPLACE FUNCTION private.v1_att_minutes(r attendance_records)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE
    -- 54: no Ra ca = nothing to pay yet (a manager confirms the time first).
    WHEN r.check_in_at IS NULL OR r.check_out_at IS NULL THEN 0
    -- 54: off-schedule = only the minutes a manager approved, never more than was worked.
    WHEN r.sched_start IS NULL THEN
      CASE WHEN r.pay_by IS NULL THEN 0
           ELSE least(coalesce(r.pay_minutes, 0), floor(extract(epoch FROM r.check_out_at - r.check_in_at) / 60)::int) END
    ELSE greatest(0, floor(extract(epoch FROM
      least(r.check_out_at, private.v1_vn_ts(r.work_date, r.sched_end))
      - greatest(r.check_in_at, private.v1_vn_ts(r.work_date, r.sched_start))) / 60)::int)
  END
$function$;

CREATE OR REPLACE FUNCTION private.v1_att_ot(r attendance_records)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE
    WHEN r.assignment_id IS NOT NULL AND r.ot_reason IS NOT NULL THEN coalesce(r.ot_minutes, 0)
    WHEN r.assignment_id IS NULL OR r.sched_start IS NULL OR r.check_in_at IS NULL OR r.check_out_at IS NULL THEN 0
    ELSE (SELECT CASE WHEN x.extra BETWEEN 1 AND private.v1_ot_auto_max() THEN x.extra ELSE 0 END
          FROM (SELECT floor(extract(epoch FROM r.check_out_at - r.check_in_at) / 60)::int - private.v1_att_minutes(r) AS extra) x)
  END
$function$;

CREATE OR REPLACE FUNCTION private.is_active_user()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid() AND is_active = true
  ) AND NOT EXISTS (
    -- 55: a login locked on resignation stops at once, not when its session expires.
    SELECT 1 FROM auth.users u WHERE u.id = auth.uid() AND u.banned_until > now()
  );
$function$;

CREATE OR REPLACE FUNCTION private.is_owner()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT private.is_active_user()
     AND EXISTS (
       SELECT 1 FROM public.user_roles
       WHERE user_id = auth.uid() AND role = 'owner'
     );
$function$;

CREATE OR REPLACE FUNCTION private.v1_is_self(_employee uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- True when a non-Owner looks at their own employee record.
  SELECT NOT private.is_owner() AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee AND e.user_id=auth.uid())
$function$;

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
    'early_minutes', private.v1_att_early(r),
    'early', private.v1_att_early(r) > private.v1_ot_auto_max(),
    'early_note', r.early_note, 'early_note_at', r.early_note_at,
    'early_status', r.early_status, 'early_reason', r.early_reason, 'early_at', r.early_at,
    'early_by_name', CASE WHEN r.early_by IS NULL THEN NULL ELSE private.v1_person_label(r.early_by) END,
    'early_violation_id', r.early_violation_id,
    'paid_minutes', private.v1_att_minutes(r), 'pay_status', private.v1_att_pay_status(r), 'pay_note', r.pay_note, 'pay_by_name', CASE WHEN r.pay_by IS NULL THEN NULL ELSE private.v1_person_label(r.pay_by) END, 'self', private.v1_is_self(r.employee_id),
    'ot_minutes', private.v1_att_ot(r), 'ot_auto', r.ot_reason IS NULL AND private.v1_att_ot(r) > 0, 'ot_reason', r.ot_reason,
    'ot_note', r.ot_note, 'ot_note_at', r.ot_note_at,
    'forgot_out', r.check_out_at IS NULL AND r.sched_end IS NOT NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end),
    'corrections', coalesce((SELECT jsonb_agg(jsonb_build_object('old_in',c.old_in,'old_out',c.old_out,'new_in',c.new_in,'new_out',c.new_out,
        'reason',c.reason,'by',c.corrected_by,'at',c.corrected_at) ORDER BY c.corrected_at)
        FROM public.attendance_corrections c WHERE c.record_id = r.id), '[]'::jsonb))
$function$;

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
       WHERE v.store_id = s.id AND v.status = 'pending' AND (own OR (v.reported_by IS DISTINCT FROM uid AND NOT private.is_own_employee(v.employee_id)));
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
NOTIFY pgrst, 'reload schema';
COMMIT;
