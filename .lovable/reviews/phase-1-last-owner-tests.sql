-- BREWSIP — KIỂM THỬ LAST-OWNER GUARD TRÊN STAGING. BẢN NHÁP, KHÔNG CHẠY PRODUCTION.
-- Mỗi ca nằm trong BEGIN ... ROLLBACK nên không để lại dữ liệu.
-- PHÂN LOẠI:
--   TỰ THỰC THI (một phiên, chạy tuần tự): ca 1, 2, 3, 4, 7, 8, 9a-9f.
--   HAI PHIÊN ĐỒNG THỜI (làm tay, hai cửa sổ psql): ca 5.
--   QUY TRÌNH (không phải một khối SQL): ca 6.
-- Ca lỗi dùng khối DO bắt exception để in PASS/FAIL thay vì dừng script.
-- Tiền điều kiện: :owner_a là Owner active DUY NHẤT; :owner_b, :partner, :manager, :other
-- là profile active không có role owner. Chạy bằng psql (biến :x) với postgres.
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

-- Ca 8: Owner bị khóa không cấp được Owner mới (TỰ THỰC THI).
-- Cần 2 Owner để khóa được owner_b mà không vi phạm last-owner.
BEGIN;
INSERT INTO public.user_roles(user_id, role) VALUES (:owner_b, 'owner');   -- postgres, hợp lệ
UPDATE public.profiles SET is_active=false WHERE id = :owner_b;           -- còn owner_a -> OK
SELECT set_config('request.jwt.claims', json_build_object('sub', :owner_b, 'role','authenticated')::text, true);
SET LOCAL ROLE authenticated;
DO $$ BEGIN
  INSERT INTO public.user_roles(user_id, role)
  VALUES (current_setting('brewsip.t_other')::uuid, 'owner');
  RAISE EXCEPTION 'FAIL ca 8: Owner bị khóa vẫn cấp được Owner';
EXCEPTION WHEN insufficient_privilege OR check_violation THEN RAISE NOTICE 'PASS ca 8';
END $$;
ROLLBACK;
-- Ghi chú: trước mỗi khối DO dùng uuid, chạy SELECT set_config('brewsip.t_other', :other, false)
-- (tương tự t_owner_a, t_owner_b) vì biến psql không thay thế được bên trong $$...$$.

-- Ca 9: service_role (BYPASSRLS) — TỰ THỰC THI. Giả lập: claims role=service_role, SET ROLE service_role.
-- 9a. Một Owner: service_role INSERT Owner -> bị chặn.
BEGIN;
SELECT set_config('request.jwt.claims', '{"role":"service_role"}', true);
SET LOCAL ROLE service_role;
DO $$ BEGIN
  INSERT INTO public.user_roles(user_id, role) VALUES (current_setting('brewsip.t_other')::uuid, 'owner');
  RAISE EXCEPTION 'FAIL ca 9a';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 9a';
END $$;
ROLLBACK;

-- 9b. Một Owner: service_role UPDATE user_id của Owner sang tài khoản khác -> bị chặn.
BEGIN;
SELECT set_config('request.jwt.claims', '{"role":"service_role"}', true);
SET LOCAL ROLE service_role;
DO $$ BEGIN
  UPDATE public.user_roles SET user_id = current_setting('brewsip.t_other')::uuid
  WHERE user_id = current_setting('brewsip.t_owner_a')::uuid AND role='owner';
  RAISE EXCEPTION 'FAIL ca 9b';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 9b';
END $$;
ROLLBACK;

-- 9c. Hai Owner: service_role UPDATE user_id của owner_b sang :other -> vẫn bị chặn
--     (đây là lỗ hổng cũ: count loại trừ OLD vẫn >= 1 nên từng được cho qua).
BEGIN;
INSERT INTO public.user_roles(user_id, role) VALUES (:owner_b, 'owner');   -- postgres
SELECT set_config('request.jwt.claims', '{"role":"service_role"}', true);
SET LOCAL ROLE service_role;
DO $$ BEGIN
  UPDATE public.user_roles SET user_id = current_setting('brewsip.t_other')::uuid
  WHERE user_id = current_setting('brewsip.t_owner_b')::uuid AND role='owner';
  RAISE EXCEPTION 'FAIL ca 9c';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 9c';
END $$;
RESET ROLE;
SELECT count(*) = 0 AS pass_9c_no_owner_other FROM public.user_roles
WHERE user_id = :other AND role='owner';                                  -- kỳ vọng true
ROLLBACK;

-- 9d. Hai Owner: service_role DELETE owner_b (không phải Owner cuối) -> thành công.
BEGIN;
INSERT INTO public.user_roles(user_id, role) VALUES (:owner_b, 'owner');
SELECT set_config('request.jwt.claims', '{"role":"service_role"}', true);
SET LOCAL ROLE service_role;
DELETE FROM public.user_roles WHERE user_id = :owner_b AND role='owner';  -- kỳ vọng DELETE 1
RESET ROLE;
SELECT count(*) = 1 AS pass_9d FROM public.user_roles WHERE role='owner'; -- kỳ vọng true
ROLLBACK;

-- 9e. Một Owner: service_role DELETE Owner cuối cùng -> bị chặn.
BEGIN;
SELECT set_config('request.jwt.claims', '{"role":"service_role"}', true);
SET LOCAL ROLE service_role;
DO $$ BEGIN
  DELETE FROM public.user_roles WHERE user_id = current_setting('brewsip.t_owner_a')::uuid;
  RAISE EXCEPTION 'FAIL ca 9e';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS ca 9e';
END $$;
ROLLBACK;

-- 9f. Owner active (JWT) đổi user_id chính dòng của mình hoặc của Owner khác -> bị chặn;
--     chuyển quyền hợp lệ = INSERT người nhận rồi DELETE dòng cũ -> thành công.
BEGIN;
SELECT set_config('request.jwt.claims', json_build_object('sub', :owner_a, 'role','authenticated')::text, true);
SET LOCAL ROLE authenticated;
DO $$ BEGIN
  UPDATE public.user_roles SET user_id = current_setting('brewsip.t_owner_b')::uuid
  WHERE user_id = current_setting('brewsip.t_owner_a')::uuid;
  RAISE EXCEPTION 'FAIL ca 9f-update';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 9f-update';
END $$;
INSERT INTO public.user_roles(user_id, role) VALUES (:owner_b, 'owner');  -- kỳ vọng INSERT 1
DELETE FROM public.user_roles WHERE user_id = :owner_a;                   -- còn owner_b -> OK
ROLLBACK;
