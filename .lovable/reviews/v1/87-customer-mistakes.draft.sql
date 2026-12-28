-- 87: "Lỗi với khách" (Owner 2026-12-28: a cup without its topping, a low rating from a customer. "Ai tự giác thì ta sẽ không trừ điểm, nhưng mà bị
-- phát hiện hoặc bị feedback thì tao muốn là sẽ trừ điểm", and "Bạn nào làm sai thì bạn ý sẽ mất … thưởng 50.000").
-- * One list of mistakes per store: who, day, Sáng / Chiều / Tối, what, and how it came out: 'self' (own report), 'manager' (found), 'customer' (complaint
--   or low rating).
-- * 'self': the shift bonus always stays. The first 2 of a person in a month (all stores) cost nothing; from the 3rd each is a violation of 3 points
--   (Owner agreed 2026-12-28 after the simulation), filed in the name of the Owner like "Không đăng ký ca đúng hạn" (77). Rule off or month closed = free.
-- * 'manager' / 'customer': a violation with the points of the store's rule marked violation_rules.customer_fault (5 and 10, changed in Vi phạm →
--   Danh sách lỗi). Quản lý / Operating Partner / Owner: already approved, through the same door as "Đi muộn không phép" (37) and "Tự ý bỏ ca" (84).
--   Trưởng ca: waits for approval like any report.
-- * Shift bonus: only the person at fault loses it, and only for the shift of the mistake (any other violation still counts for the whole day).
--   It follows the violation: rejected, cancelled after an explanation or removed here = the bonus is back.
-- Run after 85 (needs its v1_bonus_compute). No existing data is changed; the app before this keeps working.
-- Rollback: 87-customer-mistakes.rollback.draft.sql
BEGIN;
ALTER TABLE public.violation_rules ADD COLUMN customer_fault text CHECK (customer_fault IN ('self','manager','customer'));

CREATE TABLE public.customer_mistakes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id),
  employee_id uuid NOT NULL REFERENCES public.employees(id),
  work_date date NOT NULL,
  slot text NOT NULL CHECK (slot IN ('morning','afternoon','evening')),
  kind text NOT NULL CHECK (kind IN ('missing','wrong','quality','service','other')),
  found_by text NOT NULL CHECK (found_by IN ('self','manager','customer')),
  note text NOT NULL DEFAULT '' CHECK (length(note) <= 1000),
  violation_id uuid UNIQUE REFERENCES public.violation_records(id),
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  removed_by uuid,
  removed_at timestamptz,
  CHECK (found_by = 'self' OR violation_id IS NOT NULL)
);
CREATE INDEX customer_mistakes_day ON public.customer_mistakes(store_id, work_date);
CREATE INDEX customer_mistakes_person ON public.customer_mistakes(employee_id, work_date);
-- Read and written only by the functions below.
ALTER TABLE public.customer_mistakes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.customer_mistakes FROM PUBLIC, anon, authenticated;

CREATE FUNCTION private.v1_mistake_rule(_store uuid, _found_by text) RETURNS public.violation_rules LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT v FROM public.violation_rules v WHERE v.active AND v.customer_fault = _found_by AND (v.store_id = _store OR v.store_id IS NULL)
  ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1 $$;

-- How many own reports a month cost nothing.
CREATE FUNCTION private.v1_mistake_free() RETURNS int LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$ SELECT 2 $$;
-- Mistakes of one person in a month, all stores: own reports, and those found by a manager or a customer.
CREATE FUNCTION private.v1_mistakes_month(_employee uuid, _month text) RETURNS TABLE(self int, found int) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT (count(*) FILTER (WHERE m.found_by = 'self'))::int, (count(*) FILTER (WHERE m.found_by <> 'self' AND v.status = 'approved'))::int
  FROM public.customer_mistakes m LEFT JOIN public.violation_records v ON v.id = m.violation_id
  WHERE m.employee_id = _employee AND m.removed_at IS NULL AND to_char(m.work_date, 'YYYY-MM') = _month $$;

