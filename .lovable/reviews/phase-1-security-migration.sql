-- BREWSIP — ĐỢT 1: BẢO MẬT NHÂN SỰ VÀ PHÂN QUYỀN
-- BẢN NHÁP ĐỂ XEM XÉT. CHƯA ĐƯỢC CHẠY TRÊN SUPABASE.
-- Phạm vi: tách lương, role theo cửa hàng, khóa tài khoản không hoạt động.
-- Không thay đổi quy trình duyệt/xóa biên bản vi phạm ngoài việc cập nhật helper.
-- Không tạo tài khoản, không cấp Owner, không tạo dữ liệu nhân sự.

BEGIN;

-- ============================================================================
-- 1. KIỂM TRA ĐIỀU KIỆN ĐẦU VÀO VÀ TẠO SNAPSHOT TẠM
-- ============================================================================

-- Khóa dữ liệu trong thời gian chuyển đổi; tránh thay đổi giữa snapshot/đối chiếu.
LOCK TABLE public.stores, public.profiles, public.user_roles,
  public.user_store_access, public.employees, public.violation_rules,
  public.violation_records, public.audit_logs IN ACCESS EXCLUSIVE MODE;

CREATE SCHEMA private;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA private REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

-- Không được tiếp tục nếu private có trong cấu hình expose đọc được từ Postgres.
-- Giá trị NULL KHÔNG xác nhận cấu hình dashboard; phải kiểm tra API Settings riêng.
DO $$ BEGIN
  IF 'private' = ANY(string_to_array(replace(
    coalesce(current_setting('pgrst.db_schemas', true), ''), ' ', ''), ',')) THEN
    RAISE EXCEPTION 'Schema private đang được expose qua Data API';
  END IF;
END $$;

-- PREFLIGHT POLICY: chỉ chạy khi tập policy khớp đúng 19 policy đã audit.
-- Policy lạ (permissive) có thể cấp quyền rộng hơn policy mới, nên dừng thay vì bỏ sót.
DO $$ BEGIN
  IF EXISTS (
    (SELECT tablename||'.'||policyname FROM pg_catalog.pg_policies
      WHERE schemaname='public' AND tablename IN ('stores','profiles','user_roles','user_store_access','employees','violation_rules','violation_records','audit_logs','employee_compensation')
     EXCEPT SELECT unnest(ARRAY['stores.stores_select','stores.stores_owner_all',
      'profiles.profiles_select','profiles.profiles_update','user_roles.roles_select',
      'user_roles.roles_owner_all','user_store_access.usa_select','user_store_access.usa_owner_all',
      'employees.emp_select','employees.emp_insert','employees.emp_update','employees.emp_delete',
      'violation_rules.vrules_select','violation_rules.vrules_owner_all',
      'violation_records.vrec_select','violation_records.vrec_insert','violation_records.vrec_update',
      'violation_records.vrec_delete','audit_logs.audit_owner_select']))
    UNION ALL
    (SELECT unnest(ARRAY['stores.stores_select','stores.stores_owner_all',
      'profiles.profiles_select','profiles.profiles_update','user_roles.roles_select',
      'user_roles.roles_owner_all','user_store_access.usa_select','user_store_access.usa_owner_all',
      'employees.emp_select','employees.emp_insert','employees.emp_update','employees.emp_delete',
      'violation_rules.vrules_select','violation_rules.vrules_owner_all',
      'violation_records.vrec_select','violation_records.vrec_insert','violation_records.vrec_update',
      'violation_records.vrec_delete','audit_logs.audit_owner_select'])
     EXCEPT SELECT tablename||'.'||policyname FROM pg_catalog.pg_policies
      WHERE schemaname='public' AND tablename IN ('stores','profiles','user_roles','user_store_access','employees','violation_rules','violation_records','audit_logs'))
  ) THEN RAISE EXCEPTION 'Tập policy hiện tại khác danh sách đã audit; rà soát lại trước khi chạy'; END IF;
  IF to_regclass('public.employee_compensation') IS NOT NULL THEN
    RAISE EXCEPTION 'employee_compensation đã tồn tại; không chạy lại Đợt 1';
  END IF;
END $$;

