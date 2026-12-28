-- 96b: Doanh thu ca is approved (Owner 2026-12-28 23:42 VN: "ca trưởng nhập, xong rồi từ quản lý trở lên sẽ là người duyệt").
--  * A figure typed by a Trưởng ca waits ("Chờ duyệt"); one typed by Quản lý trở lên is approved at once.
--  * Quản lý trở lên approve it and may correct the number while approving. Once approved a Trưởng ca can no longer
--    change it (ask the Quản lý); a Quản lý may still correct it. Every change and approval is kept in the log.
--  * Only approved figures count: shift bonus, the month's revenue (from 01/2027) and the totals on screen.
--    A waiting figure is not listed as missing.
--  * Waiting figures appear in "Việc cần bạn duyệt" on Tổng quan (kind shift_revenue) and as a phone notice (SQL 95).
-- Runs right after 96. Rollback: 96-shift-revenue-by-part.rollback.draft.sql undoes 96 and 96b together.
BEGIN;
DO $do$ BEGIN
  IF to_regclass('public.store_shift_revenue') IS NULL THEN RAISE EXCEPTION '96b: run 96 first'; END IF;
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'store_shift_revenue' AND column_name = 'status') THEN
    RAISE EXCEPTION '96b already applied';
  END IF;
END $do$;
INSERT INTO private.v1_96_backup SELECT x, pg_get_functiondef(x::regprocedure) FROM unnest(ARRAY['public.brewsip_approval_inbox()', 'private.v1_push_inbox_run()']) x;

-- Figures already there were typed by a Quản lý (the old screen allowed nobody else): approved.
ALTER TABLE public.store_shift_revenue
  ADD COLUMN status text CHECK (status IN ('pending','approved')),
  ADD COLUMN approved_by uuid, ADD COLUMN approved_at timestamptz;
UPDATE public.store_shift_revenue SET status = 'approved', approved_by = entered_by, approved_at = entered_at;
ALTER TABLE public.store_shift_revenue ALTER COLUMN status SET NOT NULL;
ALTER TABLE public.store_shift_revenue_log ADD COLUMN action text NOT NULL DEFAULT 'save' CHECK (action IN ('save','approve'));

CREATE OR REPLACE FUNCTION private.v1_shift_revenue_month(_store uuid, _from date, _to date) RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT sum(s.revenue) FROM public.store_shift_revenue s
  WHERE s.store_id = _store AND s.work_date >= _from AND s.work_date < _to AND s.revenue IS NOT NULL AND s.status = 'approved' $$;

DO $do$
DECLARE d text := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure);
  a text := $a$WHERE sr.store_id = _store AND sr.work_date >= d0 AND sr.work_date < d1 AND sr.revenue IS NOT NULL)$a$;
  b text := $a$WHERE sr.store_id = _store AND sr.work_date >= d0 AND sr.work_date < d1 AND sr.revenue IS NOT NULL AND sr.status = 'approved')$a$;
BEGIN
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION '96b: v1_bonus_compute is not the 96 version'; END IF;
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
    'can_approve', private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]),
    'shift_bonus', (cfg->>'shift_bonus')::numeric,
    'month_total', private.v1_shift_revenue_month(_store, m0, m1),
    'month_typed', (SELECT k.actual_revenue FROM public.revenue_kpis k WHERE k.store_id = _store AND k.month = to_char(_date, 'YYYY-MM')),
    'month_uses_shifts', m0 >= DATE '2027-01-01',
    'month_missing', coalesce((SELECT jsonb_agg(jsonb_build_object('date', g.d::date, 'slot', z.slot, 'shift', private.v1_slot_label(z.slot)) ORDER BY g.d, z.i)
      FROM generate_series(m0, least(m1 - 1, today - 1), interval '1 day') g(d)
      CROSS JOIN (VALUES ('morning',1),('afternoon',2),('evening',3)) z(slot, i)
      WHERE NOT EXISTS (SELECT 1 FROM public.store_shift_revenue s WHERE s.store_id = _store AND s.work_date = g.d::date AND s.slot = z.slot AND s.revenue IS NOT NULL)), '[]'),
    -- every figure of this store still waiting, oldest first, so the approver can open that day
    'pending', coalesce((SELECT jsonb_agg(jsonb_build_object('date', s.work_date, 'slot', s.slot, 'shift', private.v1_slot_label(s.slot),
        'revenue', s.revenue, 'entered_by_name', private.v1_person_label(s.entered_by)) ORDER BY s.work_date, array_position(ARRAY['morning','afternoon','evening'], s.slot))
      FROM public.store_shift_revenue s WHERE s.store_id = _store AND s.status = 'pending'), '[]'),
    'shifts', (SELECT jsonb_agg(jsonb_build_object(
        'slot', z.slot, 'shift', private.v1_slot_label(z.slot),
        'from', to_char(h[z.i], 'HH24:MI'), 'to', to_char(h[z.i + 1], 'HH24:MI'),
        'revenue', s.revenue, 'status', s.status,
        'target', CASE WHEN z.slot = 'evening' THEN (cfg->>'shift_target_evening')::numeric ELSE (cfg->>'shift_target')::numeric END,
        'entered_by_name', private.v1_person_label(s.entered_by), 'entered_at', s.entered_at,
        'approved_by_name', CASE WHEN s.approved_by IS DISTINCT FROM s.entered_by THEN private.v1_person_label(s.approved_by) END,
        'crew', coalesce((SELECT jsonb_agg(jsonb_build_object('name', e.full_name, 'minutes', c.minutes) ORDER BY e.full_name)
          FROM private.v1_slot_crew(_store, _date, z.slot) c JOIN public.employees e ON e.id = c.employee_id), '[]'))
      ORDER BY z.i)
      FROM (VALUES ('morning',1),('afternoon',2),('evening',3)) z(slot, i)
      LEFT JOIN public.store_shift_revenue s ON s.store_id = _store AND s.work_date = _date AND s.slot = z.slot));
