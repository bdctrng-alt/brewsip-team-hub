-- 64: KPI = checklist (0 to 100) - violations + điểm chủ động (Owner 2026-12-24). Runs after 63.
--  * The total may go over 100 (Owner: "có thể là tối đa hơn 100"). From 105 points the bonus
--    coefficient is 1.1 (Owner: "ok"). The monthly funds stay the same: money left over pays the extra; when there is not enough,
--    everybody's share gets smaller in the same proportion. Attendance and shift bonus do not change.
--  * Nhân viên and Trưởng ca are not told about điểm chủ động. What they get for themselves has the points of checklist and
--    violations only, a coefficient up to 1 and no band over 100; the screen says what that number is made of. The money is the real one.
--  * No points given or taken back once the month's bonus sheet or payroll is sent, as for violations.
-- Raise suggestions read the same score. Changes one check and adds the band 105 -> 1.1 to the settings in use;
-- approved sheets keep their own settings. Rollback: 64-initiative-in-kpi.rollback.draft.sql
BEGIN;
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
    IF md5(regexp_replace(pg_get_functiondef(r.f::regprocedure), '\s+', '', 'g')) <> r.h THEN RAISE EXCEPTION '64: % is not the expected version', r.f; END IF;
  END LOOP;
END $do$;

-- One person's result as that person may see it.
CREATE FUNCTION private.v1_kpi_staff(p jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE WHEN p ? 'initiative_points' THEN (p - 'initiative_points') || jsonb_build_object('kpi_score',
    greatest(0, coalesce((p->>'checklist_score')::numeric, 100) - (p->>'violation_points')::numeric), 'coef', least(1, (p->>'coef')::numeric)) ELSE p END $$;
CREATE FUNCTION private.v1_bonus_settings_staff(_s jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE WHEN _s ? 'coef_bands' THEN _s || jsonb_build_object('coef_bands',
    (SELECT coalesce(jsonb_agg(b), '[]') FROM jsonb_array_elements(_s->'coef_bands') b WHERE (b->>'min')::numeric <= 100)) ELSE _s END $$;
REVOKE ALL ON FUNCTION private.v1_kpi_staff(jsonb), private.v1_bonus_settings_staff(jsonb) FROM PUBLIC, anon, authenticated;

DO $do$ DECLARE d text; r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_kpi_people(uuid,text,uuid)', $a$  calc AS (
    SELECT emp.*,$a$, $a$  ini AS (
    SELECT p.employee_id, sum(p.points) AS pts FROM public.initiative_points p
    WHERE p.store_id=_store AND p.status='approved' AND p.work_date >= d0 AND p.work_date < d1 AND (_only IS NULL OR p.employee_id=_only)
    GROUP BY p.employee_id),
  calc AS (
    SELECT emp.*, coalesce(ini.pts, 0) AS i_points,$a$),
    ('private.v1_kpi_people(uuid,text,uuid)', $a$LEFT JOIN vio ON vio.employee_id=emp.id),$a$, $a$LEFT JOIN vio ON vio.employee_id=emp.id LEFT JOIN ini ON ini.employee_id=emp.id),$a$),
    ('private.v1_kpi_people(uuid,text,uuid)', $a$greatest(0, coalesce(c.cl_score, 100) - c.v_points) AS kpi,$a$, $a$greatest(0, least(999, coalesce(c.cl_score, 100) - c.v_points + c.i_points)) AS kpi,$a$),
    ('private.v1_kpi_people(uuid,text,uuid)', $a$'violation_points', v_points,
$a$, $a$'violation_points', v_points, 'initiative_points', i_points,
$a$),
    ('public.brewsip_my_kpi_month(text)', $a$p := private.v1_kpi_people(s.id, _month, me.id)->0;$a$, $a$p := private.v1_kpi_staff(private.v1_kpi_people(s.id, _month, me.id)->0);$a$),
    ('public.brewsip_my_kpi_month(text)', $a$private.v1_bonus_settings(s.id)->'coef_bands'$a$, $a$private.v1_bonus_settings_staff(private.v1_bonus_settings(s.id))->'coef_bands'$a$),
    ('public.brewsip_bonus_month(text,uuid)', $a$'decided_at', sh.decided_at, 'settings', sh.settings_snapshot$a$, $a$'decided_at', sh.decided_at, 'settings', private.v1_bonus_settings_staff(sh.settings_snapshot)$a$),
    ('private.v1_split_fund(numeric,jsonb)', $a$least(1, greatest(0, coalesce((x->>'coef')::numeric, 0)))$a$, $a$least(2, greatest(0, coalesce((x->>'coef')::numeric, 0)))$a$),
    ('private.v1_split_fund(numeric,jsonb)', $a$SELECT sum(hours) AS total FROM r$a$, $a$SELECT greatest(sum(hours), sum(hours * coef) FILTER (WHERE eligible)) AS total FROM r$a$),
    ('private.v1_kpi_coef(numeric,jsonb)', $a$least(1, greatest(0, (b->>'coef')::numeric))$a$, $a$least(2, greatest(0, (b->>'coef')::numeric))$a$),
    ('public.brewsip_bonus_settings_save(jsonb)', $a$(b->>'coef')::numeric NOT BETWEEN 0 AND 1 OR (b->>'min')::numeric NOT BETWEEN 0 AND 100$a$, $a$(b->>'coef')::numeric NOT BETWEEN 0 AND 1.5 OR (b->>'min')::numeric NOT BETWEEN 0 AND 200$a$),
    ('public.brewsip_bonus_settings_save(jsonb)', $a$hệ số từ 0 đến 1, điểm từ 0 đến 100$a$, $a$hệ số từ 0 đến 1,5, điểm từ 0 đến 200$a$),
    ('public.brewsip_bonus_settings(uuid)', $a$    THEN private.v1_bonus_settings(_store) END$a$, $a$    THEN CASE WHEN private.is_owner() OR private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN private.v1_bonus_settings(_store)
      ELSE private.v1_bonus_settings_staff(private.v1_bonus_settings(_store)) END END$a$),
    ('public.brewsip_bonus_month(text,uuid)', $a$jsonb_agg(l.detail), '[]') FROM public.monthly_bonus_lines l WHERE l.sheet_id=sh.id AND l.employee_id = ANY(me)$a$, $a$jsonb_agg(private.v1_kpi_staff(l.detail)), '[]') FROM public.monthly_bonus_lines l WHERE l.sheet_id=sh.id AND l.employee_id = ANY(me)$a$),
    ('public.brewsip_initiative_award(uuid,uuid,uuid,date,text,text,text,integer,text[],uuid,text)', $a$  PERFORM private.v1_cl_check_paths(_store, 'initiative'$a$, $a$  IF _points IS NOT NULL AND private.v1_month_locked(_store, _date) THEN RAISE EXCEPTION 'Bảng thưởng hoặc bảng lương tháng này đã gửi duyệt hoặc đã chốt, không cộng điểm được nữa'; END IF;
  PERFORM private.v1_cl_check_paths(_store, 'initiative'$a$),
    ('public.brewsip_initiative_revoke(uuid)', $a$  UPDATE public.initiative_points SET status = 'revoked'$a$, $a$  IF private.v1_month_locked(p.store_id, p.work_date) THEN RAISE EXCEPTION 'Bảng thưởng hoặc bảng lương tháng này đã gửi duyệt hoặc đã chốt, không thu hồi điểm được nữa'; END IF;
  UPDATE public.initiative_points SET status = 'revoked'$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF position(r.a IN d) = 0 THEN RAISE EXCEPTION '64: text to change not found in %', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;

ALTER TABLE public.monthly_bonus_lines DROP CONSTRAINT monthly_bonus_lines_coef_check, ADD CONSTRAINT monthly_bonus_lines_coef_check CHECK (coef BETWEEN 0 AND 2);
UPDATE public.bonus_settings SET coef_bands = '[{"min": 105, "coef": 1.1}]'::jsonb || coef_bands
  WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coef_bands) b WHERE (b->>'min')::numeric > 100);
ALTER TABLE public.bonus_settings ALTER COLUMN coef_bands SET DEFAULT
  '[{"min": 105, "coef": 1.1}, {"min": 95, "coef": 1}, {"min": 90, "coef": 0.95}, {"min": 80, "coef": 0.85}, {"min": 70, "coef": 0.7}, {"min": 60, "coef": 0.5}]';
NOTIFY pgrst, 'reload schema';
COMMIT;
