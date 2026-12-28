-- 85: Thưởng tháng: one 1.000.000đ fund for hiệu suất + chuyên cần, and shift revenue typed at the end of the day
-- (Owner 2026-12-28). Runs after 84.
--  * "Thưởng 1 triệu là về việc hiệu suất với chuyên cần": the separate attendance fund (1.000.000đ, split by
--    hours × attendance coefficient, −10% per late arrival, minimum 200/100 hours) is set to 0. The performance
--    fund (1.000.000đ) stays split by hours × KPI coefficient. Late arrivals already cost KPI points, so there is no
--    second penalty. A person who skipped a shift that month gets nothing from this fund: an APPROVED violation whose
--    name contains "bỏ ca" (same test as SQL 84's v1_no_show_days; excused or cancelled ones are 'rejected'), at any
--    store, because the violation sits at the person's main store. Undecided timesheet absences do not count.
--    Their hours still count in the total, so the money is kept, not shared out again (same as every fund).
--  * Revenue fund 2.000.000đ (target reached), shift bonus 50.000đ, birthday 100.000đ: unchanged, except that the
--    shift bonus counts from 01/01/2027 (Owner "Ok"): both stores add it to the monthly pay; Cát Linh paid
--    December's in cash, so December shifts never get it from here.
--  * Staff see their shift bonus the same day: brewsip_my_shift_bonus(month) = own shifts that reached the target
--    and the month's total (Tổng quan card "Ca … đạt doanh thu, bạn được +50.000đ").
--  * The web app has no link to FABi, so shift revenue is typed by Quản lý trở lên on KPI & Thưởng → "Doanh thu ca".
--    It writes shift_run_details.shift_revenue only (the crew stays as recorded / from chấm công / from the schedule).
--    Not when that month's bonus sheet is sent or approved.
--  * The month's shift revenues add up to the store's monthly revenue ("cuối tháng cũng sẽ biết được tổng doanh thu"):
--    when "Doanh thu thực tế" on Mục tiêu doanh thu is left empty, the bonus uses that sum to decide the 2.000.000đ
--    revenue fund. A figure typed there (checked against FABi) wins. "Doanh thu ca" shows the month's sum and the
--    shifts still without revenue.
-- Approved sheets keep their own settings snapshot. Rollback: 85-bonus-one-fund-shift-revenue.rollback.draft.sql
BEGIN;
DO $do$ BEGIN
  IF md5(regexp_replace(pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure), '\s+', '', 'g'))
     <> 'e1f8bcfa0f29f370040f071d90070e40' THEN RAISE EXCEPTION '85: private.v1_bonus_compute is not the expected version'; END IF;
  IF to_regprocedure('public.brewsip_shift_revenue_save(uuid,numeric)') IS NOT NULL THEN RAISE EXCEPTION '85 already applied'; END IF;
END $do$;

UPDATE public.bonus_settings SET attendance_fund = 0, updated_at = now() WHERE attendance_fund <> 0;

-- Did this person skip a shift without permission in that month at that store?
CREATE FUNCTION private.v1_no_show_month(_employee uuid, _from date, _to date) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.violation_records v
    WHERE v.employee_id = _employee AND v.status = 'approved'
      AND v.incident_date >= _from AND v.incident_date < _to AND lower(v.rule_snapshot->>'violation_name') LIKE '%bỏ ca%') $$;
-- Sum of the shift revenues typed for a store between two dates (NULL when none was typed).
CREATE FUNCTION private.v1_shift_revenue_month(_store uuid, _from date, _to date) RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT sum(sd.shift_revenue) FROM public.shift_run_details sd JOIN public.checklist_shift_runs r ON r.id = sd.run_id
  WHERE r.store_id = _store AND r.run_date >= _from AND r.run_date < _to AND sd.shift_revenue IS NOT NULL $$;
REVOKE ALL ON FUNCTION private.v1_no_show_month(uuid,date,date), private.v1_shift_revenue_month(uuid,date,date)
  FROM PUBLIC, anon, authenticated, service_role;

