-- 52 — Xét tăng lương: gợi ý tự động từ điểm KPI + Trưởng ca được đề xuất. Runs after 14, 15c, 23, 45.
-- Owner 2026-12-22: the app only SUGGESTS (Xuất sắc / Rất tốt / Tốt); a person proposes and Owner/Partner
-- still decides. The thresholds are the Owner's to change ("sau có sửa được không?"). Trưởng ca may propose
-- for Nhân viên of their own store. No existing data is changed. Contract stays 6: the published app keeps working.
--
-- A month counts only when it is over, starts on/after the hire date or the last raise, and has checklist work
-- (a month without checklist work scores 100 in the bonus sheet, which must not earn a raise).

CREATE TABLE public.raise_settings (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  levels jsonb NOT NULL,
  full_time_hours numeric NOT NULL CHECK (full_time_hours BETWEEN 0 AND 400),
  part_time_hours numeric NOT NULL CHECK (part_time_hours BETWEEN 0 AND 400),
  updated_by uuid REFERENCES auth.users(id),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.raise_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.raise_settings FROM PUBLIC, anon, authenticated;
-- Best level first. max_violations null = no limit (violations already lower the KPI score).
INSERT INTO public.raise_settings(levels, full_time_hours, part_time_hours) VALUES ('[
  {"key":"excellent","months":2,"avg_min":98,"month_min":98,"max_violations":0,"hourly_add":3000,"base_pct":12},
  {"key":"very_good","months":3,"avg_min":95,"month_min":90,"max_violations":null,"hourly_add":2000,"base_pct":8},
  {"key":"good","months":4,"avg_min":92,"month_min":85,"max_violations":null,"hourly_add":1000,"base_pct":4}
]', 200, 100);
CREATE TRIGGER trg_audit_raise_settings AFTER UPDATE ON public.raise_settings
  FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

-- Last time the pay went up: an approved proposal, or a higher amount entered in Nhân sự.
CREATE FUNCTION private.v1_last_raise(_employee uuid)
 RETURNS date LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT greatest(
    (SELECT max(coalesce(r.effective_date, r.decided_at::date)) FROM public.raise_proposals r
      WHERE r.employee_id=_employee AND r.status='approved'),
    (SELECT max(h.effective_date) FROM public.employee_compensation_history h
      WHERE h.employee_id=_employee AND h.source IN ('manual','raise')
        AND ((h.old_hourly_rate > 0 AND h.hourly_rate > h.old_hourly_rate)
          OR (h.old_base_salary > 0 AND h.base_salary > h.old_base_salary))))
$function$;

-- Người được đề xuất: như cũ (Quản lý trở lên của cửa hàng), thêm Trưởng ca → chỉ Nhân viên cùng cửa hàng.
CREATE FUNCTION private.v1_raise_can_propose_for(_employee uuid)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT private.is_owner() OR EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee
    AND e.user_id IS DISTINCT FROM auth.uid()
    AND (private.v1_raise_can_propose(e.store_id)
      OR (private.v1_store_active(e.store_id)
        AND private.v1_role_exact(e.store_id, ARRAY['shift_leader']::public.app_role[])
        AND private.v1_employee_rank(e.id) < 20)))
$function$;

