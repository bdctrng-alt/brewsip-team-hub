-- BREWSIP — ĐỢT 1: BẢO MẬT NHÂN SỰ VÀ PHÂN QUYỀN
-- BẢN NHÁP ĐỂ XEM XÉT. CHƯA ĐƯỢC CHẠY TRÊN SUPABASE.
-- Phạm vi: tách lương, role theo cửa hàng, khóa tài khoản không hoạt động.
-- Không thay đổi quy trình duyệt/xóa biên bản vi phạm ngoài việc cập nhật helper.
-- Không tạo tài khoản, không cấp Owner, không tạo dữ liệu nhân sự.

BEGIN;

-- ============================================================================
-- 1. KIỂM TRA ĐIỀU KIỆN ĐẦU VÀO VÀ TẠO SNAPSHOT TẠM
-- ============================================================================

-- Không tự đoán khi một người có nhiều global role: cần mapping thủ công trước.
DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM public.user_roles ur
    JOIN public.user_store_access usa ON usa.user_id = ur.user_id
    WHERE ur.role <> 'owner'
    GROUP BY ur.user_id
    HAVING count(DISTINCT ur.role) > 1
  ) THEN
    RAISE EXCEPTION 'Không thể tự chuyển role: có người dùng mang nhiều role toàn hệ thống. Hãy gán role cho từng cửa hàng trước.';
  END IF;

  -- Mỗi dòng quyền cửa hàng phải có đúng một global role cũ để chuyển đổi.
  IF EXISTS (
    SELECT 1
    FROM public.user_store_access usa
    WHERE NOT EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = usa.user_id AND ur.role <> 'owner'
    )
  ) THEN
    RAISE EXCEPTION 'Có quyền cửa hàng không có role cũ để chuyển đổi. Hãy bổ sung mapping trước.';
  END IF;

  -- Không xóa một global role chưa thể gắn với ít nhất một cửa hàng.
  IF EXISTS (
    SELECT 1
    FROM public.user_roles ur
    WHERE ur.role <> 'owner'
      AND NOT EXISTS (
        SELECT 1 FROM public.user_store_access usa
        WHERE usa.user_id = ur.user_id
      )
  ) THEN
    RAISE EXCEPTION 'Có role toàn hệ thống chưa gắn cửa hàng. Hãy gán cửa hàng trước khi chuyển đổi.';
  END IF;
END $$;

CREATE TEMP TABLE brewsip_store_snapshot ON COMMIT DROP AS
SELECT id, store_code, store_name, address, is_active, created_at
FROM public.stores;

CREATE TEMP TABLE brewsip_compensation_snapshot ON COMMIT DROP AS
SELECT id AS employee_id, base_salary, hourly_rate
FROM public.employees
WHERE base_salary IS NOT NULL OR hourly_rate IS NOT NULL;

-- ============================================================================
-- 2. ROLE THEO TỪNG CỬA HÀNG
-- ============================================================================

ALTER TABLE public.user_store_access
  ADD COLUMN role public.app_role,
  ADD COLUMN can_view_compensation boolean NOT NULL DEFAULT false;

UPDATE public.user_store_access usa
SET role = (
  SELECT ur.role
  FROM public.user_roles ur
  WHERE ur.user_id = usa.user_id AND ur.role <> 'owner'
  LIMIT 1
);

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.user_store_access WHERE role IS NULL) THEN
    RAISE EXCEPTION 'Chuyển role theo cửa hàng thất bại: còn dòng chưa có role.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.user_roles ur
    WHERE ur.role <> 'owner'
      AND NOT EXISTS (
        SELECT 1 FROM public.user_store_access usa
        WHERE usa.user_id = ur.user_id AND usa.role = ur.role
      )
  ) THEN
    RAISE EXCEPTION 'Chưa sao chép đầy đủ role cũ sang quyền cửa hàng; migration sẽ hoàn tác.';
  END IF;
END $$;

ALTER TABLE public.user_store_access
  ALTER COLUMN role SET NOT NULL,
  ADD CONSTRAINT user_store_access_role_check
    CHECK (role IN ('partner', 'manager', 'shift_leader', 'staff'));

CREATE INDEX idx_usa_store_role ON public.user_store_access(store_id, role);

-- Chỉ xóa role global sau khi đã xác minh chúng có bản sao theo cửa hàng.
-- Trigger audit hiện có ghi lại từng role cũ bị loại khỏi bảng này.
DELETE FROM public.user_roles WHERE role <> 'owner';

ALTER TABLE public.user_roles
  ADD CONSTRAINT user_roles_owner_only CHECK (role = 'owner');

