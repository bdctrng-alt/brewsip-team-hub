> **BẢN THẢO CŨ — KHÔNG ÁP DỤNG.** Nội dung dưới đây thuộc đề xuất rộng hơn trước Đợt 1 và còn quyền Manager sửa lương, rollback thiếu definition, cơ chế cấp Owner và thay đổi biên bản không nằm trong yêu cầu hiện tại. Bản Đợt 1 đang được rà soát tại `phase-1-security-migration.sql`; báo cáo mới tại `phase-1-security-review.md`, rollback riêng tại `phase-1-security-rollback.sql`. Không chạy kết hợp hai bản.

# Proposed migration: Brewsip security & structure fixes

## Breaking changes
- **Columns move off `employees`**: `base_salary` and `hourly_rate` move to the new `employee_compensation` table. Existing values (currently none, 0 employees) are copied first, then the two columns are removed from `employees`.
- **`user_roles` holds only the global `owner` role** from now on. Partner, manager, shift_leader and staff live per store in `user_store_access.role`. It's currently empty, so no existing data is affected.
- **The old public helpers `has_role`, `has_store_access` and `has_store_role` are removed.** They're replaced by helpers in a non-exposed `private` schema.
- **No signed-in user can permanently delete violation records any more**, owners included. Use status `cancelled` instead.
- **Inactive accounts lose all access**, and inactive stores become read-only for everyone.
- Stores and audit history are preserved, and no tables are dropped.

## Rollback (summary — full SQL at the end)
Run as one transaction, in reverse order:
1. Re-add `base_salary` and `hourly_rate` to `employees`, then copy the values back from `employee_compensation`.
2. Drop the new policies, re-create the old `public.has_*` functions and the old policies (the earlier migration file in `supabase/migrations/` has the exact SQL).
3. Drop `kpi_violation_points`, `list_colleagues`, the `private` schema, `employee_compensation`, and the new columns `role`, `can_view_compensation`, `correction_reason`, `cancellation_reason`, `cancelled_by`, `cancelled_at` and `point_deduction_snapshot`.
4. The enum value `cancelled` can't be removed in Postgres. It's harmless if left in place.

I'll write the exact rollback script on request before or after applying.

## First owner (one-time, secure)
There's no sign-up path that grants owner. After you sign up, I run `private.bootstrap_first_owner('your@email')` once from the server. It refuses if an owner already exists, and it can't be called from the app or the API.

