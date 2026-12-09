-- BREWSIP ĐỢT 1 — ROLLBACK NHÁP, CHƯA KIỂM THỬ, KHÔNG CHẠY PRODUCTION.
-- DB admin chạy trong maintenance window sau backup độc lập và kiểm thử staging.
-- Dừng fail-closed nếu function/policy/trigger/ACL/quyền đã thay đổi sau migration.
-- Không chạy nếu chưa có đầy đủ snapshot private.phase1_* của migration chính thức.
BEGIN;
SET LOCAL search_path = public;
LOCK TABLE public.stores, public.profiles, public.user_roles, public.user_store_access,
 public.employees, public.employee_compensation, public.violation_records,
 public.violation_rules, public.audit_logs IN ACCESS EXCLUSIVE MODE;

-- ============================================================================
-- 1. PREFLIGHT SNAPSHOT VÀ ARCHIVE — TRƯỚC MỌI THAY ĐỔI
-- ============================================================================
DO $$ BEGIN
 IF to_regclass('private.phase1_store_snapshot') IS NULL
 OR to_regclass('private.phase1_compensation_snapshot') IS NULL
 OR to_regclass('private.phase1_roles_snapshot') IS NULL
 OR to_regclass('private.phase1_access_snapshot') IS NULL
 OR to_regclass('private.phase1_mapping_snapshot') IS NULL
 OR to_regclass('private.phase1_function_snapshot') IS NULL
 OR to_regclass('private.phase1_policy_snapshot') IS NULL
 OR to_regclass('private.phase1_trigger_snapshot') IS NULL
 OR to_regclass('private.phase1_table_acl_snapshot') IS NULL
 OR to_regclass('private.phase1_post_function_snapshot') IS NULL
 OR to_regclass('private.phase1_post_policy_snapshot') IS NULL
 OR to_regclass('private.phase1_post_trigger_snapshot') IS NULL
 OR to_regclass('private.phase1_post_table_acl_snapshot') IS NULL
 OR to_regclass('private.phase1_column_acl_snapshot') IS NULL
 OR to_regclass('private.phase1_default_acl_snapshot') IS NULL
 OR to_regclass('private.phase1_post_column_acl_snapshot') IS NULL
 THEN RAISE EXCEPTION 'Thiếu snapshot Đợt 1; không được suy đoán trạng thái rollback'; END IF;
 IF to_regclass('private.phase1_rollback_compensation_archive') IS NOT NULL
 OR to_regclass('private.phase1_rollback_roles_archive') IS NOT NULL
 OR to_regclass('private.phase1_rollback_access_archive') IS NOT NULL
 THEN RAISE EXCEPTION 'Archive rollback đã tồn tại; DB admin phải xem xét trước khi chạy lại'; END IF;
 IF (SELECT count(*) FROM private.phase1_function_snapshot)<>8
 OR EXISTS (SELECT 1 FROM private.phase1_function_snapshot WHERE function_name NOT IN
   ('has_role','has_store_access','has_store_role','guard_profile','guard_violation_record',
    'handle_new_user','set_updated_at','write_audit_log'))
 THEN RAISE EXCEPTION 'Function snapshot gốc phải chứa đúng 8 hàm đã audit'; END IF;
 IF (SELECT count(*) FROM private.phase1_policy_snapshot)<>19
 OR EXISTS (SELECT 1 FROM private.phase1_policy_snapshot WHERE schemaname<>'public' OR tablename NOT IN
   ('stores','profiles','user_roles','user_store_access','employees','violation_rules','violation_records','audit_logs'))
 THEN RAISE EXCEPTION 'Policy snapshot gốc phải chứa đúng 19 policy trong 8 bảng'; END IF;
 IF (SELECT count(*) FROM private.phase1_trigger_snapshot)<>12
 OR (SELECT count(*) FROM private.phase1_table_acl_snapshot)<>8
 OR (SELECT count(*) FROM private.phase1_post_function_snapshot)<>18
 OR (SELECT count(*) FROM private.phase1_post_policy_snapshot)<>21
 OR (SELECT count(*) FROM private.phase1_post_trigger_snapshot)<>24
 OR (SELECT count(*) FROM private.phase1_post_table_acl_snapshot)<>9
 THEN RAISE EXCEPTION 'Snapshot trước/sau migration không đúng số object đã audit'; END IF;
