-- V1 DRAFT 15 — KPI & THƯỞNG THÁNG TỰ ĐỘNG (Owner spec 2026-12-17). Order: … → 14 → 15.
-- Staging first; Production only after the Owner accepts it and a fresh backup.
-- Only ADDS tables/columns. Existing salary tables, roles, RBAC and existing RLS policies are
-- not changed. New tables have no client grants: reads/writes go through RPCs (SECURITY DEFINER)
-- that re-check store access with the existing helpers (private.v1_kpi_can, v1_can_approve).
-- Every new table carries the existing audit trigger (public.write_audit_log) for history.
-- Pool members: Thử việc/Nhân viên/Trưởng ca; Quản lý, OP, Partner, Owner are neither paid from
-- nor counted in the hours denominator (Owner 2026-12-17). Birthday 100.000 đ added to the total.
BEGIN;
DO $$ BEGIN
  IF to_regprocedure('private.v1_can_approve(uuid)') IS NULL THEN RAISE EXCEPTION 'V1 14 is required before 15'; END IF;
  IF to_regclass('public.bonus_settings') IS NOT NULL THEN RAISE EXCEPTION '15 already applied'; END IF;
END $$;

-- 1) Owner settings. One row per store (store_id NULL = chain default). Defaults = Owner spec.
CREATE TABLE public.bonus_settings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid UNIQUE REFERENCES public.stores(id) ON DELETE RESTRICT,
  performance_fund numeric(12,0) NOT NULL DEFAULT 1000000 CHECK (performance_fund BETWEEN 0 AND 1000000000),
  revenue_fund numeric(12,0) NOT NULL DEFAULT 2000000 CHECK (revenue_fund BETWEEN 0 AND 1000000000),
  revenue_target numeric(14,0) NOT NULL DEFAULT 300000000 CHECK (revenue_target BETWEEN 1 AND 100000000000),
  shift_bonus numeric(12,0) NOT NULL DEFAULT 50000 CHECK (shift_bonus BETWEEN 0 AND 100000000),
  -- Revenue a shift must reach (Owner 2026-12-17): 4tr; shifts whose name contains "tối": 2tr.
  shift_target numeric(14,0) NOT NULL DEFAULT 4000000 CHECK (shift_target >= 0),
  shift_target_evening numeric(14,0) NOT NULL DEFAULT 2000000 CHECK (shift_target_evening >= 0),
  coef_bands jsonb NOT NULL DEFAULT '[{"min":95,"coef":1},{"min":90,"coef":0.95},{"min":80,"coef":0.85},{"min":70,"coef":0.7},{"min":60,"coef":0.5}]'::jsonb,
  full_time_hours numeric(6,2) NOT NULL DEFAULT 200,
  part_time_min_hours numeric(6,2) NOT NULL DEFAULT 100,
  -- Store-wide attendance fund (Owner: 1tr/tháng/cửa hàng), split by hours × attendance coef.
  attendance_fund numeric(12,0) NOT NULL DEFAULT 1000000 CHECK (attendance_fund BETWEEN 0 AND 1000000000),
  attendance_late_step numeric(4,2) NOT NULL DEFAULT 0.10 CHECK (attendance_late_step BETWEEN 0 AND 1),
  attendance_zero_on_absence boolean NOT NULL DEFAULT true,
  updated_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.bonus_settings(store_id) VALUES (NULL);

-- 2) Thử việc: a flag, not a new employment_type value, so rollback is a clean DROP COLUMN.
ALTER TABLE public.employees ADD COLUMN is_probation boolean NOT NULL DEFAULT false;

-- 3) Serious violations can make a person ineligible for the month's bonus (quy chế).
ALTER TABLE public.violation_rules ADD COLUMN disqualifies_bonus boolean NOT NULL DEFAULT false;

-- 4) Monthly hours & attendance, entered by a Manager/Partner (no timekeeping system yet).
CREATE TABLE public.monthly_timesheets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  month text NOT NULL CHECK (month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  hours numeric(6,2) NOT NULL DEFAULT 0 CHECK (hours BETWEEN 0 AND 744),
  ot_hours numeric(6,2) NOT NULL DEFAULT 0 CHECK (ot_hours BETWEEN 0 AND 744),
  late_count int NOT NULL DEFAULT 0 CHECK (late_count BETWEEN 0 AND 100),
  late_minutes int NOT NULL DEFAULT 0 CHECK (late_minutes BETWEEN 0 AND 100000),
  unexcused_absences int NOT NULL DEFAULT 0 CHECK (unexcused_absences BETWEEN 0 AND 31),
  abandoned_shifts int NOT NULL DEFAULT 0 CHECK (abandoned_shifts BETWEEN 0 AND 100),
  approved_leave_days numeric(4,1) NOT NULL DEFAULT 0 CHECK (approved_leave_days BETWEEN 0 AND 31),
  note text CHECK (note IS NULL OR length(note) <= 1000),
  entered_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, employee_id, month)
);