## SQL
```sql
-- 0. private schema for helpers (not exposed via the API)
CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM public, anon;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

-- 1. enum + new columns
ALTER TYPE public.violation_status ADD VALUE IF NOT EXISTS 'cancelled';

-- safety: role column is required; abort if access rows already exist without one
DO $$ BEGIN IF EXISTS (SELECT 1 FROM public.user_store_access) THEN
  RAISE EXCEPTION 'user_store_access has rows; assign roles manually first'; END IF; END $$;
ALTER TABLE public.user_store_access
  ADD COLUMN role public.app_role NOT NULL,
  ADD COLUMN can_view_compensation boolean NOT NULL DEFAULT false,
  ADD CONSTRAINT usa_role_not_owner CHECK (role <> 'owner');
CREATE INDEX idx_usa_store_role ON public.user_store_access(store_id, role);

ALTER TABLE public.user_roles ADD CONSTRAINT user_roles_owner_only CHECK (role = 'owner');

ALTER TABLE public.violation_records
  ADD COLUMN correction_reason text,
  ADD COLUMN cancellation_reason text,
  ADD COLUMN cancelled_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN cancelled_at timestamptz,
  ADD COLUMN point_deduction_snapshot integer;
CREATE INDEX idx_vrec_cancelled_by ON public.violation_records(cancelled_by);
CREATE INDEX idx_vrec_emp_status_date ON public.violation_records(employee_id, status, incident_date);

-- 2. compensation table (data copied, then columns removed)
CREATE TABLE public.employee_compensation (
  employee_id uuid PRIMARY KEY REFERENCES public.employees(id) ON DELETE CASCADE,
  base_salary numeric(12,0) CHECK (base_salary >= 0),
  hourly_rate numeric(12,0) CHECK (hourly_rate >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.employee_compensation TO authenticated;
GRANT ALL ON public.employee_compensation TO service_role;
ALTER TABLE public.employee_compensation ENABLE ROW LEVEL SECURITY;
INSERT INTO public.employee_compensation(employee_id, base_salary, hourly_rate)
  SELECT id, base_salary, hourly_rate FROM public.employees
  WHERE base_salary IS NOT NULL OR hourly_rate IS NOT NULL;
-- safety: abort if any salary value failed to copy
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.employees e LEFT JOIN public.employee_compensation c ON c.employee_id = e.id
             WHERE (e.base_salary IS NOT NULL OR e.hourly_rate IS NOT NULL)
               AND (c.employee_id IS NULL OR c.base_salary IS DISTINCT FROM e.base_salary OR c.hourly_rate IS DISTINCT FROM e.hourly_rate))
  THEN RAISE EXCEPTION 'Compensation copy mismatch, aborting'; END IF;
END $$;
ALTER TABLE public.employees DROP COLUMN base_salary, DROP COLUMN hourly_rate;
CREATE TRIGGER trg_comp_updated BEFORE UPDATE ON public.employee_compensation
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_audit_employee_compensation AFTER INSERT OR UPDATE OR DELETE ON public.employee_compensation
  FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

-- 3. drop old policies (they depend on old helpers)
DROP POLICY stores_select ON public.stores;           DROP POLICY stores_owner_all ON public.stores;
DROP POLICY profiles_select ON public.profiles;       DROP POLICY profiles_update ON public.profiles;
DROP POLICY roles_select ON public.user_roles;        DROP POLICY roles_owner_all ON public.user_roles;
DROP POLICY usa_select ON public.user_store_access;   DROP POLICY usa_owner_all ON public.user_store_access;
DROP POLICY emp_select ON public.employees; DROP POLICY emp_insert ON public.employees;
DROP POLICY emp_update ON public.employees; DROP POLICY emp_delete ON public.employees;
DROP POLICY vrules_select ON public.violation_rules;  DROP POLICY vrules_owner_all ON public.violation_rules;
DROP POLICY vrec_select ON public.violation_records;  DROP POLICY vrec_insert ON public.violation_records;
DROP POLICY vrec_update ON public.violation_records;  DROP POLICY vrec_delete ON public.violation_records;
DROP POLICY audit_owner_select ON public.audit_logs;

-- 4. private helpers (security definer, fixed search_path, no recursion)
CREATE FUNCTION private.is_active_user(_u uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.profiles WHERE id = _u AND is_active) $$;
CREATE FUNCTION private.is_owner(_u uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT private.is_active_user(_u) AND EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _u AND role = 'owner') $$;
-- read access: historical data in inactive stores stays readable
CREATE FUNCTION private.can_read_store(_u uuid, _s uuid, _roles public.app_role[]) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT private.is_owner(_u) OR (private.is_active_user(_u) AND EXISTS (
    SELECT 1 FROM public.user_store_access WHERE user_id = _u AND store_id = _s AND role = ANY(_roles))) $$;
-- write access: store must be active
CREATE FUNCTION private.can_write_store(_u uuid, _s uuid, _roles public.app_role[]) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.stores WHERE id = _s AND is_active) AND private.can_read_store(_u, _s, _roles) $$;
CREATE FUNCTION private.has_any_access(_u uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT private.is_owner(_u) OR (private.is_active_user(_u) AND EXISTS (SELECT 1 FROM public.user_store_access WHERE user_id = _u)) $$;
CREATE FUNCTION private.is_own_employee(_u uuid, _emp uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT private.is_active_user(_u) AND EXISTS (SELECT 1 FROM public.employees WHERE id = _emp AND user_id = _u) $$;
CREATE FUNCTION private.can_view_compensation(_u uuid, _emp uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT private.is_owner(_u) OR (private.is_active_user(_u) AND EXISTS (
    SELECT 1 FROM public.employees e JOIN public.user_store_access a ON a.store_id = e.store_id
    WHERE e.id = _emp AND a.user_id = _u AND a.role = 'manager' AND a.can_view_compensation)) $$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA private FROM public, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA private TO authenticated, service_role;

-- 5. drop old public helpers
DROP FUNCTION public.has_store_role(uuid, uuid, public.app_role[]);
DROP FUNCTION public.has_store_access(uuid, uuid);
DROP FUNCTION public.has_role(uuid, public.app_role);

-- 6. new policies
CREATE POLICY stores_select ON public.stores FOR SELECT TO authenticated USING (
  private.is_owner(auth.uid()) OR (private.is_active_user(auth.uid()) AND EXISTS (
    SELECT 1 FROM public.user_store_access a WHERE a.user_id = auth.uid() AND a.store_id = stores.id)));
CREATE POLICY stores_owner_insert ON public.stores FOR INSERT TO authenticated WITH CHECK (private.is_owner(auth.uid()));
CREATE POLICY stores_owner_update ON public.stores FOR UPDATE TO authenticated USING (private.is_owner(auth.uid())) WITH CHECK (private.is_owner(auth.uid()));

CREATE POLICY profiles_select ON public.profiles FOR SELECT TO authenticated USING (id = auth.uid() OR private.is_owner(auth.uid()));
CREATE POLICY profiles_update ON public.profiles FOR UPDATE TO authenticated
  USING ((id = auth.uid() AND private.is_active_user(auth.uid())) OR private.is_owner(auth.uid()))
  WITH CHECK ((id = auth.uid() AND private.is_active_user(auth.uid())) OR private.is_owner(auth.uid()));

CREATE POLICY roles_select ON public.user_roles FOR SELECT TO authenticated USING (user_id = auth.uid() OR private.is_owner(auth.uid()));
CREATE POLICY roles_owner_insert ON public.user_roles FOR INSERT TO authenticated WITH CHECK (private.is_owner(auth.uid()));
CREATE POLICY roles_owner_delete ON public.user_roles FOR DELETE TO authenticated USING (private.is_owner(auth.uid()) AND user_id <> auth.uid());

CREATE POLICY usa_select ON public.user_store_access FOR SELECT TO authenticated USING (user_id = auth.uid() OR private.is_owner(auth.uid()));
CREATE POLICY usa_owner_insert ON public.user_store_access FOR INSERT TO authenticated WITH CHECK (private.is_owner(auth.uid()));
CREATE POLICY usa_owner_update ON public.user_store_access FOR UPDATE TO authenticated USING (private.is_owner(auth.uid())) WITH CHECK (private.is_owner(auth.uid()));
CREATE POLICY usa_owner_delete ON public.user_store_access FOR DELETE TO authenticated USING (private.is_owner(auth.uid()));

CREATE POLICY emp_select ON public.employees FOR SELECT TO authenticated USING (
  (user_id = auth.uid() AND private.is_active_user(auth.uid()))
  OR private.can_read_store(auth.uid(), store_id, ARRAY['partner','manager','shift_leader']::public.app_role[]));
CREATE POLICY emp_insert ON public.employees FOR INSERT TO authenticated WITH CHECK (private.can_write_store(auth.uid(), store_id, ARRAY['manager']::public.app_role[]));
CREATE POLICY emp_update ON public.employees FOR UPDATE TO authenticated
  USING (private.can_write_store(auth.uid(), store_id, ARRAY['manager']::public.app_role[]))
  WITH CHECK (private.can_write_store(auth.uid(), store_id, ARRAY['manager']::public.app_role[]));
-- no delete policy: employees are deactivated (status), never deleted

CREATE POLICY comp_select ON public.employee_compensation FOR SELECT TO authenticated USING (private.can_view_compensation(auth.uid(), employee_id));
CREATE POLICY comp_insert ON public.employee_compensation FOR INSERT TO authenticated WITH CHECK (private.can_view_compensation(auth.uid(), employee_id));
CREATE POLICY comp_update ON public.employee_compensation FOR UPDATE TO authenticated
  USING (private.can_view_compensation(auth.uid(), employee_id)) WITH CHECK (private.can_view_compensation(auth.uid(), employee_id));

CREATE POLICY vrules_select ON public.violation_rules FOR SELECT TO authenticated USING (private.has_any_access(auth.uid()));
CREATE POLICY vrules_owner_insert ON public.violation_rules FOR INSERT TO authenticated WITH CHECK (private.is_owner(auth.uid()));
CREATE POLICY vrules_owner_update ON public.violation_rules FOR UPDATE TO authenticated USING (private.is_owner(auth.uid())) WITH CHECK (private.is_owner(auth.uid()));

CREATE POLICY vrec_select ON public.violation_records FOR SELECT TO authenticated USING (
  private.can_read_store(auth.uid(), store_id, ARRAY['partner','manager','shift_leader']::public.app_role[])
  OR private.is_own_employee(auth.uid(), employee_id));
CREATE POLICY vrec_insert ON public.violation_records FOR INSERT TO authenticated WITH CHECK (
  private.can_write_store(auth.uid(), store_id, ARRAY['manager','shift_leader']::public.app_role[]));
CREATE POLICY vrec_update ON public.violation_records FOR UPDATE TO authenticated
  USING (private.can_write_store(auth.uid(), store_id, ARRAY['manager']::public.app_role[]) OR private.is_own_employee(auth.uid(), employee_id))
  WITH CHECK (private.can_write_store(auth.uid(), store_id, ARRAY['manager']::public.app_role[]) OR private.is_own_employee(auth.uid(), employee_id));
-- no delete policy: violation records are never deleted (use status cancelled)

CREATE POLICY audit_owner_select ON public.audit_logs FOR SELECT TO authenticated USING (private.is_owner(auth.uid()));

-- 7. violation guard (rewritten)
CREATE OR REPLACE FUNCTION public.guard_violation_record() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE uid uuid := auth.uid(); is_mgr boolean; is_own boolean;
BEGIN
  IF uid IS NULL THEN IF TG_OP = 'DELETE' THEN RETURN OLD; END IF; RETURN NEW; END IF;
  IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'Biên bản vi phạm không được xóa; hãy dùng trạng thái hủy'; END IF;
  IF TG_OP = 'INSERT' THEN
    IF NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id = NEW.employee_id AND e.store_id = NEW.store_id) THEN
      RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này'; END IF;
    NEW.status := 'pending'; NEW.approved_by := NULL; NEW.approved_at := NULL;
    NEW.cancelled_by := NULL; NEW.cancelled_at := NULL; NEW.cancellation_reason := NULL;
    NEW.correction_reason := NULL; NEW.point_deduction_snapshot := NULL;
    NEW.reported_by := uid; NEW.employee_explanation := NULL;
    RETURN NEW;
  END IF;
  -- UPDATE
  is_mgr := private.can_write_store(uid, OLD.store_id, ARRAY['manager']::public.app_role[]);
  IF NOT is_mgr THEN
    is_own := private.is_own_employee(uid, OLD.employee_id);
    IF NOT is_own OR OLD.status <> 'pending'
       OR NOT EXISTS (SELECT 1 FROM public.stores WHERE id = OLD.store_id AND is_active) THEN
      RAISE EXCEPTION 'Không có quyền sửa biên bản này'; END IF;
    IF (to_jsonb(NEW) - 'employee_explanation' - 'updated_at') <> (to_jsonb(OLD) - 'employee_explanation' - 'updated_at') THEN
      RAISE EXCEPTION 'Nhân viên chỉ được gửi giải trình'; END IF;
    NEW.updated_at := now(); RETURN NEW;
  END IF;
  IF NEW.store_id <> OLD.store_id OR NEW.employee_id <> OLD.employee_id
     OR NEW.reported_by IS DISTINCT FROM OLD.reported_by THEN
    RAISE EXCEPTION 'Không được đổi nhân viên, cửa hàng hoặc người lập'; END IF;
  -- approved or cancelled records: owner only, with a new correction reason
  IF OLD.status IN ('approved','cancelled') THEN
    IF NOT private.is_owner(uid) THEN RAISE EXCEPTION 'Chỉ chủ thương hiệu được điều chỉnh biên bản đã duyệt/đã hủy'; END IF;
    IF coalesce(btrim(NEW.correction_reason),'') = '' OR NEW.correction_reason IS NOT DISTINCT FROM OLD.correction_reason THEN
      RAISE EXCEPTION 'Cần nhập lý do điều chỉnh (correction_reason)'; END IF;
  END IF;
  -- approval stamps
  IF NEW.status = 'approved' AND OLD.status <> 'approved' THEN
    NEW.approved_by := uid; NEW.approved_at := now();
    SELECT r.point_deduction INTO NEW.point_deduction_snapshot FROM public.violation_rules r WHERE r.id = NEW.violation_rule_id;
  ELSIF NEW.status = 'approved' THEN
    NEW.approved_by := OLD.approved_by; NEW.approved_at := OLD.approved_at;
    IF NEW.violation_rule_id <> OLD.violation_rule_id THEN
      SELECT r.point_deduction INTO NEW.point_deduction_snapshot FROM public.violation_rules r WHERE r.id = NEW.violation_rule_id;
    ELSE NEW.point_deduction_snapshot := OLD.point_deduction_snapshot; END IF;
  ELSE
    NEW.approved_by := NULL; NEW.approved_at := NULL; NEW.point_deduction_snapshot := NULL;
  END IF;
  -- cancellation stamps
  IF NEW.status = 'cancelled' AND OLD.status <> 'cancelled' THEN
    IF coalesce(btrim(NEW.cancellation_reason),'') = '' THEN RAISE EXCEPTION 'Cần nhập lý do hủy (cancellation_reason)'; END IF;
    NEW.cancelled_by := uid; NEW.cancelled_at := now();
  ELSIF NEW.status = 'cancelled' THEN
    NEW.cancelled_by := OLD.cancelled_by; NEW.cancelled_at := OLD.cancelled_at;
  ELSE
    NEW.cancelled_by := NULL; NEW.cancelled_at := NULL;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END $$;

-- 8. employee login link: owner only
CREATE OR REPLACE FUNCTION public.guard_employee_link() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF auth.uid() IS NULL THEN RETURN NEW; END IF;
  IF (TG_OP = 'INSERT' AND NEW.user_id IS NOT NULL) OR (TG_OP = 'UPDATE' AND NEW.user_id IS DISTINCT FROM OLD.user_id) THEN
    IF NOT private.is_owner(auth.uid()) THEN RAISE EXCEPTION 'Chỉ chủ thương hiệu được liên kết tài khoản đăng nhập'; END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_guard_employee_link BEFORE INSERT OR UPDATE ON public.employees
  FOR EACH ROW EXECUTE FUNCTION public.guard_employee_link();

-- 9. profile guard (owner-only is_active, no self-deactivation lockout of last owner not required)
CREATE OR REPLACE FUNCTION public.guard_profile() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT private.is_owner(auth.uid()) AND NEW.is_active IS DISTINCT FROM OLD.is_active THEN
    RAISE EXCEPTION 'Không có quyền đổi trạng thái tài khoản'; END IF;
  RETURN NEW;
END $$;

REVOKE EXECUTE ON FUNCTION public.guard_violation_record(), public.guard_employee_link(), public.guard_profile(),
  public.write_audit_log(), public.handle_new_user() FROM public, anon, authenticated;

-- 10. KPI source of truth: approved only, RLS applies (security_invoker)
CREATE VIEW public.kpi_violation_points WITH (security_invoker = true) AS
  SELECT employee_id, store_id, date_trunc('month', incident_date)::date AS month,
         count(*) AS approved_count, coalesce(sum(point_deduction_snapshot),0) AS points
  FROM public.violation_records WHERE status = 'approved'
  GROUP BY employee_id, store_id, date_trunc('month', incident_date);
GRANT SELECT ON public.kpi_violation_points TO authenticated;

-- 11. safe colleague directory: id + full_name only
CREATE FUNCTION public.list_colleagues() RETURNS TABLE(id uuid, full_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT p.id, p.full_name FROM public.profiles p
  WHERE private.is_active_user(auth.uid()) AND (
    p.id = auth.uid() OR private.is_owner(auth.uid())
    OR EXISTS (SELECT 1 FROM public.user_roles r WHERE r.user_id = p.id AND r.role = 'owner')
    OR EXISTS (SELECT 1 FROM public.user_store_access a JOIN public.user_store_access b ON a.store_id = b.store_id
               WHERE a.user_id = auth.uid() AND b.user_id = p.id))
$$;
REVOKE EXECUTE ON FUNCTION public.list_colleagues() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.list_colleagues() TO authenticated;

-- 12. one-time first owner (server-only)
CREATE FUNCTION private.bootstrap_first_owner(_email text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE _uid uuid;
BEGIN
  LOCK TABLE public.user_roles IN EXCLUSIVE MODE;
  IF EXISTS (SELECT 1 FROM public.user_roles WHERE role = 'owner') THEN RAISE EXCEPTION 'Owner already exists'; END IF;
  SELECT id INTO _uid FROM auth.users WHERE lower(email) = lower(_email);
  IF _uid IS NULL THEN RAISE EXCEPTION 'No account with that email'; END IF;
  INSERT INTO public.profiles(id) VALUES (_uid) ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.user_roles(user_id, role) VALUES (_uid, 'owner');
  RETURN _uid;
END $$;
REVOKE ALL ON FUNCTION private.bootstrap_first_owner(text) FROM public, anon, authenticated;
```

