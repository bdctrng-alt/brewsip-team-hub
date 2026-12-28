-- Rollback of 85 → state after 84. Undoes the four text patches of private.v1_bonus_compute, puts the separate
-- attendance fund back to 1.000.000đ and drops the new functions. Shift revenues already typed stay in
-- shift_run_details (nothing is deleted); approved sheets keep their own snapshot.
BEGIN;
DO $do$ DECLARE d text; a text; b text; BEGIN
  d := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure);
  a := $x$      WHEN per.run_date < DATE '2027-01-01' THEN 'Thưởng ca tính từ 01/01/2027'
      WHEN NOT per.reached THEN 'Ca chưa đạt doanh thu'$x$;
  b := $x$      WHEN NOT per.reached THEN 'Ca chưa đạt doanh thu'$x$;
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN RAISE EXCEPTION 'rollback 85: patch 4 not found once'; END IF;
  d := replace(d, a, b);
  a := $x$  -- 85: no monthly figure typed → the sum of the shift revenues typed for the month.
  actual := coalesce(k.actual_revenue, private.v1_shift_revenue_month(_store, d0, d1));$x$;
  b := $x$  actual := k.actual_revenue;$x$;
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN RAISE EXCEPTION 'rollback 85: patch 3 not found once'; END IF;
  d := replace(d, a, b);
  a := $x$perf := private.v1_split_fund((cfg->>'performance_fund')::numeric, (SELECT jsonb_agg(jsonb_build_object('id', p->>'employee_id', 'hours', p->'hours', 'coef', p->'coef', 'eligible', (p->>'eligible')::boolean AND NOT (p->>'no_show')::boolean)) FROM jsonb_array_elements(people) p));$x$;
  b := $x$perf := private.v1_split_fund((cfg->>'performance_fund')::numeric, (SELECT jsonb_agg(jsonb_build_object('id', p->>'employee_id', 'hours', p->'hours', 'coef', p->'coef', 'eligible', p->'eligible')) FROM jsonb_array_elements(people) p));$x$;
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN RAISE EXCEPTION 'rollback 85: patch 2 not found once'; END IF;
  d := replace(d, a, b);
  a := $x$  people := private.v1_kpi_people(_store, _month);
  -- 85: a no-show in the month loses the share of the hiệu suất + chuyên cần fund.
  people := coalesce((SELECT jsonb_agg(p || jsonb_build_object('no_show',
      private.v1_no_show_month((p->>'employee_id')::uuid, d0, d1))) FROM jsonb_array_elements(people) p), '[]'::jsonb);$x$;
  b := $x$  people := private.v1_kpi_people(_store, _month);$x$;
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN RAISE EXCEPTION 'rollback 85: patch 1 not found once'; END IF;
  d := replace(d, a, b);
  EXECUTE d;
END $do$;
UPDATE public.bonus_settings SET attendance_fund = 1000000, updated_at = now() WHERE store_id IS NULL;
DROP FUNCTION public.brewsip_my_shift_bonus(text);
DROP FUNCTION public.brewsip_shift_revenue_save(uuid,numeric);
DROP FUNCTION public.brewsip_shift_revenue_day(uuid,date);
DROP FUNCTION private.v1_shift_revenue_month(uuid,date,date);
DROP FUNCTION private.v1_no_show_month(uuid,date,date);
COMMIT;