DO $do$ DECLARE d text; a text; b text; BEGIN
  d := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure);
  a := $x$  people := private.v1_kpi_people(_store, _month);$x$;
  b := $x$  people := private.v1_kpi_people(_store, _month);
  -- 85: a no-show in the month loses the share of the hiệu suất + chuyên cần fund.
  people := coalesce((SELECT jsonb_agg(p || jsonb_build_object('no_show',
      private.v1_no_show_month((p->>'employee_id')::uuid, d0, d1))) FROM jsonb_array_elements(people) p), '[]'::jsonb);$x$;
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN RAISE EXCEPTION '85: patch 1 does not match once'; END IF;
  d := replace(d, a, b);
  a := $x$perf := private.v1_split_fund((cfg->>'performance_fund')::numeric, (SELECT jsonb_agg(jsonb_build_object('id', p->>'employee_id', 'hours', p->'hours', 'coef', p->'coef', 'eligible', p->'eligible')) FROM jsonb_array_elements(people) p));$x$;
  b := $x$perf := private.v1_split_fund((cfg->>'performance_fund')::numeric, (SELECT jsonb_agg(jsonb_build_object('id', p->>'employee_id', 'hours', p->'hours', 'coef', p->'coef', 'eligible', (p->>'eligible')::boolean AND NOT (p->>'no_show')::boolean)) FROM jsonb_array_elements(people) p));$x$;
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN RAISE EXCEPTION '85: patch 2 does not match once'; END IF;
  d := replace(d, a, b);
  a := $x$  actual := k.actual_revenue;$x$;
  b := $x$  -- 85: no monthly figure typed → the sum of the shift revenues typed for the month.
  actual := coalesce(k.actual_revenue, private.v1_shift_revenue_month(_store, d0, d1));$x$;
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN RAISE EXCEPTION '85: patch 3 does not match once'; END IF;
  d := replace(d, a, b);
  a := $x$      WHEN NOT per.reached THEN 'Ca chưa đạt doanh thu'$x$;
  b := $x$      WHEN per.run_date < DATE '2027-01-01' THEN 'Thưởng ca tính từ 01/01/2027'
      WHEN NOT per.reached THEN 'Ca chưa đạt doanh thu'$x$;
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN RAISE EXCEPTION '85: patch 4 does not match once'; END IF;
  d := replace(d, a, b);
  EXECUTE d;
END $do$;

-- ───────────── Doanh thu ca (Quản lý trở lên) ─────────────
-- The shifts of one day at one store that have a checklist run, with their revenue, target and crew.
CREATE FUNCTION public.brewsip_shift_revenue_day(_store uuid, _date date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE cfg jsonb; locked boolean;
  m0 date := date_trunc('month', _date)::date; m1 date := (date_trunc('month', _date) + interval '1 month')::date;
BEGIN
  IF _date IS NULL OR NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được nhập doanh thu ca' USING ERRCODE = '42501';
  END IF;
  cfg := private.v1_bonus_settings(_store);
  locked := EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id = _store
    AND b.month = to_char(_date, 'YYYY-MM') AND b.status IN ('submitted','approved'));
  RETURN jsonb_build_object('date', _date, 'locked', locked, 'shift_bonus', (cfg->>'shift_bonus')::numeric,
    'month_total', private.v1_shift_revenue_month(_store, m0, m1),
    'month_typed', (SELECT k.actual_revenue FROM public.revenue_kpis k WHERE k.store_id = _store AND k.month = to_char(_date, 'YYYY-MM')),
    'month_missing', coalesce((SELECT jsonb_agg(jsonb_build_object('date', r.run_date, 'shift', r.shift) ORDER BY r.run_date, r.created_at)
      FROM public.checklist_shift_runs r LEFT JOIN public.shift_run_details sd ON sd.run_id = r.id
      WHERE r.store_id = _store AND r.run_date >= m0 AND r.run_date < m1 AND r.run_date <= private.v1_now_vn()::date
        AND sd.shift_revenue IS NULL), '[]'),
    'shifts', coalesce((SELECT jsonb_agg(jsonb_build_object(
        'run_id', r.id, 'shift', r.shift, 'revenue', sd.shift_revenue,
        'target', CASE WHEN r.shift ILIKE '%tối%' THEN (cfg->>'shift_target_evening')::numeric ELSE (cfg->>'shift_target')::numeric END,
        'entered_by_name', private.v1_person_label(sd.entered_by), 'entered_at', sd.updated_at,
        'crew', coalesce((SELECT jsonb_agg(e.full_name ORDER BY e.full_name) FROM public.employees e WHERE e.id = ANY(cr.people)), '[]'))
      ORDER BY r.created_at, r.shift)
      FROM public.checklist_shift_runs r
      LEFT JOIN public.shift_run_details sd ON sd.run_id = r.id
      LEFT JOIN private.v1_cl_crew(_store, _date, _date) cr ON cr.run_id = r.id
      WHERE r.store_id = _store AND r.run_date = _date), '[]'));
