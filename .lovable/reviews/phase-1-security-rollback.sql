-- BREWSIP ĐỢT 1 — ROLLBACK NHÁP, CHƯA KIỂM THỬ, KHÔNG CHẠY PRODUCTION.
-- DB admin chạy trong maintenance window sau backup độc lập và kiểm thử staging.
-- Dừng nếu quyền đã thay đổi sau migration: không âm thầm mất hoặc mở rộng role.
BEGIN;
LOCK TABLE public.stores, public.profiles, public.user_roles, public.user_store_access,
 public.employees, public.employee_compensation, public.violation_records,
 public.violation_rules, public.audit_logs IN ACCESS EXCLUSIVE MODE;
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
-- Dừng an toàn nếu archive đã tồn tại (rollback từng chạy/commit một phần thủ công);
-- không ghi đè. Rollback là một transaction: lỗi giữa chừng hoàn tác cả archive, nên
-- có thể chạy lại sau khi sửa nguyên nhân mà không mất dữ liệu.
DO $$ BEGIN
 IF to_regclass('private.phase1_rollback_compensation_archive') IS NOT NULL
 OR to_regclass('private.phase1_rollback_roles_archive') IS NOT NULL
 OR to_regclass('private.phase1_rollback_access_archive') IS NOT NULL
 THEN RAISE EXCEPTION 'Archive rollback đã tồn tại; DB admin phải xem xét trước khi chạy lại'; END IF;
 IF EXISTS (SELECT 1 FROM private.phase1_policy_snapshot WHERE schemaname<>'public' OR tablename NOT IN
   ('stores','profiles','user_roles','user_store_access','employees','violation_rules','violation_records','audit_logs'))
 THEN RAISE EXCEPTION 'Policy snapshot chứa bảng ngoài phạm vi Đợt 1'; END IF;
 IF EXISTS (SELECT 1 FROM private.phase1_function_snapshot WHERE split_part(regexp_replace(signature,'^public\.',''),'(',1) NOT IN
   ('has_role','has_store_access','has_store_role','guard_profile','guard_violation_record',
    'handle_new_user','set_updated_at','write_audit_log'))
 THEN RAISE EXCEPTION 'Function snapshot có hàm ngoài danh sách đã audit'; END IF;
END $$;
-- Archive trước mọi thay đổi, giữ sau COMMIT; không ghi đè archive có sẵn.
CREATE TABLE private.phase1_rollback_compensation_archive AS TABLE public.employee_compensation;
CREATE TABLE private.phase1_rollback_roles_archive AS TABLE public.user_roles;
CREATE TABLE private.phase1_rollback_access_archive AS TABLE public.user_store_access;
REVOKE ALL ON ALL TABLES IN SCHEMA private FROM PUBLIC,anon,authenticated,service_role;

ALTER TABLE public.employees ADD COLUMN base_salary numeric(12,0), ADD COLUMN hourly_rate numeric(12,0);
-- Giá trị hiện tại ưu tiên; snapshot gốc là fallback cho dòng không còn compensation.
UPDATE public.employees e SET base_salary=s.base_salary,hourly_rate=s.hourly_rate
FROM private.phase1_compensation_snapshot s WHERE e.id=s.employee_id;
UPDATE public.employees e SET base_salary=c.base_salary,hourly_rate=c.hourly_rate
FROM public.employee_compensation c WHERE e.id=c.employee_id;
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM public.employee_compensation c LEFT JOIN public.employees e ON e.id=c.employee_id
 WHERE e.id IS NULL OR e.base_salary IS DISTINCT FROM c.base_salary OR e.hourly_rate IS DISTINCT FROM c.hourly_rate)
 THEN RAISE EXCEPTION 'Không khôi phục đủ lương hiện tại'; END IF;
END $$;

-- Xóa policy mới, không xóa lịch sử audit.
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

-- Khôi phục definition và ACL hàm cũ từ snapshot (không tham chiếu file ngoài).
DO $$ DECLARE r record; a record; BEGIN
 FOR r IN SELECT * FROM private.phase1_function_snapshot ORDER BY
 CASE WHEN signature LIKE '%has_role(%' THEN 0 WHEN signature LIKE '%has_store_%' THEN 1 ELSE 2 END LOOP
 EXECUTE r.definition;
 EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated,service_role',r.signature);
 FOR a IN SELECT * FROM pg_catalog.aclexplode(coalesce(r.original_acl::aclitem[],
   pg_catalog.acldefault('f',(SELECT oid FROM pg_catalog.pg_roles WHERE rolname=current_user)))) LOOP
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

-- CTAS archive đã đối chiếu, giữ dữ liệu mới trước khi loại bảng mới.
DO $$ BEGIN
 IF EXISTS ((SELECT * FROM public.employee_compensation EXCEPT SELECT * FROM private.phase1_rollback_compensation_archive)
 UNION ALL (SELECT * FROM private.phase1_rollback_compensation_archive EXCEPT SELECT * FROM public.employee_compensation))
 THEN RAISE EXCEPTION 'Archive lương không khớp'; END IF;
END $$;
DROP TABLE public.employee_compensation;

-- Tái tạo đầy đủ policy gốc với đúng roles/USING/WITH CHECK.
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
-- Hậu kiểm: đúng 19 policy gốc, trigger Auth vẫn gọi handle_new_user.
DO $$ BEGIN
 IF (SELECT count(*) FROM pg_catalog.pg_policies WHERE schemaname='public'
     AND tablename IN ('stores','profiles','user_roles','user_store_access','employees',
       'violation_rules','violation_records','audit_logs'))
   <> (SELECT count(*) FROM private.phase1_policy_snapshot)
 OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger WHERE tgrelid='auth.users'::regclass
     AND tgname='on_auth_user_created' AND tgfoid='public.handle_new_user()'::regprocedure)
 THEN RAISE EXCEPTION 'Rollback không khôi phục đủ policy/trigger Auth'; END IF;
END $$;
COMMIT;
-- Giữ private.phase1_* + archive; helper của Đợt 1 đã loại, không DROP SCHEMA.
-- Rollback tái lập cả rủi ro lương/role cũ. Không phải phương án an toàn để dùng lâu dài.
