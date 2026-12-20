-- 41: xin nghỉ ca / đổi ca (Owner 2026-12-20: "Nhân viên tạo yêu cầu xin nghỉ ca, đổi ca, khi đổi ca thì chọn nhân viên
-- khác làm hộ, nhân viên khác xác nhận và cấp quản lý trở lên xác nhận").
-- Owner 2026-12-20: "2 người đổi ca cho nhau và trường hợp nhờ làm hộ ca, trước 2 tiếng".
-- A person asks about one of their own published shifts, at least 2 hours before it starts, with no check-in:
--   leave: Quản lý trở lên approves → the shift becomes "Nghỉ có phép" (leave_reason "Xin nghỉ: …").
--   cover: nhờ làm hộ: a colleague of the same store who is free then accepts → Quản lý trở lên approves → the shift
--          moves to the colleague (they check in and are paid for it).
--   swap:  đổi ca cho nhau: they also pick one of the colleague's shifts (same 2-hour rule); colleague accepts →
--          approved → the two shifts change hands.
-- Colleague declines / manager rejects → schedule unchanged. The requester can cancel until it is decided.
-- No self-approval except the Owner. Table is read and written only through these SECURITY DEFINER functions.
-- Rollback: 41-shift-requests.rollback.draft.sql.

CREATE TABLE public.shift_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  assignment_id uuid REFERENCES public.schedule_assignments(id) ON DELETE SET NULL,
  work_date date NOT NULL,
  shift_name text NOT NULL,
  start_time time NOT NULL,
  end_time time NOT NULL,
  kind text NOT NULL CHECK (kind IN ('leave','cover','swap')),
  requester_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  cover_id uuid REFERENCES public.employees(id) ON DELETE RESTRICT,
  -- swap only: the colleague's shift given back to the requester
  cover_assignment_id uuid REFERENCES public.schedule_assignments(id) ON DELETE SET NULL,
  cover_date date, cover_shift_name text, cover_start time, cover_end time,
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 500),
  status text NOT NULL CHECK (status IN ('waiting_cover','pending','approved','rejected','declined','cancelled')),
  cover_answered_at timestamptz,
  decided_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  decided_at timestamptz,
  decision_note text CHECK (decision_note IS NULL OR length(decision_note) <= 500),
  created_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((kind = 'leave') = (cover_id IS NULL)),
  CHECK ((kind = 'swap') = (cover_date IS NOT NULL)),
  CHECK (cover_id IS NULL OR cover_id <> requester_id)
);
CREATE UNIQUE INDEX shift_requests_one_open ON public.shift_requests(assignment_id) WHERE status IN ('waiting_cover','pending');
CREATE INDEX shift_requests_cover_open ON public.shift_requests(cover_assignment_id) WHERE status IN ('waiting_cover','pending');
CREATE INDEX shift_requests_store_status ON public.shift_requests(store_id, status, work_date);
ALTER TABLE public.shift_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.shift_requests FROM PUBLIC, anon, authenticated;

-- Lead time before the shift start for sending a request (Owner 2026-12-20: 2 hours).
CREATE OR REPLACE FUNCTION private.v1_req_lead()
 RETURNS interval LANGUAGE sql IMMUTABLE SET search_path TO ''
AS $function$ SELECT interval '2 hours' $function$;

CREATE OR REPLACE FUNCTION private.v1_req_json(q public.shift_requests)
 RETURNS jsonb LANGUAGE sql STABLE SET search_path TO ''
AS $function$
  SELECT jsonb_build_object('id', q.id, 'store_id', q.store_id, 'assignment_id', q.assignment_id, 'kind', q.kind,
    'date', q.work_date, 'shift_name', q.shift_name, 'start', to_char(q.start_time,'HH24:MI'), 'end', to_char(q.end_time,'HH24:MI'),
    'requester_id', q.requester_id, 'requester_name', (SELECT full_name FROM public.employees WHERE id=q.requester_id),
    'cover_id', q.cover_id, 'cover_name', (SELECT full_name FROM public.employees WHERE id=q.cover_id),
    'cover_date', q.cover_date, 'cover_shift_name', q.cover_shift_name,
    'cover_start', to_char(q.cover_start,'HH24:MI'), 'cover_end', to_char(q.cover_end,'HH24:MI'),
    'reason', q.reason, 'status', q.status, 'cover_answered_at', q.cover_answered_at,
    'decided_by_name', CASE WHEN q.decided_by IS NULL THEN NULL ELSE private.v1_person_label(q.decided_by) END,
    'decided_at', q.decided_at, 'decision_note', q.decision_note, 'created_at', q.created_at)