END $$;


-- ARCHIVE BẮT BUỘC: phase-1-staging-archive.sql phải chạy trước, đã verified, và
-- dữ liệu không đổi kể từ lúc archive (số dòng + hash từng bảng khớp). Nếu có ghi
-- mới sau archive -> dừng; chạy lại archive theo quy trình xử lý dữ liệu riêng.
DO $$ DECLARE r record; n bigint; h text; BEGIN
 IF to_regclass('private.phase1_archive_manifest') IS NULL THEN
   RAISE EXCEPTION 'Chưa có archive đã xác minh (phase-1-staging-archive.sql)'; END IF;
 IF NOT EXISTS (SELECT 1 FROM private.phase1_archive_manifest)
 OR EXISTS (SELECT 1 FROM private.phase1_archive_manifest WHERE NOT verified) THEN
   RAISE EXCEPTION 'Archive chưa verified'; END IF;
 FOR r IN SELECT * FROM private.phase1_archive_manifest LOOP
   EXECUTE format('SELECT count(*), md5(coalesce(string_agg(to_jsonb(t)::text, %L ORDER BY to_jsonb(t)::text), %L)) FROM %s t',
     '|', '', r.source_table) INTO n, h;
   IF n <> r.row_count OR h <> r.row_hash THEN
     RAISE EXCEPTION 'Dữ liệu % đã đổi sau archive; rollback dừng, không xóa dữ liệu mới', r.source_table;
   END IF;
 END LOOP;
END $$;

-- ============================================================================
-- 2. PREFLIGHT DRIFT SAU MIGRATION — KHÔNG GHI ĐÈ THAY ĐỔI CHƯA ĐƯỢC DUYỆT
-- ============================================================================
-- Function: OID phát hiện drop/recreate; definition, body, ACL, owner và config
-- phát hiện sửa tại chỗ. Đếm scope phát hiện overload/object được thêm hoặc xóa.
DO $$ BEGIN
 IF EXISTS (
   SELECT 1 FROM private.phase1_post_function_snapshot s
   LEFT JOIN pg_catalog.pg_proc p ON p.oid=s.function_oid
   WHERE p.oid IS NULL OR pg_get_functiondef(p.oid) IS DISTINCT FROM s.definition
     OR md5(p.prosrc) IS DISTINCT FROM s.body_md5
     OR p.proacl::text IS DISTINCT FROM s.original_acl
     OR pg_get_userbyid(p.proowner) IS DISTINCT FROM s.owner
     OR p.prosecdef IS DISTINCT FROM s.security_definer
     OR p.proconfig IS DISTINCT FROM s.config
     OR p.proname IS DISTINCT FROM s.function_name
     OR pg_get_function_identity_arguments(p.oid) IS DISTINCT FROM s.identity_arguments
 ) OR (SELECT count(*) FROM pg_catalog.pg_proc p
   JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
   WHERE p.prokind='f' AND ((n.nspname='public' AND p.proname IN
     ('set_updated_at','write_audit_log','guard_violation_record','handle_new_user',
      'guard_profile','list_store_employees'))
    OR (n.nspname='private' AND p.proname IN
     ('is_active_user','is_owner','has_store_access','has_store_role','has_any_access',
      'is_own_employee','can_view_compensation','is_auth_lifecycle','assert_active_writer',
      'guard_business_write','guard_employee_identity','guard_store_permission'))))
   <> (SELECT count(*) FROM private.phase1_post_function_snapshot)
 THEN RAISE EXCEPTION 'Function đã thay đổi sau Đợt 1; cần rollback riêng được duyệt'; END IF;
END $$;

-- Policy: so sánh toàn bộ schemaname/tablename/policyname/permissive/roles/cmd/
-- USING/WITH CHECK theo hai chiều; phát hiện thêm, xóa và sửa.
DO $$ BEGIN
 IF EXISTS (
   (SELECT * FROM private.phase1_post_policy_snapshot
    EXCEPT SELECT * FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename IN
     ('stores','profiles','user_roles','user_store_access','employees','employee_compensation',
      'violation_rules','violation_records','audit_logs'))
   UNION ALL
   (SELECT * FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename IN
     ('stores','profiles','user_roles','user_store_access','employees','employee_compensation',
      'violation_rules','violation_records','audit_logs')
    EXCEPT SELECT * FROM private.phase1_post_policy_snapshot)
 ) THEN RAISE EXCEPTION 'Policy/roles/USING/WITH CHECK đã đổi sau Đợt 1'; END IF;