## After applying
- I'll test the rules for every role (owner, partner, manager, shift leader, staff, inactive account, inactive store), using temporary test users inside a transaction that's rolled back, so nothing is left behind.

## Leaked-password protection (manual)
Supabase dashboard → **Authentication** → **Sign In / Providers** (or **Attack Protection** on newer dashboards) → **Email** → turn on **"Prevent use of leaked passwords"** → Save. This needs a Supabase Pro plan.

## Impact review (checked 9 Dec 2026)

**Application code**: no file in `src/` reads or writes `base_salary`, `hourly_rate`, `employees` or the old `has_*` helpers. The only reference is the auto-generated `src/integrations/supabase/types.ts`, which regenerates itself after the migration. No screens, queries, APIs or workflows need updating yet.

**Live data**: employees 0 (0 with salary), user_store_access 0, user_roles 0, violation_records 0, stores 2 (kept), audit_logs kept. The migration also checks the salary copy before removing the old columns and stops itself if anything doesn't match.

**Foreign keys added**: employee_compensation.employee_id → employees (one row per employee, removed with the employee — employees cannot be deleted by app users anyway); violation_records.cancelled_by → profiles. Constraints added: salary and hourly rate ≥ 0; user_roles only 'owner'; user_store_access.role never 'owner'; one role per user per store (existing unique user_id+store_id).

