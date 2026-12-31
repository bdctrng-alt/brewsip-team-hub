-- 112: Nhân viên type the revenue of a part of the day when it ends (Owner 2026-12-31): stores without a Trưởng ca.
--  * Handover = the end of Ca sáng / Ca chiều / Ca tối (v1_cl_hours). Who is asked for a part, first group that is not empty:
--      1. the people whose shift ends at that handover (Ca Sáng 7-12); a longer shift (Full sáng 7-15) is then not asked;
--      2. nobody ends there (2 Full sáng + 2 Full tối): the people working through it, at the handover itself, without Ra ca;
--      3. nobody works through it either: whoever is on shift now.
--    One figure is enough: once somebody typed it, nobody is asked again.
--  * brewsip_my_revenue_due(leaving): the parts the signed-in person is asked for now; at Ra ca from 30 minutes before the
--    handover. brewsip_my_revenue_save: types one of them. It waits for Quản lý trở lên (96b); a Quản lý's own counts at once.
--    A staff member may correct their own figure while it waits; never somebody else's or an approved one.
--  * People who work on past the handover get a phone notice (group "mine").
--  * brewsip_shift_revenue_approve_many: Quản lý trở lên approve a week or a month at once. The figures seen on screen are
--    sent along: when one has changed meanwhile nothing is approved.
--  * The Owner checks weekly or monthly, not daily: waiting revenue no longer sends a notice each time, but one on Monday
--    and one on the 1st at 9:00. "Việc cần bạn duyệt" keeps showing it.
--  * Bảng thưởng cannot be sent while a figure of that month waits (it would lock the figure out of the bonus).
--    Also fixed: saving the sheet failed when a part had revenue but no checklist that day (shift_bonus_awards.run_id is
--    required; since 96 it can be empty). Those awards stay in monthly_bonus_lines.detail, which is what the app reads.
--  * brewsip_my_revenue_waiting(month): how many parts the person worked in still wait, for "Thưởng ca của bạn".
-- Runs after 96b and 110. No new table. Rollback: 112-staff-shift-revenue.rollback.draft.sql
BEGIN;
CREATE FUNCTION private.v1_sr_people(_store uuid, _date date, _slot text, _at timestamptz) RETURNS SETOF uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE h time[] := private.v1_cl_hours(_store); b timestamptz := private.v1_cl_end(h, _date, _slot); s timestamptz := private.v1_cl_start(h, _date, _slot);
  near interval := '30 minutes'; ids uuid[];
BEGIN
  -- 1. Their shift ends here, they came, and they do not go straight on with another one.
  SELECT array_agg(DISTINCT r.employee_id) INTO ids FROM public.attendance_records r
  WHERE r.store_id = _store AND r.work_date = _date AND r.check_in_at < b AND r.sched_end IS NOT NULL
    AND private.v1_vn_ts(r.work_date, r.sched_end) BETWEEN b - near AND b + near
    AND (r.check_out_at IS NULL OR r.check_out_at >= b - near)
    AND NOT EXISTS (SELECT 1 FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published'
      WHERE a.employee_id = r.employee_id AND a.store_id = _store AND a.work_date = _date AND a.leave_reason IS NULL
        AND a.start_time BETWEEN r.sched_end AND r.sched_end + interval '15 minutes' AND a.end_time > a.start_time);
  IF ids IS NULL THEN
    -- 2. Working in this part and still there at the handover.
    SELECT array_agg(DISTINCT r.employee_id) INTO ids FROM public.attendance_records r
    WHERE r.store_id = _store AND r.work_date = _date AND r.check_in_at < b
      AND (r.sched_start IS NULL OR private.v1_vn_ts(r.work_date, r.sched_start) < b)
      AND (r.check_out_at IS NULL OR (r.check_out_at >= b - near AND r.check_out_at > s));
  END IF;
  IF ids IS NULL AND _at >= b THEN
    SELECT array_agg(DISTINCT r.employee_id) INTO ids FROM public.attendance_records r
    WHERE r.store_id = _store AND r.work_date = _date AND r.check_in_at IS NOT NULL AND r.check_out_at IS NULL;
  END IF;
  RETURN QUERY SELECT unnest(ids);
END $$;

