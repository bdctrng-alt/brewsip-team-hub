-- BREWSIP ĐỢT 1 — LAST-OWNER GUARD. BẢN NHÁP, CHƯA CHẠY Ở ĐÂU CẢ.
-- Thứ tự chạy trên Staging: phase-1-security-migration.sql -> phase-1-bootstrap-owner.sql
--   -> file này. Chạy bằng postgres, một transaction.
-- Rollback: chạy khối UNINSTALL cuối file TRƯỚC phase-1-security-rollback.sql,
--   vì rollback Đợt 1 chặn trigger/function thừa so với snapshot sau migration.
-- Chính sách: nhiều Owner; luôn còn >= 1 Owner active (user_roles.role='owner'
--   VÀ profiles.is_active=true). Mọi thay đổi hợp lệ vẫn được write_audit_log ghi.
BEGIN;
SET LOCAL search_path = '';
DO $$ BEGIN
  IF session_user <> 'postgres' OR current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Chỉ chạy bằng postgres'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_constraint
      WHERE conname='user_roles_owner_only' AND conrelid='public.user_roles'::regclass) THEN
    RAISE EXCEPTION 'Đợt 1 chưa được áp dụng'; END IF;
  IF to_regprocedure('private.guard_last_owner()') IS NOT NULL THEN
    RAISE EXCEPTION 'Last-owner guard đã được cài'; END IF;
END $$;

-- Đếm Owner active, loại trừ một user (người sắp mất quyền/bị khóa/bị xóa).
-- VOLATILE để trong READ COMMITTED mỗi lần gọi lấy snapshot mới SAU khi đã giữ lock.
CREATE FUNCTION private.active_owner_count_excluding(_user uuid) RETURNS integer
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
  SELECT count(DISTINCT ur.user_id)::int
  FROM public.user_roles ur JOIN public.profiles p ON p.id = ur.user_id
  WHERE ur.role = 'owner' AND p.is_active AND ur.user_id <> _user;
$$;
REVOKE ALL ON FUNCTION private.active_owner_count_excluding(uuid) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION private.guard_last_owner() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  _victim uuid;
BEGIN
  -- Xác định thao tác nào có thể làm mất một Owner active.
  IF TG_TABLE_NAME = 'user_roles' THEN
    -- Cấp Owner (INSERT, hoặc UPDATE biến dòng thành owner): chỉ Owner active qua JWT,
    -- hoặc DB admin postgres không có JWT (quy trình bootstrap). service_role và mọi
    -- role khác bị chặn, kể cả khi RLS bị bỏ qua (BYPASSRLS).
    IF TG_OP = 'INSERT' OR (TG_OP = 'UPDATE' AND NEW.role = 'owner' AND OLD.role <> 'owner') THEN
      IF NEW.role = 'owner' AND NOT (
           (auth.uid() IS NOT NULL AND private.is_owner())
        OR (auth.uid() IS NULL AND auth.role() IS NULL
            -- current_user luôn là postgres trong SECURITY DEFINER, nên chỉ session_user
            -- phân biệt được: Data API/PostgREST luôn là authenticator.
            AND session_user = 'postgres')
      ) THEN
        RAISE EXCEPTION 'Chỉ Owner đang hoạt động hoặc DB admin (bootstrap) được cấp quyền Owner'
          USING ERRCODE = 'insufficient_privilege'; END IF;
      IF TG_OP = 'INSERT' THEN RETURN NEW; END IF;
    END IF;
    -- user_id bất biến với MỌI người gọi: chặn "chuyển" Owner bằng UPDATE user_id,
    -- vốn né được kiểm tra cấp quyền khi hệ có >= 2 Owner. Chuyển quyền hợp lệ =
    -- Owner active INSERT dòng mới cho người nhận, rồi DELETE dòng cũ (có audit).
    IF TG_OP = 'UPDATE' AND NEW.user_id IS DISTINCT FROM OLD.user_id THEN
      RAISE EXCEPTION 'Không được đổi user_id trên user_roles; hãy cấp mới rồi thu hồi'
        USING ERRCODE = 'insufficient_privilege'; END IF;
    IF OLD.role <> 'owner' THEN
      IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW; END IF;
    IF TG_OP = 'UPDATE' AND NEW.role = OLD.role THEN
      RETURN NEW; END IF;
    _victim := OLD.user_id;
  ELSIF TG_TABLE_NAME = 'profiles' THEN
    IF TG_OP = 'UPDATE' AND NOT (OLD.is_active AND NOT NEW.is_active) THEN
      RETURN NEW; END IF;
    _victim := OLD.id;
  ELSE
    RAISE EXCEPTION 'guard_last_owner gắn sai bảng %', TG_TABLE_NAME;
  END IF;

  -- Người bị tác động không phải Owner active thì không ảnh hưởng.
  IF NOT EXISTS (SELECT 1 FROM public.user_roles ur JOIN public.profiles p ON p.id=ur.user_id
      WHERE ur.user_id=_victim AND ur.role='owner' AND p.is_active) THEN
    IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW; END IF;

  -- Snapshot cố định (REPEATABLE READ/SERIALIZABLE) không thấy commit song song -> từ chối.
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Thay đổi Owner chỉ được thực hiện ở READ COMMITTED'; END IF;
  -- Tuần tự hóa mọi thao tác làm giảm số Owner; lock nhả khi COMMIT/ROLLBACK.
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('brewsip.owner_set'));
  IF private.active_owner_count_excluding(_victim) < 1 THEN
    RAISE EXCEPTION 'Không thể thực hiện: hệ thống phải còn ít nhất một Owner đang hoạt động'
      USING ERRCODE = 'check_violation';
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.guard_last_owner() FROM PUBLIC, anon, authenticated, service_role;

