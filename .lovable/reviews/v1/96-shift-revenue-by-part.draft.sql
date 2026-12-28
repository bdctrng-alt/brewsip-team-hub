-- 96: Doanh thu ca by the part of the day, not by checklist (Owner 2026-12-28, screenshot "Ủ cà phê").
--  * Revenue is typed per store, day and part of the day (Sáng / Chiều / Tối = the store's "Ca …" hours) in a new
--    table store_shift_revenue, whatever checklist templates exist. Every change is kept in store_shift_revenue_log.
--  * Trưởng ca trở lên may type it (was Quản lý trở lên). Not a future day, not once that month's bonus sheet is sent.
--  * Who worked a part = people below Quản lý with paid minutes in it (v1_slot_minutes, SQL 93): the crew a Quản lý
--    recorded on that part's checklist if any (as for KPI), else check-ins, else the published schedule.
--  * Shift bonus reads this table: same conditions (target, 10.000đ per hour up to 50.000đ, from 01/01/2027,
--    checklist work of that part done when a checklist of that part exists, no violation in that part).
--  * The month's shift revenues are the month's revenue from 01/2027 ("tổng lại chính là doanh thu tháng");
--    a figure typed on Mục tiêu doanh thu only counts when no shift revenue was typed. 2026 months keep the typed
--    figure first (Thái Phiên December 185.000.000).
--  * brewsip_shift_revenue_range(store, from, to): every day × part with revenue, for the week / month view.
--  * Mục tiêu doanh thu: only Owner, Partner and Operating Partner may set it (Owner 2026-12-28), no longer Quản lý.
--    Approval stays as it was (Owner's is approved at once, the others wait for approval).
--  * Revenue already typed per checklist run (3 rows on Staging, none expected on Production) is copied over.
-- The old functions are saved in private.v1_96_backup so the rollback can put them back.
-- Runs after 95. Rollback: 96-shift-revenue-by-part.rollback.draft.sql
BEGIN;
DO $do$ BEGIN
  IF to_regclass('public.store_shift_revenue') IS NOT NULL THEN RAISE EXCEPTION '96 already applied'; END IF;
  IF position('v1_slot_minutes' in pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure)) = 0 THEN RAISE EXCEPTION '96: run 93 first'; END IF;
END $do$;

CREATE TABLE private.v1_96_backup (name text PRIMARY KEY, def text NOT NULL);
INSERT INTO private.v1_96_backup SELECT x, pg_get_functiondef(x::regprocedure) FROM unnest(ARRAY[
  'private.v1_bonus_compute(uuid,text)', 'private.v1_shift_revenue_month(uuid,date,date)',
  'public.brewsip_shift_revenue_day(uuid,date)', 'public.brewsip_shift_revenue_save(uuid,numeric)',
  'public.brewsip_kpi_set_target(uuid,text,numeric,jsonb,boolean)', 'public.brewsip_kpi_month(text,uuid)']) x;
REVOKE ALL ON private.v1_96_backup FROM PUBLIC, anon, authenticated, service_role;

CREATE TABLE public.store_shift_revenue (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id),
  work_date date NOT NULL,
  slot text NOT NULL CHECK (slot IN ('morning','afternoon','evening')),
  revenue numeric(14,0) CHECK (revenue IS NULL OR revenue BETWEEN 0 AND 10000000000),
  entered_by uuid, entered_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, work_date, slot));