-- This month + the 6 finished months before it, newest first, for one store's people (or one person).
-- Score = home store's KPI (same as Bảng thưởng tháng); hours and violations = every store they work at.
CREATE FUNCTION private.v1_raise_months(_store uuid, _employee uuid)
 RETURNS TABLE(employee_id uuid, months jsonb) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  WITH m AS MATERIALIZED (
    SELECT g.n, d.d0, (d.d0 + interval '1 month')::date AS d1, to_char(d.d0, 'YYYY-MM') AS month
    FROM generate_series(0, 6) AS g(n)
    CROSS JOIN LATERAL (SELECT (date_trunc('month', private.v1_now_vn())::date - make_interval(months => g.n))::date AS d0) d
  ), ppl AS (
    SELECT e.id FROM public.employees e
    WHERE e.store_id=_store AND e.status='active' AND (_employee IS NULL OR e.id=_employee)
  ), score AS MATERIALIZED (
    SELECT m.month, (p->>'employee_id')::uuid AS eid, (p->>'kpi_score')::numeric AS kpi
    FROM m CROSS JOIN LATERAL jsonb_array_elements(CASE
      WHEN EXISTS (SELECT 1 FROM public.checklist_shift_runs r WHERE r.store_id=_store AND r.run_date >= m.d0 AND r.run_date < m.d1)
      THEN private.v1_bonus_compute(_store, m.month)->'people' ELSE '[]'::jsonb END) p
    WHERE (p->>'weight_assigned')::numeric > 0
  ), ts AS (
    SELECT t.employee_id AS eid, t.store_id, t.month, t.hours FROM public.monthly_timesheets t
    WHERE t.employee_id IN (SELECT ppl.id FROM ppl) AND t.month IN (SELECT m.month FROM m)
  ), qr AS (
    SELECT r.employee_id AS eid, r.store_id, to_char(r.work_date, 'YYYY-MM') AS month,
      sum(private.v1_att_minutes(r)) / 60.0 AS hours
    FROM public.attendance_records r
    WHERE r.employee_id IN (SELECT ppl.id FROM ppl) AND r.check_in_at IS NOT NULL
      AND r.work_date >= (SELECT min(m.d0) FROM m)
    GROUP BY 1, 2, 3
  ), hrs AS (
    -- Saved "Nhập giờ làm" wins over QR for that store and month, as in Bảng lương.
    SELECT z.eid, z.month, sum(z.hours) AS hours FROM (
      SELECT ts.eid, ts.month, ts.hours FROM ts
      UNION ALL
      SELECT qr.eid, qr.month, qr.hours FROM qr
      WHERE NOT EXISTS (SELECT 1 FROM ts WHERE ts.eid=qr.eid AND ts.store_id=qr.store_id AND ts.month=qr.month)) z
    GROUP BY 1, 2
  )
  SELECT ppl.id, jsonb_agg(jsonb_build_object('month', m.month, 'done', m.n > 0, 'kpi', s.kpi,
      'hours', round(coalesce(h.hours, 0), 1),
      'violations', (SELECT count(*) FROM public.violation_records v WHERE v.employee_id=ppl.id AND v.status='approved'
                       AND v.incident_date >= m.d0 AND v.incident_date < m.d1)) ORDER BY m.n)
  FROM ppl CROSS JOIN m
  LEFT JOIN score s ON s.eid=ppl.id AND s.month=m.month
  LEFT JOIN hrs h ON h.eid=ppl.id AND h.month=m.month
  GROUP BY ppl.id
$function$;

-- Pure rule: the first level (best first) whose own last N finished months all pass.
-- No level → `missing` says what the easiest level (the last one) still lacks.
CREATE FUNCTION private.v1_raise_level(_months jsonb, _since date, _full_time boolean, _cfg jsonb)
 RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $function$
DECLARE l jsonb; n int; scored int; fresh int; av numeric; lo numeric; hrs numeric; vio int; miss text[];
  need_h numeric := (_cfg->>CASE WHEN _full_time THEN 'full_time_hours' ELSE 'part_time_hours' END)::numeric;
