-- BREWSIP — ĐỢT 1: BẢO MẬT NHÂN SỰ VÀ PHÂN QUYỀN
-- BẢN NHÁP ĐỂ XEM XÉT. CHƯA ĐƯỢC CHẠY TRÊN SUPABASE.
-- Phạm vi: tách lương, role theo cửa hàng, khóa tài khoản không hoạt động.
-- Không thay đổi quy trình duyệt/xóa biên bản vi phạm ngoài việc cập nhật helper.
-- Không tạo tài khoản, không cấp Owner, không tạo dữ liệu nhân sự.

BEGIN;
SET LOCAL search_path = public;

-- ============================================================================
-- 1. KIỂM TRA ĐIỀU KIỆN ĐẦU VÀO VÀ TẠO SNAPSHOT BỀN VỮNG
-- ============================================================================

-- Khóa dữ liệu trong thời gian chuyển đổi; tránh thay đổi giữa snapshot/đối chiếu.
LOCK TABLE public.stores, public.profiles, public.user_roles,
  public.user_store_access, public.employees, public.violation_rules,
  public.violation_records, public.audit_logs IN ACCESS EXCLUSIVE MODE;

CREATE SCHEMA private;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;
-- ---------------------------------------------------------------------------
-- DEFAULT PRIVILEGES (PostgreSQL ALTER DEFAULT PRIVILEGES):
-- * Chỉ áp dụng cho object do ROLE được nêu tạo ra. Migration bắt buộc chạy bằng
--   postgres; postgres KHÔNG phải thành viên supabase_admin nên không được phép
--   ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin -> không đưa lệnh đó vào đây.
--   Quy tắc vận hành thay thế: không tạo object nghiệp vụ bằng supabase_admin;
--   hậu kiểm owner của mọi object Đợt 1 phải là postgres.
-- * Quyền EXECUTE của PUBLIC trên function là mặc định GLOBAL (built-in). Lệnh
--   per-schema (IN SCHEMA) chỉ thêm/bớt mục riêng của schema, không thu hồi được
--   quyền global -> lệnh cũ "IN SCHEMA private REVOKE EXECUTE ... FROM PUBLIC"
--   không có tác dụng và đã được thay bằng lệnh global bên dưới.
-- * Mục per-schema public của postgres đang cấp anon/authenticated Dxtm cho TABLES.
-- ---------------------------------------------------------------------------
DO $$ BEGIN
  IF session_user <> 'postgres' OR current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Migration phải chạy bằng postgres (session_user=%, current_user=%)',
      session_user, current_user;
  END IF;
END $$;
CREATE TABLE private.phase1_default_acl_snapshot AS
SELECT d.defaclnamespace AS namespace_oid,
       CASE WHEN d.defaclnamespace=0 THEN '' ELSE d.defaclnamespace::regnamespace::text END AS schema_name,
       d.defaclobjtype::text AS objtype, d.defaclacl::text AS acl
FROM pg_catalog.pg_default_acl d WHERE d.defaclrole='postgres'::regrole;
REVOKE ALL ON private.phase1_default_acl_snapshot FROM PUBLIC, anon, authenticated, service_role;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA private REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA private REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated, service_role;
-- Hệ quả: bảng/sequence/function mới do postgres tạo sau Đợt 1 KHÔNG tự có quyền
-- cho client; mỗi migration sau phải GRANT tường minh đúng quyền cần thiết.

-- Không được tiếp tục nếu private có trong cấu hình expose đọc được từ Postgres.
-- Giá trị NULL KHÔNG xác nhận cấu hình dashboard; phải kiểm tra API Settings riêng.
DO $$ BEGIN
  IF 'private' = ANY(string_to_array(replace(
    coalesce(current_setting('pgrst.db_schemas', true), ''), ' ', ''), ',')) THEN
    RAISE EXCEPTION 'Schema private đang được expose qua Data API';
  END IF;
END $$;

-- PREFLIGHT DRIFT: baseline lấy từ hai migration lịch sử và metadata đã audit.
-- So sánh cả tên, loại policy, roles, USING/WITH CHECK; không chỉ đếm tên.
-- Khác dù chỉ một biểu thức/quyền thì dừng fail-closed, không tự chấp nhận drift.
CREATE TEMP TABLE brewsip_policy_baseline (
  table_name text NOT NULL, policy_name text NOT NULL, command text NOT NULL,
  expected_qual text, expected_check text,
  PRIMARY KEY (table_name, policy_name)
) ON COMMIT DROP;
INSERT INTO brewsip_policy_baseline VALUES
('stores','stores_select','SELECT',
  $$has_store_access(auth.uid(), id)$$,NULL),
('stores','stores_owner_all','ALL',
  $$has_role(auth.uid(), 'owner'::app_role)$$,$$has_role(auth.uid(), 'owner'::app_role)$$),
('profiles','profiles_select','SELECT',
  $$((id = auth.uid()) OR has_role(auth.uid(), 'owner'::app_role))$$,NULL),
('profiles','profiles_update','UPDATE',
  $$((id = auth.uid()) OR has_role(auth.uid(), 'owner'::app_role))$$,
  $$((id = auth.uid()) OR has_role(auth.uid(), 'owner'::app_role))$$),
