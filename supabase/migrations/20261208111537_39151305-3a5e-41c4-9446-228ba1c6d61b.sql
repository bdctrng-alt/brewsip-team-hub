CREATE TYPE public.app_role AS ENUM ('owner','partner','manager','shift_leader','staff');
CREATE TYPE public.employment_type AS ENUM ('part_time','full_time');
CREATE TYPE public.employee_status AS ENUM ('active','inactive','resigned');
CREATE TYPE public.violation_severity AS ENUM ('V1','V2','V3','V4');
CREATE TYPE public.violation_status AS ENUM ('pending','approved','rejected');

CREATE OR REPLACE FUNCTION public.set_updated_at() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN NEW.updated_at = now(); RETURN NEW; END $$;

-- stores
CREATE TABLE public.stores (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_code text NOT NULL UNIQUE,
  store_name text NOT NULL,
  address text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.stores TO authenticated;
GRANT ALL ON public.stores TO service_role;
ALTER TABLE public.stores ENABLE ROW LEVEL SECURITY;

-- profiles
CREATE TABLE public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  full_name text,
  phone text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.profiles TO authenticated;
GRANT ALL ON public.profiles TO service_role;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

-- user_roles
CREATE TABLE public.user_roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role public.app_role NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, role)
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_roles TO authenticated;
GRANT ALL ON public.user_roles TO service_role;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;

-- user_store_access
CREATE TABLE public.user_store_access (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, store_id)
);
CREATE INDEX idx_usa_store ON public.user_store_access(store_id);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_store_access TO authenticated;
GRANT ALL ON public.user_store_access TO service_role;
ALTER TABLE public.user_store_access ENABLE ROW LEVEL SECURITY;

-- helper functions
CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role public.app_role)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role)
$$;
CREATE OR REPLACE FUNCTION public.has_store_access(_user_id uuid, _store_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT public.has_role(_user_id,'owner')
      OR EXISTS (SELECT 1 FROM public.user_store_access WHERE user_id = _user_id AND store_id = _store_id)
$$;
-- store-scoped role: owner anywhere, or role + assigned store
CREATE OR REPLACE FUNCTION public.has_store_role(_user_id uuid, _store_id uuid, _roles public.app_role[])
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT public.has_role(_user_id,'owner')
      OR (EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = ANY(_roles))
          AND EXISTS (SELECT 1 FROM public.user_store_access WHERE user_id = _user_id AND store_id = _store_id))
$$;

