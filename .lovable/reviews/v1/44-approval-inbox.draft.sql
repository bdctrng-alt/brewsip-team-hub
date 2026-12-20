-- 44: "Cần duyệt" box on Tổng quan (Owner 2026-12-20 "Tất cả các yêu cầu cần quản lý trở lên duyệt hiện ở trang tổng quan").
-- Read-only. For each store the caller can open, counts what is waiting for THIS person's decision, using the same
-- rules as the decide functions (no self-approval except Owner):
--   violation     biên bản Chờ duyệt                  Owner / Quản lý / OP được ủy quyền; not own report
--   shift_request xin nghỉ / làm hộ / đổi ca (pending)   v1_sched_admin; not a request with own name
--   attendance    chấm công cần xử lý, 31 ngày qua       v1_sched_admin (same list as "Cần xử lý" on Chấm công)
--   advance       ứng lương                             v1_pay_approver; not own
--   payroll       bảng lương đã gửi                      v1_pay_approver; not prepared by self
--   bonus_sheet   bảng thưởng tháng đã gửi               v1_can_approve; not prepared by self
--   kpi_target    mục tiêu doanh thu chờ duyệt           v1_can_approve; not set by self
--   kpi_split     chia thưởng doanh thu đã gửi            v1_can_approve; not split by self
--   raise         đề xuất tăng lương                     v1_can_decide_raise; not proposed by self
--   training      bài đào tạo chờ duyệt                  v1_can_approve (chain-wide = Owner); not submitted by self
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
           AND r.check_in_at IS NOT NULL
           AND (
             (r.assignment_id IS NOT NULL AND coalesce((x.j->>'late')::boolean, false) AND r.late_status IS NULL)
             OR (r.assignment_id IS NOT NULL AND coalesce((x.j->>'forgot_out')::boolean, false))
             OR (r.assignment_id IS NULL AND r.check_out_at IS NULL AND r.work_date < (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date)
             OR (r.assignment_id IS NOT NULL AND r.check_out_at IS NOT NULL AND r.ot_reason IS NULL
                 AND round(extract(epoch FROM (r.check_out_at - r.check_in_at)) / 60)
                     - coalesce((x.j->>'paid_minutes')::numeric, 0) - coalesce((x.j->>'ot_minutes')::numeric, 0) > 10)
           )
        UNION ALL
        SELECT 1 FROM public.schedule_assignments a
         JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published'
         WHERE a.store_id = s.id AND a.leave_reason IS NULL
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
  -- Chain-wide training materials (no store): Owner only.
  IF own THEN
    SELECT count(*) INTO n FROM public.training_materials m WHERE m.store_id IS NULL AND m.status = 'review';
    IF n > 0 THEN out := out || jsonb_build_object('kind','training','store_id',NULL,'store_name','Mọi cửa hàng','count',n); END IF;
  END IF;
  RETURN jsonb_build_object('items', out);
END $function$;

REVOKE ALL ON FUNCTION public.brewsip_approval_inbox() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_approval_inbox() TO authenticated;
