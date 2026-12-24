-- Rollback of 64: điểm chủ động are only recorded again, not part of KPI. Points and bonus sheets already saved stay.
BEGIN;
DO $do$ DECLARE d text; r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_kpi_people(uuid,text,uuid)', $a$  ini AS (
    SELECT p.employee_id, sum(p.points) AS pts FROM public.initiative_points p
    WHERE p.store_id=_store AND p.status='approved' AND p.work_date >= d0 AND p.work_date < d1 AND (_only IS NULL OR p.employee_id=_only)
    GROUP BY p.employee_id),
  calc AS (
    SELECT emp.*, coalesce(ini.pts, 0) AS i_points,$a$, $a$  calc AS (
    SELECT emp.*,$a$),
    ('private.v1_kpi_people(uuid,text,uuid)', $a$LEFT JOIN vio ON vio.employee_id=emp.id LEFT JOIN ini ON ini.employee_id=emp.id),$a$, $a$LEFT JOIN vio ON vio.employee_id=emp.id),$a$),
    ('private.v1_kpi_people(uuid,text,uuid)', $a$greatest(0, least(999, coalesce(c.cl_score, 100) - c.v_points + c.i_points)) AS kpi,$a$, $a$greatest(0, coalesce(c.cl_score, 100) - c.v_points) AS kpi,$a$),
    ('private.v1_kpi_people(uuid,text,uuid)', $a$'violation_points', v_points, 'initiative_points', i_points,
$a$, $a$'violation_points', v_points,
$a$),
    ('public.brewsip_my_kpi_month(text)', $a$p := private.v1_kpi_staff(private.v1_kpi_people(s.id, _month, me.id)->0);$a$, $a$p := private.v1_kpi_people(s.id, _month, me.id)->0;$a$),
    ('public.brewsip_my_kpi_month(text)', $a$private.v1_bonus_settings_staff(private.v1_bonus_settings(s.id))->'coef_bands'$a$, $a$private.v1_bonus_settings(s.id)->'coef_bands'$a$),
    ('public.brewsip_bonus_month(text,uuid)', $a$'decided_at', sh.decided_at, 'settings', private.v1_bonus_settings_staff(sh.settings_snapshot)$a$, $a$'decided_at', sh.decided_at, 'settings', sh.settings_snapshot$a$),
    ('private.v1_split_fund(numeric,jsonb)', $a$least(2, greatest(0, coalesce((x->>'coef')::numeric, 0)))$a$, $a$least(1, greatest(0, coalesce((x->>'coef')::numeric, 0)))$a$),
    ('private.v1_split_fund(numeric,jsonb)', $a$SELECT greatest(sum(hours), sum(hours * coef) FILTER (WHERE eligible)) AS total FROM r$a$, $a$SELECT sum(hours) AS total FROM r$a$),
    ('private.v1_kpi_coef(numeric,jsonb)', $a$least(2, greatest(0, (b->>'coef')::numeric))$a$, $a$least(1, greatest(0, (b->>'coef')::numeric))$a$),
    ('public.brewsip_bonus_settings_save(jsonb)', $a$(b->>'coef')::numeric NOT BETWEEN 0 AND 1.5 OR (b->>'min')::numeric NOT BETWEEN 0 AND 200$a$, $a$(b->>'coef')::numeric NOT BETWEEN 0 AND 1 OR (b->>'min')::numeric NOT BETWEEN 0 AND 100$a$),
    ('public.brewsip_bonus_settings_save(jsonb)', $a$hệ số từ 0 đến 1,5, điểm từ 0 đến 200$a$, $a$hệ số từ 0 đến 1, điểm từ 0 đến 100$a$),
    ('public.brewsip_bonus_settings(uuid)', $a$    THEN CASE WHEN private.is_owner() OR private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN private.v1_bonus_settings(_store)
      ELSE private.v1_bonus_settings_staff(private.v1_bonus_settings(_store)) END END$a$, $a$    THEN private.v1_bonus_settings(_store) END$a$),
    ('public.brewsip_bonus_month(text,uuid)', $a$jsonb_agg(private.v1_kpi_staff(l.detail)), '[]') FROM public.monthly_bonus_lines l WHERE l.sheet_id=sh.id AND l.employee_id = ANY(me)$a$, $a$jsonb_agg(l.detail), '[]') FROM public.monthly_bonus_lines l WHERE l.sheet_id=sh.id AND l.employee_id = ANY(me)$a$),
    ('public.brewsip_initiative_award(uuid,uuid,uuid,date,text,text,text,integer,text[],uuid,text)', $a$  IF _points IS NOT NULL AND private.v1_month_locked(_store, _date) THEN RAISE EXCEPTION 'Bảng thưởng hoặc bảng lương tháng này đã gửi duyệt hoặc đã chốt, không cộng điểm được nữa'; END IF;
  PERFORM private.v1_cl_check_paths(_store, 'initiative'$a$, $a$  PERFORM private.v1_cl_check_paths(_store, 'initiative'$a$),
    ('public.brewsip_initiative_revoke(uuid)', $a$  IF private.v1_month_locked(p.store_id, p.work_date) THEN RAISE EXCEPTION 'Bảng thưởng hoặc bảng lương tháng này đã gửi duyệt hoặc đã chốt, không thu hồi điểm được nữa'; END IF;
  UPDATE public.initiative_points SET status = 'revoked'$a$, $a$  UPDATE public.initiative_points SET status = 'revoked'$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF position(r.a IN d) = 0 THEN RAISE EXCEPTION '64: text to change not found in %', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DROP FUNCTION private.v1_kpi_staff(jsonb);
DROP FUNCTION private.v1_bonus_settings_staff(jsonb);
UPDATE public.bonus_settings SET coef_bands = (SELECT jsonb_agg(b) FROM jsonb_array_elements(coef_bands) b WHERE (b->>'min')::numeric <= 100)
  WHERE EXISTS (SELECT 1 FROM jsonb_array_elements(coef_bands) b WHERE (b->>'min')::numeric > 100);
ALTER TABLE public.bonus_settings ALTER COLUMN coef_bands SET DEFAULT
  '[{"min": 95, "coef": 1}, {"min": 90, "coef": 0.95}, {"min": 80, "coef": 0.85}, {"min": 70, "coef": 0.7}, {"min": 60, "coef": 0.5}]';
-- The wider check on monthly_bonus_lines.coef stays: saved lines may hold 1.1.
DO $do$ DECLARE r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_kpi_people(uuid,text,uuid)','a6b0865c4a885bd358632a7b6a0cc22f'),
    ('public.brewsip_my_kpi_month(text)','bc67cb4f4f51e065722de6f521020776'),
    ('public.brewsip_bonus_month(text,uuid)','4e9740e346b89df1dcae15bf42760e46'),
    ('public.brewsip_initiative_award(uuid,uuid,uuid,date,text,text,text,integer,text[],uuid,text)','c34c0d6703826dfd7db343ca56e225ff'),
    ('public.brewsip_initiative_revoke(uuid)','c2e418c0b6fc686d90c88da31b33f222'),
    ('private.v1_split_fund(numeric,jsonb)','199a796c38a309f364fd9ea6ec461330'),
    ('private.v1_kpi_coef(numeric,jsonb)','1825b2548307cfe21989cc93029fae9f'),
    ('public.brewsip_bonus_settings_save(jsonb)','bb42a338b01fdbf74f3601a7cba41606'),
    ('public.brewsip_bonus_settings(uuid)','8dd4789f7e0918d205a5fedf2ff9217c')) v(f, h) LOOP
    IF md5(regexp_replace(pg_get_functiondef(r.f::regprocedure), '\s+', '', 'g')) <> r.h THEN RAISE EXCEPTION '64 rollback: % is not the expected version', r.f; END IF;
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