END $$;

-- Shared checks of typing and approving.
CREATE FUNCTION private.v1_shift_revenue_check(_store uuid, _date date, _slot text, _revenue numeric) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF _slot IS NULL OR _slot NOT IN ('morning','afternoon','evening') THEN RAISE EXCEPTION 'Ca không hợp lệ'; END IF;
  IF _revenue IS NOT NULL AND (_revenue < 0 OR _revenue > 10000000000) THEN RAISE EXCEPTION 'Doanh thu ca không hợp lệ'; END IF;
  IF _date > private.v1_now_vn()::date THEN RAISE EXCEPTION 'Chưa đến ngày này'; END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id = _store
       AND b.month = to_char(_date, 'YYYY-MM') AND b.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
  END IF;
END $$;
REVOKE ALL ON FUNCTION private.v1_shift_revenue_check(uuid,date,text,numeric) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.brewsip_shift_revenue_slot_save(_store uuid, _date date, _slot text, _revenue numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE cur public.store_shift_revenue%ROWTYPE; boss boolean; v numeric := round(_revenue);
BEGIN
  IF _date IS NULL OR NOT private.v1_kpi_can(_store, ARRAY['partner','manager','shift_leader']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Trưởng ca trở lên được nhập doanh thu ca' USING ERRCODE = '42501';
  END IF;
  PERFORM private.v1_shift_revenue_check(_store, _date, _slot, _revenue);
  boss := private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]);
  SELECT * INTO cur FROM public.store_shift_revenue s WHERE s.store_id = _store AND s.work_date = _date AND s.slot = _slot FOR UPDATE;
  IF FOUND AND cur.status = 'approved' AND NOT boss THEN
    RAISE EXCEPTION 'Doanh thu ca này đã được duyệt. Muốn sửa, nhờ Quản lý sửa giúp' USING ERRCODE = '42501';
  END IF;
  IF FOUND AND cur.revenue IS NOT DISTINCT FROM v AND (cur.status = 'approved' OR NOT boss) THEN RETURN; END IF;
  INSERT INTO public.store_shift_revenue(store_id, work_date, slot, revenue, entered_by, entered_at, status, approved_by, approved_at)
  VALUES (_store, _date, _slot, v, auth.uid(), now(), CASE WHEN boss THEN 'approved' ELSE 'pending' END,
          CASE WHEN boss THEN auth.uid() END, CASE WHEN boss THEN now() END)
  ON CONFLICT (store_id, work_date, slot) DO UPDATE SET revenue = EXCLUDED.revenue, entered_by = EXCLUDED.entered_by, entered_at = now(),
    status = EXCLUDED.status, approved_by = EXCLUDED.approved_by, approved_at = EXCLUDED.approved_at;
  INSERT INTO public.store_shift_revenue_log(store_id, work_date, slot, old_revenue, new_revenue, changed_by, action)
  VALUES (_store, _date, _slot, cur.revenue, v, auth.uid(), CASE WHEN boss THEN 'approve' ELSE 'save' END);
END $$;