-- Row trigger chạy cả khi xóa do FK CASCADE (auth.users -> profiles/user_roles),
-- nên xóa tài khoản Auth của Owner cuối cùng cũng bị hủy toàn bộ transaction.
CREATE TRIGGER trg_last_owner_roles BEFORE INSERT OR UPDATE OR DELETE ON public.user_roles
FOR EACH ROW EXECUTE FUNCTION private.guard_last_owner();
CREATE TRIGGER trg_last_owner_profiles BEFORE UPDATE OF is_active OR DELETE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION private.guard_last_owner();

-- Hậu kiểm
DO $$ BEGIN
  IF private.active_owner_count_excluding('00000000-0000-0000-0000-000000000000') < 1 THEN
    RAISE EXCEPTION 'Chưa có Owner active; chạy bootstrap trước'; END IF;
  IF has_function_privilege('authenticated','private.guard_last_owner()','EXECUTE')
  OR has_function_privilege('service_role','private.guard_last_owner()','EXECUTE')
  OR has_function_privilege('anon','private.active_owner_count_excluding(uuid)','EXECUTE')
  OR has_function_privilege('authenticated','private.active_owner_count_excluding(uuid)','EXECUTE')
  THEN RAISE EXCEPTION 'Guard last-owner gọi được từ client/backend'; END IF;
  IF (SELECT count(*) FROM pg_catalog.pg_trigger WHERE tgname IN
      ('trg_last_owner_roles','trg_last_owner_profiles') AND tgenabled='O') <> 2 THEN
    RAISE EXCEPTION 'Thiếu trigger last-owner'; END IF;
END $$;
COMMIT;

-- ============================================================================
-- UNINSTALL (khi cần rollback Đợt 1 hoặc reset Staging; chạy riêng, bằng postgres)
-- Không xóa audit_logs. Sau UNINSTALL, phase-1-security-rollback.sql kiểm trigger/function
-- thừa bằng đếm so với post-snapshot nên guard BẮT BUỘC phải gỡ trước.
-- ============================================================================
-- BEGIN;
-- DROP TRIGGER trg_last_owner_roles ON public.user_roles;
-- DROP TRIGGER trg_last_owner_profiles ON public.profiles;
-- DROP FUNCTION private.guard_last_owner();
-- DROP FUNCTION private.active_owner_count_excluding(uuid);
-- COMMIT;
