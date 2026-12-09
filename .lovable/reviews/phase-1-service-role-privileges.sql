-- BREWSIP ĐỢT 1 — RÀ SOÁT QUYỀN service_role. BẢN NHÁP, CHƯA CHẠY Ở ĐÂU CẢ.
-- Phần A: truy vấn CHỈ ĐỌC chạy trên Staging sau migration, lưu kết quả làm bằng chứng.
-- Phần B: đề xuất thu hồi/cấp quyền; chỉ áp dụng sau khi Phần A xác nhận và được duyệt.
-- Nguyên tắc: service_role BYPASSRLS là đặc quyền của backend; key chỉ nằm trong
-- secrets phía server, không bao giờ ở frontend; không dùng nó giả danh nhân viên.

-- ============================== PHẦN A: KIỂM TRA ==============================
-- A1. Quyền thực tế trên bảng/view public và private.
SELECT n.nspname, c.relname, c.relkind, p.priv,
       has_table_privilege('service_role', c.oid, p.priv) AS granted
FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p(priv)
WHERE n.nspname IN ('public','private') AND c.relkind IN ('r','v','m','p')
ORDER BY 1,2,4;
-- A2. Sequence.
SELECT n.nspname, c.relname, p.priv, has_sequence_privilege('service_role', c.oid, p.priv)
FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
CROSS JOIN unnest(ARRAY['USAGE','SELECT','UPDATE']) p(priv)
WHERE n.nspname IN ('public','private') AND c.relkind='S';
-- A3. Function (gồm 7 helper private, guard, RPC).
SELECT p.oid::regprocedure, p.prosecdef, has_function_privilege('service_role', p.oid, 'EXECUTE')
FROM pg_catalog.pg_proc p WHERE p.pronamespace IN ('public'::regnamespace,'private'::regnamespace)
ORDER BY 1;
-- A4. Schema và default privileges của postgres đối với service_role.
SELECT has_schema_privilege('service_role','public','USAGE'), has_schema_privilege('service_role','private','USAGE');
SELECT coalesce(defaclnamespace::regnamespace::text,'global'), defaclobjtype, defaclacl
FROM pg_catalog.pg_default_acl WHERE defaclrole='postgres'::regrole;
-- A5. Thuộc tính role (BYPASSRLS) — chỉ đọc.
SELECT rolname, rolbypassrls, rolsuper FROM pg_catalog.pg_roles WHERE rolname='service_role';

-- ======================= PHẦN B: ĐỀ XUẤT (CHỜ DUYỆT) =========================
-- Nhu cầu backend dự kiến (Edge Function quản trị: mời nhân viên, đồng bộ hồ sơ):
--   Cần: SELECT/INSERT/UPDATE trên stores, profiles, user_store_access, employees,
--        violation_rules, violation_records; SELECT/INSERT/UPDATE employee_compensation
--        chỉ khi có chức năng backend về lương; SELECT audit_logs; USAGE,SELECT sequence.
--   Không cần: TRUNCATE, REFERENCES, TRIGGER (và MAINTAIN trên PG17) ở mọi bảng;
--        INSERT/UPDATE/DELETE audit_logs (trigger SECURITY DEFINER tự ghi);
--        EXECUTE 7 helper private (BYPASSRLS nên không đánh giá policy), guard, RPC;
--        bất kỳ quyền nào trên snapshot private.phase1_*.
--   DELETE: không cấp mặc định; nhân sự nghỉ việc dùng status='resigned'.
--   user_roles: chỉ SELECT; cấp/thu hồi Owner chỉ qua Owner trong ứng dụng hoặc bootstrap.
BEGIN;
SET LOCAL search_path = '';
DO $$ BEGIN
  IF session_user <> 'postgres' THEN RAISE EXCEPTION 'Chỉ chạy bằng postgres'; END IF;
END $$;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON ALL TABLES IN SCHEMA public FROM service_role;
REVOKE INSERT, UPDATE, DELETE ON public.audit_logs FROM service_role;
REVOKE INSERT, UPDATE, DELETE ON public.user_roles FROM service_role;
REVOKE DELETE ON public.stores, public.profiles, public.employees,
  public.employee_compensation, public.violation_rules FROM service_role;
-- PG17+: thu hồi MAINTAIN khi có.
DO $$ BEGIN
  IF current_setting('server_version_num')::int >= 170000 THEN
    EXECUTE 'REVOKE MAINTAIN ON ALL TABLES IN SCHEMA public FROM service_role'; END IF;
END $$;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLES FROM service_role;
-- Giữ: USAGE schema public; SELECT/INSERT/UPDATE bảng nghiệp vụ; DELETE trên
-- user_store_access và violation_records (thu hồi quyền cửa hàng, hủy biên bản chưa duyệt).
-- Lưu ý: profiles DELETE cascade khi xóa Auth do supabase_auth_admin thực hiện, không cần service_role.

-- Hậu kiểm hiệu lực
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['stores','profiles','user_roles','user_store_access','employees',
    'employee_compensation','violation_rules','violation_records','audit_logs'] LOOP
    IF has_table_privilege('service_role', 'public.'||t, 'TRUNCATE,REFERENCES,TRIGGER') THEN
      RAISE EXCEPTION 'service_role còn quyền thừa trên %', t; END IF;
  END LOOP;
  IF has_table_privilege('service_role','public.audit_logs','INSERT,UPDATE,DELETE')
  OR has_table_privilege('service_role','public.user_roles','INSERT,UPDATE,DELETE')
  THEN RAISE EXCEPTION 'service_role còn quyền ghi audit/role'; END IF;
  IF NOT has_table_privilege('service_role','public.employees','SELECT,INSERT,UPDATE') THEN
    RAISE EXCEPTION 'Backend thiếu quyền cần thiết trên employees'; END IF;
END $$;
COMMIT;

-- ======================== PHẦN C: PHÂN BIỆT TRONG AUDIT ========================
-- Hiện tại write_audit_log ghi actor_id=auth.uid(): người dùng -> uid; backend -> NULL.
-- NULL không phân biệt service_role / Auth backend / DB admin. Đề xuất cho Đợt 2
-- (không gộp vào Đợt 1 vì rollback Đợt 1 chặn thay đổi write_audit_log):
--   ALTER TABLE public.audit_logs ADD COLUMN actor_kind text NOT NULL DEFAULT 'unknown'
--     CHECK (actor_kind IN ('user','service_role','auth_admin','db_admin','unknown'));
--   write_audit_log đặt actor_kind = CASE WHEN auth.uid() IS NOT NULL THEN 'user'
--     WHEN auth.role()='service_role' THEN 'service_role'
--     WHEN session_user='supabase_auth_admin' THEN 'auth_admin'
--     WHEN session_user IN ('postgres','supabase_admin') THEN 'db_admin' ELSE 'unknown' END.
--   Backend phải tự ghi người khởi tạo (uid nhân viên đã xác thực) vào payload nghiệp vụ,
--   không đặt request.jwt.claims giả để mạo danh.

-- Kiểm thử riêng trên Staging (dùng key service_role trong script server, không frontend):
--  S1 SELECT/INSERT/UPDATE employees: thành công.  S2 TRUNCATE bất kỳ bảng: bị từ chối.
--  S3 INSERT audit_logs trực tiếp: bị từ chối; UPDATE employees vẫn sinh audit actor_id NULL.
--  S4 INSERT user_roles role owner: bị từ chối (ACL + trigger last-owner).
--  S5 RPC private.* qua Data API: không gọi được (schema không expose, không EXECUTE).
--  S6 DELETE employees: bị từ chối; UPDATE status='resigned': thành công.