BEGIN
  FOR l IN SELECT x FROM jsonb_array_elements(_cfg->'levels') WITH ORDINALITY AS t(x, o) ORDER BY o LOOP
    n := (l->>'months')::int;
    SELECT count(*) FILTER (WHERE q.ok), count(*) FILTER (WHERE q.ok AND q.kpi IS NOT NULL),
      avg(q.kpi) FILTER (WHERE q.ok), min(q.kpi) FILTER (WHERE q.ok),
      avg(q.hours) FILTER (WHERE q.ok), coalesce(sum(q.vio) FILTER (WHERE q.ok), 0)
    INTO fresh, scored, av, lo, hrs, vio
    FROM (SELECT (x->>'kpi')::numeric AS kpi, (x->>'hours')::numeric AS hours, (x->>'violations')::int AS vio,
            _since IS NULL OR to_date(x->>'month' || '-01', 'YYYY-MM-DD') >= _since AS ok
          FROM jsonb_array_elements(_months) WITH ORDINALITY AS t(x, o)
          WHERE (x->>'done')::boolean ORDER BY o LIMIT n) q;
    miss := '{}';
    IF scored < n THEN miss := miss || format('Cần %s tháng liền có điểm, mới có %s', n, scored); END IF;
    IF scored > 0 AND av < (l->>'avg_min')::numeric THEN
      miss := miss || format('Điểm trung bình %s, cần từ %s', trim_scale(round(av, 1)), l->>'avg_min'); END IF;
    IF scored > 0 AND lo < (l->>'month_min')::numeric THEN
      miss := miss || format('Có tháng chỉ %s điểm, cần từ %s', trim_scale(round(lo, 1)), l->>'month_min'); END IF;
    IF fresh > 0 AND hrs < need_h THEN
      miss := miss || format('Trung bình %s giờ/tháng, cần từ %s', trim_scale(round(hrs, 1)), trim_scale(need_h)); END IF;
    IF l->>'max_violations' IS NOT NULL AND vio > (l->>'max_violations')::int THEN
      miss := miss || format('Có %s vi phạm, chỉ cho phép %s', vio, l->>'max_violations'); END IF;
    IF cardinality(miss) = 0 THEN
      RETURN jsonb_build_object('level', l->>'key', 'months_used', n, 'hourly_add', l->'hourly_add', 'base_pct', l->'base_pct', 'missing', '[]'::jsonb);
    END IF;
  END LOOP;
  RETURN jsonb_build_object('level', 'none', 'missing', to_jsonb(miss));
END $function$;

CREATE FUNCTION private.v1_raise_suggest(_employee uuid, _months jsonb)
 RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT jsonb_build_object('months', _months, 'last_raise', lr.d, 'since', greatest(e.start_date, lr.d),
      'pay_kind', CASE WHEN c.hourly_rate > 0 THEN 'hourly' WHEN c.base_salary > 0 THEN 'monthly' ELSE 'none' END)
    || CASE WHEN private.v1_employee_rank(e.id) >= 30
         THEN jsonb_build_object('level', 'none', 'missing', jsonb_build_array('Quản lý trở lên không chấm điểm KPI'))
         ELSE private.v1_raise_level(_months, greatest(e.start_date, lr.d), e.employment_type='full_time',
                (SELECT to_jsonb(s) FROM public.raise_settings s)) END
  FROM public.employees e LEFT JOIN public.employee_compensation c ON c.employee_id=e.id
  CROSS JOIN LATERAL (SELECT private.v1_last_raise(e.id) AS d) lr
  WHERE e.id=_employee
$function$;

-- What the approver sees later: the facts plus the suggestion as it was on the day of the proposal.
CREATE FUNCTION private.v1_raise_snapshot(_employee uuid)
 RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT private.v1_raise_facts(e.id) || jsonb_build_object('suggestion', private.v1_raise_suggest(e.id,
    (SELECT x.months FROM private.v1_raise_months(e.store_id, e.id) x)))
  FROM public.employees e WHERE e.id=_employee
$function$;

CREATE FUNCTION public.brewsip_raise_suggestions(_store uuid DEFAULT NULL)
 RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT CASE WHEN private.is_active_user() THEN jsonb_build_object(
    'settings', (SELECT to_jsonb(s) - 'id' - 'updated_by' - 'updated_at' FROM public.raise_settings s),
    'people', coalesce((SELECT jsonb_object_agg(x.employee_id, private.v1_raise_suggest(x.employee_id, x.months))
      FROM public.stores st CROSS JOIN LATERAL private.v1_raise_months(st.id, NULL) x
      WHERE (_store IS NULL OR st.id=_store)
        AND (private.is_owner() OR private.v1_role_exact(st.id, ARRAY['operating_partner','partner','manager','shift_leader']::public.app_role[]))
        AND private.v1_raise_can_propose_for(x.employee_id)), '{}'::jsonb)) END
$function$;

