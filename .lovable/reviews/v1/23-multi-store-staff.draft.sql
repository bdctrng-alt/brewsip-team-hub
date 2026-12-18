-- 23 — Nhân viên làm thêm ở cửa hàng khác. Runs after 22.
-- Owner request (2026-12-18): one person can work at two stores, with a different position and a
-- different pay at each (example: Quản lý at Thái Phiên on 5.000.000đ/tháng who also works at
-- Cát Linh for a fixed 500.000đ and is Quản lý there too).
--
-- Model: the employee keeps ONE profile, ONE login and ONE home store (employees.store_id, its pay
-- in employee_compensation as today). Each extra store is a row in employee_store_links with its own
-- position and its own pay (lương tháng and/or lương giờ). Permissions at the extra store stay where
-- they are today: user_store_access (Owner sets the role per store).
--
-- Effect, always per store: the person can register shifts, be scheduled, scan the QR and be fixed
-- by the manager at the extra store; that store's timesheet, bonus pool (rank = role at THAT store)
-- and payroll sheet count only the hours and the pay of that store. The home store pays the home
-- pay, the extra store pays the link pay, so nothing is paid twice. Birthday bonus only at home.
--
-- Existing functions are patched by text (each patch must match exactly once, or the migration
-- stops), so Staging and Production keep identical bodies apart from the lines changed here.

CREATE TABLE public.employee_store_links (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  position text NOT NULL CHECK (length(btrim(position)) BETWEEN 1 AND 100),
  base_salary numeric(14,0) NOT NULL DEFAULT 0 CHECK (base_salary >= 0),
  hourly_rate numeric(12,0) NOT NULL DEFAULT 0 CHECK (hourly_rate >= 0),
  is_active boolean NOT NULL DEFAULT true,
  note text CHECK (note IS NULL OR length(note) <= 500),
  updated_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (employee_id, store_id)
);
CREATE INDEX employee_store_links_store ON public.employee_store_links(store_id) WHERE is_active;
ALTER TABLE public.employee_store_links ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.employee_store_links FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER trg_audit_employee_store_links AFTER INSERT OR UPDATE OR DELETE ON public.employee_store_links
  FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

-- The extra store can never be the home store.
CREATE FUNCTION private.v1_link_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.employees e WHERE e.id=NEW.employee_id AND e.store_id=NEW.store_id) THEN
    RAISE EXCEPTION 'Đây đã là cửa hàng chính của nhân viên';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_employee_store_links_guard BEFORE INSERT OR UPDATE ON public.employee_store_links
  FOR EACH ROW EXECUTE FUNCTION private.v1_link_guard();

-- ───────────── helpers ─────────────
-- Belongs to the store (home, or an extra store, active or not): for month sheets with past data.
CREATE FUNCTION private.v1_at_store(_employee uuid, _store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee AND (e.store_id=_store
    OR EXISTS (SELECT 1 FROM public.employee_store_links l WHERE l.employee_id=e.id AND l.store_id=_store))) $$;

-- Works there now: active employee, home store or an active extra store.
CREATE FUNCTION private.v1_works_at(_employee uuid, _store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee AND e.status='active' AND (e.store_id=_store
    OR EXISTS (SELECT 1 FROM public.employee_store_links l WHERE l.employee_id=e.id AND l.store_id=_store AND l.is_active))) $$;