-- Parts of the day of this open punch that the person is asked for at _at.
CREATE FUNCTION private.v1_sr_due(o public.attendance_records, _at timestamptz, _lead interval) RETURNS SETOF text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT z.slot FROM (VALUES ('morning',1),('afternoon',2),('evening',3)) z(slot, i)
  WHERE o.id IS NOT NULL AND o.check_out_at IS NULL
    AND private.v1_cl_end(private.v1_cl_hours(o.store_id), o.work_date, z.slot) <= _at + _lead
    AND NOT EXISTS (SELECT 1 FROM public.store_shift_revenue s WHERE s.store_id = o.store_id AND s.work_date = o.work_date AND s.slot = z.slot AND s.revenue IS NOT NULL)
    AND NOT EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id = o.store_id AND b.month = to_char(o.work_date, 'YYYY-MM') AND b.status IN ('submitted','approved'))
    AND o.employee_id IN (SELECT private.v1_sr_people(o.store_id, o.work_date, z.slot, _at))
  ORDER BY z.i $$;
-- The signed-in person's punch that is still open.
CREATE FUNCTION private.v1_sr_open() RETURNS public.attendance_records LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT r.* FROM public.attendance_records r JOIN public.employees e ON e.id = r.employee_id
  WHERE e.user_id = auth.uid() AND private.is_active_user() AND private.v1_works_at(e.id, r.store_id)
    AND r.check_in_at IS NOT NULL AND r.check_out_at IS NULL AND r.work_date >= private.v1_now_vn()::date - 1
  ORDER BY r.check_in_at DESC LIMIT 1 $$;

CREATE FUNCTION public.brewsip_my_revenue_due(_leaving boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE o public.attendance_records := private.v1_sr_open(); h time[];
BEGIN
  IF o.id IS NULL THEN RETURN '[]'; END IF;
  h := private.v1_cl_hours(o.store_id);
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('store_id', o.store_id, 'store_name', (SELECT s.store_name FROM public.stores s WHERE s.id = o.store_id),
      'date', o.work_date, 'slot', d.slot, 'from', to_char(h[private.v1_cl_idx(d.slot)], 'HH24:MI'), 'to', to_char(h[private.v1_cl_idx(d.slot) + 1], 'HH24:MI')) ORDER BY d.n)
    FROM private.v1_sr_due(o, now(), CASE WHEN _leaving THEN interval '30 minutes' ELSE interval '0' END) WITH ORDINALITY d(slot, n)), '[]');
END $$;

CREATE FUNCTION public.brewsip_my_revenue_save(_store uuid, _date date, _slot text, _revenue numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE o public.attendance_records := private.v1_sr_open(); cur public.store_shift_revenue%ROWTYPE; boss boolean; v numeric := round(_revenue);
BEGIN
  IF o.id IS NULL OR o.store_id IS DISTINCT FROM _store OR o.work_date IS DISTINCT FROM _date THEN
    RAISE EXCEPTION 'Chỉ nhập được doanh thu khi đang trong ca' USING ERRCODE = '42501';
  END IF;
  IF v IS NULL OR v <= 0 THEN RAISE EXCEPTION 'Nhập doanh thu ca trước đã'; END IF;
  PERFORM private.v1_shift_revenue_check(_store, _date, _slot, v);
  -- Two people sending at once: the second one waits and sees the first figure.
  PERFORM pg_advisory_xact_lock(hashtextextended('rev:' || _store || _date || _slot, 0));
  SELECT * INTO cur FROM public.store_shift_revenue s WHERE s.store_id = _store AND s.work_date = _date AND s.slot = _slot FOR UPDATE;
  IF cur.revenue IS NOT NULL AND (cur.status = 'approved' OR cur.entered_by IS DISTINCT FROM auth.uid()) THEN
    -- Not an error: Ra ca goes on.
    RETURN jsonb_build_object('saved', false, 'by', private.v1_person_label(cur.entered_by), 'revenue', cur.revenue);
  END IF;
  IF cur.revenue IS NULL AND NOT EXISTS (SELECT 1 FROM private.v1_sr_due(o, now(), '30 minutes') d WHERE d = _slot) THEN
    RAISE EXCEPTION 'Bạn không phải nhập doanh thu ca này' USING ERRCODE = '42501';
  END IF;
  IF cur.revenue IS DISTINCT FROM v THEN
    boss := private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]);
    INSERT INTO public.store_shift_revenue(store_id, work_date, slot, revenue, entered_by, entered_at, status, approved_by, approved_at)
    VALUES (_store, _date, _slot, v, auth.uid(), now(), CASE WHEN boss THEN 'approved' ELSE 'pending' END, CASE WHEN boss THEN auth.uid() END, CASE WHEN boss THEN now() END)
    ON CONFLICT (store_id, work_date, slot) DO UPDATE SET revenue = EXCLUDED.revenue, entered_by = EXCLUDED.entered_by, entered_at = now(),
      status = EXCLUDED.status, approved_by = EXCLUDED.approved_by, approved_at = EXCLUDED.approved_at;
    INSERT INTO public.store_shift_revenue_log(store_id, work_date, slot, old_revenue, new_revenue, changed_by, action)
    VALUES (_store, _date, _slot, cur.revenue, v, auth.uid(), CASE WHEN boss THEN 'approve' ELSE 'save' END);
  END IF;
  RETURN jsonb_build_object('saved', true, 'revenue', v);