CREATE TABLE public.store_shift_revenue_log (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  store_id uuid NOT NULL, work_date date NOT NULL, slot text NOT NULL,
  old_revenue numeric(14,0), new_revenue numeric(14,0), changed_by uuid, changed_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.store_shift_revenue ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.store_shift_revenue_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.store_shift_revenue, public.store_shift_revenue_log FROM PUBLIC, anon, authenticated;

INSERT INTO public.store_shift_revenue(store_id, work_date, slot, revenue, entered_by, entered_at)
SELECT DISTINCT ON (r.store_id, r.run_date, private.v1_cl_slot_of(NULL, r.kind, r.shift))
  r.store_id, r.run_date, private.v1_cl_slot_of(NULL, r.kind, r.shift), sd.shift_revenue, sd.entered_by, coalesce(sd.updated_at, now())
FROM public.shift_run_details sd JOIN public.checklist_shift_runs r ON r.id = sd.run_id
WHERE sd.shift_revenue IS NOT NULL
ORDER BY r.store_id, r.run_date, private.v1_cl_slot_of(NULL, r.kind, r.shift), sd.updated_at DESC NULLS LAST;

CREATE OR REPLACE FUNCTION private.v1_shift_revenue_month(_store uuid, _from date, _to date) RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT sum(s.revenue) FROM public.store_shift_revenue s
  WHERE s.store_id = _store AND s.work_date >= _from AND s.work_date < _to AND s.revenue IS NOT NULL $$;

-- People below Quản lý with paid minutes in a part of the day: the crew a Quản lý recorded on that part's checklist
-- if any (as for KPI, v1_cl_crew), else their check-ins, else the published schedule.
CREATE FUNCTION private.v1_slot_crew(_store uuid, _date date, _slot text) RETURNS TABLE(employee_id uuid, minutes numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  WITH rec AS (
    SELECT DISTINCT unnest(sd.staff_ids) AS id FROM public.checklist_shift_runs r JOIN public.shift_run_details sd ON sd.run_id = r.id
    WHERE r.store_id = _store AND r.run_date = _date AND sd.staff_ids <> '{}'
      AND coalesce((SELECT c.origin_slot FROM public.checklist_tasks c WHERE c.run_id = r.id LIMIT 1), private.v1_cl_slot_of(NULL, r.kind, r.shift)) = _slot),
  ids AS (
    SELECT id FROM rec
    UNION SELECT a.employee_id FROM public.attendance_records a
      WHERE NOT EXISTS (SELECT 1 FROM rec) AND a.store_id = _store AND a.work_date = _date AND a.check_in_at IS NOT NULL
    UNION SELECT s.employee_id FROM public.schedule_assignments s JOIN public.schedule_weeks w ON w.id = s.week_id AND w.status = 'published'
      WHERE NOT EXISTS (SELECT 1 FROM rec) AND s.store_id = _store AND s.work_date = _date AND s.leave_reason IS NULL)
  SELECT x.id, x.m FROM (
    SELECT e.id, private.v1_slot_minutes(_store, e.id, _date, _slot) m FROM public.employees e
    WHERE e.id IN (SELECT id FROM ids) AND private.v1_role_rank(private.v1_user_role_at(e.user_id, _store)) < 30) x
  WHERE x.m > 0 $$;
-- 87's rule for a part of the day: a customer mistake found by the person themself, or at another store / part, spares the shift bonus.
CREATE FUNCTION private.v1_violation_hits_slot(_violation uuid, _store uuid, _slot text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT NOT EXISTS (SELECT 1 FROM public.customer_mistakes m
    WHERE m.violation_id = _violation AND (m.found_by = 'self' OR m.store_id <> _store OR m.slot <> _slot)) $$;
CREATE FUNCTION private.v1_slot_label(_slot text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
  SELECT CASE _slot WHEN 'morning' THEN 'Ca sáng' WHEN 'afternoon' THEN 'Ca chiều' ELSE 'Ca tối' END $$;
REVOKE ALL ON FUNCTION private.v1_slot_crew(uuid,date,text), private.v1_violation_hits_slot(uuid,uuid,text), private.v1_slot_label(text)
  FROM PUBLIC, anon, authenticated, service_role;

DO $do$
DECLARE d text := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure); s int; e int; a text; b text;
BEGIN
  s := position('  WITH runs AS (' in d);
  e := position('  INTO shifts' in d);
  IF s = 0 OR e = 0 OR e < s OR position('v1_slot_minutes(_store, who, run.run_date' in d) = 0 THEN RAISE EXCEPTION '96: v1_bonus_compute is not the expected version'; END IF;
  d := left(d, s - 1) || $b$  -- 96: one line per part of the day with revenue typed, crew = paid minutes in that part.
  WITH parts AS (
    SELECT sr.work_date AS run_date, sr.slot, private.v1_slot_label(sr.slot) AS shift, sr.revenue AS shift_revenue,
      CASE WHEN sr.slot = 'evening' THEN (cfg->>'shift_target_evening')::numeric ELSE (cfg->>'shift_target')::numeric END AS target,
      (SELECT r.id FROM public.checklist_shift_runs r WHERE r.store_id = _store AND r.run_date = sr.work_date
         AND coalesce((SELECT c.origin_slot FROM public.checklist_tasks c WHERE c.run_id = r.id LIMIT 1), private.v1_cl_slot_of(NULL, r.kind, r.shift)) = sr.slot
       ORDER BY (r.kind = 'shift') DESC, r.created_at LIMIT 1) AS run_id
    FROM public.store_shift_revenue sr
    WHERE sr.store_id = _store AND sr.work_date >= d0 AND sr.work_date < d1 AND sr.revenue IS NOT NULL),
  per AS (
    SELECT pt.run_id, pt.run_date, pt.slot, pt.shift, pt.shift_revenue, pt.target, c.employee_id AS who, c.minutes,
      pt.shift_revenue >= pt.target AS reached,
      pt.run_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM public.checklist_shift_runs run CROSS JOIN LATERAL jsonb_array_elements(run.template_snapshot->'items') x
        LEFT JOIN public.checklist_task_results tr ON tr.run_id=run.id AND tr.item_id=(x->>'id')::uuid
        LEFT JOIN public.checklist_item_responses q ON q.run_id=run.id AND q.item_id=(x->>'id')::uuid
        LEFT JOIN public.checklist_tasks ct ON ct.run_id=run.id AND ct.item_id=(x->>'id')::uuid
        WHERE run.id = pt.run_id AND (tr.assigned_to IS NULL OR tr.assigned_to=c.employee_id)
          AND coalesce(CASE WHEN ct.review_status='none' OR ct.id IS NULL THEN tr.result END, CASE WHEN ct.id IS NOT NULL THEN private.v1_cl_result(ct) WHEN q.completed THEN 'done' ELSE 'missed' END) NOT IN ('done','exempt','pending')) AS cl_ok,
      EXISTS (SELECT 1 FROM public.violation_records v WHERE v.employee_id=c.employee_id AND v.status='approved' AND v.incident_date=pt.run_date AND private.v1_violation_hits_slot(v.id, _store, pt.slot)) AS violated
    FROM parts pt CROSS JOIN LATERAL private.v1_slot_crew(_store, pt.run_date, pt.slot) c)
  SELECT coalesce(jsonb_agg(jsonb_build_object('run_id', per.run_id, 'date', per.run_date, 'slot', per.slot, 'shift', per.shift,
      'revenue', per.shift_revenue, 'target', per.target, 'employee_id', who,
      'minutes', per.minutes, 'amount', CASE WHEN reason IS NULL THEN least((cfg->>'shift_bonus')::numeric,
        round(per.minutes * coalesce((cfg->>'shift_bonus_per_hour')::numeric, 10000) / 60, -3)) ELSE 0 END, 'reason', reason)
      ORDER BY per.run_date, array_position(ARRAY['morning','afternoon','evening'], per.slot)), '[]'::jsonb)
$b$ || substr(d, e);
  a := $a$  actual := coalesce(k.actual_revenue, private.v1_shift_revenue_month(_store, d0, d1));$a$;
  b := $a$  -- 96: from 2027 the month's revenue is the sum of the shift revenues typed; a figure typed by hand only when none was typed.
  actual := CASE WHEN d0 >= DATE '2027-01-01' THEN coalesce(private.v1_shift_revenue_month(_store, d0, d1), k.actual_revenue)
                 ELSE coalesce(k.actual_revenue, private.v1_shift_revenue_month(_store, d0, d1)) END;$a$;
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION '96: month revenue line not found'; END IF;
  EXECUTE replace(d, a, b);
END $do$;

CREATE OR REPLACE FUNCTION public.brewsip_shift_revenue_day(_store uuid, _date date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE cfg jsonb; locked boolean; h time[];
  m0 date := date_trunc('month', _date)::date; m1 date := (date_trunc('month', _date) + interval '1 month')::date;
  today date := private.v1_now_vn()::date;
BEGIN
  IF _date IS NULL OR NOT private.v1_kpi_can(_store, ARRAY['partner','manager','shift_leader']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Trưởng ca trở lên được nhập doanh thu ca' USING ERRCODE = '42501';
  END IF;
  cfg := private.v1_bonus_settings(_store, to_char(_date, 'YYYY-MM'));
  h := private.v1_cl_hours(_store);
  locked := EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id = _store
    AND b.month = to_char(_date, 'YYYY-MM') AND b.status IN ('submitted','approved'));
  RETURN jsonb_build_object('date', _date, 'today', today, 'locked', locked, 'future', _date > today,
    'shift_bonus', (cfg->>'shift_bonus')::numeric,
    'month_total', private.v1_shift_revenue_month(_store, m0, m1),
    'month_typed', (SELECT k.actual_revenue FROM public.revenue_kpis k WHERE k.store_id = _store AND k.month = to_char(_date, 'YYYY-MM')),
    'month_uses_shifts', m0 >= DATE '2027-01-01',
    'month_missing', coalesce((SELECT jsonb_agg(jsonb_build_object('date', g.d::date, 'slot', z.slot, 'shift', private.v1_slot_label(z.slot)) ORDER BY g.d, z.i)
      FROM generate_series(m0, least(m1 - 1, today - 1), interval '1 day') g(d)
      CROSS JOIN (VALUES ('morning',1),('afternoon',2),('evening',3)) z(slot, i)
      WHERE NOT EXISTS (SELECT 1 FROM public.store_shift_revenue s WHERE s.store_id = _store AND s.work_date = g.d::date AND s.slot = z.slot AND s.revenue IS NOT NULL)), '[]'),
    'shifts', (SELECT jsonb_agg(jsonb_build_object(
        'slot', z.slot, 'shift', private.v1_slot_label(z.slot),
        'from', to_char(h[z.i], 'HH24:MI'), 'to', to_char(h[z.i + 1], 'HH24:MI'),
        'revenue', s.revenue,
        'target', CASE WHEN z.slot = 'evening' THEN (cfg->>'shift_target_evening')::numeric ELSE (cfg->>'shift_target')::numeric END,
        'entered_by_name', private.v1_person_label(s.entered_by), 'entered_at', s.entered_at,
        'crew', coalesce((SELECT jsonb_agg(jsonb_build_object('name', e.full_name, 'minutes', c.minutes) ORDER BY e.full_name)
          FROM private.v1_slot_crew(_store, _date, z.slot) c JOIN public.employees e ON e.id = c.employee_id), '[]'))
      ORDER BY z.i)
      FROM (VALUES ('morning',1),('afternoon',2),('evening',3)) z(slot, i)
      LEFT JOIN public.store_shift_revenue s ON s.store_id = _store AND s.work_date = _date AND s.slot = z.slot));
END $$;

CREATE FUNCTION public.brewsip_shift_revenue_slot_save(_store uuid, _date date, _slot text, _revenue numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE old numeric; had boolean;
BEGIN
  IF _date IS NULL OR NOT private.v1_kpi_can(_store, ARRAY['partner','manager','shift_leader']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Trưởng ca trở lên được nhập doanh thu ca' USING ERRCODE = '42501';
  END IF;
  IF _slot IS NULL OR _slot NOT IN ('morning','afternoon','evening') THEN RAISE EXCEPTION 'Ca không hợp lệ'; END IF;
  IF _revenue IS NOT NULL AND (_revenue < 0 OR _revenue > 10000000000) THEN RAISE EXCEPTION 'Doanh thu ca không hợp lệ'; END IF;
  IF _date > private.v1_now_vn()::date THEN RAISE EXCEPTION 'Chưa đến ngày này'; END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id = _store
       AND b.month = to_char(_date, 'YYYY-MM') AND b.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
  END IF;
  SELECT s.revenue, true INTO old, had FROM public.store_shift_revenue s WHERE s.store_id = _store AND s.work_date = _date AND s.slot = _slot FOR UPDATE;
  IF coalesce(had, false) AND old IS NOT DISTINCT FROM round(_revenue) THEN RETURN; END IF;
  INSERT INTO public.store_shift_revenue(store_id, work_date, slot, revenue, entered_by, entered_at)
  VALUES (_store, _date, _slot, round(_revenue), auth.uid(), now())
  ON CONFLICT (store_id, work_date, slot) DO UPDATE SET revenue = EXCLUDED.revenue, entered_by = EXCLUDED.entered_by, entered_at = now();
  INSERT INTO public.store_shift_revenue_log(store_id, work_date, slot, old_revenue, new_revenue, changed_by)
  VALUES (_store, _date, _slot, old, round(_revenue), auth.uid());
END $$;

-- Every day × part between two dates (at most 93 days), for the week / month view.
CREATE FUNCTION public.brewsip_shift_revenue_range(_store uuid, _from date, _to date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE cfg jsonb;
BEGIN
  IF _from IS NULL OR _to IS NULL OR _to < _from OR _to - _from > 92
     OR NOT private.v1_kpi_can(_store, ARRAY['partner','manager','shift_leader']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Trưởng ca trở lên xem được doanh thu ca (tối đa 3 tháng)' USING ERRCODE = '42501';
  END IF;
  cfg := private.v1_bonus_settings(_store, to_char(_from, 'YYYY-MM'));
  RETURN jsonb_build_object('from', _from, 'to', _to, 'rows', coalesce((SELECT jsonb_agg(jsonb_build_object(
      'date', g.d::date, 'slot', z.slot, 'shift', private.v1_slot_label(z.slot), 'revenue', s.revenue,
      'target', CASE WHEN z.slot = 'evening' THEN (cfg->>'shift_target_evening')::numeric ELSE (cfg->>'shift_target')::numeric END)
      ORDER BY g.d, z.i)
    FROM generate_series(_from, _to, interval '1 day') g(d)
    CROSS JOIN (VALUES ('morning',1),('afternoon',2),('evening',3)) z(slot, i)
    LEFT JOIN public.store_shift_revenue s ON s.store_id = _store AND s.work_date = g.d::date AND s.slot = z.slot), '[]'));
END $$;

-- Only Owner, Partner, Operating Partner set the revenue target.
DO $do$
DECLARE d text; a text; b text;
BEGIN
  d := pg_get_functiondef('public.brewsip_kpi_set_target(uuid,text,numeric,jsonb,boolean)'::regprocedure);
  a := $a$  IF NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Owner, Partner, Operating Partner hoặc Quản lý được đặt chỉ tiêu' USING ERRCODE='42501';$a$;
  b := $a$  IF NOT private.v1_kpi_can(_store, ARRAY['partner','operating_partner']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Owner, Partner hoặc Operating Partner được đặt mục tiêu doanh thu' USING ERRCODE='42501';$a$;
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION '96: brewsip_kpi_set_target is not the expected version'; END IF;
  EXECUTE replace(d, a, b);
  d := pg_get_functiondef('public.brewsip_kpi_month(text,uuid)'::regprocedure);
  a := $a$'can_set', private.v1_kpi_can(v.id, ARRAY['partner','manager']::public.app_role[]),$a$;
  b := $a$'can_set', private.v1_kpi_can(v.id, ARRAY['partner','operating_partner']::public.app_role[]),$a$;
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION '96: brewsip_kpi_month is not the expected version'; END IF;
  EXECUTE replace(d, a, b);
END $do$;

-- The app before this called the per-checklist save: it now asks to reload.
CREATE OR REPLACE FUNCTION public.brewsip_shift_revenue_save(_run uuid, _revenue numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN RAISE EXCEPTION 'Trang này đã có bản mới, vui lòng tải lại trang'; END $$;

REVOKE ALL ON FUNCTION public.brewsip_shift_revenue_slot_save(uuid,date,text,numeric), public.brewsip_shift_revenue_range(uuid,date,date)
  FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_shift_revenue_slot_save(uuid,date,text,numeric), public.brewsip_shift_revenue_range(uuid,date,date) TO authenticated;
COMMIT;
