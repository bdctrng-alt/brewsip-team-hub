-- BREWSIP ĐỢT 1 — CHUẨN BỊ ROLLBACK/RESET TRÊN STAGING SAU BOOTSTRAP. BẢN NHÁP, CHƯA CHẠY.
-- CHỈ STAGING (tosgmbcoylnkkktkqtwp). Tuyệt đối không chạy trên Production.
-- Bối cảnh: Staging ban đầu không có Owner -> phase1_roles_snapshot rỗng. Bootstrap thêm
-- 1 dòng user_roles + audit_logs. Rollback (đúng thiết kế, fail-closed) sẽ dừng vì
-- user_roles khác snapshot và dữ liệu khác archive. File này KHÔNG nới lỏng rollback:
-- nó đưa dữ liệu quyền về đúng snapshot một cách có audit, rồi buộc archive lại.
-- Thứ tự: (1) UNINSTALL last-owner guard -> (2) file này -> (3) phase-1-staging-archive.sql
--   -> (4) phase-1-security-rollback.sql. Reset sạch từ đầu: sau (4) dùng backup/PITR
--   hoặc tạo lại project Staging; KHÔNG xóa audit_logs để "làm sạch".
BEGIN;
SET LOCAL search_path = '';
-- Người chạy phải tự đặt dấu xác nhận môi trường trong cùng phiên.
SELECT pg_catalog.set_config('brewsip.confirm_staging_reset', 'THAY_BANG_tosgmbcoylnkkktkqtwp', true);
DO $$ DECLARE _sfx text := to_char(clock_timestamp(),'YYYYMMDDHH24MISS'); t text; BEGIN
  IF session_user <> 'postgres' OR auth.uid() IS NOT NULL OR auth.role() IS NOT NULL THEN
    RAISE EXCEPTION 'Chỉ postgres, không JWT'; END IF;
  IF current_setting('brewsip.confirm_staging_reset') <> 'tosgmbcoylnkkktkqtwp' THEN
    RAISE EXCEPTION 'Chưa xác nhận đây là Staging'; END IF;
  IF to_regprocedure('private.guard_last_owner()') IS NOT NULL THEN
    RAISE EXCEPTION 'Gỡ last-owner guard (khối UNINSTALL) trước'; END IF;
  IF to_regclass('private.phase1_roles_snapshot') IS NULL THEN
    RAISE EXCEPTION 'Thiếu snapshot Đợt 1'; END IF;
  -- Chỉ được bỏ các Owner do bootstrap/Owner cấp sau migration; mọi khác biệt khác -> dừng.
  IF EXISTS (SELECT user_id, role FROM private.phase1_roles_snapshot WHERE role='owner'
             EXCEPT SELECT user_id, role FROM public.user_roles) THEN
    RAISE EXCEPTION 'Owner gốc đã mất; không tự sửa, xử lý thủ công'; END IF;
  IF EXISTS (SELECT 1 FROM public.user_roles WHERE role<>'owner') THEN
    RAISE EXCEPTION 'user_roles có role không phải owner; sai trạng thái Đợt 1'; END IF;

  LOCK TABLE public.user_roles IN ACCESS EXCLUSIVE MODE;
  -- Lưu lại trước khi thu hồi; write_audit_log còn ghi DELETE từng dòng (actor_id NULL).
  EXECUTE format('CREATE TABLE private.%I AS SELECT * FROM public.user_roles ur WHERE NOT EXISTS
    (SELECT 1 FROM private.phase1_roles_snapshot s WHERE s.user_id=ur.user_id AND s.role=ur.role)',
    'phase1_reset_revoked_owners_'||_sfx);
  DELETE FROM public.user_roles ur WHERE NOT EXISTS
    (SELECT 1 FROM private.phase1_roles_snapshot s WHERE s.user_id=ur.user_id AND s.role=ur.role);
  INSERT INTO public.audit_logs(actor_id, action, table_name, record_id, new_data)
  VALUES (NULL, 'STAGING_RESET_OWNERS', 'user_roles', NULL,
    jsonb_build_object('executed_by_db_role', session_user, 'saved_in',
      'private.phase1_reset_revoked_owners_'||_sfx, 'executed_at', now()));

  -- Archive cũ không còn khớp: đổi tên (giữ lại), không xóa, để archive chạy lại.
  IF to_regclass('private.phase1_archive_manifest') IS NOT NULL THEN
    FOR t IN SELECT c.relname FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n
      ON n.oid=c.relnamespace WHERE n.nspname='private' AND c.relkind='r'
      AND c.relname LIKE 'phase1\_archive\_%' LOOP
      EXECUTE format('ALTER TABLE private.%I RENAME TO %I', t, left(t,40)||'_old_'||_sfx);
    END LOOP;
  END IF;
  EXECUTE format('REVOKE ALL ON private.%I FROM PUBLIC, anon, authenticated, service_role',
    'phase1_reset_revoked_owners_'||_sfx);

  IF EXISTS ((SELECT user_id, role FROM public.user_roles
      EXCEPT SELECT user_id, role FROM private.phase1_roles_snapshot WHERE role='owner')
    UNION ALL (SELECT user_id, role FROM private.phase1_roles_snapshot WHERE role='owner'
      EXCEPT SELECT user_id, role FROM public.user_roles)) THEN
    RAISE EXCEPTION 'user_roles chưa khớp snapshot'; END IF;
END $$;
COMMIT;
-- Sau đó: chạy phase-1-staging-archive.sql (tạo manifest mới), rồi rollback.
-- audit_logs giữ nguyên: BOOTSTRAP_OWNER vẫn còn, nên muốn bootstrap lại trên CÙNG
-- database phải khôi phục backup/PITR trước migration hoặc tạo lại project Staging.