END $$;

-- Trigger: OID, definition, bảng và function OID phải khớp post-snapshot.
DO $$ BEGIN
 IF EXISTS (
   SELECT 1 FROM private.phase1_post_trigger_snapshot s
   LEFT JOIN pg_catalog.pg_trigger t ON t.oid=s.trigger_oid
   LEFT JOIN pg_catalog.pg_class c ON c.oid=t.tgrelid
   LEFT JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
   WHERE t.oid IS NULL OR pg_get_triggerdef(t.oid) IS DISTINCT FROM s.definition
     OR t.tgname IS DISTINCT FROM s.trigger_name OR t.tgfoid IS DISTINCT FROM s.function_oid
     OR n.nspname IS DISTINCT FROM s.schema_name OR c.relname IS DISTINCT FROM s.table_name
     OR t.tgrelid IS DISTINCT FROM s.table_oid OR t.tgenabled IS DISTINCT FROM s.enabled
     OR t.tgtype IS DISTINCT FROM s.trigger_type OR t.tgnargs IS DISTINCT FROM s.nargs
     OR encode(t.tgargs,'hex') IS DISTINCT FROM s.args_hex OR t.tgattr::text IS DISTINCT FROM s.attr
     OR t.tgconstraint IS DISTINCT FROM s.constraint_oid OR t.tgdeferrable IS DISTINCT FROM s.deferrable
     OR t.tginitdeferred IS DISTINCT FROM s.initdeferred OR (t.tgqual IS NOT NULL) IS DISTINCT FROM s.has_when
 ) OR (SELECT count(*) FROM pg_catalog.pg_trigger t
   JOIN pg_catalog.pg_class c ON c.oid=t.tgrelid
   JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
   WHERE NOT t.tgisinternal AND ((n.nspname='public' AND c.relname IN
     ('stores','profiles','user_roles','user_store_access','employees','employee_compensation',
      'violation_rules','violation_records','audit_logs'))
    OR (n.nspname='auth' AND c.relname='users')))
   <> (SELECT count(*) FROM private.phase1_post_trigger_snapshot)
 THEN RAISE EXCEPTION 'Trigger đã thay đổi sau Đợt 1; rollback dừng'; END IF;
END $$;

-- ACL/RLS của 9 bảng trong phạm vi cũng là baseline bắt buộc.
DO $$ BEGIN
 IF EXISTS (
   SELECT 1 FROM private.phase1_post_table_acl_snapshot s
   LEFT JOIN pg_catalog.pg_class c ON c.oid=s.table_oid
   LEFT JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
   WHERE c.oid IS NULL OR c.relacl::text IS DISTINCT FROM s.table_acl
     OR c.relrowsecurity IS DISTINCT FROM s.relrowsecurity
     OR c.relforcerowsecurity IS DISTINCT FROM s.relforcerowsecurity
     OR n.nspname IS DISTINCT FROM s.schema_name OR c.relname IS DISTINCT FROM s.table_name
     OR pg_get_userbyid(c.relowner) IS DISTINCT FROM s.table_owner
 ) OR (SELECT count(*) FROM pg_catalog.pg_class c
   JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
   WHERE n.nspname='public' AND c.relname IN
    ('stores','profiles','user_roles','user_store_access','employees','employee_compensation',
     'violation_rules','violation_records','audit_logs'))
   <> (SELECT count(*) FROM private.phase1_post_table_acl_snapshot)
 THEN RAISE EXCEPTION 'ACL/RLS bảng đã thay đổi sau Đợt 1; rollback dừng'; END IF;
END $$;