('user_roles','roles_select','SELECT',
  $$((user_id = auth.uid()) OR has_role(auth.uid(), 'owner'::app_role))$$,NULL),
('user_roles','roles_owner_all','ALL',
  $$has_role(auth.uid(), 'owner'::app_role)$$,$$has_role(auth.uid(), 'owner'::app_role)$$),
('user_store_access','usa_select','SELECT',
  $$((user_id = auth.uid()) OR has_role(auth.uid(), 'owner'::app_role))$$,NULL),
('user_store_access','usa_owner_all','ALL',
  $$has_role(auth.uid(), 'owner'::app_role)$$,$$has_role(auth.uid(), 'owner'::app_role)$$),
('employees','emp_select','SELECT',
  $$((user_id = auth.uid()) OR has_store_role(auth.uid(), store_id, ARRAY['partner'::app_role, 'manager'::app_role, 'shift_leader'::app_role]))$$,NULL),
('employees','emp_insert','INSERT',NULL,
  $$has_store_role(auth.uid(), store_id, ARRAY['manager'::app_role])$$),
('employees','emp_update','UPDATE',
  $$has_store_role(auth.uid(), store_id, ARRAY['manager'::app_role])$$,
  $$has_store_role(auth.uid(), store_id, ARRAY['manager'::app_role])$$),
('employees','emp_delete','DELETE',
  $$has_role(auth.uid(), 'owner'::app_role)$$,NULL),
('violation_rules','vrules_select','SELECT',
  $$(EXISTS ( SELECT 1 FROM user_roles ur WHERE (ur.user_id = auth.uid())))$$,NULL),
('violation_rules','vrules_owner_all','ALL',
  $$has_role(auth.uid(), 'owner'::app_role)$$,$$has_role(auth.uid(), 'owner'::app_role)$$),
('violation_records','vrec_select','SELECT',
  $$(has_store_role(auth.uid(), store_id, ARRAY['partner'::app_role, 'manager'::app_role, 'shift_leader'::app_role]) OR (EXISTS ( SELECT 1 FROM employees e WHERE ((e.id = violation_records.employee_id) AND (e.user_id = auth.uid())))))$$,NULL),
('violation_records','vrec_insert','INSERT',NULL,
  $$has_store_role(auth.uid(), store_id, ARRAY['manager'::app_role, 'shift_leader'::app_role])$$),
('violation_records','vrec_update','UPDATE',
  $$(has_store_role(auth.uid(), store_id, ARRAY['manager'::app_role]) OR (EXISTS ( SELECT 1 FROM employees e WHERE ((e.id = violation_records.employee_id) AND (e.user_id = auth.uid())))))$$,
  $$(has_store_role(auth.uid(), store_id, ARRAY['manager'::app_role]) OR (EXISTS ( SELECT 1 FROM employees e WHERE ((e.id = violation_records.employee_id) AND (e.user_id = auth.uid())))))$$),
('violation_records','vrec_delete','DELETE',
  $$has_store_role(auth.uid(), store_id, ARRAY['manager'::app_role])$$,NULL),
('audit_logs','audit_owner_select','SELECT',
  $$has_role(auth.uid(), 'owner'::app_role)$$,NULL);

-- Baseline hàm gồm md5(prosrc) từ migration gốc, owner, kind, definer,
-- search_path và ACL text. handle_new_user có hash trùng audit trước đó.
CREATE TEMP TABLE brewsip_function_baseline (
  signature text PRIMARY KEY, body_md5 text NOT NULL, expected_acl text,
  expected_definer boolean NOT NULL, expected_volatility "char" NOT NULL
) ON COMMIT DROP;
INSERT INTO brewsip_function_baseline VALUES
('public.set_updated_at()','e3addd320004eb7a8494e7a0c2614c97',NULL,false,'v'),
('public.has_role(uuid, public.app_role)','6b9bca1cc09de70841cac113efbdd41a',
  '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}',true,'s'),
('public.has_store_access(uuid, uuid)','e06e42ceca2c7c73e55972e60f9c0453',
  '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}',true,'s'),
('public.has_store_role(uuid, uuid, public.app_role[])','b150abb12ac56d55ea252cba1676ddee',
  '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}',true,'s'),
('public.guard_violation_record()','a63a0c580698f360db3f8e39f1657de4',
  '{postgres=X/postgres}',true,'v'),
('public.write_audit_log()','f9723dd4703a6cdb16f53bb5a57a5e46',
  '{postgres=X/postgres}',true,'v'),
('public.handle_new_user()','d3e5d78820104ec7b2749592ce72d8be',
  '{postgres=X/postgres}',true,'v'),
('public.guard_profile()','6beb74a1c282bbbcd8badfd313668677',
  '{postgres=X/postgres}',true,'v');