-- Position at a store: the extra-store position there, else the profile position.
CREATE FUNCTION private.v1_position_at(_employee uuid, _store uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT coalesce((SELECT l.position FROM public.employee_store_links l JOIN public.employees e ON e.id=l.employee_id
      WHERE l.employee_id=_employee AND l.store_id=_store AND e.store_id<>_store),
    (SELECT e.position FROM public.employees e WHERE e.id=_employee)) $$;

-- Pay at a store: home store → employee_compensation; extra store → that link's pay.
CREATE FUNCTION private.v1_store_pay(_employee uuid, _store uuid) RETURNS TABLE(hourly_rate numeric, base_salary numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT c.hourly_rate, c.base_salary FROM public.employee_compensation c JOIN public.employees e ON e.id=c.employee_id
  WHERE c.employee_id=_employee AND e.store_id=_store
  UNION ALL
  SELECT l.hourly_rate, l.base_salary FROM public.employee_store_links l JOIN public.employees e ON e.id=l.employee_id
  WHERE l.employee_id=_employee AND l.store_id=_store AND e.store_id<>_store $$;

-- Who sees a person's pay line on a store's sheet: whoever sees their salary today, plus, for an
-- extra-store line, the people who prepare or approve that store's payroll.
CREATE FUNCTION private.v1_pay_visible_at(_employee uuid, _store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.v1_pay_visible(_employee) OR (
    EXISTS (SELECT 1 FROM public.employee_store_links l JOIN public.employees e ON e.id=l.employee_id
      WHERE l.employee_id=_employee AND l.store_id=_store AND e.store_id<>_store)
    AND (private.v1_pay_admin(_store) OR private.v1_pay_approver(_store))) $$;

-- Who manages extra stores: Owner, or someone who is Partner at BOTH the home store and the extra
-- store (sets pay there), never for themself.
CREATE FUNCTION private.v1_link_can_edit(_employee uuid, _store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.is_owner() OR EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee
    AND e.user_id IS DISTINCT FROM auth.uid()
    AND private.v1_pay_approver(e.store_id) AND private.v1_pay_approver(_store)) $$;

REVOKE ALL ON FUNCTION private.v1_at_store(uuid,uuid), private.v1_works_at(uuid,uuid), private.v1_position_at(uuid,uuid),
  private.v1_store_pay(uuid,uuid), private.v1_pay_visible_at(uuid,uuid), private.v1_link_can_edit(uuid,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.v1_at_store(uuid,uuid), private.v1_works_at(uuid,uuid), private.v1_position_at(uuid,uuid),
  private.v1_store_pay(uuid,uuid), private.v1_pay_visible_at(uuid,uuid), private.v1_link_can_edit(uuid,uuid) TO authenticated;

-- ───────────── RPCs ─────────────
-- Extra stores of one employee (for the profile page). Pay only for people allowed to see it there.
CREATE FUNCTION public.brewsip_store_links(_employee uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE e public.employees;
BEGIN
  SELECT * INTO e FROM public.employees WHERE id=_employee;
  IF NOT FOUND OR NOT private.is_active_user() OR NOT (private.is_owner() OR e.user_id=auth.uid()
      OR private.has_store_access(e.store_id)
      OR EXISTS (SELECT 1 FROM public.employee_store_links l WHERE l.employee_id=e.id AND private.has_store_access(l.store_id))) THEN
    RAISE EXCEPTION 'Không có quyền xem hồ sơ này' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object(
    'can_add', private.is_owner() OR (e.user_id IS DISTINCT FROM auth.uid() AND private.v1_pay_approver(e.store_id)),
    'links', coalesce((SELECT jsonb_agg(jsonb_build_object('store_id', l.store_id, 'store_name', s.store_name,
        'position', l.position, 'is_active', l.is_active, 'note', l.note,
        'pay_visible', private.v1_pay_visible_at(e.id, l.store_id),
        'base_salary', CASE WHEN private.v1_pay_visible_at(e.id, l.store_id) THEN l.base_salary END,
        'hourly_rate', CASE WHEN private.v1_pay_visible_at(e.id, l.store_id) THEN l.hourly_rate END,
        'can_edit', private.v1_link_can_edit(e.id, l.store_id),
        'updated_by_name', private.v1_person_label(l.updated_by), 'updated_at', l.updated_at)
      ORDER BY l.is_active DESC, s.store_name)
      FROM public.employee_store_links l JOIN public.stores s ON s.id=l.store_id WHERE l.employee_id=e.id), '[]'::jsonb));
END $$;

CREATE FUNCTION public.brewsip_store_link_save(_employee uuid, _store uuid, _position text, _base numeric,
  _hourly numeric, _active boolean, _note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE e public.employees;
BEGIN
  SELECT * INTO e FROM public.employees WHERE id=_employee;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy nhân viên'; END IF;
  IF NOT private.is_active_user() OR NOT private.v1_link_can_edit(_employee, _store) THEN
    RAISE EXCEPTION 'Chỉ Owner (hoặc Partner của cả hai cửa hàng) được thêm cửa hàng làm thêm' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.stores WHERE id=_store AND is_active) THEN RAISE EXCEPTION 'Cửa hàng không hoạt động'; END IF;
  IF length(btrim(coalesce(_position,''))) = 0 THEN RAISE EXCEPTION 'Chọn vị trí ở cửa hàng này'; END IF;
  IF coalesce(_base,0) < 0 OR coalesce(_hourly,0) < 0 OR coalesce(_base,0) <> round(coalesce(_base,0))
     OR coalesce(_hourly,0) <> round(coalesce(_hourly,0)) THEN RAISE EXCEPTION 'Số tiền lương không hợp lệ'; END IF;
  INSERT INTO public.employee_store_links(employee_id, store_id, position, base_salary, hourly_rate, is_active, note, updated_by)
  VALUES (_employee, _store, btrim(_position), coalesce(_base,0), coalesce(_hourly,0), coalesce(_active,true),
    nullif(btrim(coalesce(_note,'')),''), auth.uid())
  ON CONFLICT (employee_id, store_id) DO UPDATE SET position=EXCLUDED.position, base_salary=EXCLUDED.base_salary,
    hourly_rate=EXCLUDED.hourly_rate, is_active=EXCLUDED.is_active, note=EXCLUDED.note,
    updated_by=auth.uid(), updated_at=now();
END $$;

CREATE FUNCTION public.brewsip_multistore_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 23 $$;

REVOKE ALL ON FUNCTION public.brewsip_store_links(uuid), public.brewsip_store_link_save(uuid,uuid,text,numeric,numeric,boolean,text),
  public.brewsip_multistore_contract() FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_store_links(uuid), public.brewsip_store_link_save(uuid,uuid,text,numeric,numeric,boolean,text),
  public.brewsip_multistore_contract() TO authenticated;

-- ───────────── patch existing functions: "works at this store" instead of "home store" ─────────────
CREATE FUNCTION private.v1_patch23(_fn regprocedure, _old text, _new text) RETURNS void
LANGUAGE plpgsql SET search_path='' AS $$
DECLARE def text := pg_get_functiondef(_fn); n int;
BEGIN
  n := (length(def) - length(replace(def, _old, ''))) / length(_old);
  IF n <> 1 THEN RAISE EXCEPTION '23: % matched % times: %', _fn, n, left(_old, 80); END IF;
  EXECUTE replace(def, _old, _new);
END $$;

SELECT private.v1_patch23('private.v1_my_employee(uuid)',
  $x$e.store_id = _store AND e.status = 'active'$x$, $x$private.v1_works_at(e.id, _store)$x$);

SELECT private.v1_patch23('public.brewsip_registration_save(uuid,date,uuid,jsonb)',
  $x$e.id=emp AND e.store_id=_store AND e.status='active'$x$, $x$e.id=emp AND private.v1_works_at(e.id, _store)$x$);

SELECT private.v1_patch23('public.brewsip_schedule_save(uuid,date,jsonb)',
  $x$e.id=n.employee_id AND e.store_id=_store AND e.status='active'$x$, $x$e.id=n.employee_id AND private.v1_works_at(e.id, _store)$x$);

SELECT private.v1_patch23('public.brewsip_schedule_week(uuid,date)',
  $x$'position',e.position) ORDER BY e.full_name) FROM public.employees e WHERE e.store_id=_store AND e.status='active'$x$,
  $x$'position',private.v1_position_at(e.id, _store)) ORDER BY e.full_name) FROM public.employees e WHERE private.v1_works_at(e.id, _store)$x$);
SELECT private.v1_patch23('public.brewsip_schedule_week(uuid,date)',
  $x$'code',e.employee_code,'position',e.position))$x$, $x$'code',e.employee_code,'position',private.v1_position_at(e.id, _store)))$x$);