-- ACL cấp cột: so sánh hai chiều với post-snapshot; không tự khôi phục, chỉ dừng.
DO $$ BEGIN
  IF EXISTS (
    (SELECT table_oid,schema_name::text,table_name::text,attnum,column_name,column_acl FROM private.phase1_post_column_acl_snapshot
     EXCEPT (SELECT c.oid AS table_oid,n.nspname::text AS schema_name,c.relname::text AS table_name,a.attnum,
      a.attname::text AS column_name,a.attacl::text AS column_acl
    FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class c ON c.oid=a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND a.attnum>0 AND NOT a.attisdropped AND a.attacl IS NOT NULL
      AND c.relname IN ('stores','profiles','user_roles','user_store_access','employees','employee_compensation',
       'violation_rules','violation_records','audit_logs')))
    UNION ALL
    ((SELECT c.oid AS table_oid,n.nspname::text AS schema_name,c.relname::text AS table_name,a.attnum,
      a.attname::text AS column_name,a.attacl::text AS column_acl
    FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class c ON c.oid=a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND a.attnum>0 AND NOT a.attisdropped AND a.attacl IS NOT NULL
      AND c.relname IN ('stores','profiles','user_roles','user_store_access','employees','employee_compensation',
       'violation_rules','violation_records','audit_logs')) EXCEPT SELECT table_oid,schema_name::text,table_name::text,attnum,column_name,column_acl FROM private.phase1_post_column_acl_snapshot)
  ) THEN RAISE EXCEPTION 'ACL cấp cột đã thay đổi sau Đợt 1; rollback dừng'; END IF;
END $$;

-- Không tự gộp role nhiều cửa hàng thành global role khi quyền đã thay đổi.
DO $$ BEGIN
 IF EXISTS ((SELECT user_id,store_id,role,can_view_compensation FROM public.user_store_access
   EXCEPT SELECT user_id,store_id,role,can_view_compensation FROM private.phase1_mapping_snapshot)
   UNION ALL (SELECT user_id,store_id,role,can_view_compensation FROM private.phase1_mapping_snapshot
   EXCEPT SELECT user_id,store_id,role,can_view_compensation FROM public.user_store_access))
 OR EXISTS ((SELECT user_id,role FROM public.user_roles
   EXCEPT SELECT user_id,role FROM private.phase1_roles_snapshot WHERE role='owner')
   UNION ALL (SELECT user_id,role FROM private.phase1_roles_snapshot WHERE role='owner'
   EXCEPT SELECT user_id,role FROM public.user_roles))
 THEN RAISE EXCEPTION 'Quyền đã thay đổi sau Đợt 1; cần mapping rollback riêng được duyệt'; END IF;
END $$;

-- ============================================================================
-- 3. ARCHIVE DỮ LIỆU HIỆN TẠI — GIỮ SAU COMMIT, KHÔNG GHI ĐÈ
-- ============================================================================
CREATE TABLE private.phase1_rollback_compensation_archive AS TABLE public.employee_compensation;
CREATE TABLE private.phase1_rollback_roles_archive AS TABLE public.user_roles;
CREATE TABLE private.phase1_rollback_access_archive AS TABLE public.user_store_access;
REVOKE ALL ON ALL TABLES IN SCHEMA private FROM PUBLIC,anon,authenticated,service_role;

ALTER TABLE public.employees ADD COLUMN base_salary numeric(12,0), ADD COLUMN hourly_rate numeric(12,0);
-- Giá trị hiện tại ưu tiên; snapshot gốc chỉ là fallback cho dòng không còn compensation.
UPDATE public.employees e SET base_salary=s.base_salary,hourly_rate=s.hourly_rate
FROM private.phase1_compensation_snapshot s WHERE e.id=s.employee_id;
UPDATE public.employees e SET base_salary=c.base_salary,hourly_rate=c.hourly_rate
FROM public.employee_compensation c WHERE e.id=c.employee_id;
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM public.employee_compensation c LEFT JOIN public.employees e ON e.id=c.employee_id
 WHERE e.id IS NULL OR e.base_salary IS DISTINCT FROM c.base_salary OR e.hourly_rate IS DISTINCT FROM c.hourly_rate)
 THEN RAISE EXCEPTION 'Không khôi phục đủ lương hiện tại'; END IF;
END $$;

-- ============================================================================
-- 4. LOẠI OBJECT ĐỢT 1 VÀ KHÔI PHỤC FUNCTION/POLICY GỐC TỪ SNAPSHOT
-- ============================================================================
DO $$ DECLARE r record; BEGIN
 FOR r IN SELECT * FROM pg_catalog.pg_policies WHERE schemaname='public'
 AND tablename IN ('employees','employee_compensation','stores','profiles','user_roles',
   'user_store_access','violation_rules','violation_records','audit_logs') LOOP
 EXECUTE format('DROP POLICY %I ON public.%I',r.policyname,r.tablename);
 END LOOP;