-- Does this violation cost its person the bonus of this shift? An own report: never. Another mistake with a customer: only its own shift. Everything else: every shift of that day.
CREATE FUNCTION private.v1_violation_hits_run(_violation uuid, _run uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT NOT EXISTS (SELECT 1 FROM public.customer_mistakes m JOIN public.checklist_shift_runs r ON r.id = _run
    WHERE m.violation_id = _violation AND (m.found_by = 'self' OR m.store_id <> r.store_id OR m.slot <> coalesce(
      (SELECT c.origin_slot FROM public.checklist_tasks c WHERE c.run_id = r.id LIMIT 1), private.v1_cl_slot_of(NULL, r.kind, r.shift), m.slot))) $$;

CREATE FUNCTION public.brewsip_customer_mistake_save(_store uuid, _employee uuid, _date date, _slot text, _kind text, _found_by text, _note text DEFAULT '')
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE today date := private.v1_now_vn()::date; mine boolean := private.v1_is_self(_employee); chief boolean; lead boolean; rule public.violation_rules;
  e public.employees; vid uuid; mid uuid; why text := btrim(coalesce(_note,''));
  me uuid := auth.uid(); claims text := current_setting('request.jwt.claims', true); own uuid; what text;
BEGIN
  chief := private.v1_kpi_can(_store, ARRAY['manager']::public.app_role[]);
  lead := private.v1_kpi_can(_store, ARRAY['manager','shift_leader']::public.app_role[]);
  IF NOT (lead OR (mine AND _found_by = 'self' AND private.v1_kpi_can(_store, ARRAY['manager','shift_leader','staff']::public.app_role[]))) THEN
    RAISE EXCEPTION 'Bạn chỉ được tự báo lỗi của chính mình' USING ERRCODE='42501'; END IF;
  IF _slot IS NULL OR _slot NOT IN ('morning','afternoon','evening') OR _kind IS NULL OR _kind NOT IN ('missing','wrong','quality','service','other')
     OR _found_by IS NULL OR _found_by NOT IN ('self','manager','customer') THEN RAISE EXCEPTION 'Chọn ca, lỗi và cách phát hiện'; END IF;
  IF length(why) > 1000 THEN RAISE EXCEPTION 'Ghi chú tối đa 1000 ký tự'; END IF;
  IF _date IS NULL OR _date > today OR (_date = today AND now() < private.v1_cl_start(private.v1_cl_hours(_store), _date, _slot)) THEN
    RAISE EXCEPTION 'Ca này chưa bắt đầu'; END IF;
  IF NOT private.v1_works_at(_employee, _store) THEN RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này'; END IF;
  -- One at a time per person, so a double tap cannot take the points twice.
  SELECT * INTO e FROM public.employees WHERE id = _employee FOR UPDATE;
  IF EXISTS (SELECT 1 FROM public.customer_mistakes m WHERE m.employee_id = _employee AND m.store_id = _store AND m.work_date = _date AND m.slot = _slot
      AND m.kind = _kind AND m.found_by = _found_by AND m.note = why AND m.removed_at IS NULL AND m.created_at > now() - interval '5 minutes') THEN
    RAISE EXCEPTION 'Lỗi này vừa được ghi rồi'; END IF;
  what := format('%s, ca %s.', CASE _kind WHEN 'missing' THEN 'Thiếu topping hoặc thiếu món' WHEN 'wrong' THEN 'Làm sai món' WHEN 'quality' THEN 'Pha chưa đạt'
      WHEN 'service' THEN 'Phục vụ chậm hoặc thái độ' ELSE 'Lỗi khác với khách' END,
    CASE _slot WHEN 'morning' THEN 'sáng' WHEN 'afternoon' THEN 'chiều' ELSE 'tối' END) || CASE WHEN why <> '' THEN ' ' || why ELSE '' END;
  IF _found_by = 'self' THEN
    IF mine AND _date < today - 1 THEN RAISE EXCEPTION 'Chỉ tự báo được lỗi của hôm nay và hôm qua'; END IF;
    IF EXISTS (SELECT 1 FROM public.customer_mistakes m JOIN public.violation_records v ON v.id = m.violation_id AND v.status IN ('pending','approved')
        WHERE m.employee_id = _employee AND m.store_id = _store AND m.work_date = _date AND m.slot = _slot AND m.kind = _kind AND m.found_by <> 'self') THEN
      RAISE EXCEPTION 'Lỗi này đã bị phát hiện và ghi biên bản trước rồi. Nếu có lý do, hãy gửi giải trình ở trang Vi phạm.'; END IF;
    rule := private.v1_mistake_rule(_store, 'self');
    IF rule.id IS NOT NULL AND NOT private.v1_month_locked(_store, _date)
       AND (SELECT x.self FROM private.v1_mistakes_month(_employee, to_char(_date, 'YYYY-MM')) x) >= private.v1_mistake_free() THEN
      SELECT u.user_id INTO own FROM public.user_roles u JOIN public.profiles p ON p.id=u.user_id AND p.is_active WHERE u.role='owner' ORDER BY p.created_at LIMIT 1;
      IF own IS NOT NULL THEN
        vid := gen_random_uuid();
        PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',own,'role','authenticated')::text, true);
        PERFORM set_config('request.jwt.claim.sub', own::text, true);
        PERFORM set_config('brewsip.late_violation', vid::text, true);
        INSERT INTO public.violation_records(id, employee_id, store_id, violation_rule_id, incident_date, description, evidence_urls, decision_reason)
        VALUES (vid, _employee, _store, rule.id, _date, what || ' Tự báo, nhưng đã quá ' || private.v1_mistake_free() || ' lần trong tháng.',
          ARRAY[]::text[], 'App tự ghi: tự báo quá số lần miễn trừ trong tháng');
        PERFORM set_config('brewsip.late_violation', '', true);
        PERFORM set_config('request.jwt.claims', coalesce(claims, ''), true);
        PERFORM set_config('request.jwt.claim.sub', me::text, true);
      END IF;
    END IF;
  ELSE
    PERFORM private.v1_not_self(_employee);
    PERFORM private.v1_require_open(_store, _date);
    rule := private.v1_mistake_rule(_store, _found_by);
    IF rule.id IS NULL THEN
      RAISE EXCEPTION 'Cửa hàng chưa có lỗi "Lỗi với khách (%)" đang áp dụng. Bật lại ở Vi phạm → Danh sách lỗi và điểm trừ.',
        CASE _found_by WHEN 'customer' THEN 'khách phản ánh' ELSE 'quản lý phát hiện' END; END IF;
    vid := gen_random_uuid();
    IF chief THEN PERFORM set_config('brewsip.late_violation', vid::text, true); END IF;
    INSERT INTO public.violation_records(id, employee_id, store_id, violation_rule_id, incident_date, description, evidence_urls, decision_reason)
    VALUES (vid, _employee, _store, rule.id, _date, what,
      ARRAY[]::text[], CASE WHEN chief THEN 'Tự duyệt khi quản lý ghi lỗi với khách' END);
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  INSERT INTO public.customer_mistakes(store_id, employee_id, work_date, slot, kind, found_by, note, violation_id, created_by)
  VALUES (_store, _employee, _date, _slot, _kind, _found_by, why, vid, me) RETURNING id INTO mid;
  RETURN mid;
END $$;

-- Quản lý trở lên take back a line written by mistake. A report still waiting is refused in Biên bản as before.
CREATE FUNCTION public.brewsip_customer_mistake_remove(_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE m public.customer_mistakes; st text;
BEGIN
  SELECT * INTO m FROM public.customer_mistakes WHERE id = _id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_kpi_can(m.store_id, ARRAY['manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được xóa' USING ERRCODE='42501'; END IF;
  IF m.removed_at IS NOT NULL THEN RETURN; END IF;
  PERFORM private.v1_not_self(m.employee_id);
  IF m.violation_id IS NOT NULL THEN
    SELECT v.status::text INTO st FROM public.violation_records v WHERE v.id = m.violation_id FOR UPDATE;
    IF st = 'pending' THEN RAISE EXCEPTION 'Biên bản đang chờ duyệt. Mở biên bản và bấm Từ chối.'; END IF;
    IF st = 'approved' THEN
      PERFORM private.v1_require_open(m.store_id, m.work_date);
      PERFORM set_config('brewsip.late_violation', m.violation_id::text, true);
      UPDATE public.violation_records SET status='rejected', decision_reason='Hủy: quản lý xóa lỗi ghi nhầm' WHERE id = m.violation_id;
      PERFORM set_config('brewsip.late_violation', '', true);
    END IF;
  END IF;
  UPDATE public.customer_mistakes SET removed_by = auth.uid(), removed_at = now() WHERE id = m.id;
END $$;

-- One month of one store. Trưởng ca and up (and Partner) see everybody, Nhân viên only themselves.
CREATE FUNCTION public.brewsip_customer_mistakes(_store uuid, _month text) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE d0 date; mine uuid; sees boolean; lead boolean; chief boolean;
BEGIN
  IF _month IS NULL OR _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF NOT private.v1_kpi_can(_store, ARRAY['partner','manager','shift_leader','staff']::public.app_role[]) THEN
    RAISE EXCEPTION 'Không có quyền xem cửa hàng này' USING ERRCODE='42501'; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD');
  sees := private.v1_kpi_can(_store, ARRAY['partner','manager','shift_leader']::public.app_role[]);
  lead := private.v1_kpi_can(_store, ARRAY['manager','shift_leader']::public.app_role[]);
  chief := private.v1_kpi_can(_store, ARRAY['manager']::public.app_role[]);
  SELECT e.id INTO mine FROM public.employees e WHERE e.user_id = auth.uid() AND private.v1_works_at(e.id, _store) LIMIT 1;
  RETURN jsonb_build_object('can_report', lead, 'can_manage', chief, 'now_slot', private.v1_cl_now_slot(private.v1_cl_hours(_store)),
    'me', mine, 'my_self', (SELECT x.self FROM private.v1_mistakes_month(mine, _month) x), 'self_free', private.v1_mistake_free(),
    'points', jsonb_build_object('self', (private.v1_mistake_rule(_store, 'self')).point_deduction, 'manager', (private.v1_mistake_rule(_store, 'manager')).point_deduction, 'customer', (private.v1_mistake_rule(_store, 'customer')).point_deduction),
    'shift_bonus', (private.v1_bonus_settings(_store)->>'shift_bonus')::numeric,
    'people', CASE WHEN lead THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id', e.id, 'name', e.full_name) ORDER BY e.full_name, e.id)
        FROM public.employees e WHERE e.id IN (SELECT public.brewsip_reportable_employees(_store))), '[]'::jsonb) ELSE '[]'::jsonb END,
    'items', coalesce((SELECT jsonb_agg(jsonb_build_object('id', m.id, 'employee_id', m.employee_id, 'name', e.full_name, 'date', m.work_date, 'slot', m.slot,
        'kind', m.kind, 'found_by', m.found_by, 'note', m.note, 'at', m.created_at, 'by_name', private.v1_person_label(m.created_by),
        'mine', private.v1_is_self(m.employee_id), 'violation_id', m.violation_id, 'status', v.status, 'points', (v.rule_snapshot->>'point_deduction')::int)
        ORDER BY m.work_date DESC, m.created_at DESC)
      FROM public.customer_mistakes m JOIN public.employees e ON e.id = m.employee_id LEFT JOIN public.violation_records v ON v.id = m.violation_id
      WHERE m.store_id = _store AND m.work_date >= d0 AND m.work_date < (d0 + interval '1 month')::date AND m.removed_at IS NULL
        AND (sees OR private.v1_is_self(m.employee_id))), '[]'::jsonb));
END $$;

REVOKE ALL ON FUNCTION private.v1_mistake_free(), private.v1_mistakes_month(uuid,text), private.v1_mistake_rule(uuid,text), private.v1_violation_hits_run(uuid,uuid), public.brewsip_customer_mistake_save(uuid,uuid,date,text,text,text,text),
  public.brewsip_customer_mistake_remove(uuid), public.brewsip_customer_mistakes(uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_customer_mistake_save(uuid,uuid,date,text,text,text,text), public.brewsip_customer_mistake_remove(uuid),
  public.brewsip_customer_mistakes(uuid,text) TO authenticated;

-- One small addition to the shift bonus, by exact text; stops if the function is not the expected version.
DO $do$ DECLARE d text; a text := 'v.incident_date=run.run_date) AS violated'; BEGIN
  d := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure);
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION '87: v1_bonus_compute is not the expected version'; END IF;
  EXECUTE replace(d, a, 'v.incident_date=run.run_date AND private.v1_violation_hits_run(v.id, run.id)) AS violated');
END $do$;

-- Three rules per active store. Rules keep who made them: the Owner.
DO $seed$ DECLARE s record; own uuid; BEGIN
  SELECT u.user_id INTO own FROM public.user_roles u JOIN public.profiles p ON p.id=u.user_id AND p.is_active WHERE u.role='owner' ORDER BY p.created_at LIMIT 1;
  IF own IS NULL THEN RETURN; END IF;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',own,'role','authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', own::text, true);
  FOR s IN SELECT st.id, r.* FROM public.stores st CROSS JOIN (VALUES
        ('self', 'Lỗi với khách (tự báo từ lần 3 trong tháng)', 3, 'V1', 'Mỗi tháng 2 lần tự báo đầu không trừ điểm. Từ lần 3 app tự trừ, vẫn được thưởng ca. Muốn luôn miễn thì tắt lỗi này.'),
        ('manager', 'Lỗi với khách (quản lý phát hiện)', 5, 'V2', 'Thiếu topping, sai món… do quản lý phát hiện. Ghi ở Vi phạm → Lỗi với khách. Tự báo trước thì nhẹ hơn nhiều.'),
        ('customer', 'Lỗi với khách (khách phản ánh)', 10, 'V3', 'Khách phản ánh hoặc đánh giá thấp. Ghi ở Vi phạm → Lỗi với khách. Tự báo trước thì nhẹ hơn nhiều.')
      ) AS r(found_by, name, pts, sev, des)
      WHERE private.v1_store_active(st.id) LOOP
    INSERT INTO public.violation_rules(violation_name, description, category, severity, point_deduction, store_id, active, customer_fault)
    VALUES (s.name, s.des, 'Với khách', s.sev::public.violation_severity, s.pts, s.id, true, s.found_by);
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
END $seed$;
NOTIFY pgrst, 'reload schema';
COMMIT;