$function$;

-- Can _employee take a shift of _date _start–_end (no overlapping shift that day at any store)?
CREATE OR REPLACE FUNCTION private.v1_req_free(_employee uuid, _date date, _start time, _end time, _skip uuid)
 RETURNS boolean LANGUAGE sql STABLE SET search_path TO ''
AS $function$
  SELECT NOT EXISTS (SELECT 1 FROM public.schedule_assignments x
    WHERE x.employee_id=_employee AND x.work_date=_date AND x.id IS DISTINCT FROM _skip
      AND x.start_time < _end AND _start < x.end_time)
$function$;

-- An open request blocks both shifts it names.
CREATE OR REPLACE FUNCTION private.v1_req_busy(_assignment uuid)
 RETURNS boolean LANGUAGE sql STABLE SET search_path TO ''
AS $function$
  SELECT EXISTS (SELECT 1 FROM public.shift_requests x WHERE x.status IN ('waiting_cover','pending')
    AND (x.assignment_id=_assignment OR x.cover_assignment_id=_assignment))
$function$;

-- Is this a shift its owner may still hand over (published, ≥ lead time before start, no check-in, not on leave)?
CREATE OR REPLACE FUNCTION private.v1_req_check(a public.schedule_assignments, _who text)
 RETURNS void LANGUAGE plpgsql STABLE SET search_path TO ''
AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.schedule_weeks w WHERE w.id=a.week_id AND w.status='published') THEN
    RAISE EXCEPTION 'Lịch tuần có % chưa công bố', _who;
  END IF;
  IF now() >= private.v1_vn_ts(a.work_date, a.start_time) - private.v1_req_lead() THEN
    RAISE EXCEPTION '% bắt đầu chưa tới 2 tiếng nữa (hoặc đã qua), không gửi yêu cầu được. Báo trực tiếp Quản lý.', _who;
  END IF;
  IF a.leave_reason IS NOT NULL THEN RAISE EXCEPTION '% đã được ghi nghỉ có phép', _who; END IF;
  IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id) THEN RAISE EXCEPTION '% đã có chấm công', _who; END IF;
  IF private.v1_req_busy(a.id) THEN RAISE EXCEPTION '% đang có yêu cầu khác chờ xử lý', _who; END IF;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_shift_request_create(_assignment uuid, _kind text, _cover uuid, _reason text,
  _cover_assignment uuid DEFAULT NULL)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE a public.schedule_assignments; b public.schedule_assignments; me public.employees; c public.employees; q public.shift_requests;