END $$;
DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['stores','profiles','user_roles','user_store_access','employees',
 'employee_compensation','violation_rules','violation_records'] LOOP
 EXECUTE format('DROP TRIGGER trg_phase1_active_writer ON public.%I',t);
 END LOOP;
END $$;
DROP TRIGGER trg_phase1_employee_identity ON public.employees;
DROP TRIGGER trg_phase1_store_permission ON public.user_store_access;
DROP FUNCTION public.list_store_employees(uuid);

-- pg_get_functiondef trả CREATE OR REPLACE; ba helper đã bị migration DROP sẽ được tạo lại.
DO $$ DECLARE r record; a record; BEGIN
 FOR r IN SELECT * FROM private.phase1_function_snapshot ORDER BY
 CASE WHEN function_name='has_role' THEN 0 WHEN function_name LIKE 'has_store_%' THEN 1 ELSE 2 END LOOP
 EXECUTE r.definition;
 EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated,service_role',r.signature);
 FOR a IN SELECT * FROM pg_catalog.aclexplode(coalesce(r.original_acl::aclitem[],
   pg_catalog.acldefault('f',(SELECT oid FROM pg_catalog.pg_roles WHERE rolname=r.owner)))) LOOP
 IF a.privilege_type='EXECUTE' THEN
 EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO %s%s',r.signature,
 CASE WHEN a.grantee=0 THEN 'PUBLIC' ELSE quote_ident(pg_catalog.pg_get_userbyid(a.grantee)) END,
 CASE WHEN a.is_grantable THEN ' WITH GRANT OPTION' ELSE '' END);
 END IF;
 END LOOP;
 END LOOP;
END $$;

ALTER TABLE public.user_roles DROP CONSTRAINT user_roles_owner_only;
INSERT INTO public.user_roles(id,user_id,role,created_at)
SELECT id,user_id,role,created_at FROM private.phase1_roles_snapshot WHERE role<>'owner';
ALTER TABLE public.user_store_access DROP CONSTRAINT usa_compensation_manager_only,
 DROP CONSTRAINT user_store_access_role_check;
DROP INDEX public.idx_usa_store_role;
ALTER TABLE public.user_store_access DROP COLUMN role,DROP COLUMN can_view_compensation;

-- Archive đã đối chiếu; giữ dữ liệu mới trước khi loại bảng lương.
DO $$ BEGIN
 IF EXISTS ((SELECT * FROM public.employee_compensation EXCEPT SELECT * FROM private.phase1_rollback_compensation_archive)
 UNION ALL (SELECT * FROM private.phase1_rollback_compensation_archive EXCEPT SELECT * FROM public.employee_compensation))
 THEN RAISE EXCEPTION 'Archive lương không khớp'; END IF;
END $$;
-- Hai trigger trên employee_compensation được xóa cùng bảng; snapshot post giữ definition.
DROP TABLE public.employee_compensation;

-- Tái tạo đầy đủ 19 policy gốc với đúng roles/USING/WITH CHECK.
DO $$ DECLARE r record; role_list text; BEGIN
 FOR r IN SELECT * FROM private.phase1_policy_snapshot LOOP
 SELECT string_agg(CASE WHEN x='public' THEN 'PUBLIC' ELSE quote_ident(x) END,',')
 INTO role_list FROM unnest(r.roles) x;
 EXECUTE format('CREATE POLICY %I ON %I.%I AS %s FOR %s TO %s%s%s',
 r.policyname,r.schemaname,r.tablename,r.permissive,r.cmd,role_list,
 CASE WHEN r.qual IS NULL THEN '' ELSE ' USING ('||r.qual||')' END,
 CASE WHEN r.with_check IS NULL THEN '' ELSE ' WITH CHECK ('||r.with_check||')' END);
 END LOOP;
END $$;

-- Không giữ helper có thân hàm tham chiếu role/cột đã rollback.
DROP FUNCTION private.guard_employee_identity();
DROP FUNCTION private.guard_store_permission();
DROP FUNCTION private.guard_business_write();
DROP FUNCTION private.assert_active_writer(text,text);
DROP FUNCTION private.is_auth_lifecycle(text,text);
DROP FUNCTION private.can_view_compensation(uuid);
DROP FUNCTION private.is_own_employee(uuid);
DROP FUNCTION private.has_store_role(uuid,public.app_role[]);
DROP FUNCTION private.has_store_access(uuid);
DROP FUNCTION private.has_any_access();
DROP FUNCTION private.is_owner();
DROP FUNCTION private.is_active_user();