END $$;

-- _rows = [{date, slot, revenue}] as shown to the approver.
CREATE FUNCTION public.brewsip_shift_revenue_approve_many(_store uuid, _rows jsonb) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r record; cur public.store_shift_revenue%ROWTYPE; n int := 0;
BEGIN
  IF NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được duyệt doanh thu ca' USING ERRCODE = '42501';
  END IF;
  IF jsonb_typeof(_rows) IS DISTINCT FROM 'array' OR jsonb_array_length(_rows) NOT BETWEEN 1 AND 300 THEN RAISE EXCEPTION 'Không có doanh thu ca nào để duyệt'; END IF;
  FOR r IN SELECT DISTINCT (x->>'date')::date AS d, x->>'slot' AS slot, (x->>'revenue')::numeric AS revenue FROM jsonb_array_elements(_rows) x ORDER BY 1, 2 LOOP
    SELECT * INTO cur FROM public.store_shift_revenue s WHERE s.store_id = _store AND s.work_date = r.d AND s.slot = r.slot FOR UPDATE;
    IF NOT FOUND OR cur.status <> 'pending' OR cur.revenue IS DISTINCT FROM r.revenue THEN
      RAISE EXCEPTION '% ngày % vừa được sửa hoặc duyệt. Tải lại trang rồi duyệt lại', private.v1_slot_label(r.slot), to_char(r.d, 'DD/MM');
    END IF;
    PERFORM public.brewsip_shift_revenue_approve(_store, r.d, r.slot, r.revenue);
    n := n + 1;
  END LOOP;
  RETURN n;
END $$;

CREATE FUNCTION public.brewsip_my_revenue_waiting(_month text) RETURNS int
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT count(*)::int FROM public.store_shift_revenue s JOIN public.employees e ON e.user_id = auth.uid() AND private.v1_works_at(e.id, s.store_id)
  WHERE private.is_active_user() AND s.status = 'pending' AND s.revenue IS NOT NULL AND _month ~ '^\d{4}-(0[1-9]|1[0-2])$'
    AND s.work_date >= (_month || '-01')::date AND s.work_date < ((_month || '-01')::date + interval '1 month')::date
    AND EXISTS (SELECT 1 FROM private.v1_slot_crew(s.store_id, s.work_date, s.slot) c WHERE c.employee_id = e.id) $$;

