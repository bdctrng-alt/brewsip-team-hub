-- BREWSIP — KIỂM THỬ LAST-OWNER GUARD TRÊN STAGING. BẢN NHÁP, KHÔNG CHẠY PRODUCTION.
-- Mỗi ca nằm trong BEGIN ... ROLLBACK nên không để lại dữ liệu.
-- Thay :owner_a, :owner_b, :partner, :manager bằng user_id tài khoản thử của Staging
-- (psql: \set owner_a '''uuid''' ...). Giả lập JWT bằng request.jwt.claims + SET ROLE.

-- Ca 1: Hai Owner, A thu hồi Owner của B -> thành công, audit có actor A, record B.
BEGIN;
INSERT INTO public.user_roles(user_id, role) VALUES (:owner_b, 'owner');
SELECT set_config('request.jwt.claims', json_build_object('sub', :owner_a, 'role','authenticated')::text, true);
SET LOCAL ROLE authenticated;
DELETE FROM public.user_roles WHERE user_id = :owner_b AND role='owner';  -- kỳ vọng DELETE 1
RESET ROLE;
SELECT actor_id = :owner_a AS actor_ok, record_id IS NOT NULL AS record_ok
FROM public.audit_logs WHERE table_name='user_roles' AND action='DELETE'
ORDER BY created_at DESC LIMIT 1;                                         -- kỳ vọng true,true
ROLLBACK;

-- Ca 2: Xóa role Owner cuối cùng -> lỗi "phải còn ít nhất một Owner".
BEGIN;
SELECT set_config('request.jwt.claims', json_build_object('sub', :owner_a, 'role','authenticated')::text, true);
SET LOCAL ROLE authenticated;
DELETE FROM public.user_roles WHERE user_id = :owner_a;                   -- kỳ vọng ERROR
ROLLBACK;

-- Ca 3: Khóa profiles.is_active của Owner cuối cùng -> lỗi.
BEGIN;
SELECT set_config('request.jwt.claims', json_build_object('sub', :owner_a, 'role','authenticated')::text, true);
SET LOCAL ROLE authenticated;
UPDATE public.profiles SET is_active=false WHERE id = :owner_a;           -- kỳ vọng ERROR
ROLLBACK;

-- Ca 4: Xóa tài khoản Auth của Owner cuối cùng (cascade) bằng DB admin -> lỗi.
BEGIN;
DELETE FROM auth.users WHERE id = :owner_a;                              -- kỳ vọng ERROR
ROLLBACK;

-- Ca 5: Đồng thời (hai phiên psql, mỗi phiên là một Owner trong hệ có đúng 2 Owner):
--   Phiên 1: BEGIN; <claims owner_a>; DELETE FROM public.user_roles WHERE user_id=:owner_a;
--   Phiên 2: BEGIN; <claims owner_b>; DELETE FROM public.user_roles WHERE user_id=:owner_b;
--            -> chờ advisory lock
--   Phiên 1: COMMIT;  -> phiên 2 tiếp tục và nhận ERROR, phải ROLLBACK.
--   Kỳ vọng cuối: đúng 1 Owner active. Lặp lại với isolation REPEATABLE READ: bị từ chối ngay.

-- Ca 6: Bootstrap vẫn chạy: trên DB rỗng Owner, chạy phase-1-bootstrap-owner.sql trước
--   khi cài guard (thứ tự chuẩn); sau khi cài guard, INSERT bằng postgres không JWT vẫn hợp lệ.

-- Ca 7: Partner/Manager tự cấp Owner -> bị RLS hoặc trigger chặn.
BEGIN;
SELECT set_config('request.jwt.claims', json_build_object('sub', :manager, 'role','authenticated')::text, true);
SET LOCAL ROLE authenticated;
INSERT INTO public.user_roles(user_id, role) VALUES (:manager, 'owner');  -- kỳ vọng ERROR
ROLLBACK;
BEGIN;
SELECT set_config('request.jwt.claims', json_build_object('sub', :partner, 'role','authenticated')::text, true);
SET LOCAL ROLE authenticated;
INSERT INTO public.user_roles(user_id, role) VALUES (:partner, 'owner');  -- kỳ vọng ERROR
UPDATE public.user_store_access SET role='manager' WHERE user_id=:partner; -- kỳ vọng ERROR
ROLLBACK;

-- Ca 8: Owner bị khóa (is_active=false) không cấp được Owner mới (is_owner() yêu cầu active).
-- Ca 9: service_role không cấp được Owner (trigger chặn), nhưng xóa Owner không cuối cùng được.
