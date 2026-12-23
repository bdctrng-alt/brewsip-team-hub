-- 58: keep the app fast with 10 stores / 300 people, and an Owner table comparing the stores.
--   1. The small time/pay helpers were LANGUAGE sql with their own search_path, so Postgres planned them again on every
--      call. As plpgsql they keep their plan. Same results; compared on a test copy with 47,580 punches.
--   2. "Việc cần bạn duyệt" counts punches with the helpers directly instead of building the full record of each one.
--      Together, on that copy: from more than 60 seconds to about 1.
--   3. New brewsip_store_overview(_month), Owner only.
-- No table and no staff data is changed. The previous app keeps working.
-- Rollback: 58-speed-and-store-overview.rollback.draft.sql
BEGIN;
-- 1. SELECT expression -> BEGIN RETURN expression; END, in order of dependency, only from the exact known versions.
DO $do$ DECLARE f record; d text; b text; BEGIN
  FOR f IN SELECT * FROM (VALUES
    (1,'private.v1_vn_ts(date,time)','e0f323063539c3373d19be549d4dd930'),(2,'private.v1_now_vn()','00df413f287db7a0f66e82f3b4a30cf6'),
    (3,'private.v1_ot_auto_max()','61a2442fdc5b3f909269922c70e1f203'),(4,'private.v1_att_late(public.attendance_records)','755bf5d1f80e2e551243756ad21aa913'),
    (5,'private.v1_att_early_at(public.attendance_records,timestamptz)','ec3340ce2f1a3905761a4cad80b728e8'),(6,'private.v1_att_early(public.attendance_records)','7173e9d51498ba5e91be7ae9c962425d'),
    (7,'private.v1_att_pending(public.attendance_records)','20edade32d75c5ef99a4a13a63427d66'),(8,'private.v1_att_pay_status(public.attendance_records)','eea4cb90a2ce189e4a04ea180d3b8368'),
    (9,'private.v1_att_minutes(public.attendance_records)','1f2cfdb35d0f69dcb100feebf32f56a7'),(10,'private.v1_att_ot(public.attendance_records)','747c7b23768f4269c2fd552e9aa2431e'),
    (11,'private.is_active_user()','fed9b82988133f651c6b1dcbe94e8c3e'),(12,'private.is_owner()','794e8f9859a41db7eaa6f1d06471fc3f'),
    (13,'private.v1_is_self(uuid)','d9afe2f09aecf8055dcc44bd2b443866'),(14,'private.v1_att_json(public.attendance_records)','511418d26bb9b87a6ba43023dd5493d3')) v(o,fn,h) ORDER BY o LOOP
    d := pg_get_functiondef(f.fn::regprocedure);
    IF md5(d) <> f.h THEN RAISE EXCEPTION '58: % is not the expected version', f.fn; END IF;
    b := split_part(d, '$function$', 2);
    b := regexp_replace(rtrim(b, E' \n;'), '\mSELECT\s+', 'RETURN ', '');
    b := E'\nBEGIN\n  ' || ltrim(b, E' \n') || E';\nEND ';
    EXECUTE replace(split_part(d, '$function$', 1), 'LANGUAGE sql', 'LANGUAGE plpgsql') || '$function$' || b || '$function$';
  END LOOP;
END $do$;

-- 2. The approval list.
DO $do$
DECLARE d text := pg_get_functiondef('public.brewsip_approval_inbox()'::regprocedure);
  a text; b text;
BEGIN
  IF md5(d) <> 'e41639b6a52345915f53855202099766' THEN RAISE EXCEPTION '58: brewsip_approval_inbox is not the expected version'; END IF;
  FOREACH a IN ARRAY ARRAY[
    $q$         CROSS JOIN LATERAL (SELECT private.v1_att_json(r) j) x
$q$, $q$coalesce((x.j->>'late')::boolean, false) AND r.late_status IS NULL$q$, $q$coalesce((x.j->>'early')::boolean, false) AND r.early_status IS NULL$q$,
    $q$- coalesce((x.j->>'paid_minutes')::numeric, 0) - coalesce((x.j->>'ot_minutes')::numeric, 0) > 10$q$] LOOP
    IF (length(d) - length(replace(d, a, ''))) <> length(a) THEN RAISE EXCEPTION '58: brewsip_approval_inbox is not the expected version'; END IF;
    b := CASE left(btrim(a), 5) WHEN 'CROSS' THEN ''
      WHEN 'coale' THEN CASE WHEN a LIKE '%late_status%' THEN 'r.late_status IS NULL AND private.v1_att_late(r) > 10'
                             ELSE 'r.early_status IS NULL AND private.v1_att_early(r) > private.v1_ot_auto_max()' END
      ELSE '- private.v1_att_minutes(r) - private.v1_att_ot(r) > 10' END;
    d := replace(d, a, b);
  END LOOP;
  EXECUTE d;