CREATE FUNCTION public.brewsip_raise_settings_save(_s jsonb)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE l jsonb; clean jsonb := '[]'; k text;
BEGIN
  PERFORM private.v1_require_owner();
  FOREACH k IN ARRAY ARRAY['excellent','very_good','good'] LOOP
    SELECT x INTO l FROM jsonb_array_elements(_s->'levels') x WHERE x->>'key'=k;
    IF l IS NULL OR ((l->>'months')::int BETWEEN 1 AND 6 AND (l->>'avg_min')::numeric BETWEEN 0 AND 100
      AND (l->>'month_min')::numeric BETWEEN 0 AND 100 AND (l->>'hourly_add')::numeric BETWEEN 0 AND 100000
      AND (l->>'base_pct')::numeric BETWEEN 0 AND 50 AND coalesce((l->>'max_violations')::int, 0) BETWEEN 0 AND 100) IS NOT TRUE THEN
      RAISE EXCEPTION 'Cài đặt không hợp lệ: tháng 1–6, điểm 0–100, tăng tối đa 100.000đ/giờ hoặc 50%%';
    END IF;
    clean := clean || jsonb_build_object('key', k, 'months', (l->>'months')::int, 'avg_min', (l->>'avg_min')::numeric,
      'month_min', (l->>'month_min')::numeric, 'max_violations', (l->>'max_violations')::int,
      'hourly_add', round((l->>'hourly_add')::numeric), 'base_pct', (l->>'base_pct')::numeric);
  END LOOP;
  UPDATE public.raise_settings SET levels=clean, full_time_hours=(_s->>'full_time_hours')::numeric,
    part_time_hours=(_s->>'part_time_hours')::numeric, updated_by=auth.uid(), updated_at=now();
END $function$;

-- Propose "tăng thêm bao nhiêu" without seeing the pay (Trưởng ca, Quản lý không có "Xem lương"): the database
-- adds it to the current pay. _id set = send a returned proposal again. The proposer never sees the total.
CREATE FUNCTION public.brewsip_propose_raise_add(_employee uuid, _id uuid, _hourly_add numeric, _base_pct numeric, _reason text)
 RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE e public.employees%ROWTYPE; c public.employee_compensation%ROWTYPE; p public.raise_proposals%ROWTYPE;
  nh numeric; nb numeric; f jsonb; r uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF NOT FOUND OR e.status<>'active' OR NOT private.v1_raise_can_propose_for(e.id) THEN
    RAISE EXCEPTION 'Bạn không được đề xuất tăng lương cho người này' USING ERRCODE='42501'; END IF;
  IF e.user_id=auth.uid() THEN RAISE EXCEPTION 'Không tự đề xuất tăng lương cho chính mình' USING ERRCODE='42501'; END IF;
  IF length(btrim(coalesce(_reason,''))) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'Cần lý do đề xuất'; END IF;
  IF (_hourly_add IS NULL) = (_base_pct IS NULL) THEN RAISE EXCEPTION 'Nhập mức tăng đề xuất'; END IF;
  IF _hourly_add NOT BETWEEN 1 AND 100000 OR _base_pct <= 0 OR _base_pct > 50 THEN
    RAISE EXCEPTION 'Mức tăng không hợp lệ: tối đa 100.000đ/giờ hoặc 50%%'; END IF;
  SELECT * INTO c FROM public.employee_compensation WHERE employee_id=e.id;
  IF _hourly_add IS NOT NULL THEN
    IF coalesce(c.hourly_rate, 0) <= 0 THEN RAISE EXCEPTION 'Nhân viên này chưa có lương theo giờ, nhờ Owner hoặc Partner nhập lương trước'; END IF;
    nh := c.hourly_rate + round(_hourly_add);
  ELSE
    IF coalesce(c.base_salary, 0) <= 0 THEN RAISE EXCEPTION 'Nhân viên này chưa có lương tháng, nhờ Owner hoặc Partner nhập lương trước'; END IF;
    nb := round(c.base_salary * (1 + _base_pct / 100), -3);
  END IF;
  f := private.v1_raise_snapshot(e.id) || jsonb_build_object('add', jsonb_build_object('hourly', round(_hourly_add), 'base_pct', _base_pct));
  IF _id IS NULL THEN
    IF EXISTS (SELECT 1 FROM public.raise_proposals WHERE employee_id=e.id AND status IN ('pending','changes_requested')) THEN
      RAISE EXCEPTION 'Nhân viên này đã có đề xuất đang mở'; END IF;
    INSERT INTO public.raise_proposals(employee_id, store_id, employee_name, proposed_by, current_base_salary, current_hourly_rate, proposed_base_salary, proposed_hourly_rate, reason, facts)
    VALUES (e.id, e.store_id, e.full_name, auth.uid(), c.base_salary, c.hourly_rate, nb, nh, btrim(_reason), f)
    RETURNING id INTO r;
    RETURN r;
  END IF;
  SELECT * INTO p FROM public.raise_proposals WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR p.proposed_by<>auth.uid() OR p.employee_id<>e.id THEN
    RAISE EXCEPTION 'Chỉ người đề xuất được sửa và gửi lại' USING ERRCODE='42501'; END IF;
  IF p.status<>'changes_requested' THEN RAISE EXCEPTION 'Đề xuất không ở trạng thái yêu cầu chỉnh sửa'; END IF;
  UPDATE public.raise_proposals SET status='pending', proposed_base_salary=nb, proposed_hourly_rate=nh,
    reason=btrim(_reason), facts=f, current_base_salary=c.base_salary, current_hourly_rate=c.hourly_rate,
    decided_by=NULL, decided_at=NULL, decided_role=NULL, effective_date=NULL
  WHERE id=_id;
  RETURN _id;