-- ============================================================================
-- 4b. KHÔI PHỤC DEFAULT PRIVILEGES CỦA postgres TỪ SNAPSHOT
-- ============================================================================
ALTER DEFAULT PRIVILEGES FOR ROLE postgres GRANT EXECUTE ON FUNCTIONS TO PUBLIC;
DO $$ DECLARE s record; a record; kind text; BEGIN
 FOR s IN SELECT * FROM private.phase1_default_acl_snapshot
   WHERE schema_name IN ('public','private') AND objtype IN ('r','S','f') LOOP
  kind := CASE s.objtype WHEN 'r' THEN 'TABLES' WHEN 'S' THEN 'SEQUENCES' ELSE 'FUNCTIONS' END;
  FOR a IN SELECT * FROM pg_catalog.aclexplode(s.acl::aclitem[]) WHERE grantee <> 'postgres'::regrole LOOP
   EXECUTE format('ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA %I GRANT %s ON %s TO %s',
     s.schema_name, a.privilege_type, kind,
     CASE WHEN a.grantee=0 THEN 'PUBLIC' ELSE quote_ident(pg_catalog.pg_get_userbyid(a.grantee)) END);
  END LOOP;
 END LOOP;
END $$;

-- ============================================================================
-- 5. HẬU KIỂM ĐỐI CHIẾU VỚI SNAPSHOT GỐC — LỖI HOÀN TÁC CẢ ROLLBACK
-- ============================================================================
DO $$ BEGIN
 IF EXISTS (
   (SELECT * FROM private.phase1_policy_snapshot
    EXCEPT SELECT * FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename IN
     ('stores','profiles','user_roles','user_store_access','employees',
      'violation_rules','violation_records','audit_logs'))
   UNION ALL
   (SELECT * FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename IN
     ('stores','profiles','user_roles','user_store_access','employees',
      'violation_rules','violation_records','audit_logs')
    EXCEPT SELECT * FROM private.phase1_policy_snapshot)
 ) THEN RAISE EXCEPTION 'Policy khôi phục không khớp snapshot gốc'; END IF;
 IF EXISTS (
   SELECT 1 FROM private.phase1_function_snapshot s
   LEFT JOIN pg_catalog.pg_proc p ON p.oid=to_regprocedure(s.signature)
   WHERE p.oid IS NULL OR pg_get_functiondef(p.oid) IS DISTINCT FROM s.definition
     OR md5(p.prosrc) IS DISTINCT FROM s.body_md5
     OR p.proacl::text IS DISTINCT FROM s.original_acl
     OR pg_get_userbyid(p.proowner) IS DISTINCT FROM s.owner
     OR p.prosecdef IS DISTINCT FROM s.security_definer OR p.proconfig IS DISTINCT FROM s.config
 ) THEN RAISE EXCEPTION 'Function khôi phục không khớp definition/ACL gốc'; END IF;
 IF EXISTS (
   SELECT 1 FROM private.phase1_trigger_snapshot s
   LEFT JOIN pg_catalog.pg_trigger t ON t.oid=s.trigger_oid
   WHERE t.oid IS NULL OR pg_get_triggerdef(t.oid) IS DISTINCT FROM s.definition
     OR t.tgfoid IS DISTINCT FROM s.function_oid OR t.tgenabled IS DISTINCT FROM s.enabled
     OR t.tgtype IS DISTINCT FROM s.trigger_type OR t.tgrelid IS DISTINCT FROM s.table_oid
 ) OR (SELECT count(*) FROM pg_catalog.pg_trigger t
   JOIN pg_catalog.pg_class c ON c.oid=t.tgrelid
   JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
   WHERE NOT t.tgisinternal AND ((n.nspname='public' AND c.relname IN
     ('stores','profiles','user_roles','user_store_access','employees',
      'violation_rules','violation_records','audit_logs'))
    OR (n.nspname='auth' AND c.relname='users')))
   <> (SELECT count(*) FROM private.phase1_trigger_snapshot)
 THEN RAISE EXCEPTION 'Trigger khôi phục không khớp snapshot gốc'; END IF;
 IF EXISTS (
   SELECT 1 FROM private.phase1_table_acl_snapshot s
   LEFT JOIN pg_catalog.pg_class c ON c.oid=s.table_oid
   WHERE c.oid IS NULL OR c.relacl::text IS DISTINCT FROM s.table_acl
     OR c.relrowsecurity IS DISTINCT FROM s.relrowsecurity
     OR c.relforcerowsecurity IS DISTINCT FROM s.relforcerowsecurity
     OR pg_get_userbyid(c.relowner) IS DISTINCT FROM s.table_owner
 ) THEN RAISE EXCEPTION 'ACL/RLS bảng khôi phục không khớp snapshot gốc'; END IF;
 -- Cột lương được ADD lại (attnum mới): so ACL cột gốc theo tên bảng/cột, hai chiều.
 IF EXISTS (
   (SELECT table_name::text,column_name,column_acl FROM private.phase1_column_acl_snapshot
    EXCEPT (SELECT c.relname::text AS table_name,a.attname::text AS column_name,a.attacl::text AS column_acl
    FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class c ON c.oid=a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND a.attnum>0 AND NOT a.attisdropped AND a.attacl IS NOT NULL
      AND c.relname IN ('stores','profiles','user_roles','user_store_access','employees',
       'violation_rules','violation_records','audit_logs')))
   UNION ALL
   ((SELECT c.relname::text AS table_name,a.attname::text AS column_name,a.attacl::text AS column_acl
    FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class c ON c.oid=a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND a.attnum>0 AND NOT a.attisdropped AND a.attacl IS NOT NULL
      AND c.relname IN ('stores','profiles','user_roles','user_store_access','employees',
       'violation_rules','violation_records','audit_logs')) EXCEPT SELECT table_name::text,column_name,column_acl FROM private.phase1_column_acl_snapshot)
 ) THEN RAISE EXCEPTION 'ACL cấp cột khôi phục không khớp snapshot gốc'; END IF;
 IF EXISTS ((SELECT id,user_id,role,created_at FROM public.user_roles
   EXCEPT SELECT id,user_id,role,created_at FROM private.phase1_roles_snapshot)
   UNION ALL (SELECT id,user_id,role,created_at FROM private.phase1_roles_snapshot
   EXCEPT SELECT id,user_id,role,created_at FROM public.user_roles))
 THEN RAISE EXCEPTION 'user_roles không khớp snapshot gốc'; END IF;
 IF to_regclass('public.employee_compensation') IS NOT NULL
 OR to_regprocedure('public.list_store_employees(uuid)') IS NOT NULL
 OR EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public'
   AND table_name='user_store_access' AND column_name IN ('role','can_view_compensation'))
 OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger WHERE tgrelid='auth.users'::regclass
   AND tgname='on_auth_user_created' AND tgfoid='public.handle_new_user()'::regprocedure)
 THEN RAISE EXCEPTION 'Object Đợt 1 chưa được loại bỏ đầy đủ hoặc Auth trigger sai'; END IF;