-- Notices: at the handover to those who stay on; Monday and the 1st at 9:00 to whoever approves.
CREATE FUNCTION private.v1_sr_push() RETURNS void LANGUAGE plpgsql SET search_path TO '' AS $$
DECLARE r record; u uuid; vn timestamp := private.v1_now_vn();
BEGIN
  FOR r IN SELECT o.id, o.store_id, o.work_date, d.slot, e.user_id, s.store_name FROM public.attendance_records o
      JOIN public.employees e ON e.id = o.employee_id AND e.status = 'active' JOIN public.stores s ON s.id = o.store_id
      CROSS JOIN LATERAL private.v1_sr_due(o, now(), '0') d(slot)
      WHERE o.work_date = vn::date AND o.check_in_at IS NOT NULL AND o.check_out_at IS NULL
        AND private.v1_cl_end(private.v1_cl_hours(o.store_id), o.work_date, d.slot) > now() - interval '15 minutes'
        AND EXISTS (SELECT 1 FROM private.push_devices p WHERE p.user_id = e.user_id)
        -- About to leave: the box at Ra ca asks them.
        AND (o.sched_end IS NULL OR private.v1_vn_ts(o.work_date, o.sched_end) > private.v1_cl_end(private.v1_cl_hours(o.store_id), o.work_date, d.slot) + interval '30 minutes'
          OR EXISTS (SELECT 1 FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published'
            WHERE a.employee_id = o.employee_id AND a.store_id = o.store_id AND a.work_date = o.work_date AND a.leave_reason IS NULL
              AND a.start_time BETWEEN o.sched_end AND o.sched_end + interval '15 minutes')) LOOP
    PERFORM private.v1_push_add(r.user_id, 'mine', 'rev-' || r.store_id || '-' || r.work_date || '-' || r.slot, 'Hết ' || private.v1_push_shift(private.v1_slot_label(r.slot)) || ': nhập doanh thu',
      r.store_name || '. Xem số trên FABi rồi bấm vào đây để nhập. Một người nhập là đủ.', '/cham-cong', jsonb_build_object('store', r.store_id), 3600);
  END LOOP;
  IF extract(hour FROM vn) = 9 AND (extract(isodow FROM vn) = 1 OR extract(day FROM vn) = 1) THEN
    FOR r IN SELECT x.store_id, s.store_name, count(*) AS n, min(x.work_date) AS d FROM public.store_shift_revenue x JOIN public.stores s ON s.id = x.store_id AND s.is_active
        WHERE x.status = 'pending' AND x.revenue IS NOT NULL GROUP BY 1, 2 LOOP
      FOR u IN SELECT private.v1_push_bosses(r.store_id) LOOP
        PERFORM private.v1_push_add(u, 'approve', 'revcheck-' || r.store_id || '-' || vn::date, 'Doanh thu ca chờ duyệt',
          r.store_name || ' · ' || r.n || ' ca, từ ngày ' || to_char(r.d, 'DD/MM') || '. So với FABi rồi duyệt một lần.', '/kpi-thuong?tab=doanh-thu-ca', jsonb_build_object('store', r.store_id, 'jump', 'shift_revenue'));
      END LOOP;
    END LOOP;
  END IF;
END $$;

DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_push_tick()', $a$    IF extract(minute FROM vn)::int % 5 = 0 THEN$a$, $a$    BEGIN PERFORM private.v1_sr_push();
    EXCEPTION WHEN OTHERS THEN RAISE WARNING 'push revenue: %', SQLERRM; END;
    IF extract(minute FROM vn)::int % 5 = 0 THEN$a$),
    ('private.v1_push_inbox_run()', $a$CONTINUE WHEN x->>'kind' IN ('violation','shift_request');$a$, $a$CONTINUE WHEN x->>'kind' IN ('violation','shift_request','shift_revenue');$a$),
    ('public.brewsip_bonus_sheet_save(uuid,text,boolean)', $a$  IF _submit THEN PERFORM private.v1_require_no_pending(_store, _month); END IF;$a$, $a$  IF _submit THEN PERFORM private.v1_require_no_pending(_store, _month); END IF;
  IF _submit AND EXISTS (SELECT 1 FROM public.store_shift_revenue r WHERE r.store_id = _store AND to_char(r.work_date, 'YYYY-MM') = _month AND r.status = 'pending' AND r.revenue IS NOT NULL) THEN
    RAISE EXCEPTION 'Tháng này còn doanh thu ca chờ duyệt. Duyệt ở tab Doanh thu ca trước, rồi gửi bảng thưởng'; END IF;$a$),
    ('public.brewsip_bonus_sheet_save(uuid,text,boolean)', $a$jsonb_array_elements(pp->'shift_awards') s;$a$, $a$jsonb_array_elements(pp->'shift_awards') s
  WHERE s->>'run_id' IS NOT NULL;$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '112: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;

REVOKE ALL ON FUNCTION private.v1_sr_people(uuid,date,text,timestamptz), private.v1_sr_due(public.attendance_records,timestamptz,interval), private.v1_sr_open(), private.v1_sr_push() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.brewsip_my_revenue_due(boolean), public.brewsip_my_revenue_save(uuid,date,text,numeric), public.brewsip_shift_revenue_approve_many(uuid,jsonb), public.brewsip_my_revenue_waiting(text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_my_revenue_due(boolean), public.brewsip_my_revenue_save(uuid,date,text,numeric), public.brewsip_shift_revenue_approve_many(uuid,jsonb), public.brewsip_my_revenue_waiting(text) TO authenticated;
COMMIT;