END $function$;

-- Small changes to five existing functions, by exact text; stops if a body is not the expected one.
DO $do$
DECLARE x record; d text;
BEGIN
  FOR x IN SELECT * FROM (VALUES
    (1, 'private.v1_raise_facts(uuid)',
      $a$(SELECT max(coalesce(r.effective_date, r.decided_at::date)) FROM public.raise_proposals r WHERE r.employee_id=e.id AND r.status='approved')$a$,
      $b$private.v1_last_raise(e.id)$b$),
    (2, 'public.brewsip_raise_candidates(uuid)',
      $a$private.v1_raise_can_propose(e.store_id)
    AND (e.user_id IS DISTINCT FROM auth.uid() OR private.is_owner())$a$,
      $b$private.v1_raise_can_propose_for(e.id)$b$),
    (3, 'public.brewsip_propose_raise(uuid,numeric,numeric,text)', 'private.v1_raise_facts(e.id)', 'private.v1_raise_snapshot(e.id)'),
    (4, 'public.brewsip_resubmit_raise(uuid,numeric,numeric,text)', 'private.v1_raise_facts(p.employee_id)', 'private.v1_raise_snapshot(p.employee_id)'),
    (5, 'public.brewsip_raise_proposals(uuid,text,integer)', 'OR r.proposed_by=auth.uid()', $b$OR (r.proposed_by=auth.uid() AND NOT r.facts ? 'add')$b$),
    (6, 'public.brewsip_raise_proposals(uuid,text,integer)', 'r.reason, r.facts,',
      $b$r.reason, CASE WHEN private.can_view_compensation(r.employee_id) OR (r.proposed_by=auth.uid()) THEN r.facts ELSE r.facts - 'add' END,$b$),
    (7, 'public.brewsip_raise_proposals(uuid,text,integer)', 'OR private.v1_raise_can_propose(r.store_id))',
      $b$OR private.v1_raise_can_propose(r.store_id)
      OR ((r.proposed_by=auth.uid()) AND private.v1_store_active(r.store_id) AND private.v1_role_exact(r.store_id, ARRAY['shift_leader']::public.app_role[])))$b$)
  ) AS t(o, fn, a, b) ORDER BY o LOOP
    d := pg_get_functiondef(x.fn::regprocedure);
    IF position(x.a IN d) = 0 THEN RAISE EXCEPTION '52: % không đúng phiên bản mong đợi (bước %)', x.fn, x.o; END IF;
    EXECUTE replace(d, x.a, x.b);
  END LOOP;
END $do$;

REVOKE ALL ON FUNCTION private.v1_last_raise(uuid), private.v1_raise_can_propose_for(uuid), private.v1_raise_months(uuid,uuid),
  private.v1_raise_level(jsonb,date,boolean,jsonb), private.v1_raise_suggest(uuid,jsonb), private.v1_raise_snapshot(uuid),
  public.brewsip_raise_suggestions(uuid), public.brewsip_raise_settings_save(jsonb),
  public.brewsip_propose_raise_add(uuid,uuid,numeric,numeric,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_raise_suggestions(uuid), public.brewsip_raise_settings_save(jsonb),
  public.brewsip_propose_raise_add(uuid,uuid,numeric,numeric,text) TO authenticated;