END $$;
DO $$ BEGIN
 IF EXISTS ((SELECT namespace_oid, objtype, acl FROM private.phase1_default_acl_snapshot
   EXCEPT SELECT d.defaclnamespace, d.defaclobjtype::text, d.defaclacl::text FROM pg_catalog.pg_default_acl d
   WHERE d.defaclrole='postgres'::regrole)
  UNION ALL (SELECT d.defaclnamespace, d.defaclobjtype::text, d.defaclacl::text FROM pg_catalog.pg_default_acl d
   WHERE d.defaclrole='postgres'::regrole
   EXCEPT SELECT namespace_oid, objtype, acl FROM private.phase1_default_acl_snapshot))
 THEN RAISE EXCEPTION 'Default privileges postgres không khớp snapshot gốc'; END IF;
END $$;
COMMIT;

-- Giữ private schema, private.phase1_* và archive; helper nghiệp vụ Đợt 1 đã loại.
-- Default privileges của private schema và ACL schema được giữ cho snapshot; không khôi phục
-- trạng thái "schema chưa tồn tại". Client/service_role không có quyền trên các bảng snapshot.
-- Rollback tái lập cả rủi ro lương/role/ACL cũ; không phải phương án dùng lâu dài.
-- Snapshot trong cùng database không thay thế backup độc lập/PITR.