BEGIN
  IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản không hoạt động' USING ERRCODE='42501'; END IF;
  IF _kind NOT IN ('leave','cover','swap') THEN RAISE EXCEPTION 'Loại yêu cầu không hợp lệ'; END IF;
  IF length(btrim(coalesce(_reason,''))) = 0 THEN RAISE EXCEPTION 'Cần ghi lý do'; END IF;
  IF length(_reason) > 500 THEN RAISE EXCEPTION 'Lý do dài quá 500 ký tự'; END IF;
  SELECT * INTO a FROM public.schedule_assignments WHERE id=_assignment FOR UPDATE;
  SELECT * INTO me FROM public.employees WHERE id=a.employee_id AND user_id=auth.uid();
  IF a.id IS NULL OR me.id IS NULL THEN RAISE EXCEPTION 'Chỉ gửi được yêu cầu cho ca của chính bạn' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_req_check(a, 'Ca của bạn');
  IF _kind IN ('cover','swap') THEN
    SELECT * INTO c FROM public.employees WHERE id=_cover;
    IF c.id IS NULL OR c.id = me.id OR NOT private.v1_works_at(c.id, a.store_id) THEN
      RAISE EXCEPTION 'Người làm hộ / đổi ca phải là nhân viên đang làm ở cửa hàng này';
    END IF;
    IF c.user_id IS NULL THEN RAISE EXCEPTION '% chưa có tài khoản để xác nhận', c.full_name; END IF;
  ELSE
    _cover := NULL;
  END IF;
  IF _kind = 'swap' THEN
    SELECT * INTO b FROM public.schedule_assignments WHERE id=_cover_assignment FOR UPDATE;
    IF b.id IS NULL OR b.employee_id <> c.id OR b.store_id <> a.store_id THEN
      RAISE EXCEPTION 'Chọn một ca của % ở cửa hàng này để đổi', c.full_name;
    END IF;
    PERFORM private.v1_req_check(b, 'Ca của ' || c.full_name);
    IF b.work_date = a.work_date AND b.shift_type_id = a.shift_type_id THEN RAISE EXCEPTION 'Hai ca giống nhau, không cần đổi'; END IF;
    IF NOT private.v1_req_free(c.id, a.work_date, a.start_time, a.end_time, b.id) THEN
      RAISE EXCEPTION '% đã có ca trùng giờ với ca của bạn', c.full_name;
    END IF;
    IF NOT private.v1_req_free(me.id, b.work_date, b.start_time, b.end_time, a.id) THEN
      RAISE EXCEPTION 'Bạn đã có ca trùng giờ với ca của %', c.full_name;
    END IF;
  ELSIF _kind = 'cover' THEN
    IF NOT private.v1_req_free(c.id, a.work_date, a.start_time, a.end_time, NULL) THEN
      RAISE EXCEPTION '% đã có ca trùng giờ hôm đó', c.full_name;
    END IF;
  END IF;
  INSERT INTO public.shift_requests(store_id, assignment_id, work_date, shift_name, start_time, end_time, kind, requester_id,
    cover_id, cover_assignment_id, cover_date, cover_shift_name, cover_start, cover_end, reason, status, created_by)
  VALUES (a.store_id, a.id, a.work_date, a.shift_name, a.start_time, a.end_time, _kind, me.id, _cover,
    b.id, b.work_date, b.shift_name, b.start_time, b.end_time, btrim(_reason),
    CASE WHEN _kind='leave' THEN 'pending' ELSE 'waiting_cover' END, auth.uid())
  RETURNING * INTO q;
  RETURN private.v1_req_json(q);
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_shift_request_answer(_id uuid, _accept boolean)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE q public.shift_requests;
BEGIN
  SELECT * INTO q FROM public.shift_requests WHERE id=_id FOR UPDATE;
  IF q.id IS NULL OR NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=q.cover_id AND e.user_id=auth.uid())
     OR NOT private.is_active_user() THEN
    RAISE EXCEPTION 'Chỉ người được nhờ làm hộ mới trả lời được' USING ERRCODE='42501';
  END IF;
  IF q.status <> 'waiting_cover' THEN RAISE EXCEPTION 'Yêu cầu này không còn chờ bạn trả lời'; END IF;
  IF _accept AND NOT private.v1_req_free(q.cover_id, q.work_date, q.start_time, q.end_time, q.cover_assignment_id) THEN
    RAISE EXCEPTION 'Bạn đã có ca trùng giờ hôm đó';
  END IF;
  UPDATE public.shift_requests SET status = CASE WHEN _accept THEN 'pending' ELSE 'declined' END,
    cover_answered_at=now(), updated_at=now()
  WHERE id=q.id RETURNING * INTO q;
  RETURN private.v1_req_json(q);
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_shift_request_cancel(_id uuid)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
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

CREATE OR REPLACE FUNCTION public.brewsip_shift_request_decide(_id uuid, _approve boolean, _note text DEFAULT '')
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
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
      -- Park the requester's shift on the colleague first; the unique (person, day, shift type) key cannot clash
      -- because same day + same type swaps are refused at creation.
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