DO $$ BEGIN
  IF to_regclass('public.employee_compensation') IS NOT NULL THEN
    RAISE EXCEPTION 'employee_compensation đã tồn tại; không chạy lại Đợt 1';
  END IF;
  IF EXISTS (
    SELECT 1 FROM brewsip_policy_baseline b
    LEFT JOIN pg_catalog.pg_policies p
      ON p.schemaname='public' AND p.tablename=b.table_name AND p.policyname=b.policy_name
    WHERE p.policyname IS NULL OR p.permissive<>'PERMISSIVE' OR p.cmd<>b.command
      OR p.roles IS DISTINCT FROM ARRAY['authenticated']::name[]
      OR btrim(regexp_replace(p.qual, '\s+', ' ', 'g')) IS DISTINCT FROM b.expected_qual
      OR btrim(regexp_replace(p.with_check, '\s+', ' ', 'g')) IS DISTINCT FROM b.expected_check
  ) OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_policies p
    LEFT JOIN brewsip_policy_baseline b
      ON b.table_name=p.tablename AND b.policy_name=p.policyname
    WHERE p.schemaname='public' AND p.tablename IN
      ('stores','profiles','user_roles','user_store_access','employees',
       'violation_rules','violation_records','audit_logs','employee_compensation')
      AND b.policy_name IS NULL
  ) THEN RAISE EXCEPTION 'Policy drift: definition/roles/USING/WITH CHECK khác baseline đã audit'; END IF;
  IF EXISTS (
    SELECT 1 FROM brewsip_function_baseline b
    LEFT JOIN pg_catalog.pg_proc p ON p.oid=to_regprocedure(b.signature)
    WHERE p.oid IS NULL OR p.prokind<>'f' OR md5(p.prosrc)<>b.body_md5
      OR p.proacl::text IS DISTINCT FROM b.expected_acl
      OR p.prosecdef IS DISTINCT FROM b.expected_definer
      OR p.provolatile<>b.expected_volatility
      OR p.proowner<>'postgres'::regrole
      OR p.proconfig IS DISTINCT FROM ARRAY['search_path=public']::text[]
  ) THEN RAISE EXCEPTION 'Function drift: definition/ACL/owner/search_path khác baseline đã audit'; END IF;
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

-- PREFLIGHT TRIGGER: đúng 12 trigger gốc lấy từ migration lịch sử 20261208111537.
-- Đối chiếu tên, schema/bảng, function signature, tgenabled='O' (đang bật), tgtype,
-- và definition (bỏ tiền tố "public." để không phụ thuộc search_path). Thiếu/thừa/disable → dừng.
CREATE TEMP TABLE brewsip_trigger_baseline (
  schema_name text, table_name text, trigger_name text, function_signature text, expected_definition text
) ON COMMIT DROP;
INSERT INTO brewsip_trigger_baseline VALUES
('public','employees','trg_employees_updated','set_updated_at()',
 'CREATE TRIGGER trg_employees_updated BEFORE UPDATE ON employees FOR EACH ROW EXECUTE FUNCTION set_updated_at()'),
('public','violation_rules','trg_vrules_updated','set_updated_at()',
 'CREATE TRIGGER trg_vrules_updated BEFORE UPDATE ON violation_rules FOR EACH ROW EXECUTE FUNCTION set_updated_at()'),
('public','violation_records','trg_guard_violation','guard_violation_record()',
 'CREATE TRIGGER trg_guard_violation BEFORE INSERT OR DELETE OR UPDATE ON violation_records FOR EACH ROW EXECUTE FUNCTION guard_violation_record()'),
('public','profiles','trg_guard_profile','guard_profile()',
 'CREATE TRIGGER trg_guard_profile BEFORE UPDATE ON profiles FOR EACH ROW EXECUTE FUNCTION guard_profile()'),
('auth','users','on_auth_user_created','handle_new_user()',
 'CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION handle_new_user()');
INSERT INTO brewsip_trigger_baseline
SELECT 'public',t,'trg_audit_'||t,'write_audit_log()',
 format('CREATE TRIGGER trg_audit_%1$s AFTER INSERT OR DELETE OR UPDATE ON %1$s FOR EACH ROW EXECUTE FUNCTION write_audit_log()',t)
FROM unnest(ARRAY['stores','profiles','user_roles','user_store_access','employees','violation_rules','violation_records']) t;