END $$;

-- Type (or clear, with NULL) one shift's revenue. Keeps the crew as it is.
CREATE FUNCTION public.brewsip_shift_revenue_save(_run uuid, _revenue numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r public.checklist_shift_runs%ROWTYPE;
BEGIN
  SELECT * INTO r FROM public.checklist_shift_runs WHERE id = _run;
  IF NOT FOUND OR NOT private.v1_kpi_can(r.store_id, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được nhập doanh thu ca' USING ERRCODE = '42501';
  END IF;
  IF _revenue IS NOT NULL AND (_revenue < 0 OR _revenue > 10000000000) THEN RAISE EXCEPTION 'Doanh thu ca không hợp lệ'; END IF;
  IF r.run_date > private.v1_now_vn()::date THEN RAISE EXCEPTION 'Chưa đến ngày của ca này'; END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id = r.store_id
       AND b.month = to_char(r.run_date, 'YYYY-MM') AND b.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
  END IF;
  INSERT INTO public.shift_run_details(run_id, store_id, staff_ids, shift_revenue, entered_by)
  VALUES (_run, r.store_id, '{}', round(_revenue), auth.uid())
  ON CONFLICT (run_id) DO UPDATE SET shift_revenue = EXCLUDED.shift_revenue, entered_by = auth.uid(), updated_at = now()
  WHERE public.shift_run_details.shift_revenue IS DISTINCT FROM EXCLUDED.shift_revenue;
END $$;

-- Own shift bonus of a month, per store: the shifts that reached the target (newest first) and the total.
CREATE FUNCTION public.brewsip_my_shift_bonus(_month text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE me public.employees; s record; c jsonb; p jsonb; out jsonb := '[]'::jsonb;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' OR NOT private.is_active_user() THEN RETURN out; END IF;
  SELECT * INTO me FROM public.employees WHERE user_id = auth.uid() LIMIT 1;
  IF me.id IS NULL THEN RETURN out; END IF;
  FOR s IN SELECT st.id, st.store_name FROM public.stores st
           WHERE private.v1_store_active(st.id) AND (st.id = me.store_id OR private.v1_works_at(me.id, st.id))
           ORDER BY (st.id = me.store_id) DESC, st.store_name LOOP
    c := private.v1_bonus_compute(s.id, _month);
    SELECT x INTO p FROM jsonb_array_elements(coalesce(c->'people', '[]'::jsonb)) x WHERE x->>'employee_id' = me.id::text LIMIT 1;
    IF p IS NULL THEN CONTINUE; END IF;
    out := out || jsonb_build_object('store_id', s.id, 'store_name', s.store_name, 'month', _month,
      'total', coalesce((SELECT sum((a->>'amount')::numeric) FROM jsonb_array_elements(p->'shift_awards') a), 0),
      'awards', coalesce((SELECT jsonb_agg(jsonb_build_object('date', a->'date', 'shift', a->'shift', 'amount', a->'amount')
          ORDER BY a->>'date' DESC, a->>'shift') FROM jsonb_array_elements(p->'shift_awards') a WHERE (a->>'amount')::numeric > 0), '[]'));
  END LOOP;
  RETURN out;
END $$;

REVOKE ALL ON FUNCTION public.brewsip_shift_revenue_day(uuid,date), public.brewsip_shift_revenue_save(uuid,numeric),
  public.brewsip_my_shift_bonus(text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_shift_revenue_day(uuid,date), public.brewsip_shift_revenue_save(uuid,numeric),
  public.brewsip_my_shift_bonus(text) TO authenticated;
COMMIT;
