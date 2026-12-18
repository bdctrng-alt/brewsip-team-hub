-- 20 — Ứng lương (salary advance). Runs after 19.
-- Owner spec (2026-12-18): staff may ask for an advance of at most 50% of the pay earned so far
-- this month, at most once a month, from the 15th. Owner or the store's Partner approves or
-- rejects (a Partner never decides their own request); approved advances are deducted
-- automatically in that month's payroll ("Đã ứng" column). Percent, start day and times per month
-- are Owner-editable in payroll_settings.
-- "Earned so far" = base_salary × days passed / days in month + paid hours so far (QR attendance,
-- clipped to shift) × hourly_rate + approved OT × hourly_rate × ot_multiplier. The limit is rounded
-- down to the thousand. The app only records the request; the money is handed over outside the app.

ALTER TABLE public.payroll_settings
  ADD COLUMN advance_percent numeric(5,2) NOT NULL DEFAULT 50 CHECK (advance_percent BETWEEN 0 AND 100),
  ADD COLUMN advance_from_day int NOT NULL DEFAULT 15 CHECK (advance_from_day BETWEEN 1 AND 28),
  ADD COLUMN advance_per_month int NOT NULL DEFAULT 1 CHECK (advance_per_month BETWEEN 0 AND 5);

CREATE TABLE public.salary_advances (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  month text NOT NULL CHECK (month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  amount numeric(14,0) NOT NULL CHECK (amount > 0),
  reason text CHECK (reason IS NULL OR length(reason) <= 500),
  earned_snapshot numeric(14,0) NOT NULL,
  limit_snapshot numeric(14,0) NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected','cancelled')),
  requested_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  requested_at timestamptz NOT NULL DEFAULT now(),
  decided_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  decided_at timestamptz,
  decision_note text CHECK (decision_note IS NULL OR length(decision_note) <= 1000)
);
CREATE INDEX salary_advances_emp_month ON public.salary_advances(employee_id, month);
CREATE INDEX salary_advances_store_month ON public.salary_advances(store_id, month);
ALTER TABLE public.salary_advances ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.salary_advances FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER trg_audit_salary_advances AFTER INSERT OR UPDATE OR DELETE ON public.salary_advances
  FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

ALTER TABLE public.payroll_lines ADD COLUMN advance numeric(14,0) NOT NULL DEFAULT 0 CHECK (advance >= 0);

-- ───────────── earned so far + limit ─────────────
CREATE FUNCTION private.v1_advance_quote(_employee uuid, _store uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE today date := private.v1_now_vn()::date; d0 date; dim int; st public.payroll_settings;
  rate numeric; salary numeric; mins numeric; ot numeric; earned numeric; lim numeric; used int; why text;
BEGIN
  SELECT * INTO st FROM public.payroll_settings LIMIT 1;
  d0 := date_trunc('month', today)::date;
  dim := extract(day FROM (d0 + interval '1 month' - interval '1 day'))::int;
  SELECT coalesce(c.hourly_rate,0), coalesce(c.base_salary,0) INTO rate, salary FROM public.employee_compensation c WHERE c.employee_id=_employee;
  rate := coalesce(rate,0); salary := coalesce(salary,0);
  SELECT coalesce(sum(private.v1_att_minutes(r)),0), coalesce(sum(r.ot_minutes),0) INTO mins, ot
  FROM public.attendance_records r WHERE r.employee_id=_employee AND r.store_id=_store AND r.work_date BETWEEN d0 AND today AND r.check_in_at IS NOT NULL;
  earned := round(salary * extract(day FROM today) / dim) + round(mins / 60.0 * rate) + round(ot / 60.0 * rate * st.ot_multiplier);
  lim := floor(earned * st.advance_percent / 100 / 1000) * 1000;
  SELECT count(*) INTO used FROM public.salary_advances a WHERE a.employee_id=_employee AND a.month=to_char(today,'YYYY-MM') AND a.status IN ('pending','approved');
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
END $$;

CREATE FUNCTION private.v1_advance_json(a public.salary_advances) RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT jsonb_build_object('id', a.id, 'store_id', a.store_id, 'employee_id', a.employee_id,
    'full_name', (SELECT e.full_name FROM public.employees e WHERE e.id=a.employee_id), 'month', a.month,
    'amount', a.amount, 'reason', a.reason, 'earned', a.earned_snapshot, 'limit', a.limit_snapshot, 'status', a.status,
    'requested_at', a.requested_at, 'decided_by_name', private.v1_person_label(a.decided_by), 'decided_at', a.decided_at,
    'decision_note', a.decision_note)
$$;

-- ───────────── staff ─────────────
CREATE FUNCTION public.brewsip_advance_mine(_store uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE me uuid := private.v1_my_employee(_store);
BEGIN
  IF me IS NULL THEN RETURN jsonb_build_object('employee', false); END IF;
  RETURN jsonb_build_object('employee', true, 'quote', private.v1_advance_quote(me, _store),
    'requests', coalesce((SELECT jsonb_agg(private.v1_advance_json(a) ORDER BY a.requested_at DESC)
      FROM public.salary_advances a WHERE a.employee_id=me AND a.requested_at > now() - interval '180 days'), '[]'::jsonb));
END $$;

CREATE FUNCTION public.brewsip_advance_request(_store uuid, _amount numeric, _reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE me uuid := private.v1_my_employee(_store); q jsonb; id_ uuid;
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Tài khoản của bạn không thuộc cửa hàng này' USING ERRCODE='42501'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('advance:' || me::text));
  q := private.v1_advance_quote(me, _store);
  IF NOT (q->>'can_request')::boolean THEN RAISE EXCEPTION '%', q->>'blocked_reason'; END IF;
  IF _amount IS NULL OR _amount < 1000 OR _amount <> round(_amount) THEN RAISE EXCEPTION 'Số tiền ứng không hợp lệ'; END IF;
  IF _amount > (q->>'limit')::numeric THEN
    RAISE EXCEPTION 'Bạn chỉ được ứng tối đa % đ (% %% lương đã làm)', to_char((q->>'limit')::numeric, 'FM999G999G999G999'), q->>'percent';
  END IF;
  INSERT INTO public.salary_advances(store_id, employee_id, month, amount, reason, earned_snapshot, limit_snapshot, requested_by)
  VALUES (_store, me, q->>'month', _amount, nullif(btrim(coalesce(_reason,'')),''), (q->>'earned')::numeric, (q->>'limit')::numeric, auth.uid())
  RETURNING id INTO id_;
  RETURN id_;
END $$;

CREATE FUNCTION public.brewsip_advance_cancel(_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  UPDATE public.salary_advances a SET status='cancelled', decided_at=now()
  WHERE a.id=_id AND a.status='pending'
    AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id=a.employee_id AND e.user_id=auth.uid());
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ hủy được yêu cầu đang chờ duyệt của chính bạn'; END IF;
END $$;

-- ───────────── approvers / payroll preparers ─────────────
CREATE FUNCTION public.brewsip_advance_list(_store uuid, _month text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT (private.v1_pay_approver(_store) OR private.v1_pay_admin(_store)) THEN
    RAISE EXCEPTION 'Không có quyền xem yêu cầu ứng lương' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object('can_decide', private.v1_pay_approver(_store),
    'requests', coalesce((SELECT jsonb_agg(private.v1_advance_json(a) ORDER BY (a.status='pending') DESC, a.requested_at DESC)
      FROM public.salary_advances a WHERE a.store_id=_store AND a.month=_month AND private.v1_pay_visible(a.employee_id)), '[]'::jsonb));
END $$;

CREATE FUNCTION public.brewsip_advance_decide(_id uuid, _approve boolean, _note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE a public.salary_advances; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  SELECT * INTO a FROM public.salary_advances WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_pay_approver(a.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc Partner được duyệt ứng lương' USING ERRCODE='42501'; END IF;
  IF a.status <> 'pending' THEN RAISE EXCEPTION 'Yêu cầu này không còn chờ duyệt'; END IF;
  IF NOT private.is_owner() AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id=a.employee_id AND e.user_id=auth.uid()) THEN
    RAISE EXCEPTION 'Không được tự duyệt yêu cầu ứng lương của chính mình';
  END IF;
  IF NOT _approve AND note IS NULL THEN RAISE EXCEPTION 'Cần ghi lý do khi từ chối'; END IF;
  IF _approve AND EXISTS (SELECT 1 FROM public.payroll_sheets p WHERE p.store_id=a.store_id AND p.month=a.month AND p.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng lương tháng này đã gửi duyệt hoặc đã chốt; trả bảng lương về nháp trước';
  END IF;
  UPDATE public.salary_advances SET status=CASE WHEN _approve THEN 'approved' ELSE 'rejected' END,
    decided_by=auth.uid(), decided_at=now(), decision_note=note WHERE id=_id;
END $$;

-- ───────────── payroll: deduct approved advances ─────────────
DROP FUNCTION private.v1_payroll_compute(uuid,text);
CREATE FUNCTION private.v1_payroll_compute(_store uuid, _month text) RETURNS TABLE (
  employee_id uuid, employee_name text, pay_type text, hourly_rate numeric, base_salary numeric,
  hours numeric, ot_hours numeric, base_pay numeric, ot_pay numeric, meal_count int, meal_pay numeric, bonus numeric, advance numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  WITH st AS (SELECT * FROM public.payroll_settings LIMIT 1),
  d AS (SELECT to_date(_month || '-01','YYYY-MM-DD') AS d0, (to_date(_month || '-01','YYYY-MM-DD') + interval '1 month')::date - 1 AS d1),
  ppl AS (
    SELECT e.id, e.full_name FROM public.employees e
    WHERE e.store_id=_store AND (e.status='active'
      OR EXISTS (SELECT 1 FROM public.monthly_timesheets t WHERE t.employee_id=e.id AND t.store_id=_store AND t.month=_month)
      OR EXISTS (SELECT 1 FROM public.salary_advances v WHERE v.employee_id=e.id AND v.store_id=_store AND v.month=_month AND v.status='approved'))
  ), x AS (
    SELECT p.id, p.full_name,
      coalesce(c.hourly_rate,0) AS rate, coalesce(c.base_salary,0) AS salary,
      coalesce(t.hours,0) AS hours, coalesce(t.ot_hours,0) AS ot_hours,
      (SELECT count(*)::int FROM public.schedule_assignments a
         JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published', d
        WHERE a.employee_id=p.id AND a.store_id=_store AND a.work_date BETWEEN d.d0 AND d.d1
          AND extract(epoch FROM a.end_time - a.start_time) / 3600.0 >= (SELECT meal_min_hours FROM st)
          AND EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL)) AS meals,
      coalesce((SELECT l.total FROM public.monthly_bonus_lines l JOIN public.monthly_bonus_sheets b ON b.id=l.sheet_id
        WHERE b.store_id=_store AND b.month=_month AND b.status='approved' AND l.employee_id=p.id), 0) AS bonus,
      coalesce((SELECT sum(v.amount) FROM public.salary_advances v
        WHERE v.employee_id=p.id AND v.store_id=_store AND v.month=_month AND v.status='approved'), 0) AS advance
    FROM ppl p
    LEFT JOIN public.employee_compensation c ON c.employee_id=p.id
    LEFT JOIN public.monthly_timesheets t ON t.employee_id=p.id AND t.store_id=_store AND t.month=_month
  )
  SELECT x.id, x.full_name,
    CASE WHEN x.rate > 0 AND x.salary > 0 THEN 'mixed' WHEN x.rate > 0 THEN 'hourly' WHEN x.salary > 0 THEN 'monthly' ELSE 'none' END,
    x.rate, x.salary, x.hours, x.ot_hours,
    x.salary + round(x.hours * x.rate),
    round(x.ot_hours * x.rate * (SELECT ot_multiplier FROM st)),
    x.meals, x.meals * (SELECT meal_allowance FROM st), x.bonus, x.advance
  FROM x
$$;
REVOKE ALL ON FUNCTION private.v1_payroll_compute(uuid,text) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION private.v1_pay_line_json(l public.payroll_lines) RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT jsonb_build_object('employee_id', l.employee_id, 'full_name', l.employee_name, 'pay_type', l.pay_type,
    'hourly_rate', l.hourly_rate, 'base_salary', l.base_salary, 'hours', l.hours, 'ot_hours', l.ot_hours,
    'base_pay', l.base_pay, 'ot_pay', l.ot_pay, 'meal_count', l.meal_count, 'meal_pay', l.meal_pay, 'bonus', l.bonus,
    'advance', l.advance, 'adjust', l.adjust, 'adjust_reason', l.adjust_reason, 'total', l.total)
$$;

CREATE OR REPLACE FUNCTION public.brewsip_payroll_month(_store uuid, _month text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE sh public.payroll_sheets; adm boolean := private.v1_pay_admin(_store); lines jsonb;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF NOT private.has_store_access(_store) AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không có quyền xem cửa hàng này' USING ERRCODE='42501'; END IF;
  SELECT * INTO sh FROM public.payroll_sheets WHERE store_id=_store AND month=_month;
  IF sh.id IS NOT NULL AND (adm OR sh.status='approved') THEN
    SELECT coalesce(jsonb_agg(private.v1_pay_line_json(l) ORDER BY l.employee_name), '[]') INTO lines
    FROM public.payroll_lines l WHERE l.sheet_id=sh.id AND private.v1_pay_visible(l.employee_id)
      AND (adm OR EXISTS (SELECT 1 FROM public.employees e WHERE e.id=l.employee_id AND e.user_id=auth.uid()));
  ELSIF adm THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('employee_id', c.employee_id, 'full_name', c.employee_name, 'pay_type', c.pay_type,
      'hourly_rate', c.hourly_rate, 'base_salary', c.base_salary, 'hours', c.hours, 'ot_hours', c.ot_hours,
      'base_pay', c.base_pay, 'ot_pay', c.ot_pay, 'meal_count', c.meal_count, 'meal_pay', c.meal_pay, 'bonus', c.bonus,
      'advance', c.advance, 'adjust', 0, 'adjust_reason', NULL,
      'total', c.base_pay + c.ot_pay + c.meal_pay + c.bonus - c.advance) ORDER BY c.employee_name), '[]')
    INTO lines FROM private.v1_payroll_compute(_store, _month) c WHERE private.v1_pay_visible(c.employee_id);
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
END $$;

CREATE OR REPLACE FUNCTION public.brewsip_payroll_save(_store uuid, _month text, _adjust jsonb, _submit boolean) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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
END $$;

-- Settings: + advance rules.
CREATE OR REPLACE FUNCTION public.brewsip_payroll_settings() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT jsonb_build_object('meal_allowance', meal_allowance, 'meal_min_hours', meal_min_hours, 'ot_multiplier', ot_multiplier,
    'advance_percent', advance_percent, 'advance_from_day', advance_from_day, 'advance_per_month', advance_per_month,
    'can_edit', private.is_owner())
  FROM public.payroll_settings WHERE private.is_active_user()
$$;
CREATE FUNCTION public.brewsip_advance_settings_save(_percent numeric, _from_day int, _per_month int) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.payroll_settings SET advance_percent=_percent, advance_from_day=_from_day, advance_per_month=_per_month,
    updated_by=auth.uid(), updated_at=now();
END $$;

CREATE OR REPLACE FUNCTION public.brewsip_payroll_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 20 $$;

REVOKE ALL ON FUNCTION private.v1_advance_quote(uuid,uuid), private.v1_advance_json(public.salary_advances) FROM PUBLIC, anon, authenticated, service_role;
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['brewsip_advance_mine(uuid)','brewsip_advance_request(uuid,numeric,text)','brewsip_advance_cancel(uuid)',
    'brewsip_advance_list(uuid,text)','brewsip_advance_decide(uuid,boolean,text)','brewsip_advance_settings_save(numeric,int,int)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $$;