-- PREFLIGHT AUTH: chỉ một trigger app trên auth.users và handle_new_user khớp bản đã audit
-- (md5 của prosrc lấy từ database ngày 09/12/2026). Khác thì dừng, không ghi đè.
DO $$ BEGIN
  IF (SELECT array_agg(t.tgname::text ORDER BY t.tgname) FROM pg_catalog.pg_trigger t
      WHERE t.tgrelid='auth.users'::regclass AND NOT t.tgisinternal) IS DISTINCT FROM ARRAY['on_auth_user_created']
  OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger t JOIN pg_catalog.pg_proc p ON p.oid=t.tgfoid
      WHERE t.tgrelid='auth.users'::regclass AND t.tgname='on_auth_user_created'
        AND p.oid='public.handle_new_user()'::regprocedure)
  OR (SELECT md5(prosrc) FROM pg_catalog.pg_proc WHERE oid='public.handle_new_user()'::regprocedure)
      <> 'd3e5d78820104ec7b2749592ce72d8be'
  THEN RAISE EXCEPTION 'Luồng Auth tạo profile khác bản đã audit; dừng để rà soát'; END IF;
END $$;

-- Snapshot bền vững: không ON COMMIT DROP, không cấp quyền client/service_role.
-- Không có FK để giữ bản sao kể cả khi bản ghi nguồn bị xóa sau này.
CREATE TABLE private.phase1_store_snapshot AS TABLE public.stores;
CREATE TABLE private.phase1_compensation_snapshot AS
SELECT id AS employee_id, base_salary, hourly_rate FROM public.employees;
CREATE TABLE private.phase1_roles_snapshot AS TABLE public.user_roles;
CREATE TABLE private.phase1_access_snapshot AS TABLE public.user_store_access;
CREATE TABLE private.phase1_function_snapshot AS
SELECT p.oid::regprocedure::text AS signature, pg_get_functiondef(p.oid) AS definition,
       p.proacl::text AS original_acl
FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public' AND p.prokind = 'f';
CREATE TABLE private.phase1_policy_snapshot AS
SELECT * FROM pg_catalog.pg_policies WHERE schemaname = 'public'
  AND tablename IN ('stores','profiles','user_roles','user_store_access','employees','violation_rules','violation_records','audit_logs');
REVOKE ALL ON ALL TABLES IN SCHEMA private FROM PUBLIC, anon, authenticated, service_role;

-- MAPPING BẮT BUỘC: điền từng user_id + store_id từ quyết định được duyệt.
-- Không tự suy luận từ global role. Không có dữ liệu giả hoặc gán Owner.
CREATE TEMP TABLE brewsip_role_mapping (
  user_id uuid NOT NULL, store_id uuid NOT NULL,
  role public.app_role NOT NULL CHECK (role IN ('partner','manager','shift_leader','staff')),
  can_view_compensation boolean NOT NULL DEFAULT false,
  PRIMARY KEY (user_id, store_id),
  CHECK (NOT can_view_compensation OR role = 'manager')
) ON COMMIT DROP;
-- Điền INSERT với mapping THẬT đã được Owner xác nhận trước khi chạy.
-- Nếu hệ thống không có role/quyền cũ, mapping rỗng là hợp lệ.
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.user_store_access a LEFT JOIN brewsip_role_mapping m
    ON m.user_id=a.user_id AND m.store_id=a.store_id WHERE m.user_id IS NULL)
  OR EXISTS (SELECT 1 FROM brewsip_role_mapping m LEFT JOIN public.user_store_access a
    ON m.user_id=a.user_id AND m.store_id=a.store_id WHERE a.user_id IS NULL)
  THEN RAISE EXCEPTION 'Mapping phải khớp đầy đủ từng user_id + store_id hiện có'; END IF;
  IF EXISTS (SELECT 1 FROM public.user_roles r WHERE r.role <> 'owner'
    AND NOT EXISTS (SELECT 1 FROM brewsip_role_mapping m WHERE m.user_id=r.user_id))
  THEN RAISE EXCEPTION 'Role cũ chưa có mapping cửa hàng được duyệt; không xóa role'; END IF;
END $$;

CREATE TABLE private.phase1_mapping_snapshot AS TABLE brewsip_role_mapping;
REVOKE ALL ON private.phase1_mapping_snapshot FROM PUBLIC, anon, authenticated, service_role;

ALTER TABLE public.user_store_access
  ADD COLUMN role public.app_role,
  ADD COLUMN can_view_compensation boolean NOT NULL DEFAULT false;
UPDATE public.user_store_access a SET role=m.role, can_view_compensation=m.can_view_compensation
FROM brewsip_role_mapping m WHERE a.user_id=m.user_id AND a.store_id=m.store_id;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.user_store_access a LEFT JOIN brewsip_role_mapping m
    ON a.user_id=m.user_id AND a.store_id=m.store_id
    WHERE a.role IS DISTINCT FROM m.role OR a.can_view_compensation IS DISTINCT FROM m.can_view_compensation)
  THEN RAISE EXCEPTION 'Mapping sau sao chép không khớp'; END IF;
END $$;
ALTER TABLE public.user_store_access
  ALTER COLUMN role SET NOT NULL,
  ADD CONSTRAINT user_store_access_role_check CHECK (role IN ('partner','manager','shift_leader','staff')),
  ADD CONSTRAINT usa_compensation_manager_only CHECK (NOT can_view_compensation OR role='manager');