DO $$ BEGIN
  IF (SELECT count(*) FROM brewsip_trigger_baseline)<>12 THEN
    RAISE EXCEPTION 'Trigger baseline nội bộ không đủ 12 dòng'; END IF;
  IF EXISTS (
    SELECT 1 FROM brewsip_trigger_baseline b
    LEFT JOIN pg_catalog.pg_namespace n ON n.nspname=b.schema_name
    LEFT JOIN pg_catalog.pg_class c ON c.relnamespace=n.oid AND c.relname=b.table_name
    LEFT JOIN pg_catalog.pg_trigger t ON t.tgrelid=c.oid AND t.tgname=b.trigger_name AND NOT t.tgisinternal
    WHERE t.oid IS NULL
      OR t.tgenabled<>'O'
      OR replace(t.tgfoid::regprocedure::text,'public.','') IS DISTINCT FROM b.function_signature
      OR (SELECT pn.nspname FROM pg_catalog.pg_proc pp JOIN pg_catalog.pg_namespace pn ON pn.oid=pp.pronamespace
          WHERE pp.oid=t.tgfoid)<>'public'
      OR replace(pg_get_triggerdef(t.oid),'public.','') IS DISTINCT FROM b.expected_definition
      OR t.tgnargs<>0 OR t.tgqual IS NOT NULL OR t.tgconstraint<>0
  ) OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_trigger t
    JOIN pg_catalog.pg_class c ON c.oid=t.tgrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
    LEFT JOIN brewsip_trigger_baseline b
      ON b.schema_name=n.nspname AND b.table_name=c.relname AND b.trigger_name=t.tgname
    WHERE NOT t.tgisinternal AND b.trigger_name IS NULL AND ((n.nspname='public' AND c.relname IN
      ('stores','profiles','user_roles','user_store_access','employees',
       'violation_rules','violation_records','audit_logs'))
      OR (n.nspname='auth' AND c.relname='users'))
  ) THEN RAISE EXCEPTION 'Trigger drift: tên/bảng/function/definition/tgenabled khác baseline 12 trigger; xác minh thủ công trước khi chạy'; END IF;
  -- Hai trigger bảo vệ nghiệp vụ bắt buộc tồn tại và đang bật.
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger WHERE tgrelid='public.violation_records'::regclass
       AND tgname='trg_guard_violation' AND tgfoid='public.guard_violation_record()'::regprocedure AND tgenabled='O')
  OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger WHERE tgrelid='public.profiles'::regclass
       AND tgname='trg_guard_profile' AND tgfoid='public.guard_profile()'::regprocedure AND tgenabled='O')
  THEN RAISE EXCEPTION 'guard_violation_record/guard_profile không gắn đúng bảng hoặc bị disable'; END IF;
  -- Enum nghỉ việc: migration lịch sử định nghĩa employee_status ('active','inactive','resigned').
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_enum e WHERE e.enumtypid='public.employee_status'::regtype
       AND e.enumlabel='resigned')
  THEN RAISE EXCEPTION 'employee_status thiếu resigned; cần Owner duyệt trước, không tự thêm'; END IF;
END $$;

-- Snapshot bền vững: không ON COMMIT DROP, không cấp quyền client/service_role.
-- Không có FK để giữ bản sao kể cả khi bản ghi nguồn bị xóa sau này.
CREATE TABLE private.phase1_store_snapshot AS TABLE public.stores;
CREATE TABLE private.phase1_compensation_snapshot AS
SELECT id AS employee_id, base_salary, hourly_rate FROM public.employees;
CREATE TABLE private.phase1_roles_snapshot AS TABLE public.user_roles;
CREATE TABLE private.phase1_access_snapshot AS TABLE public.user_store_access;
-- Snapshot đúng 8 hàm đã audit, không mở rộng sang mọi hàm public.
CREATE TABLE private.phase1_function_snapshot AS
SELECT p.oid AS function_oid, p.oid::regprocedure::text AS signature,
       p.proname AS function_name, pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_functiondef(p.oid) AS definition, md5(p.prosrc) AS body_md5,
       p.proacl::text AS original_acl, pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer, p.proconfig AS config
FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
WHERE p.oid IN (SELECT to_regprocedure(signature) FROM brewsip_function_baseline);
CREATE TABLE private.phase1_policy_snapshot AS
SELECT * FROM pg_catalog.pg_policies WHERE schemaname = 'public'
  AND tablename IN ('stores','profiles','user_roles','user_store_access','employees','violation_rules','violation_records','audit_logs');
CREATE TABLE private.phase1_trigger_snapshot AS
SELECT t.oid AS trigger_oid, n.nspname AS schema_name, c.relname AS table_name,
       t.tgname AS trigger_name, t.tgfoid AS function_oid,
       t.tgfoid::regprocedure::text AS function_signature,
       pg_get_triggerdef(t.oid) AS definition,
       t.tgrelid AS table_oid, t.tgenabled AS enabled, t.tgtype AS trigger_type,
       t.tgnargs AS nargs, encode(t.tgargs,'hex') AS args_hex, t.tgattr::text AS attr,
       t.tgconstraint AS constraint_oid, t.tgdeferrable AS deferrable, t.tginitdeferred AS initdeferred,
       t.tgqual IS NOT NULL AS has_when
FROM pg_catalog.pg_trigger t
JOIN pg_catalog.pg_class c ON c.oid=t.tgrelid
JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
WHERE NOT t.tgisinternal AND ((n.nspname='public' AND c.relname IN
  ('stores','profiles','user_roles','user_store_access','employees',
   'violation_rules','violation_records','audit_logs'))
  OR (n.nspname='auth' AND c.relname='users'));
CREATE TABLE private.phase1_table_acl_snapshot AS
SELECT c.oid AS table_oid, n.nspname AS schema_name, c.relname AS table_name,
       c.relacl::text AS table_acl, c.relrowsecurity, c.relforcerowsecurity,
       pg_get_userbyid(c.relowner) AS table_owner
FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname IN
  ('stores','profiles','user_roles','user_store_access','employees',
   'violation_rules','violation_records','audit_logs');
-- ACL cấp cột (attacl), tách riêng ACL bảng (relacl) và default privileges (không snapshot ở đây).
CREATE TABLE private.phase1_column_acl_snapshot AS
SELECT c.oid AS table_oid, n.nspname AS schema_name, c.relname AS table_name,
       a.attnum, a.attname::text AS column_name, a.attacl::text AS column_acl
FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class c ON c.oid=a.attrelid
JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND a.attnum>0 AND NOT a.attisdropped AND a.attacl IS NOT NULL
  AND c.relname IN ('stores','profiles','user_roles','user_store_access','employees',
   'violation_rules','violation_records','audit_logs');
REVOKE ALL ON ALL TABLES IN SCHEMA private FROM PUBLIC, anon, authenticated, service_role;

-- ============================================================================
-- 2. MAPPING ROLE THEO CỬA HÀNG ĐƯỢC DUYỆT, KHÔNG SUY LUẬN
-- ============================================================================
-- MAPPING BẮT BUỘC: điền từng user_id + store_id từ quyết định được duyệt.
-- Không tự suy luận từ global role. Không có dữ liệu giả hoặc gán Owner.
CREATE TEMP TABLE brewsip_role_mapping (
  user_id uuid NOT NULL, store_id uuid NOT NULL,
  role public.app_role NOT NULL CHECK (role IN ('partner','manager','shift_leader','staff')),
  can_view_compensation boolean NOT NULL DEFAULT false,
  PRIMARY KEY (user_id, store_id),
  CHECK (NOT can_view_compensation OR role = 'manager')
) ON COMMIT DROP;
-- MAPPING THỬ NGHIỆM CHỈ DÀNH CHO STAGING tosgmbcoylnkkktkqtwp — KHÔNG dùng cho Production.
-- Khớp chính xác 3 dòng user_store_access trên Staging; không gồm Owner A/Owner B.
INSERT INTO brewsip_role_mapping (user_id, store_id, role, can_view_compensation) VALUES
  ('16169494-c99b-4809-8e7d-9bc4e8d75401','ab1515fc-40b0-4f32-b772-d93fdaa2acb6','partner',false),
  ('13e4ec70-680a-46a5-96a9-e7268388d256','54e7b1bc-f6f9-496b-9cab-fd12bb207316','manager',false),
  ('aaf7c8a9-2e32-47d8-a69f-5b6dd4744285','ab1515fc-40b0-4f32-b772-d93fdaa2acb6','staff',false);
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
DO $$ DECLARE privilege_name text; BEGIN
  -- Kiểm tra từng quyền, không dùng phép kiểm tra danh sách có thể chỉ báo "một quyền".
  FOREACH privilege_name IN ARRAY ARRAY['SELECT','INSERT','UPDATE'] LOOP
    IF NOT has_table_privilege('authenticated','public.employee_compensation',privilege_name)
    THEN RAISE EXCEPTION 'Thiếu quyền % cho authenticated', privilege_name; END IF;
  END LOOP;
  FOREACH privilege_name IN ARRAY ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER'] LOOP
    IF has_table_privilege('anon','public.employee_compensation',privilege_name)
    THEN RAISE EXCEPTION 'anon còn quyền %', privilege_name; END IF;
    IF NOT has_table_privilege('postgres','public.employee_compensation',privilege_name)
       OR NOT has_table_privilege('service_role','public.employee_compensation',privilege_name)
    THEN RAISE EXCEPTION 'Owner/service_role thiếu quyền %', privilege_name; END IF;
  END LOOP;
  FOREACH privilege_name IN ARRAY ARRAY['DELETE','TRUNCATE','REFERENCES','TRIGGER'] LOOP
    IF has_table_privilege('authenticated','public.employee_compensation',privilege_name)
    THEN RAISE EXCEPTION 'authenticated còn quyền %', privilege_name; END IF;
  END LOOP;
  -- MAINTAIN chỉ tồn tại từ PostgreSQL 17; tránh lỗi ở phiên bản cũ.
  IF current_setting('server_version_num')::int >= 170000 THEN
    IF has_table_privilege('anon','public.employee_compensation','MAINTAIN')
       OR has_table_privilege('authenticated','public.employee_compensation','MAINTAIN')
    THEN RAISE EXCEPTION 'anon/authenticated còn quyền MAINTAIN'; END IF;
    IF NOT has_table_privilege('postgres','public.employee_compensation','MAINTAIN')
       OR NOT has_table_privilege('service_role','public.employee_compensation','MAINTAIN')
    THEN RAISE EXCEPTION 'Owner/service_role thiếu quyền MAINTAIN'; END IF;
  END IF;
  -- Chặn cả PUBLIC, grant option, role lạ và mọi ACL ngoài ma trận đã duyệt.
  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_class c
    CROSS JOIN LATERAL pg_catalog.aclexplode(coalesce(c.relacl,pg_catalog.acldefault('r',c.relowner))) a
    WHERE c.oid='public.employee_compensation'::regclass
      AND (a.grantee=0 OR a.is_grantable
        OR (a.grantee<>0 AND pg_get_userbyid(a.grantee) NOT IN ('postgres','authenticated','service_role'))
        OR (a.grantee='authenticated'::regrole AND a.privilege_type NOT IN ('SELECT','INSERT','UPDATE')))
  ) OR (SELECT pg_get_userbyid(relowner) FROM pg_catalog.pg_class
        WHERE oid='public.employee_compensation'::regclass)<>'postgres'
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