-- 5) Checklist per person. Template items (JSON) gain an optional "weight" 1/2/3 (default 2),
--    no column needed. Each shift run records who worked it and the shift's revenue; each item
--    response records who is responsible (NULL = whole shift), the result and the verifier.
ALTER TABLE public.checklist_shift_runs
  ADD COLUMN staff_ids uuid[] NOT NULL DEFAULT '{}',
  ADD COLUMN shift_revenue numeric(14,0) CHECK (shift_revenue IS NULL OR shift_revenue >= 0);
ALTER TABLE public.checklist_item_responses
  ADD COLUMN assigned_to uuid REFERENCES public.employees(id) ON DELETE RESTRICT,
  ADD COLUMN result text CHECK (result IS NULL OR result IN ('done','failed','missed','exempt')),
  ADD COLUMN result_reason text CHECK (result_reason IS NULL OR length(result_reason) <= 1000),
  ADD COLUMN verified_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  ADD COLUMN verified_at timestamptz;
-- Optional link from a violation to the shift it happened in (shift bonus: "không vi phạm trong ca").
ALTER TABLE public.violation_records
  ADD COLUMN shift_run_id uuid REFERENCES public.checklist_shift_runs(id) ON DELETE RESTRICT;

-- 6) Monthly bonus sheet: computed, checked, approved, then locked. Lines are a frozen snapshot
--    of every figure and the formula inputs so the result can always be traced.
CREATE TABLE public.monthly_bonus_sheets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  month text NOT NULL CHECK (month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','submitted','approved','changes_requested')),
  settings_snapshot jsonb NOT NULL,
  total_hours numeric(8,2) NOT NULL DEFAULT 0,
  revenue_actual numeric(14,0),
  revenue_reached boolean NOT NULL DEFAULT false,
  performance_paid numeric(12,0) NOT NULL DEFAULT 0,
  revenue_paid numeric(12,0) NOT NULL DEFAULT 0,
  shift_paid numeric(12,0) NOT NULL DEFAULT 0,
  attendance_paid numeric(12,0) NOT NULL DEFAULT 0,
  prepared_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT, prepared_at timestamptz,
  decided_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT, decided_at timestamptz, decided_role text,
  decision_note text,
  -- Reopening an approved sheet needs Owner + reason; kept here and in audit_logs.
  reopened_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT, reopened_at timestamptz, reopen_reason text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, month),
  CHECK (performance_paid <= (settings_snapshot->>'performance_fund')::numeric),
  CHECK (revenue_paid <= (settings_snapshot->>'revenue_fund')::numeric),
  CHECK (attendance_paid <= (settings_snapshot->>'attendance_fund')::numeric)
);
CREATE TABLE public.monthly_bonus_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sheet_id uuid NOT NULL REFERENCES public.monthly_bonus_sheets(id) ON DELETE CASCADE,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  employee_name text NOT NULL,
  kind text NOT NULL CHECK (kind IN ('full_time','part_time','probation')),
  hours numeric(6,2) NOT NULL, ot_hours numeric(6,2) NOT NULL DEFAULT 0,
  tasks_assigned numeric(8,0) NOT NULL DEFAULT 0, tasks_done numeric(8,0) NOT NULL DEFAULT 0,
  checklist_score numeric(5,2),
  violation_count int NOT NULL DEFAULT 0, violation_points int NOT NULL DEFAULT 0,
  kpi_score numeric(5,2), coef numeric(3,2) NOT NULL DEFAULT 0 CHECK (coef BETWEEN 0 AND 1),
  eligible boolean NOT NULL, ineligible_reason text,
  attendance_ok boolean NOT NULL DEFAULT false,
  performance_bonus numeric(12,0) NOT NULL DEFAULT 0 CHECK (performance_bonus >= 0),
  revenue_bonus numeric(12,0) NOT NULL DEFAULT 0 CHECK (revenue_bonus >= 0),
  shift_bonus numeric(12,0) NOT NULL DEFAULT 0 CHECK (shift_bonus >= 0),
  attendance_bonus numeric(12,0) NOT NULL DEFAULT 0 CHECK (attendance_bonus >= 0),
  birthday_bonus numeric(12,0) NOT NULL DEFAULT 0 CHECK (birthday_bonus >= 0),
  total numeric(12,0) NOT NULL DEFAULT 0,
  detail jsonb NOT NULL DEFAULT '{}'::jsonb,   -- per-task, per-violation, per-shift breakdown
  UNIQUE (sheet_id, employee_id)
);
-- Shift revenue bonus history by day, shift, store and person.
CREATE TABLE public.shift_bonus_awards (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  run_id uuid NOT NULL REFERENCES public.checklist_shift_runs(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  run_date date NOT NULL, shift text NOT NULL,
  amount numeric(12,0) NOT NULL CHECK (amount >= 0),
  eligible boolean NOT NULL, reason text,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (run_id, employee_id)
);

CREATE INDEX monthly_timesheets_month ON public.monthly_timesheets(store_id, month);
CREATE INDEX monthly_bonus_lines_employee ON public.monthly_bonus_lines(employee_id);
CREATE INDEX shift_bonus_awards_emp ON public.shift_bonus_awards(employee_id, run_date);
CREATE INDEX checklist_responses_assignee ON public.checklist_item_responses(assigned_to) WHERE assigned_to IS NOT NULL;

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['bonus_settings','monthly_timesheets','monthly_bonus_sheets','monthly_bonus_lines','shift_bonus_awards'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated, service_role', t);
    EXECUTE format('CREATE TRIGGER trg_audit_%s AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.write_audit_log()', t, t);
  END LOOP;
END $$;

-- Locked sheet guard: lines of an approved sheet can't change; an approved sheet changes only
-- through the Owner's reopen RPC (which records who/when/why).
CREATE FUNCTION private.v1_bonus_lock_guard() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
DECLARE st text;
BEGIN
  SELECT status INTO st FROM public.monthly_bonus_sheets WHERE id = coalesce(NEW.sheet_id, OLD.sheet_id);
  IF st = 'approved' THEN RAISE EXCEPTION 'Bảng thưởng đã chốt, không sửa được' USING ERRCODE='42501'; END IF;
  RETURN coalesce(NEW, OLD);
END $$;
CREATE TRIGGER trg_bonus_lines_lock BEFORE INSERT OR UPDATE OR DELETE ON public.monthly_bonus_lines
  FOR EACH ROW EXECUTE FUNCTION private.v1_bonus_lock_guard();

-- Guards for the new checklist/run columns. Staff keep ticking items as today (existing RLS),
-- but only a Trưởng ca or above may assign, verify or mark a result, record who worked the
-- shift or enter shift revenue; the verifier is always the caller, and nobody verifies a task
-- they are responsible for themselves (the Owner excepted).
CREATE FUNCTION private.v1_checklist_kpi_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.assigned_to IS NULL AND NEW.result IS NULL AND NEW.verified_by IS NULL THEN RETURN NEW; END IF;
  ELSIF NEW.assigned_to IS NOT DISTINCT FROM OLD.assigned_to AND NEW.result IS NOT DISTINCT FROM OLD.result
     AND NEW.result_reason IS NOT DISTINCT FROM OLD.result_reason
     AND NEW.verified_by IS NOT DISTINCT FROM OLD.verified_by AND NEW.verified_at IS NOT DISTINCT FROM OLD.verified_at THEN
    RETURN NEW;
  END IF;
  IF NOT private.has_store_role(NEW.store_id, ARRAY['manager','shift_leader']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Trưởng ca trở lên được giao việc và xác nhận kết quả' USING ERRCODE='42501';
  END IF;
  IF NEW.assigned_to IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=NEW.assigned_to AND e.store_id=NEW.store_id) THEN
    RAISE EXCEPTION 'Người được giao phải thuộc cửa hàng này';
  END IF;
  IF NEW.result = 'exempt' AND length(btrim(coalesce(NEW.result_reason,''))) = 0 THEN
    RAISE EXCEPTION 'Cần lý do miễn thực hiện';
  END IF;
  IF NEW.result IS NULL THEN
    NEW.verified_by := NULL; NEW.verified_at := NULL;
  ELSE
    NEW.verified_by := auth.uid(); NEW.verified_at := now();
    IF NOT private.is_owner() AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id=NEW.assigned_to AND e.user_id=auth.uid()) THEN
      RAISE EXCEPTION 'Không tự xác nhận việc của chính mình' USING ERRCODE='42501';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_checklist_kpi_guard BEFORE INSERT OR UPDATE ON public.checklist_item_responses
  FOR EACH ROW EXECUTE FUNCTION private.v1_checklist_kpi_guard();

CREATE FUNCTION private.v1_run_kpi_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF (TG_OP = 'INSERT' AND cardinality(NEW.staff_ids) = 0 AND NEW.shift_revenue IS NULL)
     OR (TG_OP = 'UPDATE' AND NEW.staff_ids IS NOT DISTINCT FROM OLD.staff_ids AND NEW.shift_revenue IS NOT DISTINCT FROM OLD.shift_revenue) THEN
    RETURN NEW;
  END IF;
  IF NOT private.has_store_role(NEW.store_id, ARRAY['manager','shift_leader']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Trưởng ca trở lên được ghi người làm ca và doanh thu ca' USING ERRCODE='42501';
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(NEW.staff_ids) x WHERE NOT EXISTS (
       SELECT 1 FROM public.employees e WHERE e.id=x AND e.store_id=NEW.store_id)) THEN
    RAISE EXCEPTION 'Người làm ca phải thuộc cửa hàng này';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_run_kpi_guard BEFORE INSERT OR UPDATE ON public.checklist_shift_runs
  FOR EACH ROW EXECUTE FUNCTION private.v1_run_kpi_guard();
REVOKE ALL ON FUNCTION private.v1_checklist_kpi_guard(), private.v1_run_kpi_guard(), private.v1_bonus_lock_guard() FROM PUBLIC, anon;

COMMIT;