SELECT private.v1_patch23('public.brewsip_attendance_day(uuid,date)',
  $x$FROM public.employees e WHERE e.store_id=_store AND e.status='active'$x$, $x$FROM public.employees e WHERE private.v1_works_at(e.id, _store)$x$);

SELECT private.v1_patch23('public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text)',
  $x$NOT EXISTS (SELECT 1 FROM public.employees WHERE id=_employee AND store_id=_store)$x$,
  $x$NOT coalesce(private.v1_works_at(_employee, _store), false)$x$);

SELECT private.v1_patch23('public.brewsip_timesheet_from_attendance(uuid,text)',
  $x$SELECT e.id FROM public.employees e WHERE e.store_id=_store AND e.status='active'$x$,
  $x$SELECT e.id FROM public.employees e WHERE private.v1_works_at(e.id, _store)$x$);

SELECT private.v1_patch23('public.brewsip_timesheet_save(uuid,text,jsonb)',
  $x$e.id::text=x->>'employee_id' AND e.store_id=_store$x$, $x$e.id::text=x->>'employee_id' AND private.v1_at_store(e.id, _store)$x$);

SELECT private.v1_patch23('private.v1_payroll_compute(uuid,text)',
  $x$WHERE e.store_id=_store AND (e.status='active'$x$, $x$WHERE private.v1_at_store(e.id, _store) AND (private.v1_works_at(e.id, _store)$x$);
SELECT private.v1_patch23('private.v1_payroll_compute(uuid,text)',
  $x$LEFT JOIN public.employee_compensation c ON c.employee_id=p.id$x$, $x$LEFT JOIN LATERAL private.v1_store_pay(p.id, _store) c ON true$x$);

SELECT private.v1_patch23('public.brewsip_payroll_month(uuid,text)',
  $x$private.v1_pay_visible(l.employee_id)$x$, $x$private.v1_pay_visible_at(l.employee_id, _store)$x$);
SELECT private.v1_patch23('public.brewsip_payroll_month(uuid,text)',
  $x$private.v1_pay_visible(c.employee_id)$x$, $x$private.v1_pay_visible_at(c.employee_id, _store)$x$);

SELECT private.v1_patch23('public.brewsip_advance_list(uuid,text)',
  $x$private.v1_pay_visible(a.employee_id)$x$, $x$private.v1_pay_visible_at(a.employee_id, _store)$x$);

SELECT private.v1_patch23('private.v1_advance_quote(uuid,uuid)',
  $x$FROM public.employee_compensation c WHERE c.employee_id=_employee;$x$, $x$FROM private.v1_store_pay(_employee, _store) c;$x$);
SELECT private.v1_patch23('private.v1_advance_quote(uuid,uuid)',
  $x$WHERE a.employee_id=_employee AND a.month=to_char(today,'YYYY-MM')$x$,
  $x$WHERE a.employee_id=_employee AND a.store_id=_store AND a.month=to_char(today,'YYYY-MM')$x$);

SELECT private.v1_patch23('private.v1_bonus_compute(uuid,text)',
  $x$SELECT e.id, e.full_name, e.employee_code, e.position, e.date_of_birth,$x$,
  $x$SELECT e.id, e.full_name, e.employee_code, private.v1_position_at(e.id, _store) AS position,
      CASE WHEN e.store_id=_store THEN e.date_of_birth END AS date_of_birth,$x$);
SELECT private.v1_patch23('private.v1_bonus_compute(uuid,text)',
  $x$WHERE e.store_id=_store AND private.v1_employee_rank(e.id) < 30 AND (e.status='active' OR ts.id IS NOT NULL)$x$,
  $x$WHERE private.v1_at_store(e.id, _store)
      AND greatest(10, private.v1_role_rank(private.v1_user_role_at(e.user_id, _store))) < 30
      AND (private.v1_works_at(e.id, _store) OR ts.id IS NOT NULL)$x$);

DROP FUNCTION private.v1_patch23(regprocedure, text, text);