REVOKE ALL ON FUNCTION private.is_active_user() FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION private.is_owner() FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION private.has_store_access(uuid) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION private.has_store_role(uuid, public.app_role[]) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION private.has_any_access() FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION private.is_own_employee(uuid) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION private.can_view_compensation(uuid) FROM PUBLIC, anon, service_role;

GRANT EXECUTE ON FUNCTION private.is_active_user() TO authenticated;
GRANT EXECUTE ON FUNCTION private.is_owner() TO authenticated;
GRANT EXECUTE ON FUNCTION private.has_store_access(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION private.has_store_role(uuid, public.app_role[]) TO authenticated;
GRANT EXECUTE ON FUNCTION private.has_any_access() TO authenticated;
GRANT EXECUTE ON FUNCTION private.is_own_employee(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION private.can_view_compensation(uuid) TO authenticated;

-- Phân loại function Đợt 1:
--  (1) RLS helper — 7 hàm trên: EXECUTE chỉ authenticated (policy cần gọi được).
--  (2) Guard nội bộ (is_auth_lifecycle, assert_active_writer, guard_* trigger):
--      không cấp EXECUTE cho bất kỳ client role nào.
--  (3) RPC nghiệp vụ: public.list_store_employees — EXECUTE chỉ authenticated,
--      tự kiểm tra auth.uid() + role tại đúng cửa hàng; không nhận user_id.
--  (4) RPC quản trị: KHÔNG có trong Đợt 1.
--  (5) Bootstrap Owner: KHÔNG là function; là script riêng
--      phase-1-bootstrap-owner.sql chỉ chạy bằng postgres.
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
  -- Không xóa hồ sơ qua tài khoản ứng dụng. Nghỉ việc dùng status='resigned';
  -- giữ nhân sự, lương, biên bản và audit để truy vết. FK RESTRICT vẫn bảo vệ admin.
  IF TG_OP='DELETE' THEN
    IF auth.uid() IS NOT NULL THEN
      RAISE EXCEPTION 'Không xóa hồ sơ nhân sự; cập nhật trạng thái resigned';
    END IF;
    RETURN OLD;
  END IF;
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
CREATE TRIGGER trg_phase1_employee_identity BEFORE INSERT OR UPDATE OR DELETE ON public.employees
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

-- Không tạo lại emp_delete: authenticated không được xóa hồ sơ nhân sự.
-- Chấm dứt làm việc bằng UPDATE status='resigned'; trigger cũng chặn DELETE có uid.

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

-- Snapshot trạng thái SAU migration làm baseline bắt buộc cho preflight rollback.
-- OID giúp phát hiện drop/recreate; definition và ACL phát hiện thay đổi tại chỗ.
CREATE TABLE private.phase1_post_function_snapshot AS
SELECT p.oid AS function_oid, p.oid::regprocedure::text AS signature,
       p.proname AS function_name, pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_functiondef(p.oid) AS definition, md5(p.prosrc) AS body_md5,
       p.proacl::text AS original_acl, pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer, p.proconfig AS config
FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
WHERE p.prokind='f' AND ((n.nspname='public' AND p.proname IN
  ('set_updated_at','write_audit_log','guard_violation_record','handle_new_user',
   'guard_profile','list_store_employees'))
 OR (n.nspname='private' AND p.proname IN
  ('is_active_user','is_owner','has_store_access','has_store_role','has_any_access',
   'is_own_employee','can_view_compensation','is_auth_lifecycle','assert_active_writer',
   'guard_business_write','guard_employee_identity','guard_store_permission')));
CREATE TABLE private.phase1_post_policy_snapshot AS
SELECT * FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename IN
  ('stores','profiles','user_roles','user_store_access','employees','employee_compensation',
   'violation_rules','violation_records','audit_logs');
CREATE TABLE private.phase1_post_trigger_snapshot AS
SELECT t.oid AS trigger_oid, n.nspname AS schema_name, c.relname AS table_name,
       t.tgname AS trigger_name, t.tgfoid AS function_oid,
       t.tgfoid::regprocedure::text AS function_signature,
       pg_get_triggerdef(t.oid) AS definition,
       t.tgrelid AS table_oid, t.tgenabled AS enabled, t.tgtype AS trigger_type,
       t.tgnargs AS nargs, encode(t.tgargs,'hex') AS args_hex, t.tgattr::text AS attr,
       t.tgconstraint AS constraint_oid, t.tgdeferrable AS deferrable, t.tginitdeferred AS initdeferred,
       t.tgqual IS NOT NULL AS has_when
FROM pg_catalog.pg_trigger t
JOIN pg_catalog.pg_class c ON c.oid=t.tgrelid
JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
WHERE NOT t.tgisinternal AND ((n.nspname='public' AND c.relname IN
  ('stores','profiles','user_roles','user_store_access','employees','employee_compensation',
   'violation_rules','violation_records','audit_logs'))
  OR (n.nspname='auth' AND c.relname='users'));
CREATE TABLE private.phase1_post_table_acl_snapshot AS
SELECT c.oid AS table_oid, n.nspname AS schema_name, c.relname AS table_name,
       c.relacl::text AS table_acl, c.relrowsecurity, c.relforcerowsecurity,
       pg_get_userbyid(c.relowner) AS table_owner
FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname IN
  ('stores','profiles','user_roles','user_store_access','employees','employee_compensation',
   'violation_rules','violation_records','audit_logs');
CREATE TABLE private.phase1_post_column_acl_snapshot AS
SELECT c.oid AS table_oid, n.nspname AS schema_name, c.relname AS table_name,
       a.attnum, a.attname::text AS column_name, a.attacl::text AS column_acl
FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class c ON c.oid=a.attrelid
JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND a.attnum>0 AND NOT a.attisdropped AND a.attacl IS NOT NULL
  AND c.relname IN ('stores','profiles','user_roles','user_store_access','employees','employee_compensation',
   'violation_rules','violation_records','audit_logs');
-- Áp dụng lại sau khi tạo mọi snapshot để không snapshot nào thừa hưởng grant ngoài ý muốn.
REVOKE ALL ON ALL TABLES IN SCHEMA private FROM PUBLIC, anon, authenticated, service_role;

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

-- Hậu kiểm snapshot, policy, cột lương và SECURITY DEFINER.
DO $$ DECLARE bad text; BEGIN
  IF (SELECT count(*) FROM private.phase1_function_snapshot)<>8
     OR (SELECT count(*) FROM private.phase1_policy_snapshot)<>19
     OR (SELECT count(*) FROM private.phase1_trigger_snapshot)<>12
     OR (SELECT count(*) FROM private.phase1_table_acl_snapshot)<>8
     OR (SELECT count(*) FROM private.phase1_post_function_snapshot)<>18
     OR (SELECT count(*) FROM private.phase1_post_policy_snapshot)<>21
     OR (SELECT count(*) FROM private.phase1_post_trigger_snapshot)<>24
     OR (SELECT count(*) FROM private.phase1_post_table_acl_snapshot)<>9
  THEN RAISE EXCEPTION 'Snapshot trước/sau migration thiếu hoặc có object ngoài phạm vi'; END IF;
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname IN
      ('stores','profiles','user_roles','user_store_access','employees','employee_compensation',
       'violation_rules','violation_records','audit_logs') AND NOT c.relrowsecurity)
  THEN RAISE EXCEPTION 'Một bảng trong phạm vi chưa bật RLS'; END IF;
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='private' AND c.relname LIKE 'phase1%' AND
      (has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
       OR has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
       OR has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')))
  THEN RAISE EXCEPTION 'Snapshot private còn quyền cho client/service_role'; END IF;
  SELECT string_agg(tablename||'.'||policyname, ', ') INTO bad FROM pg_catalog.pg_policies
  WHERE schemaname='public' AND tablename IN ('stores','profiles','user_roles','user_store_access','employees','violation_rules','violation_records','audit_logs','employee_compensation')
    AND (roles IS DISTINCT FROM ARRAY['authenticated']::name[] OR permissive <> 'PERMISSIVE'
      OR (tablename='employee_compensation' AND policyname NOT IN ('comp_select','comp_insert','comp_update'))
      OR (tablename='employees' AND policyname='emp_delete'));
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'Policy ngoài thiết kế: %', bad; END IF;
  IF (SELECT count(*) FROM pg_catalog.pg_policies WHERE schemaname='public'
      AND tablename IN ('stores','profiles','user_roles','user_store_access','employees',
        'employee_compensation','violation_rules','violation_records','audit_logs'))<>21
     OR (SELECT count(*) FROM pg_catalog.pg_policies WHERE schemaname='public'
      AND tablename='employee_compensation') <> 3 THEN
    RAISE EXCEPTION 'Tổng policy phải là 21; employee_compensation có đúng 3 policy comp_*'; END IF;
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


-- ============================================================================
-- HẬU KIỂM DEFAULT PRIVILEGES, ACL FUNCTION VÀ OBJECT MỚI TẠO THỰC TẾ
-- ============================================================================
DO $$ DECLARE bad text; BEGIN
  -- Mục default của postgres không còn cấp quyền cho PUBLIC/anon/authenticated
  -- trong public/private, và có mục global functions không chứa PUBLIC.
  SELECT string_agg(coalesce(d.defaclnamespace::regnamespace::text,'global')||':'||d.defaclobjtype::text||':'||d.defaclacl::text,'; ')
  INTO bad FROM pg_catalog.pg_default_acl d, LATERAL pg_catalog.aclexplode(d.defaclacl) a
  WHERE d.defaclrole='postgres'::regrole
    AND (d.defaclnamespace=0 OR d.defaclnamespace IN ('public'::regnamespace,'private'::regnamespace))
    AND d.defaclobjtype IN ('r','S','f')
    AND (a.grantee=0 OR a.grantee IN ('anon'::regrole,'authenticated'::regrole)
      OR (d.defaclnamespace='private'::regnamespace AND a.grantee='service_role'::regrole AND d.defaclobjtype IN ('r','S')));
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'Default privileges còn cấp quyền: %', bad; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_default_acl WHERE defaclrole='postgres'::regrole
      AND defaclnamespace=0 AND defaclobjtype='f') THEN
    RAISE EXCEPTION 'Thiếu mục global thu hồi EXECUTE của PUBLIC trên function'; END IF;

  -- Mọi function private: không ACL mặc định (NULL = PUBLIC EXECUTE), không PUBLIC/anon/service_role.
  SELECT string_agg(p.oid::regprocedure::text, ', ') INTO bad FROM pg_catalog.pg_proc p
  WHERE p.pronamespace='private'::regnamespace AND (p.proacl IS NULL
    OR EXISTS (SELECT 1 FROM pg_catalog.aclexplode(p.proacl) a
      WHERE a.grantee=0 OR a.grantee IN ('anon'::regrole,'service_role'::regrole)));
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'Function private còn quyền PUBLIC/anon/service_role: %', bad; END IF;
  -- RLS helper bắt buộc vẫn gọi được bởi authenticated (tránh policy lỗi).
  SELECT string_agg(f, ', ') INTO bad FROM unnest(ARRAY[
    'private.is_active_user()','private.is_owner()','private.has_store_access(uuid)',
    'private.has_store_role(uuid,public.app_role[])','private.has_any_access()',
    'private.is_own_employee(uuid)','private.can_view_compensation(uuid)',
    'public.list_store_employees(uuid)']) f
  WHERE NOT has_function_privilege('authenticated', f::regprocedure, 'EXECUTE');
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'authenticated thiếu EXECUTE cần cho RLS/RPC: %', bad; END IF;
  -- Guard nội bộ: authenticated không gọi được, kể cả qua PUBLIC.
  SELECT string_agg(p.oid::regprocedure::text, ', ') INTO bad FROM pg_catalog.pg_proc p
  WHERE p.pronamespace='private'::regnamespace
    AND p.proname IN ('is_auth_lifecycle','assert_active_writer','guard_business_write',
      'guard_employee_identity','guard_store_permission')
    AND has_function_privilege('authenticated', p.oid, 'EXECUTE');
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'Client gọi được guard nội bộ: %', bad; END IF;
  -- Owner mọi function/bảng Đợt 1 là postgres (default privileges chỉ kiểm soát được postgres).
  SELECT string_agg(c.oid::regclass::text, ', ') INTO bad FROM pg_catalog.pg_class c
  WHERE c.relnamespace IN ('public'::regnamespace,'private'::regnamespace)
    AND c.relkind IN ('r','v','m','S','p') AND pg_catalog.pg_get_userbyid(c.relowner) <> 'postgres';
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'Object không thuộc postgres: %', bad; END IF;
END $$;

-- Probe: tạo object thật trong transaction, kiểm ACL thực tế, rồi xóa.
CREATE TABLE public.phase1_acl_probe (id int);
CREATE SEQUENCE public.phase1_acl_probe_seq;
CREATE FUNCTION public.phase1_acl_probe_fn() RETURNS int LANGUAGE sql AS 'SELECT 1';
CREATE FUNCTION private.phase1_acl_probe_fn() RETURNS int LANGUAGE sql AS 'SELECT 1';
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated'] LOOP
    IF has_table_privilege(r,'public.phase1_acl_probe','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
    OR has_sequence_privilege(r,'public.phase1_acl_probe_seq','USAGE,SELECT,UPDATE')
    OR has_function_privilege(r,'public.phase1_acl_probe_fn()','EXECUTE')
    OR has_function_privilege(r,'private.phase1_acl_probe_fn()','EXECUTE')
    THEN RAISE EXCEPTION 'Object mới tạo vẫn tự nhận quyền cho %', r; END IF;
  END LOOP;
  IF current_setting('server_version_num')::int >= 170000 THEN
    EXECUTE $q$SELECT has_table_privilege('anon','public.phase1_acl_probe','MAINTAIN')
      OR has_table_privilege('authenticated','public.phase1_acl_probe','MAINTAIN')$q$ INTO STRICT r;
    IF r::boolean THEN RAISE EXCEPTION 'Bảng mới còn MAINTAIN cho client'; END IF;
  END IF;
  IF has_function_privilege('service_role','private.phase1_acl_probe_fn()','EXECUTE') THEN
    RAISE EXCEPTION 'Function private mới vẫn cho service_role qua PUBLIC'; END IF;
END $$;
DROP FUNCTION private.phase1_acl_probe_fn();
DROP FUNCTION public.phase1_acl_probe_fn();
DROP SEQUENCE public.phase1_acl_probe_seq;
DROP TABLE public.phase1_acl_probe;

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
-- 9. Owner/Manager DELETE employees đều bị từ chối; UPDATE status='resigned' thành công,
--    hồ sơ/lương/biên bản/audit vẫn còn. Admin/service_role là ngoại lệ cần kiểm soát riêng.
-- 10. Trên bản sao staging, lần lượt đổi function, policy, trigger, ACL sau migration:
--    rollback phải dừng trước archive. Reset từng fixture trước kiểm thử tiếp theo.
-- 11. Round-trip migrate → sửa lương → rollback: giá trị mới được khôi phục, 8 hàm/
--    19 policy/12 trigger/ACL 8 bảng gốc khớp snapshot; chạy rollback lần hai phải dừng.

-- Snapshot private.phase1_* giữ nguyên sau COMMIT và sau rollback.
-- Chỉ DB admin được đọc; không xóa trước khi đối chiếu và kết thúc thời hạn lưu.