END $do$;

-- 3. Owner only: one line per open store for the chosen month (up to today when it is the current month).
-- Pay = same calculation as Bảng lương (monthly pay by day + hours + approved OT); no bonus, meals or advances.
CREATE OR REPLACE FUNCTION public.brewsip_store_overview(_month text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE d0 date; upto date; mul numeric;
BEGIN
  IF NOT private.is_active_user() OR NOT private.is_owner() THEN
    RAISE EXCEPTION 'Chỉ Owner xem được bảng so sánh cửa hàng' USING ERRCODE='42501'; END IF;
  IF _month IS NULL OR _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD');
  IF d0 > private.v1_now_vn()::date THEN RAISE EXCEPTION 'Tháng này chưa bắt đầu'; END IF;
  upto := least((d0 + interval '1 month')::date - 1, private.v1_now_vn()::date);
  SELECT s.ot_multiplier INTO mul FROM public.payroll_settings s LIMIT 1;
  RETURN jsonb_build_object('month', _month, 'up_to', upto, 'stores', coalesce((
    SELECT jsonb_agg(jsonb_build_object('store_id', s.id, 'store_name', s.store_name,
        'staff', w.staff, 'no_pay', w.no_pay, 'hours', p.hours, 'pay', p.pay,
        'late', a.late, 'violations', v.n, 'points', v.pts, 'checklists', c.n, 'checklists_done', c.done) ORDER BY s.store_name)
    FROM public.stores s
    CROSS JOIN LATERAL (
      -- Partner and above are not paid from this page, so a missing salary there is not a gap.
      SELECT count(*) AS staff, count(*) FILTER (WHERE coalesce(k.base_salary, 0) = 0 AND coalesce(k.hourly_rate, 0) = 0
          AND private.v1_employee_rank(e.id) < 40) AS no_pay
      FROM public.employees e LEFT JOIN public.employee_compensation k ON k.employee_id = e.id
      WHERE e.store_id = s.id AND e.status = 'active') w
    CROSS JOIN LATERAL (
      SELECT coalesce(sum(x.hours + x.ot_hours), 0) AS hours,
        coalesce(sum(x.base_earned + coalesce(x.hour_pay, 0) + coalesce(round(x.ot_base * mul), 0)), 0) AS pay
      FROM private.v1_payroll_people(s.id, _month) q CROSS JOIN LATERAL private.v1_pay_calc(q.employee_id, s.id, d0, upto) x) p
    CROSS JOIN LATERAL (
      SELECT count(*) FILTER (WHERE r.late_status IS DISTINCT FROM 'excused' AND private.v1_att_late(r) > 10) AS late
      FROM public.attendance_records r
      WHERE r.store_id = s.id AND r.work_date BETWEEN d0 AND upto AND r.assignment_id IS NOT NULL AND r.check_in_at IS NOT NULL) a
    CROSS JOIN LATERAL (
      SELECT count(*) AS n, coalesce(sum((r.rule_snapshot->>'point_deduction')::int), 0) AS pts
      FROM public.violation_records r WHERE r.store_id = s.id AND r.status = 'approved' AND r.incident_date BETWEEN d0 AND upto) v
    CROSS JOIN LATERAL (
      SELECT count(*) AS n, count(*) FILTER (WHERE r.status = 'completed') AS done
      FROM public.checklist_shift_runs r WHERE r.store_id = s.id AND r.run_date BETWEEN d0 AND upto) c
    WHERE private.v1_store_active(s.id)), '[]'::jsonb));
END $function$;
REVOKE ALL ON FUNCTION public.brewsip_store_overview(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_store_overview(text) TO authenticated;
-- 4. The 16 functions must be byte for byte the tested ones, otherwise nothing is applied.
DO $end$ BEGIN
  IF (SELECT md5(string_agg(md5(pg_get_functiondef(f::regprocedure)), ',' ORDER BY o)) FROM unnest(ARRAY['private.v1_vn_ts(date,time)','private.v1_now_vn()','private.v1_ot_auto_max()','private.v1_att_late(public.attendance_records)','private.v1_att_early_at(public.attendance_records,timestamptz)','private.v1_att_early(public.attendance_records)','private.v1_att_pending(public.attendance_records)','private.v1_att_pay_status(public.attendance_records)','private.v1_att_minutes(public.attendance_records)','private.v1_att_ot(public.attendance_records)','private.is_active_user()','private.is_owner()','private.v1_is_self(uuid)','private.v1_att_json(public.attendance_records)','public.brewsip_approval_inbox()','public.brewsip_store_overview(text)']) WITH ORDINALITY u(f, o)) <> '85c2e4954952f2e3df272ae8f104439c' THEN
    RAISE EXCEPTION '58: result differs from the tested copy'; END IF;
END $end$;
NOTIFY pgrst, 'reload schema';
COMMIT;