-- Quản lý trở lên approve a waiting figure, with the number they checked (may differ: then it is corrected).
CREATE FUNCTION public.brewsip_shift_revenue_approve(_store uuid, _date date, _slot text, _revenue numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE cur public.store_shift_revenue%ROWTYPE; v numeric := round(_revenue);
BEGIN
  IF _date IS NULL OR NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được duyệt doanh thu ca' USING ERRCODE = '42501';
  END IF;
  IF _revenue IS NULL THEN RAISE EXCEPTION 'Nhập doanh thu ca trước khi duyệt'; END IF;
  PERFORM private.v1_shift_revenue_check(_store, _date, _slot, _revenue);
  SELECT * INTO cur FROM public.store_shift_revenue s WHERE s.store_id = _store AND s.work_date = _date AND s.slot = _slot FOR UPDATE;
  IF NOT FOUND OR cur.status <> 'pending' THEN RAISE EXCEPTION 'Ca này không có doanh thu chờ duyệt'; END IF;
  UPDATE public.store_shift_revenue SET revenue = v, status = 'approved', approved_by = auth.uid(), approved_at = now()
   WHERE id = cur.id;
  INSERT INTO public.store_shift_revenue_log(store_id, work_date, slot, old_revenue, new_revenue, changed_by, action)
  VALUES (_store, _date, _slot, cur.revenue, v, auth.uid(), 'approve');
END $$;

CREATE OR REPLACE FUNCTION public.brewsip_shift_revenue_range(_store uuid, _from date, _to date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE cfg jsonb;
BEGIN
  IF _from IS NULL OR _to IS NULL OR _to < _from OR _to - _from > 92
     OR NOT private.v1_kpi_can(_store, ARRAY['partner','manager','shift_leader']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Trưởng ca trở lên xem được doanh thu ca (tối đa 3 tháng)' USING ERRCODE = '42501';
  END IF;
  cfg := private.v1_bonus_settings(_store, to_char(_from, 'YYYY-MM'));
  RETURN jsonb_build_object('from', _from, 'to', _to, 'rows', coalesce((SELECT jsonb_agg(jsonb_build_object(
      'date', g.d::date, 'slot', z.slot, 'shift', private.v1_slot_label(z.slot), 'revenue', s.revenue, 'status', s.status,
      'target', CASE WHEN z.slot = 'evening' THEN (cfg->>'shift_target_evening')::numeric ELSE (cfg->>'shift_target')::numeric END)
      ORDER BY g.d, z.i)
    FROM generate_series(_from, _to, interval '1 day') g(d)
    CROSS JOIN (VALUES ('morning',1),('afternoon',2),('evening',3)) z(slot, i)
    LEFT JOIN public.store_shift_revenue s ON s.store_id = _store AND s.work_date = g.d::date AND s.slot = z.slot), '[]'));
END $$;

-- "Việc cần bạn duyệt": waiting shift revenue, for Quản lý trở lên of that store.
DO $do$
DECLARE d text := pg_get_functiondef('public.brewsip_approval_inbox()'::regprocedure);
  a text := $a$    IF private.v1_can_approve(s.id) THEN
      SELECT count(*) INTO n FROM public.monthly_bonus_sheets b$a$;
  b text := $a$    -- 96b: doanh thu ca chờ duyệt
    IF private.v1_kpi_can(s.id, ARRAY['partner','manager']::public.app_role[]) THEN
      SELECT count(*), string_agg(private.v1_slot_label(r.slot) || ' ' || to_char(r.work_date, 'DD/MM'), ', ' ORDER BY r.work_date, array_position(ARRAY['morning','afternoon','evening'], r.slot))
        INTO n, who FROM public.store_shift_revenue r WHERE r.store_id = s.id AND r.status = 'pending';
      IF n > 0 THEN out := out || jsonb_build_object('kind','shift_revenue','store_id',s.id,'store_name',s.store_name,'count',n,
        'note', CASE WHEN n > 3 THEN split_part(who, ', ', 1) || ', ' || split_part(who, ', ', 2) || ', ' || split_part(who, ', ', 3) || '…' ELSE who END); END IF;
    END IF;
$a$ || a;
BEGIN
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION '96b: brewsip_approval_inbox is not the expected version'; END IF;
  EXECUTE replace(d, a, b);
END $do$;

-- Phone notice for it (SQL 95), like the other approvals.
DO $do$
DECLARE d text := pg_get_functiondef('private.v1_push_inbox_run()'::regprocedure);
  a text := $a$WHEN 'initiative' THEN 'Chờ xét điểm chủ động' END;$a$;
  b text := $a$WHEN 'initiative' THEN 'Chờ xét điểm chủ động' WHEN 'shift_revenue' THEN 'Doanh thu ca chờ duyệt' END;$a$;
BEGIN
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION '96b: v1_push_inbox_run is not the expected version'; END IF;
  EXECUTE replace(d, a, b);
END $do$;

REVOKE ALL ON FUNCTION public.brewsip_shift_revenue_approve(uuid,date,text,numeric) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_shift_revenue_approve(uuid,date,text,numeric) TO authenticated;
COMMIT;