CREATE INDEX idx_usa_store_role ON public.user_store_access(store_id, role);
-- Snapshot và mapping đã xác minh trước khi loại role global không phải Owner.
DELETE FROM public.user_roles WHERE role <> 'owner';
ALTER TABLE public.user_roles ADD CONSTRAINT user_roles_owner_only CHECK (role='owner');

-- ============================================================================
-- 3. TÁCH DỮ LIỆU LƯƠNG, KHÔNG BỎ CỘT CŨ TRƯỚC KHI ĐỐI CHIẾU
-- ============================================================================

CREATE OR REPLACE FUNCTION public.write_audit_log()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  payload jsonb;
  target_record_id uuid;
BEGIN
  payload := CASE WHEN TG_OP = 'DELETE' THEN to_jsonb(OLD) ELSE to_jsonb(NEW) END;
  target_record_id := COALESCE(
    NULLIF(payload ->> 'id', '')::uuid,
    NULLIF(payload ->> 'employee_id', '')::uuid
  );

  INSERT INTO public.audit_logs(
    actor_id, action, table_name, record_id, old_data, new_data
  ) VALUES (
    auth.uid(), TG_OP, TG_TABLE_NAME, target_record_id,
    CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) END,
    CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) END
  );

  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END $$;


CREATE TABLE public.employee_compensation (
  employee_id uuid PRIMARY KEY
    REFERENCES public.employees(id) ON DELETE RESTRICT,
  base_salary numeric(12,0) CHECK (base_salary >= 0),
  hourly_rate numeric(12,0) CHECK (hourly_rate >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Default privileges thực tế của postgres trong public cấp anon/authenticated = Dxtm
-- (TRUNCATE, REFERENCES, TRIGGER, MAINTAIN) cho bảng mới: phải REVOKE ALL trước.
REVOKE ALL PRIVILEGES ON public.employee_compensation FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.employee_compensation TO authenticated;
GRANT ALL ON public.employee_compensation TO service_role;
DO $$ BEGIN
  IF has_table_privilege('anon','public.employee_compensation',
       'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
  OR has_table_privilege('authenticated','public.employee_compensation','DELETE,TRUNCATE,REFERENCES,TRIGGER')
  OR NOT has_table_privilege('authenticated','public.employee_compensation','SELECT')
  OR NOT has_table_privilege('authenticated','public.employee_compensation','INSERT')
  OR NOT has_table_privilege('authenticated','public.employee_compensation','UPDATE')
  OR EXISTS (SELECT 1 FROM pg_catalog.pg_attribute a WHERE a.attrelid='public.employee_compensation'::regclass
      AND a.attnum>0 AND a.attacl IS NOT NULL)
  THEN RAISE EXCEPTION 'ACL employee_compensation không đúng thiết kế'; END IF;
END $$;
ALTER TABLE public.employee_compensation ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER trg_audit_employee_compensation
AFTER INSERT OR UPDATE OR DELETE ON public.employee_compensation
FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();



INSERT INTO public.employee_compensation(employee_id, base_salary, hourly_rate)
SELECT employee_id, base_salary, hourly_rate
FROM private.phase1_compensation_snapshot;

DO $$
BEGIN
  IF (SELECT count(*) FROM private.phase1_compensation_snapshot)
     <> (SELECT count(*) FROM public.employee_compensation) THEN
    RAISE EXCEPTION 'Số dòng lương sau chuyển không khớp; migration sẽ hoàn tác.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM private.phase1_compensation_snapshot source
    LEFT JOIN public.employee_compensation target
      ON target.employee_id = source.employee_id
    WHERE target.employee_id IS NULL
       OR target.base_salary IS DISTINCT FROM source.base_salary
       OR target.hourly_rate IS DISTINCT FROM source.hourly_rate
  ) THEN
    RAISE EXCEPTION 'Dữ liệu lương sau chuyển không khớp; migration sẽ hoàn tác.';
  END IF;
END $$;

ALTER TABLE public.employees
  DROP COLUMN base_salary,
  DROP COLUMN hourly_rate;

CREATE TRIGGER trg_comp_updated
BEFORE UPDATE ON public.employee_compensation
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- ============================================================================
-- 4. HELPER PRIVATE: ACTIVE ACCOUNT + OWNER GLOBAL + ROLE THEO CỬA HÀNG
-- Schema private PHẢI được xác minh không expose trong API Settings trước khi chạy. RLS vẫn cần EXECUTE cho
-- authenticated; không revoke quyền này vì sẽ làm policy lỗi.
-- ============================================================================

CREATE FUNCTION private.is_active_user()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid() AND is_active = true
  );
$$;

CREATE FUNCTION private.is_owner()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.is_active_user()
     AND EXISTS (
       SELECT 1 FROM public.user_roles
       WHERE user_id = auth.uid() AND role = 'owner'
     );
$$;

CREATE FUNCTION private.has_store_access(_store_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.is_owner()
     OR (
       private.is_active_user()
       AND EXISTS (
         SELECT 1 FROM public.user_store_access
         WHERE user_id = auth.uid() AND store_id = _store_id
       )
     );
$$;

CREATE FUNCTION private.has_store_role(
  _store_id uuid,
  _roles public.app_role[]
)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.is_owner()
     OR (
       private.is_active_user()
       AND EXISTS (
         SELECT 1 FROM public.user_store_access
         WHERE user_id = auth.uid()
           AND store_id = _store_id
           AND role = ANY(_roles)
       )
     );
$$;

CREATE FUNCTION private.has_any_access()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.is_owner()
     OR (
       private.is_active_user()
       AND EXISTS (
         SELECT 1 FROM public.user_store_access WHERE user_id = auth.uid()
       )
     );
$$;

CREATE FUNCTION private.is_own_employee(_employee_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.is_active_user()
     AND EXISTS (
       SELECT 1 FROM public.employees
       WHERE id = _employee_id AND user_id = auth.uid()
     );
$$;

CREATE FUNCTION private.can_view_compensation(_employee_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.is_owner()
     OR (
       private.is_active_user()
       AND EXISTS (
         SELECT 1
         FROM public.employees e
         JOIN public.user_store_access usa ON usa.store_id = e.store_id
         WHERE e.id = _employee_id
           AND usa.user_id = auth.uid()
           AND usa.role = 'manager'
           AND usa.can_view_compensation = true
       )
     );
$$;

REVOKE ALL ON FUNCTION private.is_active_user() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.is_owner() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.has_store_access(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.has_store_role(uuid, public.app_role[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.has_any_access() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.is_own_employee(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.can_view_compensation(uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION private.is_active_user() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.is_owner() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.has_store_access(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.has_store_role(uuid, public.app_role[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.has_any_access() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.is_own_employee(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.can_view_compensation(uuid) TO authenticated, service_role;

-- ============================================================================
-- 5. CẬP NHẬT TRIGGER CÓ DÙNG HELPER CŨ VÀ AUDIT CHO BẢNG LƯƠNG
-- ============================================================================

-- employee_compensation dùng employee_id làm khóa chính; audit phải lấy được
-- record_id từ employee_id thay vì cố cast chuỗi rỗng thành uuid.
-- Kiểm tra uid thật, không tin current_user bên trong SECURITY DEFINER.
-- service_role không có uid là đường backend đặc quyền; backend phải tự xác thực
-- và phân quyền caller trước khi dùng nó. Không coi uid NULL tự động là admin.
-- Đường Auth backend riêng: GoTrue kết nối bằng session_user supabase_auth_admin,
-- không có JWT nên auth.uid()/auth.role() NULL. Client qua Data API luôn có
-- session_user=authenticator và không đổi được session_user, nên không giả danh được.
-- Chỉ cho đúng thao tác vòng đời tài khoản: tạo profile, xóa dây chuyền khi xóa user.
CREATE FUNCTION private.is_auth_lifecycle(_table text, _op text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT auth.uid() IS NULL AND session_user = 'supabase_auth_admin'
    AND ((_table='profiles' AND _op IN ('INSERT','DELETE'))
      OR (_table IN ('user_roles','user_store_access') AND _op='DELETE')
      OR (_table='employees' AND _op='UPDATE')); -- FK ON DELETE SET NULL user_id
$$;
REVOKE ALL ON FUNCTION private.is_auth_lifecycle(text,text) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION private.assert_active_writer(_table text DEFAULT NULL, _op text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF private.is_auth_lifecycle(_table, _op) THEN
    RETURN;
  ELSIF auth.uid() IS NOT NULL THEN
    IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản bị khóa'; END IF;
  ELSIF auth.role() = 'service_role' THEN
    RETURN;
  ELSIF auth.role() IS NULL AND session_user IN ('postgres','supabase_admin') THEN
    RETURN; -- migration/DB admin trực tiếp, không phải authenticated client
  ELSE
    RAISE EXCEPTION 'Không có người dùng hoặc backend hợp lệ';
  END IF;
END $$;
REVOKE ALL ON FUNCTION private.assert_active_writer(text,text) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION private.guard_business_write() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.guard_business_write() FROM PUBLIC, anon, authenticated;
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['stores','profiles','user_roles','user_store_access',
    'employees','employee_compensation','violation_rules','violation_records'] LOOP
    EXECUTE format('CREATE TRIGGER trg_phase1_active_writer BEFORE INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION private.guard_business_write()',t);
  END LOOP;
END $$;

CREATE FUNCTION private.guard_employee_identity() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF private.is_auth_lifecycle('employees', TG_OP) THEN
    IF NEW.user_id IS NOT NULL
       OR (to_jsonb(NEW) - 'user_id' - 'updated_at') <> (to_jsonb(OLD) - 'user_id' - 'updated_at') THEN
      RAISE EXCEPTION 'Auth backend chỉ được gỡ liên kết login khi xóa tài khoản';
    END IF;
    RETURN NEW;
  END IF;
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  IF auth.uid() IS NOT NULL AND NOT private.is_owner() THEN
    IF TG_OP='INSERT' AND NEW.user_id IS NOT NULL THEN
      RAISE EXCEPTION 'Chỉ Owner được liên kết tài khoản nhân viên';
    ELSIF TG_OP='UPDATE' AND (NEW.user_id IS DISTINCT FROM OLD.user_id
      OR NEW.store_id IS DISTINCT FROM OLD.store_id) THEN
      RAISE EXCEPTION 'Chỉ Owner được đổi liên kết tài khoản hoặc cửa hàng';
    END IF;
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.guard_employee_identity() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER trg_phase1_employee_identity BEFORE INSERT OR UPDATE ON public.employees
FOR EACH ROW EXECUTE FUNCTION private.guard_employee_identity();

-- RLS usa_owner_all là đường cấp/thu hồi cờ duy nhất của authenticated.
CREATE FUNCTION private.guard_store_permission() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  IF auth.uid() IS NOT NULL AND NOT private.is_owner() THEN
    RAISE EXCEPTION 'Chỉ Owner được cấp hoặc thu hồi quyền cửa hàng/lương';
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.guard_store_permission() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER trg_phase1_store_permission BEFORE INSERT OR UPDATE OR DELETE ON public.user_store_access
FOR EACH ROW EXECUTE FUNCTION private.guard_store_permission();

-- Danh sách vận hành: không phone, user_id, start_date, employment_type hay lương.
CREATE FUNCTION public.list_store_employees(_store_id uuid)
RETURNS TABLE (id uuid, employee_code text, full_name text, "position" text,
              status public.employee_status, store_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT e.id, e.employee_code, e.full_name, e.position, e.status, e.store_id
  FROM public.employees e WHERE e.store_id=_store_id
    AND auth.uid() IS NOT NULL
    AND private.has_store_role(_store_id, ARRAY['manager','shift_leader']::public.app_role[]);
$$;
REVOKE ALL ON FUNCTION public.list_store_employees(uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.list_store_employees(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.guard_profile()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  IF auth.uid() IS NOT NULL
     AND NOT private.is_owner()
     AND NEW.is_active IS DISTINCT FROM OLD.is_active THEN
    RAISE EXCEPTION 'Không có quyền đổi trạng thái tài khoản';
  END IF;
  RETURN NEW;
END $$;

-- Giữ nguyên quy tắc biên bản hiện tại; chỉ đổi sang role theo cửa hàng và
-- bắt buộc tài khoản active khi quản lý/sửa giải trình.
CREATE OR REPLACE FUNCTION public.guard_violation_record()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  uid uuid := auth.uid();
  is_mgr boolean;
BEGIN
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  IF uid IS NULL THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.employees e
      WHERE e.id = NEW.employee_id AND e.store_id = NEW.store_id
    ) THEN
      RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này';
    END IF;
    NEW.status := 'pending';
    NEW.approved_by := NULL;
    NEW.approved_at := NULL;
    NEW.reported_by := uid;
    NEW.employee_explanation := NULL;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF OLD.status = 'approved' THEN
      RAISE EXCEPTION 'Không thể xóa biên bản đã duyệt';
    END IF;
    RETURN OLD;
  END IF;

  is_mgr := private.has_store_role(OLD.store_id, ARRAY['manager']::public.app_role[]
  );

  IF NOT is_mgr THEN
    IF OLD.status <> 'pending'
       OR NOT private.is_own_employee(OLD.employee_id) THEN
      RAISE EXCEPTION 'Không có quyền sửa biên bản này';
    END IF;
    IF (to_jsonb(NEW) - 'employee_explanation' - 'updated_at')
       <> (to_jsonb(OLD) - 'employee_explanation' - 'updated_at') THEN
      RAISE EXCEPTION 'Nhân viên chỉ được gửi giải trình';
    END IF;
    NEW.updated_at := now();
    RETURN NEW;
  END IF;

  IF OLD.status = 'approved' AND NOT private.is_owner() THEN
    RAISE EXCEPTION 'Biên bản đã duyệt chỉ chủ thương hiệu được điều chỉnh';
  END IF;
  IF NEW.store_id <> OLD.store_id
     OR NEW.employee_id <> OLD.employee_id
     OR NEW.reported_by IS DISTINCT FROM OLD.reported_by THEN
    RAISE EXCEPTION 'Không được đổi nhân viên, cửa hàng hoặc người lập';
  END IF;
  IF NEW.status = 'approved' AND OLD.status <> 'approved' THEN
    NEW.approved_by := uid;
    NEW.approved_at := now();
  ELSIF NEW.status <> 'approved' THEN
    NEW.approved_by := NULL;
    NEW.approved_at := NULL;
  ELSE
    NEW.approved_by := OLD.approved_by;
    NEW.approved_at := OLD.approved_at;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END $$;

-- ============================================================================
-- 6. THAY TOÀN BỘ POLICY PHỤ THUỘC HELPER CŨ
-- ============================================================================

DROP POLICY stores_select ON public.stores;
DROP POLICY stores_owner_all ON public.stores;
DROP POLICY profiles_select ON public.profiles;
DROP POLICY profiles_update ON public.profiles;
DROP POLICY roles_select ON public.user_roles;
DROP POLICY roles_owner_all ON public.user_roles;
DROP POLICY usa_select ON public.user_store_access;
DROP POLICY usa_owner_all ON public.user_store_access;
DROP POLICY emp_select ON public.employees;
DROP POLICY emp_insert ON public.employees;
DROP POLICY emp_update ON public.employees;
DROP POLICY emp_delete ON public.employees;
DROP POLICY vrules_select ON public.violation_rules;
DROP POLICY vrules_owner_all ON public.violation_rules;
DROP POLICY vrec_select ON public.violation_records;
DROP POLICY vrec_insert ON public.violation_records;
DROP POLICY vrec_update ON public.violation_records;
DROP POLICY vrec_delete ON public.violation_records;
DROP POLICY audit_owner_select ON public.audit_logs;

DROP FUNCTION public.has_store_role(uuid, uuid, public.app_role[]);
DROP FUNCTION public.has_store_access(uuid, uuid);
DROP FUNCTION public.has_role(uuid, public.app_role);

-- Stores: Owner toàn quyền; người dùng active chỉ thấy cửa hàng được gán.
CREATE POLICY stores_select ON public.stores
FOR SELECT TO authenticated
USING (private.has_store_access(id));

CREATE POLICY stores_owner_all ON public.stores
FOR ALL TO authenticated
USING (private.is_owner())
WITH CHECK (private.is_owner());

-- Profiles: tài khoản bị khóa không đọc/sửa hồ sơ nghiệp vụ, kể cả của mình.
CREATE POLICY profiles_select ON public.profiles
FOR SELECT TO authenticated
USING (
  (id = auth.uid() AND private.is_active_user())
  OR private.is_owner()
);

CREATE POLICY profiles_update ON public.profiles
FOR UPDATE TO authenticated
USING (
  (id = auth.uid() AND private.is_active_user())
  OR private.is_owner()
)
WITH CHECK (
  (id = auth.uid() AND private.is_active_user())
  OR private.is_owner()
);

-- Global roles: chỉ còn Owner; không cho tự cấp quyền.
CREATE POLICY roles_select ON public.user_roles
FOR SELECT TO authenticated
USING (
  (user_id = auth.uid() AND private.is_active_user())
  OR private.is_owner()
);

CREATE POLICY roles_owner_all ON public.user_roles
FOR ALL TO authenticated
USING (private.is_owner())
WITH CHECK (private.is_owner());

-- Quyền theo cửa hàng: người dùng active đọc quyền của mình; Owner quản lý.
CREATE POLICY usa_select ON public.user_store_access
FOR SELECT TO authenticated
USING (
  (user_id = auth.uid() AND private.is_active_user())
  OR private.is_owner()
);

CREATE POLICY usa_owner_all ON public.user_store_access
FOR ALL TO authenticated
USING (private.is_owner())
WITH CHECK (private.is_owner());

-- Employees: Staff đọc bản thân; Partner/Manager theo store; Shift Leader dùng RPC tối thiểu.
CREATE POLICY emp_select ON public.employees
FOR SELECT TO authenticated
USING (
  private.is_own_employee(id)
  OR private.has_store_role(store_id,
    ARRAY['partner', 'manager']::public.app_role[]
  )
);

CREATE POLICY emp_insert ON public.employees
FOR INSERT TO authenticated
WITH CHECK (
  private.has_store_role(store_id, ARRAY['manager']::public.app_role[]
  )
);

CREATE POLICY emp_update ON public.employees
FOR UPDATE TO authenticated
USING (
  private.has_store_role(store_id, ARRAY['manager']::public.app_role[]
  )
)
WITH CHECK (
  private.has_store_role(store_id, ARRAY['manager']::public.app_role[]
  )
);

CREATE POLICY emp_delete ON public.employees
FOR DELETE TO authenticated
USING (private.is_owner());

-- Compensation: Owner active ghi; Manager được cấp cờ chỉ đọc đúng store.
-- Staff, Partner, Shift Leader không có đường đọc lương (kể cả lương bản thân).
CREATE POLICY comp_select ON public.employee_compensation
FOR SELECT TO authenticated
USING (private.can_view_compensation(employee_id));

CREATE POLICY comp_insert ON public.employee_compensation
FOR INSERT TO authenticated
WITH CHECK (private.is_owner());

CREATE POLICY comp_update ON public.employee_compensation
FOR UPDATE TO authenticated
USING (private.is_owner())
WITH CHECK (private.is_owner());

-- Không có policy DELETE cho compensation; authenticated cũng không có grant DELETE.

-- Violation rules: chỉ tài khoản active có Owner hoặc quyền tại một cửa hàng.
CREATE POLICY vrules_select ON public.violation_rules
FOR SELECT TO authenticated
USING (private.has_any_access());

CREATE POLICY vrules_owner_all ON public.violation_rules
FOR ALL TO authenticated
USING (private.is_owner())
WITH CHECK (private.is_owner());

-- Violation records: giữ phạm vi cũ nhưng role lấy từ đúng cửa hàng.
CREATE POLICY vrec_select ON public.violation_records
FOR SELECT TO authenticated
USING (
  private.has_store_role(store_id,
    ARRAY['partner', 'manager', 'shift_leader']::public.app_role[]
  )
  OR private.is_own_employee(employee_id)
);

CREATE POLICY vrec_insert ON public.violation_records
FOR INSERT TO authenticated
WITH CHECK (
  private.has_store_role(store_id,
    ARRAY['manager', 'shift_leader']::public.app_role[]
  )
);

CREATE POLICY vrec_update ON public.violation_records
FOR UPDATE TO authenticated
USING (
  private.has_store_role(store_id, ARRAY['manager']::public.app_role[]
  )
  OR private.is_own_employee(employee_id)
)
WITH CHECK (
  private.has_store_role(store_id, ARRAY['manager']::public.app_role[]
  )
  OR private.is_own_employee(employee_id)
);

CREATE POLICY vrec_delete ON public.violation_records
FOR DELETE TO authenticated
USING (
  private.has_store_role(store_id, ARRAY['manager']::public.app_role[]
  )
);

CREATE POLICY audit_owner_select ON public.audit_logs
FOR SELECT TO authenticated
USING (private.is_owner());

CREATE OR REPLACE FUNCTION public.handle_new_user() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  INSERT INTO public.profiles(id, full_name) VALUES (NEW.id, NEW.raw_user_meta_data->>'full_name')
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW; -- không tạo role/Owner; auth lifecycle duy nhất
END $$;
ALTER FUNCTION public.set_updated_at() SET search_path = '';
REVOKE EXECUTE ON FUNCTION public.set_updated_at() FROM PUBLIC, anon, authenticated;

-- Trigger function không được gọi trực tiếp từ client.
REVOKE EXECUTE ON FUNCTION public.write_audit_log() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.guard_violation_record() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.guard_profile() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 7. KIỂM TRA SAU CHUYỂN ĐỔI — LỖI BẤT KỲ SẼ ROLLBACK TOÀN BỘ TRANSACTION
-- ============================================================================

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.user_roles WHERE role <> 'owner'
  ) THEN
    RAISE EXCEPTION 'user_roles vẫn còn role không phải Owner.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.user_store_access
    WHERE role IS NULL OR role = 'owner'
  ) THEN
    RAISE EXCEPTION 'Role theo cửa hàng không hợp lệ.';
  END IF;

  IF (SELECT count(*) FROM private.phase1_compensation_snapshot)
     <> (SELECT count(*) FROM public.employee_compensation) THEN
    RAISE EXCEPTION 'Đối chiếu cuối: số dòng lương không khớp.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM private.phase1_compensation_snapshot source
    LEFT JOIN public.employee_compensation target
      ON target.employee_id = source.employee_id
    WHERE target.employee_id IS NULL
       OR target.base_salary IS DISTINCT FROM source.base_salary
       OR target.hourly_rate IS DISTINCT FROM source.hourly_rate
  ) THEN
    RAISE EXCEPTION 'Đối chiếu cuối: giá trị lương không khớp.';
  END IF;

  IF EXISTS (
    (SELECT id, store_code, store_name, address, is_active, created_at FROM private.phase1_store_snapshot
     EXCEPT
     SELECT id, store_code, store_name, address, is_active, created_at FROM public.stores)
    UNION ALL
    (SELECT id, store_code, store_name, address, is_active, created_at FROM public.stores
     EXCEPT
     SELECT id, store_code, store_name, address, is_active, created_at FROM private.phase1_store_snapshot)
  ) THEN
    RAISE EXCEPTION 'Dữ liệu cửa hàng đã thay đổi ngoài dự kiến; migration sẽ hoàn tác.';
  END IF;
END $$;

-- Hậu kiểm policy, cột lương và SECURITY DEFINER.
DO $$ DECLARE bad text; BEGIN
  SELECT string_agg(tablename||'.'||policyname, ', ') INTO bad FROM pg_catalog.pg_policies
  WHERE schemaname='public' AND tablename IN ('stores','profiles','user_roles','user_store_access','employees','violation_rules','violation_records','audit_logs','employee_compensation')
    AND (roles <> ARRAY['authenticated']::name[] OR permissive <> 'PERMISSIVE'
      OR (tablename='employee_compensation' AND policyname NOT IN ('comp_select','comp_insert','comp_update')));
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'Policy ngoài thiết kế: %', bad; END IF;
  IF (SELECT count(*) FROM pg_catalog.pg_policies WHERE schemaname='public'
      AND tablename='employee_compensation') <> 3 THEN
    RAISE EXCEPTION 'employee_compensation phải có đúng 3 policy comp_*'; END IF;
  -- Không còn đường đọc lương nào khác: không cột/view/function public chứa tên cột lương.
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public'
      AND column_name IN ('base_salary','hourly_rate') AND table_name <> 'employee_compensation')
  OR EXISTS (SELECT 1 FROM pg_catalog.pg_proc p WHERE p.pronamespace='public'::regnamespace
      AND p.prosrc ~ '(base_salary|hourly_rate|employee_compensation)')
  THEN RAISE EXCEPTION 'Còn đường truy cập lương ngoài employee_compensation'; END IF;
  SELECT string_agg(p.oid::regprocedure::text, ', ') INTO bad FROM pg_catalog.pg_proc p
  WHERE p.prosecdef AND (p.pronamespace='private'::regnamespace
     OR p.oid='public.list_store_employees(uuid)'::regprocedure)
    AND (pg_catalog.pg_get_userbyid(p.proowner) <> 'postgres'
      OR p.proconfig IS DISTINCT FROM ARRAY['search_path=""']
      OR has_function_privilege('anon', p.oid, 'EXECUTE'));
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'SECURITY DEFINER sai owner/search_path/ACL: %', bad; END IF;
  IF has_function_privilege('authenticated','private.assert_active_writer(text,text)','EXECUTE')
  OR has_function_privilege('authenticated','private.is_auth_lifecycle(text,text)','EXECUTE')
  THEN RAISE EXCEPTION 'Client không được gọi guard nội bộ'; END IF;
END $$;

COMMIT;

-- ============================================================================
-- HẬU KIỂM THỦ CÔNG SAU KHI ĐƯỢC DUYỆT VÀ CHẠY (KHÔNG NẰM TRONG MIGRATION)
-- ============================================================================
-- 1. Owner active: đọc mọi cửa hàng và mọi employee_compensation.
-- 2. Manager tại Thái Phiên + can_view_compensation=true: chỉ đọc lương nhân sự
--    Thái Phiên; nếu tại Cát Linh role=staff thì không có quyền Manager tại đây.
-- 3. Manager có cờ=true cũng không INSERT/UPDATE lương; cờ=false: 0 dòng.
--    Partner, Shift Leader, Staff: 0 dòng lương, không INSERT/UPDATE.
-- 4. Shift Leader không đọc trực tiếp hồ sơ đồng nghiệp; RPC chỉ trả cột vận hành.
--    Staff chỉ hồ sơ/biên bản của mình; không xem cả lương bản thân.
-- 5. Tài khoản is_active=false: mọi bảng nghiệp vụ trả 0 dòng và ghi bị từ chối,
--    kể cả khi access token cũ chưa hết hạn.
-- 6. Thử RPC helper public cũ: function không còn; private không expose.
-- 7. Kiểm tra audit_logs: insert/update compensation có record_id=employee_id,
--    old_data/new_data đầy đủ; lịch sử audit cũ vẫn còn.
-- 8. Kiểm tra FK employee_compensation.employee_id và RLS enabled trên mọi bảng.

-- Snapshot private.phase1_* giữ nguyên sau COMMIT và sau rollback.
-- Chỉ DB admin được đọc; không xóa trước khi đối chiếu và kết thúc thời hạn lưu.