-- ============================================================================
-- 3. TÁCH DỮ LIỆU LƯƠNG, KHÔNG BỎ CỘT CŨ TRƯỚC KHI ĐỐI CHIẾU
-- ============================================================================

CREATE TABLE public.employee_compensation (
  employee_id uuid PRIMARY KEY
    REFERENCES public.employees(id) ON DELETE RESTRICT,
  base_salary numeric(12,0) CHECK (base_salary >= 0),
  hourly_rate numeric(12,0) CHECK (hourly_rate >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

GRANT SELECT, INSERT, UPDATE ON public.employee_compensation TO authenticated;
GRANT ALL ON public.employee_compensation TO service_role;
ALTER TABLE public.employee_compensation ENABLE ROW LEVEL SECURITY;

INSERT INTO public.employee_compensation(employee_id, base_salary, hourly_rate)
SELECT employee_id, base_salary, hourly_rate
FROM brewsip_compensation_snapshot;

DO $$
BEGIN
  IF (SELECT count(*) FROM brewsip_compensation_snapshot)
     <> (SELECT count(*) FROM public.employee_compensation) THEN
    RAISE EXCEPTION 'Số dòng lương sau chuyển không khớp; migration sẽ hoàn tác.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM brewsip_compensation_snapshot source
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
-- Schema private không được Supabase Data API expose. RLS vẫn cần EXECUTE cho
-- authenticated; không revoke quyền này vì sẽ làm policy lỗi.
-- ============================================================================

CREATE SCHEMA private;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

CREATE FUNCTION private.is_active_user(_user_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = _user_id AND is_active = true
  );
$$;

CREATE FUNCTION private.is_owner(_user_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.is_active_user(_user_id)
     AND EXISTS (
       SELECT 1 FROM public.user_roles
       WHERE user_id = _user_id AND role = 'owner'
     );
$$;

CREATE FUNCTION private.has_store_access(_user_id uuid, _store_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.is_owner(_user_id)
     OR (
       private.is_active_user(_user_id)
       AND EXISTS (
         SELECT 1 FROM public.user_store_access
         WHERE user_id = _user_id AND store_id = _store_id
       )
     );
$$;

CREATE FUNCTION private.has_store_role(
  _user_id uuid,
  _store_id uuid,
  _roles public.app_role[]
)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.is_owner(_user_id)
     OR (
       private.is_active_user(_user_id)
       AND EXISTS (
         SELECT 1 FROM public.user_store_access
         WHERE user_id = _user_id
           AND store_id = _store_id
           AND role = ANY(_roles)
       )
     );
$$;

CREATE FUNCTION private.has_any_access(_user_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.is_owner(_user_id)
     OR (
       private.is_active_user(_user_id)
       AND EXISTS (
         SELECT 1 FROM public.user_store_access WHERE user_id = _user_id
       )
     );
$$;

CREATE FUNCTION private.is_own_employee(_user_id uuid, _employee_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.is_active_user(_user_id)
     AND EXISTS (
       SELECT 1 FROM public.employees
       WHERE id = _employee_id AND user_id = _user_id
     );
$$;

CREATE FUNCTION private.can_view_compensation(_user_id uuid, _employee_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.is_owner(_user_id)
     OR (
       private.is_active_user(_user_id)
       AND EXISTS (
         SELECT 1
         FROM public.employees e
         JOIN public.user_store_access usa ON usa.store_id = e.store_id
         WHERE e.id = _employee_id
           AND usa.user_id = _user_id
           AND usa.role = 'manager'
           AND usa.can_view_compensation = true
       )
     );
$$;

REVOKE ALL ON FUNCTION private.is_active_user(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.is_owner(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.has_store_access(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.has_store_role(uuid, uuid, public.app_role[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.has_any_access(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.is_own_employee(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.can_view_compensation(uuid, uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION private.is_active_user(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.is_owner(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.has_store_access(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.has_store_role(uuid, uuid, public.app_role[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.has_any_access(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.is_own_employee(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.can_view_compensation(uuid, uuid) TO authenticated, service_role;

-- ============================================================================
-- 5. CẬP NHẬT TRIGGER CÓ DÙNG HELPER CŨ VÀ AUDIT CHO BẢNG LƯƠNG
-- ============================================================================

-- employee_compensation dùng employee_id làm khóa chính; audit phải lấy được
-- record_id từ employee_id thay vì cố cast chuỗi rỗng thành uuid.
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

CREATE TRIGGER trg_audit_employee_compensation
AFTER INSERT OR UPDATE OR DELETE ON public.employee_compensation
FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

CREATE OR REPLACE FUNCTION public.guard_profile()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NOT NULL
     AND NOT private.is_owner(auth.uid())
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

  is_mgr := private.has_store_role(
    uid, OLD.store_id, ARRAY['manager']::public.app_role[]
  );

  IF NOT is_mgr THEN
    IF OLD.status <> 'pending'
       OR NOT private.is_own_employee(uid, OLD.employee_id) THEN
      RAISE EXCEPTION 'Không có quyền sửa biên bản này';
    END IF;
    IF (to_jsonb(NEW) - 'employee_explanation' - 'updated_at')
       <> (to_jsonb(OLD) - 'employee_explanation' - 'updated_at') THEN
      RAISE EXCEPTION 'Nhân viên chỉ được gửi giải trình';
    END IF;
    NEW.updated_at := now();
    RETURN NEW;
  END IF;

  IF OLD.status = 'approved' AND NOT private.is_owner(uid) THEN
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
USING (private.has_store_access(auth.uid(), id));

CREATE POLICY stores_owner_all ON public.stores
FOR ALL TO authenticated
USING (private.is_owner(auth.uid()))
WITH CHECK (private.is_owner(auth.uid()));

-- Profiles: tài khoản bị khóa không đọc/sửa hồ sơ nghiệp vụ, kể cả của mình.
CREATE POLICY profiles_select ON public.profiles
FOR SELECT TO authenticated
USING (
  (id = auth.uid() AND private.is_active_user(auth.uid()))
  OR private.is_owner(auth.uid())
);

CREATE POLICY profiles_update ON public.profiles
FOR UPDATE TO authenticated
USING (
  (id = auth.uid() AND private.is_active_user(auth.uid()))
  OR private.is_owner(auth.uid())
)
WITH CHECK (
  (id = auth.uid() AND private.is_active_user(auth.uid()))
  OR private.is_owner(auth.uid())
);

-- Global roles: chỉ còn Owner; không cho tự cấp quyền.
CREATE POLICY roles_select ON public.user_roles
FOR SELECT TO authenticated
USING (
  (user_id = auth.uid() AND private.is_active_user(auth.uid()))
  OR private.is_owner(auth.uid())
);

CREATE POLICY roles_owner_all ON public.user_roles
FOR ALL TO authenticated
USING (private.is_owner(auth.uid()))
WITH CHECK (private.is_owner(auth.uid()));

-- Quyền theo cửa hàng: người dùng active đọc quyền của mình; Owner quản lý.
CREATE POLICY usa_select ON public.user_store_access
FOR SELECT TO authenticated
USING (
  (user_id = auth.uid() AND private.is_active_user(auth.uid()))
  OR private.is_owner(auth.uid())
);

CREATE POLICY usa_owner_all ON public.user_store_access
FOR ALL TO authenticated
USING (private.is_owner(auth.uid()))
WITH CHECK (private.is_owner(auth.uid()));

-- Employees: staff chỉ đọc hồ sơ của mình; partner/manager/shift_leader theo store.
CREATE POLICY emp_select ON public.employees
FOR SELECT TO authenticated
USING (
  private.is_own_employee(auth.uid(), id)
  OR private.has_store_role(
    auth.uid(), store_id,
    ARRAY['partner', 'manager', 'shift_leader']::public.app_role[]
  )
);

CREATE POLICY emp_insert ON public.employees
FOR INSERT TO authenticated
WITH CHECK (
  private.has_store_role(
    auth.uid(), store_id, ARRAY['manager']::public.app_role[]
  )
);

CREATE POLICY emp_update ON public.employees
FOR UPDATE TO authenticated
USING (
  private.has_store_role(
    auth.uid(), store_id, ARRAY['manager']::public.app_role[]
  )
)
WITH CHECK (
  private.has_store_role(
    auth.uid(), store_id, ARRAY['manager']::public.app_role[]
  )
);

CREATE POLICY emp_delete ON public.employees
FOR DELETE TO authenticated
USING (private.is_owner(auth.uid()));

-- Compensation: mặc định Staff không xem cả lương của chính mình.
-- Nếu Brewsip cho phép xem lương cá nhân, chỉ mở SELECT bằng
-- private.is_own_employee(auth.uid(), employee_id), không mở quyền ghi.
CREATE POLICY comp_select ON public.employee_compensation
FOR SELECT TO authenticated
USING (private.can_view_compensation(auth.uid(), employee_id));

CREATE POLICY comp_insert ON public.employee_compensation
FOR INSERT TO authenticated
WITH CHECK (private.can_view_compensation(auth.uid(), employee_id));

CREATE POLICY comp_update ON public.employee_compensation
FOR UPDATE TO authenticated
USING (private.can_view_compensation(auth.uid(), employee_id))
WITH CHECK (private.can_view_compensation(auth.uid(), employee_id));

-- Không có policy DELETE cho compensation; authenticated cũng không có grant DELETE.

-- Violation rules: chỉ tài khoản active có Owner hoặc quyền tại một cửa hàng.
CREATE POLICY vrules_select ON public.violation_rules
FOR SELECT TO authenticated
USING (private.has_any_access(auth.uid()));

CREATE POLICY vrules_owner_all ON public.violation_rules
FOR ALL TO authenticated
USING (private.is_owner(auth.uid()))
WITH CHECK (private.is_owner(auth.uid()));

-- Violation records: giữ phạm vi cũ nhưng role lấy từ đúng cửa hàng.
CREATE POLICY vrec_select ON public.violation_records
FOR SELECT TO authenticated
USING (
  private.has_store_role(
    auth.uid(), store_id,
    ARRAY['partner', 'manager', 'shift_leader']::public.app_role[]
  )
  OR private.is_own_employee(auth.uid(), employee_id)
);

CREATE POLICY vrec_insert ON public.violation_records
FOR INSERT TO authenticated
WITH CHECK (
  private.has_store_role(
    auth.uid(), store_id,
    ARRAY['manager', 'shift_leader']::public.app_role[]
  )
);

CREATE POLICY vrec_update ON public.violation_records
FOR UPDATE TO authenticated
USING (
  private.has_store_role(
    auth.uid(), store_id, ARRAY['manager']::public.app_role[]
  )
  OR private.is_own_employee(auth.uid(), employee_id)
)
WITH CHECK (
  private.has_store_role(
    auth.uid(), store_id, ARRAY['manager']::public.app_role[]
  )
  OR private.is_own_employee(auth.uid(), employee_id)
);

CREATE POLICY vrec_delete ON public.violation_records
FOR DELETE TO authenticated
USING (
  private.has_store_role(
    auth.uid(), store_id, ARRAY['manager']::public.app_role[]
  )
);

CREATE POLICY audit_owner_select ON public.audit_logs
FOR SELECT TO authenticated
USING (private.is_owner(auth.uid()));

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

  IF (SELECT count(*) FROM brewsip_compensation_snapshot)
     <> (SELECT count(*) FROM public.employee_compensation) THEN
    RAISE EXCEPTION 'Đối chiếu cuối: số dòng lương không khớp.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM brewsip_compensation_snapshot source
    LEFT JOIN public.employee_compensation target
      ON target.employee_id = source.employee_id
    WHERE target.employee_id IS NULL
       OR target.base_salary IS DISTINCT FROM source.base_salary
       OR target.hourly_rate IS DISTINCT FROM source.hourly_rate
  ) THEN
    RAISE EXCEPTION 'Đối chiếu cuối: giá trị lương không khớp.';
  END IF;

  IF EXISTS (
    (SELECT id, store_code, store_name, address, is_active, created_at FROM brewsip_store_snapshot
     EXCEPT
     SELECT id, store_code, store_name, address, is_active, created_at FROM public.stores)
    UNION ALL
    (SELECT id, store_code, store_name, address, is_active, created_at FROM public.stores
     EXCEPT
     SELECT id, store_code, store_name, address, is_active, created_at FROM brewsip_store_snapshot)
  ) THEN
    RAISE EXCEPTION 'Dữ liệu cửa hàng đã thay đổi ngoài dự kiến; migration sẽ hoàn tác.';
  END IF;
END $$;

COMMIT;

-- ============================================================================
-- HẬU KIỂM THỦ CÔNG SAU KHI ĐƯỢC DUYỆT VÀ CHẠY (KHÔNG NẰM TRONG MIGRATION)
-- ============================================================================
-- 1. Owner active: đọc mọi cửa hàng và mọi employee_compensation.
-- 2. Manager tại Thái Phiên + can_view_compensation=true: chỉ đọc lương nhân sự
--    Thái Phiên; nếu tại Cát Linh role=staff thì không có quyền Manager tại đây.
-- 3. Manager có can_view_compensation=false, Partner, Shift Leader: 0 dòng lương.
-- 4. Staff: chỉ hồ sơ/biên bản của mình; 0 dòng lương theo chính sách mặc định.
-- 5. Tài khoản is_active=false: mọi bảng nghiệp vụ trả 0 dòng và ghi bị từ chối,
--    kể cả khi access token cũ chưa hết hạn.
-- 6. Thử RPC public.has_role/has_store_access/has_store_role: function không còn.
-- 7. Kiểm tra audit_logs: insert/update compensation có record_id=employee_id,
--    old_data/new_data đầy đủ; lịch sử audit cũ vẫn còn.
-- 8. Kiểm tra FK employee_compensation.employee_id và RLS enabled trên mọi bảng.
