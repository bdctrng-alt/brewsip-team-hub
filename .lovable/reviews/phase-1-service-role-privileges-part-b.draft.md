# Phase 1 — Service-role Part B (bản đề xuất)

> **TRẠNG THÁI: NOT APPROVED — DO NOT RUN.**
> Đây không phải file thực thi. Part B chưa được phê duyệt và chưa được triển khai ở bất kỳ database nào.
> Chỉ xem xét sau khi có kết quả Part A (READ-ONLY) trên Staging và đã rà soát mã backend.

## 1. Rủi ro còn lại khi giữ quyền hiện tại
- Nếu `service_role` vẫn giữ INSERT/UPDATE trên `user_store_access`, backend có thể đổi role cửa hàng và cờ `can_view_compensation` của bất kỳ ai. BYPASSRLS nên RLS không chặn; chỉ trigger (ví dụ `guard_store_permission`) có thể chặn, tùy nhánh xử lý khi không có JWT người dùng.
- Nếu `service_role` vẫn giữ SELECT/INSERT/UPDATE trên `employee_compensation`, backend đọc và ghi được dữ liệu lương.
- **SQL đề xuất bên dưới VẪN GIỮ** SELECT/INSERT/UPDATE của `service_role` trên `employee_compensation` (chỉ thu hồi DELETE, TRUNCATE, REFERENCES, TRIGGER, MAINTAIN). Không có lệnh nào tự thu hồi quyền đọc/ghi lương khi backend không cần; muốn thu hồi phải thêm lệnh riêng và duyệt riêng.
- Cần đọc và rà soát mọi Edge Function/mã backend dùng key `service_role`, xác minh từng thao tác đều kiểm tra quyền người gọi (JWT đã xác thực, role tại đúng cửa hàng). **Chưa đọc mã backend nên không được khẳng định là an toàn.** Hiện repository chưa có Edge Function nào; kết luận này phải làm lại khi có.

## 2. Tác động tới rollback Phase 1
- Part B thay đổi ACL **sau** migration. Rollback Phase 1 hiện so khớp ACL với snapshot hậu migration (`phase1_post_*`), nên sau Part B rollback sẽ dừng (fail-closed).
- Trước khi dùng rollback Phase 1 phải có rollback riêng cho Part B (khôi phục chính xác ACL bảng, cột, default privileges về snapshot hậu migration), hoặc quy trình khôi phục quyền đã kiểm thử. Không được giả định rollback hiện tại tự xử lý.

## 3. SQL đề xuất (để xem xét, không chạy)
```sql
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
  FOREACH t IN ARRAY ARRAY['SELECT','INSERT','UPDATE'] LOOP
    IF NOT has_table_privilege('service_role','public.employees', t) THEN
      RAISE EXCEPTION 'Backend thiếu quyền % trên employees', t; END IF;
  END LOOP;
END $$;
COMMIT;

```

## 4. Phân biệt actor trong audit (đề xuất Đợt 2)
```text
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
```