-- Everything the Xin nghỉ / đổi ca tab needs for one store.
CREATE OR REPLACE FUNCTION public.brewsip_shift_requests(_store uuid)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE me uuid := private.v1_my_employee(_store); adm boolean := private.v1_sched_admin(_store);
BEGIN
  IF me IS NULL AND NOT adm THEN RAISE EXCEPTION 'Bạn không thuộc cửa hàng này' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object(
    'can_decide', adm,
    'my_employee_id', me,
    'lead_hours', extract(epoch FROM private.v1_req_lead()) / 3600,
    'my_shifts', coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'date',a.work_date,'shift_name',a.shift_name,
        'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI')) ORDER BY a.work_date, a.start_time)
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE me IS NOT NULL AND a.employee_id=me AND a.store_id=_store AND a.leave_reason IS NULL
        AND a.work_date BETWEEN private.v1_now_vn()::date AND private.v1_now_vn()::date + 21
        AND now() < private.v1_vn_ts(a.work_date, a.start_time) - private.v1_req_lead()
        AND NOT EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id)
        AND NOT private.v1_req_busy(a.id)), '[]'::jsonb),
    -- colleagues' shifts that could be swapped (same rules), for the "Đổi ca cho nhau" form
    'swap_shifts', coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'employee_id',a.employee_id,'date',a.work_date,'shift_name',a.shift_name,
        'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI')) ORDER BY a.work_date, a.start_time)
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE me IS NOT NULL AND a.employee_id<>me AND a.store_id=_store AND a.leave_reason IS NULL
        AND a.work_date BETWEEN private.v1_now_vn()::date AND private.v1_now_vn()::date + 21
        AND now() < private.v1_vn_ts(a.work_date, a.start_time) - private.v1_req_lead()
        AND NOT EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id)
        AND NOT private.v1_req_busy(a.id)), '[]'::jsonb),
    'colleagues', coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name) ORDER BY e.full_name)
      FROM public.employees e WHERE me IS NOT NULL AND e.id<>me AND e.user_id IS NOT NULL AND private.v1_works_at(e.id, _store)), '[]'::jsonb),
    'mine', coalesce((SELECT jsonb_agg(private.v1_req_json(q) ORDER BY q.created_at DESC)
      FROM public.shift_requests q WHERE q.store_id=_store AND q.requester_id=me
        AND (q.status IN ('waiting_cover','pending') OR q.updated_at > now() - interval '30 days')), '[]'::jsonb),
    'to_cover', coalesce((SELECT jsonb_agg(private.v1_req_json(q) ORDER BY q.work_date, q.start_time)
      FROM public.shift_requests q WHERE q.store_id=_store AND q.cover_id=me AND q.status='waiting_cover'), '[]'::jsonb),
    'to_decide', coalesce((SELECT jsonb_agg(private.v1_req_json(q) ORDER BY q.work_date, q.start_time)
      FROM public.shift_requests q WHERE adm AND q.store_id=_store AND q.status IN ('waiting_cover','pending')), '[]'::jsonb),
    'recent', coalesce((SELECT jsonb_agg(private.v1_req_json(q) ORDER BY q.updated_at DESC)
      FROM (SELECT * FROM public.shift_requests q WHERE adm AND q.store_id=_store AND q.status NOT IN ('waiting_cover','pending')
            ORDER BY q.updated_at DESC LIMIT 30) q), '[]'::jsonb));
END $function$;

REVOKE ALL ON FUNCTION public.brewsip_shift_request_create(uuid, text, uuid, text, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.brewsip_shift_request_answer(uuid, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.brewsip_shift_request_cancel(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.brewsip_shift_request_decide(uuid, boolean, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.brewsip_shift_requests(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_shift_request_create(uuid, text, uuid, text, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_shift_request_answer(uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_shift_request_cancel(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_shift_request_decide(uuid, boolean, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_shift_requests(uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_req_lead() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_req_json(public.shift_requests) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_req_free(uuid, date, time, time, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_req_busy(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_req_check(public.schedule_assignments, text) FROM PUBLIC;