## employee_compensation RLS
| Who | Read | Create / edit | Delete |
|---|---|---|---|
| Owner (active) | all | all | nobody (no policy) |
| Manager of that store with `can_view_compensation = true` (active account) | that store's employees | that store's employees | — |
| Manager without the flag, partner, shift leader | ✗ | ✗ | ✗ |
| Staff (incl. their own salary) | ✗ | ✗ | ✗ |
| Logged-out visitors | ✗ (no grant) | ✗ | ✗ |
All changes are written to audit_logs (old + new values, actor, time). Note: staff cannot see even their own salary; say if they should.

## Rollback SQL
```sql
BEGIN;
-- 1. restore salary columns + data
ALTER TABLE public.employees ADD COLUMN base_salary numeric(12,0), ADD COLUMN hourly_rate numeric(12,0);
UPDATE public.employees e SET base_salary = c.base_salary, hourly_rate = c.hourly_rate
  FROM public.employee_compensation c WHERE c.employee_id = e.id;

-- 2. drop new objects
DROP VIEW IF EXISTS public.kpi_violation_points;
DROP FUNCTION IF EXISTS public.list_colleagues();
DROP TRIGGER IF EXISTS trg_guard_employee_link ON public.employees;
DROP FUNCTION IF EXISTS public.guard_employee_link();
DROP TABLE public.employee_compensation;  -- data already copied back in step 1

-- 3. drop new policies
DROP POLICY stores_select ON public.stores; DROP POLICY stores_owner_insert ON public.stores; DROP POLICY stores_owner_update ON public.stores;
DROP POLICY profiles_select ON public.profiles; DROP POLICY profiles_update ON public.profiles;
DROP POLICY roles_select ON public.user_roles; DROP POLICY roles_owner_insert ON public.user_roles; DROP POLICY roles_owner_delete ON public.user_roles;
DROP POLICY usa_select ON public.user_store_access; DROP POLICY usa_owner_insert ON public.user_store_access;
DROP POLICY usa_owner_update ON public.user_store_access; DROP POLICY usa_owner_delete ON public.user_store_access;
DROP POLICY emp_select ON public.employees; DROP POLICY emp_insert ON public.employees; DROP POLICY emp_update ON public.employees;
DROP POLICY vrules_select ON public.violation_rules; DROP POLICY vrules_owner_insert ON public.violation_rules; DROP POLICY vrules_owner_update ON public.violation_rules;
DROP POLICY vrec_select ON public.violation_records; DROP POLICY vrec_insert ON public.violation_records; DROP POLICY vrec_update ON public.violation_records;
DROP POLICY audit_owner_select ON public.audit_logs;

-- 4. per-store roles back to global roles (keeps people's access)
ALTER TABLE public.user_roles DROP CONSTRAINT user_roles_owner_only;
INSERT INTO public.user_roles(user_id, role) SELECT DISTINCT user_id, role FROM public.user_store_access ON CONFLICT DO NOTHING;
ALTER TABLE public.user_store_access DROP COLUMN role, DROP COLUMN can_view_compensation;

-- 5. old helpers
CREATE FUNCTION public.has_role(_user_id uuid, _role public.app_role) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role) $$;
CREATE FUNCTION public.has_store_access(_user_id uuid, _store_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT public.has_role(_user_id,'owner') OR EXISTS (SELECT 1 FROM public.user_store_access WHERE user_id = _user_id AND store_id = _store_id) $$;
CREATE FUNCTION public.has_store_role(_user_id uuid, _store_id uuid, _roles public.app_role[]) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT public.has_role(_user_id,'owner') OR (EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = ANY(_roles))
    AND EXISTS (SELECT 1 FROM public.user_store_access WHERE user_id = _user_id AND store_id = _store_id)) $$;
REVOKE EXECUTE ON FUNCTION public.has_role(uuid, public.app_role), public.has_store_access(uuid, uuid), public.has_store_role(uuid, uuid, public.app_role[]) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.has_role(uuid, public.app_role), public.has_store_access(uuid, uuid), public.has_store_role(uuid, uuid, public.app_role[]) TO authenticated, service_role;

-- 6. old trigger bodies + old policies: re-run sections "violation guard trigger", "prevent non-owners changing their own is_active"
--    and "POLICIES" from the first migration in supabase/migrations/ (unchanged text).

-- 7. private schema
DROP SCHEMA private CASCADE;

-- 8. new violation columns: cancelled rows are first set back to rejected
UPDATE public.violation_records SET status = 'rejected' WHERE status = 'cancelled';
ALTER TABLE public.violation_records DROP COLUMN correction_reason, DROP COLUMN cancellation_reason,
  DROP COLUMN cancelled_by, DROP COLUMN cancelled_at, DROP COLUMN point_deduction_snapshot;
COMMIT;
-- enum value 'cancelled' stays (Postgres cannot remove enum values); unused and harmless.
```

## Remaining risks
1. **Role tests need the migration applied.** Testing every role means running the new rules, so it happens right after you approve: temporary test users inside a transaction that is rolled back, followed by the security scan.
2. **Rollback loses the extra detail added after the migration** (cancellation reasons, correction reasons, point snapshots) — the audit log still keeps all of it.
3. **Dashboard / SQL edits skip the app rules** (they run without a signed-in user). The audit log still records them. Only people with Supabase dashboard access can do this.
4. **`list_colleagues` is callable by signed-in users** by design; it returns only id + name of people sharing a store, plus owners. The security linter will list it as a warning.
5. **Leaked-password protection** remains off until you turn it on in the dashboard (Pro plan).
6. **Staff can't see their own salary** under these rules. That's the strictest option; it can be opened up later.