-- employees
CREATE TABLE public.employees (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_code text NOT NULL UNIQUE,
  full_name text NOT NULL,
  phone text,
  position text,
  employment_type public.employment_type NOT NULL DEFAULT 'part_time',
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  user_id uuid UNIQUE REFERENCES public.profiles(id) ON DELETE SET NULL,
  start_date date,
  base_salary numeric(12,0),
  hourly_rate numeric(12,0),
  status public.employee_status NOT NULL DEFAULT 'active',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_employees_store ON public.employees(store_id);
CREATE TRIGGER trg_employees_updated BEFORE UPDATE ON public.employees FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
GRANT SELECT, INSERT, UPDATE, DELETE ON public.employees TO authenticated;
GRANT ALL ON public.employees TO service_role;
ALTER TABLE public.employees ENABLE ROW LEVEL SECURITY;

-- violation_rules
CREATE TABLE public.violation_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  violation_code text NOT NULL UNIQUE,
  violation_name text NOT NULL,
  category text,
  severity public.violation_severity NOT NULL,
  point_deduction integer NOT NULL DEFAULT 0,
  description text,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TRIGGER trg_vrules_updated BEFORE UPDATE ON public.violation_rules FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
GRANT SELECT, INSERT, UPDATE, DELETE ON public.violation_rules TO authenticated;
GRANT ALL ON public.violation_rules TO service_role;
ALTER TABLE public.violation_rules ENABLE ROW LEVEL SECURITY;

-- violation_records
CREATE TABLE public.violation_records (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  violation_rule_id uuid NOT NULL REFERENCES public.violation_rules(id) ON DELETE RESTRICT,
  incident_date date NOT NULL DEFAULT current_date,
  description text,
  evidence_urls text[] NOT NULL DEFAULT '{}',
  reported_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  employee_explanation text,
  status public.violation_status NOT NULL DEFAULT 'pending',
  approved_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  approved_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_vrec_employee ON public.violation_records(employee_id);
CREATE INDEX idx_vrec_store_status ON public.violation_records(store_id, status);
CREATE INDEX idx_vrec_rule ON public.violation_records(violation_rule_id);
CREATE INDEX idx_vrec_reported_by ON public.violation_records(reported_by);
CREATE INDEX idx_vrec_approved_by ON public.violation_records(approved_by);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.violation_records TO authenticated;
GRANT ALL ON public.violation_records TO service_role;
ALTER TABLE public.violation_records ENABLE ROW LEVEL SECURITY;

-- audit_logs
CREATE TABLE public.audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_id uuid,
  action text NOT NULL,
  table_name text NOT NULL,
  record_id uuid,
  old_data jsonb,
  new_data jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_audit_table_record ON public.audit_logs(table_name, record_id);
CREATE INDEX idx_audit_created ON public.audit_logs(created_at DESC);
GRANT SELECT ON public.audit_logs TO authenticated;
GRANT ALL ON public.audit_logs TO service_role;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

-- violation guard trigger
CREATE OR REPLACE FUNCTION public.guard_violation_record() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid uuid := auth.uid(); is_mgr boolean;
BEGIN
  IF uid IS NULL THEN  -- service role / admin context
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF; RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    IF NOT EXISTS (SELECT 1 FROM employees e WHERE e.id = NEW.employee_id AND e.store_id = NEW.store_id) THEN
      RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này';
    END IF;
    NEW.status := 'pending'; NEW.approved_by := NULL; NEW.approved_at := NULL;
    NEW.reported_by := uid; NEW.employee_explanation := NULL;
    RETURN NEW;
  END IF;
  IF TG_OP = 'DELETE' THEN
    IF OLD.status = 'approved' THEN RAISE EXCEPTION 'Không thể xóa biên bản đã duyệt'; END IF;
    RETURN OLD;
  END IF;
  -- UPDATE
  is_mgr := has_store_role(uid, OLD.store_id, ARRAY['manager']::app_role[]);
  IF NOT is_mgr THEN
    -- employee writing own explanation on pending record
    IF OLD.status <> 'pending' OR NOT EXISTS (SELECT 1 FROM employees e WHERE e.id = OLD.employee_id AND e.user_id = uid) THEN
      RAISE EXCEPTION 'Không có quyền sửa biên bản này';
    END IF;
    IF (to_jsonb(NEW) - 'employee_explanation' - 'updated_at') <> (to_jsonb(OLD) - 'employee_explanation' - 'updated_at') THEN
      RAISE EXCEPTION 'Nhân viên chỉ được gửi giải trình';
    END IF;
    NEW.updated_at := now(); RETURN NEW;
  END IF;
  IF OLD.status = 'approved' AND NOT has_role(uid,'owner') THEN
    RAISE EXCEPTION 'Biên bản đã duyệt chỉ chủ thương hiệu được điều chỉnh';
  END IF;
  IF NEW.store_id <> OLD.store_id OR NEW.employee_id <> OLD.employee_id OR NEW.reported_by IS DISTINCT FROM OLD.reported_by THEN
    RAISE EXCEPTION 'Không được đổi nhân viên, cửa hàng hoặc người lập';
  END IF;
  IF NEW.status = 'approved' AND OLD.status <> 'approved' THEN
    NEW.approved_by := uid; NEW.approved_at := now();
  ELSIF NEW.status <> 'approved' THEN
    NEW.approved_by := NULL; NEW.approved_at := NULL;
  ELSE
    NEW.approved_by := OLD.approved_by; NEW.approved_at := OLD.approved_at;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END $$;
CREATE TRIGGER trg_guard_violation BEFORE INSERT OR UPDATE OR DELETE ON public.violation_records
FOR EACH ROW EXECUTE FUNCTION public.guard_violation_record();

-- audit trigger
CREATE OR REPLACE FUNCTION public.write_audit_log() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  INSERT INTO audit_logs(actor_id, action, table_name, record_id, old_data, new_data)
  VALUES (auth.uid(), TG_OP, TG_TABLE_NAME,
          COALESCE((CASE WHEN TG_OP='DELETE' THEN to_jsonb(OLD) ELSE to_jsonb(NEW) END)->>'id','')::uuid,
          CASE WHEN TG_OP IN ('UPDATE','DELETE') THEN to_jsonb(OLD) END,
          CASE WHEN TG_OP IN ('INSERT','UPDATE') THEN to_jsonb(NEW) END);
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['stores','profiles','user_roles','user_store_access','employees','violation_rules','violation_records'] LOOP
    EXECUTE format('CREATE TRIGGER trg_audit_%1$s AFTER INSERT OR UPDATE OR DELETE ON public.%1$I FOR EACH ROW EXECUTE FUNCTION public.write_audit_log()', t);
  END LOOP;
END $$;

-- profile on signup
CREATE OR REPLACE FUNCTION public.handle_new_user() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  INSERT INTO public.profiles(id, full_name) VALUES (NEW.id, NEW.raw_user_meta_data->>'full_name')
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END $$;
CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- prevent non-owners changing their own is_active
CREATE OR REPLACE FUNCTION public.guard_profile() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT has_role(auth.uid(),'owner') AND NEW.is_active IS DISTINCT FROM OLD.is_active THEN
    RAISE EXCEPTION 'Không có quyền đổi trạng thái tài khoản';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_guard_profile BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.guard_profile();

-- POLICIES (all to authenticated)
CREATE POLICY stores_select ON public.stores FOR SELECT TO authenticated USING (public.has_store_access(auth.uid(), id));
CREATE POLICY stores_owner_all ON public.stores FOR ALL TO authenticated USING (public.has_role(auth.uid(),'owner')) WITH CHECK (public.has_role(auth.uid(),'owner'));

CREATE POLICY profiles_select ON public.profiles FOR SELECT TO authenticated USING (id = auth.uid() OR public.has_role(auth.uid(),'owner'));
CREATE POLICY profiles_update ON public.profiles FOR UPDATE TO authenticated USING (id = auth.uid() OR public.has_role(auth.uid(),'owner')) WITH CHECK (id = auth.uid() OR public.has_role(auth.uid(),'owner'));

CREATE POLICY roles_select ON public.user_roles FOR SELECT TO authenticated USING (user_id = auth.uid() OR public.has_role(auth.uid(),'owner'));
CREATE POLICY roles_owner_all ON public.user_roles FOR ALL TO authenticated USING (public.has_role(auth.uid(),'owner')) WITH CHECK (public.has_role(auth.uid(),'owner'));

CREATE POLICY usa_select ON public.user_store_access FOR SELECT TO authenticated USING (user_id = auth.uid() OR public.has_role(auth.uid(),'owner'));
CREATE POLICY usa_owner_all ON public.user_store_access FOR ALL TO authenticated USING (public.has_role(auth.uid(),'owner')) WITH CHECK (public.has_role(auth.uid(),'owner'));

CREATE POLICY emp_select ON public.employees FOR SELECT TO authenticated USING (
  user_id = auth.uid() OR public.has_store_role(auth.uid(), store_id, ARRAY['partner','manager','shift_leader']::public.app_role[]));
CREATE POLICY emp_insert ON public.employees FOR INSERT TO authenticated WITH CHECK (public.has_store_role(auth.uid(), store_id, ARRAY['manager']::public.app_role[]));
CREATE POLICY emp_update ON public.employees FOR UPDATE TO authenticated USING (public.has_store_role(auth.uid(), store_id, ARRAY['manager']::public.app_role[])) WITH CHECK (public.has_store_role(auth.uid(), store_id, ARRAY['manager']::public.app_role[]));
CREATE POLICY emp_delete ON public.employees FOR DELETE TO authenticated USING (public.has_role(auth.uid(),'owner'));

CREATE POLICY vrules_select ON public.violation_rules FOR SELECT TO authenticated USING (true);
CREATE POLICY vrules_owner_all ON public.violation_rules FOR ALL TO authenticated USING (public.has_role(auth.uid(),'owner')) WITH CHECK (public.has_role(auth.uid(),'owner'));

CREATE POLICY vrec_select ON public.violation_records FOR SELECT TO authenticated USING (
  public.has_store_role(auth.uid(), store_id, ARRAY['partner','manager','shift_leader']::public.app_role[])
  OR EXISTS (SELECT 1 FROM public.employees e WHERE e.id = employee_id AND e.user_id = auth.uid()));
CREATE POLICY vrec_insert ON public.violation_records FOR INSERT TO authenticated WITH CHECK (
  public.has_store_role(auth.uid(), store_id, ARRAY['manager','shift_leader']::public.app_role[]));
CREATE POLICY vrec_update ON public.violation_records FOR UPDATE TO authenticated USING (
  public.has_store_role(auth.uid(), store_id, ARRAY['manager']::public.app_role[])
  OR EXISTS (SELECT 1 FROM public.employees e WHERE e.id = employee_id AND e.user_id = auth.uid()))
  WITH CHECK (
  public.has_store_role(auth.uid(), store_id, ARRAY['manager']::public.app_role[])
  OR EXISTS (SELECT 1 FROM public.employees e WHERE e.id = employee_id AND e.user_id = auth.uid()));
CREATE POLICY vrec_delete ON public.violation_records FOR DELETE TO authenticated USING (
  public.has_store_role(auth.uid(), store_id, ARRAY['manager']::public.app_role[]));

CREATE POLICY audit_owner_select ON public.audit_logs FOR SELECT TO authenticated USING (public.has_role(auth.uid(),'owner'));

-- lock down helper functions
REVOKE EXECUTE ON FUNCTION public.has_role(uuid, public.app_role) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.has_role(uuid, public.app_role) TO authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public.has_store_access(uuid, uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.has_store_access(uuid, uuid) TO authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public.has_store_role(uuid, uuid, public.app_role[]) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.has_store_role(uuid, uuid, public.app_role[]) TO authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public.write_audit_log(), public.guard_violation_record(), public.handle_new_user(), public.guard_profile() FROM public, anon, authenticated;

-- seed stores
INSERT INTO public.stores(store_code, store_name) VALUES ('TP001','Thái Phiên'), ('CL001','Cát Linh');