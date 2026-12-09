-- BREWSIP — KIỂM THỬ LAST-OWNER GUARD TRÊN STAGING. BẢN NHÁP, KHÔNG CHẠY PRODUCTION.
-- Cách chạy: psql "$STAGING_DATABASE_URL" -f phase-1-last-owner-tests.sql   (user postgres)
-- THỨ TỰ: Migration -> Bootstrap -> Last-Owner Guard -> FILE NÀY -> Service-role Part A.
--   Chạy TRƯỚC mọi thay đổi quyền service_role (Part B), để ca 9 kiểm đúng quyền hiện tại.
-- Tiền điều kiện: owner_a là Owner active DUY NHẤT; owner_b, partner, manager, other là
--   profile active, không có role owner; partner/manager đã được gán user_store_access.
-- Mỗi ca: BEGIN; một khối DO; ROLLBACK;  -> không để lại dữ liệu, ca sau luôn chạy.
-- Mọi lỗi được bắt trong khối DO và in NOTICE "PASS ca x" / "FAIL ca x: ...".
-- Đếm kết quả: grep -c 'PASS ca' / grep 'FAIL ca' trên output.
-- Ca 5 (hai phiên đồng thời) và ca 6 (quy trình) KHÔNG tự thực thi, xem cuối file.

\set ON_ERROR_STOP off
\set QUIET on
-- >>> SỬA 5 GIÁ TRỊ DƯỚI ĐÂY bằng user_id thật của Staging (giữ nguyên dấu nháy).
\set owner_a '00000000-0000-0000-0000-00000000000a'
\set owner_b '00000000-0000-0000-0000-00000000000b'
\set partner '00000000-0000-0000-0000-00000000000c'
\set manager '00000000-0000-0000-0000-00000000000d'
\set other   '00000000-0000-0000-0000-00000000000e'

-- Biến psql không thay thế được bên trong $$...$$, nên đưa vào GUC cấp phiên.
SELECT set_config('brewsip.t_owner_a', :'owner_a', false),
       set_config('brewsip.t_owner_b', :'owner_b', false),
       set_config('brewsip.t_partner', :'partner', false),
       set_config('brewsip.t_manager', :'manager', false),
       set_config('brewsip.t_other',   :'other',   false);

-- Kiểm tiền điều kiện (chỉ đọc). Nếu FAIL ở đây, kết quả các ca sau không có giá trị.
DO $$ BEGIN
  IF session_user <> 'postgres' THEN RAISE NOTICE 'FAIL pre: phải chạy bằng postgres'; END IF;
  IF (SELECT count(*) FROM public.user_roles WHERE role='owner') <> 1
     OR NOT EXISTS (SELECT 1 FROM public.user_roles WHERE role='owner'
                    AND user_id = current_setting('brewsip.t_owner_a')::uuid)
  THEN RAISE NOTICE 'FAIL pre: owner_a phải là Owner duy nhất';
  ELSIF (SELECT count(*) FROM public.profiles WHERE is_active AND id IN (
      current_setting('brewsip.t_owner_a')::uuid, current_setting('brewsip.t_owner_b')::uuid,
      current_setting('brewsip.t_partner')::uuid, current_setting('brewsip.t_manager')::uuid,
      current_setting('brewsip.t_other')::uuid)) <> 5
  THEN RAISE NOTICE 'FAIL pre: thiếu profile active cho 5 tài khoản thử';
  ELSIF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger WHERE tgname LIKE '%last_owner%')
  THEN RAISE NOTICE 'FAIL pre: chưa cài Last-Owner Guard';
  ELSE RAISE NOTICE 'PASS pre: tiền điều kiện đạt'; END IF;
END $$;

-- Ca 1: Hai Owner; owner_a (JWT) thu hồi owner_b -> thành công, audit actor = owner_a.
BEGIN;
DO $$ DECLARE n int; a uuid := current_setting('brewsip.t_owner_a')::uuid;
  b uuid := current_setting('brewsip.t_owner_b')::uuid; BEGIN
  INSERT INTO public.user_roles(user_id, role) VALUES (b, 'owner');
  PERFORM set_config('request.jwt.claims', json_build_object('sub',a,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  DELETE FROM public.user_roles WHERE user_id = b AND role='owner';
  GET DIAGNOSTICS n = ROW_COUNT;
  RESET ROLE;
  IF n = 1 AND EXISTS (SELECT 1 FROM public.audit_logs WHERE table_name='user_roles'
       AND action='DELETE' AND actor_id = a AND created_at >= now())
  THEN RAISE NOTICE 'PASS ca 1'; ELSE RAISE NOTICE 'FAIL ca 1: rows=% hoặc thiếu audit', n; END IF;
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 1: % %', SQLSTATE, SQLERRM;
END $$;
ROLLBACK;

-- Ca 2: owner_a (JWT) xóa role Owner cuối cùng -> bị chặn.
BEGIN;
DO $$ DECLARE a uuid := current_setting('brewsip.t_owner_a')::uuid; BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub',a,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    DELETE FROM public.user_roles WHERE user_id = a AND role='owner';
    RAISE NOTICE 'FAIL ca 2: xóa được Owner cuối cùng';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS ca 2';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 2: lỗi khác % %', SQLSTATE, SQLERRM; END;
END $$;
ROLLBACK;

-- Ca 3: owner_a (JWT) tự khóa profiles.is_active khi là Owner cuối cùng -> bị chặn.
BEGIN;
DO $$ DECLARE n int; a uuid := current_setting('brewsip.t_owner_a')::uuid; BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub',a,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    UPDATE public.profiles SET is_active = false WHERE id = a;
    GET DIAGNOSTICS n = ROW_COUNT;
    RAISE NOTICE 'FAIL ca 3: không có lỗi (rows=%)', n;
  EXCEPTION WHEN check_violation OR insufficient_privilege THEN RAISE NOTICE 'PASS ca 3';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 3: lỗi khác % %', SQLSTATE, SQLERRM; END;
END $$;
ROLLBACK;

-- Ca 4: DB admin xóa auth.users của Owner cuối cùng (cascade) -> bị chặn.
BEGIN;
DO $$ BEGIN
  BEGIN
    DELETE FROM auth.users WHERE id = current_setting('brewsip.t_owner_a')::uuid;
    RAISE NOTICE 'FAIL ca 4: xóa được tài khoản Owner cuối cùng';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS ca 4';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 4: lỗi khác % %', SQLSTATE, SQLERRM; END;
END $$;
ROLLBACK;

-- Ca 7a: Manager (JWT) tự cấp Owner -> bị chặn.
BEGIN;
DO $$ DECLARE m uuid := current_setting('brewsip.t_manager')::uuid; BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub',m,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    INSERT INTO public.user_roles(user_id, role) VALUES (m, 'owner');
    RAISE NOTICE 'FAIL ca 7a: Manager tự cấp được Owner';
  EXCEPTION WHEN insufficient_privilege OR check_violation THEN RAISE NOTICE 'PASS ca 7a';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 7a: lỗi khác % %', SQLSTATE, SQLERRM; END;
END $$;
ROLLBACK;

-- Ca 7b: Partner (JWT) tự cấp Owner -> bị chặn.
BEGIN;
DO $$ DECLARE p uuid := current_setting('brewsip.t_partner')::uuid; BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub',p,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    INSERT INTO public.user_roles(user_id, role) VALUES (p, 'owner');
    RAISE NOTICE 'FAIL ca 7b: Partner tự cấp được Owner';
  EXCEPTION WHEN insufficient_privilege OR check_violation THEN RAISE NOTICE 'PASS ca 7b';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 7b: lỗi khác % %', SQLSTATE, SQLERRM; END;
END $$;
ROLLBACK;

-- Ca 7c: Partner (JWT) tự đổi role cửa hàng thành manager -> bị chặn (lỗi hoặc 0 dòng do RLS).
BEGIN;
DO $$ DECLARE n int; p uuid := current_setting('brewsip.t_partner')::uuid; BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub',p,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    UPDATE public.user_store_access SET role = 'manager' WHERE user_id = p;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n = 0 THEN RAISE NOTICE 'PASS ca 7c (RLS: 0 dòng)';
    ELSE RAISE NOTICE 'FAIL ca 7c: Partner tự nâng quyền % dòng', n; END IF;
  EXCEPTION WHEN insufficient_privilege OR check_violation THEN RAISE NOTICE 'PASS ca 7c';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 7c: lỗi khác % %', SQLSTATE, SQLERRM; END;
END $$;
ROLLBACK;

-- Ca 8: Owner bị khóa (owner_b, is_active=false) không cấp được Owner mới.
BEGIN;
DO $$ DECLARE b uuid := current_setting('brewsip.t_owner_b')::uuid;
  o uuid := current_setting('brewsip.t_other')::uuid; BEGIN
  BEGIN  -- chuẩn bị bằng postgres; nếu guard_profile chặn thì báo SETUP, không phải PASS.
    INSERT INTO public.user_roles(user_id, role) VALUES (b, 'owner');
    UPDATE public.profiles SET is_active = false WHERE id = b;
  EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'FAIL ca 8: chuẩn bị lỗi % % (kiểm guard_profile)', SQLSTATE, SQLERRM; RETURN; END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub',b,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    INSERT INTO public.user_roles(user_id, role) VALUES (o, 'owner');
    RAISE NOTICE 'FAIL ca 8: Owner bị khóa vẫn cấp được Owner';
  EXCEPTION WHEN insufficient_privilege OR check_violation THEN RAISE NOTICE 'PASS ca 8';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 8: lỗi khác % %', SQLSTATE, SQLERRM; END;
END $$;
ROLLBACK;

-- Ca 9: service_role (BYPASSRLS). Giả lập claims role=service_role + SET ROLE service_role.
-- 9a. Một Owner: service_role INSERT Owner -> bị chặn.
BEGIN;
DO $$ BEGIN
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  SET LOCAL ROLE service_role;
  BEGIN
    INSERT INTO public.user_roles(user_id, role) VALUES (current_setting('brewsip.t_other')::uuid, 'owner');
    RAISE NOTICE 'FAIL ca 9a: service_role cấp được Owner';
  EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 9a';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 9a: lỗi khác % %', SQLSTATE, SQLERRM; END;
END $$;
ROLLBACK;

-- 9b. Một Owner: service_role UPDATE user_id của owner_a sang other -> bị chặn.
BEGIN;
DO $$ DECLARE n int; BEGIN
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  SET LOCAL ROLE service_role;
  BEGIN
    UPDATE public.user_roles SET user_id = current_setting('brewsip.t_other')::uuid
    WHERE user_id = current_setting('brewsip.t_owner_a')::uuid AND role='owner';
    GET DIAGNOSTICS n = ROW_COUNT;
    RAISE NOTICE 'FAIL ca 9b: không có lỗi (rows=%)', n;
  EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 9b';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 9b: lỗi khác % %', SQLSTATE, SQLERRM; END;
END $$;
ROLLBACK;

-- 9c. Hai Owner: service_role UPDATE user_id của owner_b sang other -> bị chặn (lỗ hổng cũ).
BEGIN;
DO $$ DECLARE n int; b uuid := current_setting('brewsip.t_owner_b')::uuid;
  o uuid := current_setting('brewsip.t_other')::uuid; BEGIN
  INSERT INTO public.user_roles(user_id, role) VALUES (b, 'owner');   -- postgres
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  SET LOCAL ROLE service_role;
  BEGIN
    UPDATE public.user_roles SET user_id = o WHERE user_id = b AND role='owner';
    GET DIAGNOSTICS n = ROW_COUNT;
    RAISE NOTICE 'FAIL ca 9c: không có lỗi (rows=%)', n;
  EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 9c';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 9c: lỗi khác % %', SQLSTATE, SQLERRM; END;
  RESET ROLE;
  IF EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = o AND role='owner')
  THEN RAISE NOTICE 'FAIL ca 9c: other đã thành Owner'; END IF;
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 9c: % %', SQLSTATE, SQLERRM;
END $$;
ROLLBACK;

-- 9d. Hai Owner: service_role DELETE owner_b (không phải Owner cuối) -> thành công.
BEGIN;
DO $$ DECLARE n int; b uuid := current_setting('brewsip.t_owner_b')::uuid; BEGIN
  INSERT INTO public.user_roles(user_id, role) VALUES (b, 'owner');
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  SET LOCAL ROLE service_role;
  DELETE FROM public.user_roles WHERE user_id = b AND role='owner';
  GET DIAGNOSTICS n = ROW_COUNT;
  RESET ROLE;
  IF n = 1 AND (SELECT count(*) FROM public.user_roles WHERE role='owner') = 1
  THEN RAISE NOTICE 'PASS ca 9d'; ELSE RAISE NOTICE 'FAIL ca 9d: rows=%', n; END IF;
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 9d: % %', SQLSTATE, SQLERRM;
END $$;
ROLLBACK;

-- 9e. Một Owner: service_role DELETE Owner cuối cùng -> bị chặn.
BEGIN;
DO $$ BEGIN
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  SET LOCAL ROLE service_role;
  BEGIN
    DELETE FROM public.user_roles
    WHERE user_id = current_setting('brewsip.t_owner_a')::uuid AND role='owner';
    RAISE NOTICE 'FAIL ca 9e: xóa được Owner cuối cùng';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS ca 9e';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 9e: lỗi khác % %', SQLSTATE, SQLERRM; END;
END $$;
ROLLBACK;

-- 9f. owner_a (JWT) đổi user_id sang owner_b -> bị chặn; chuyển quyền hợp lệ
--     (INSERT owner_b rồi DELETE owner_a) -> thành công.
BEGIN;
DO $$ DECLARE n int; a uuid := current_setting('brewsip.t_owner_a')::uuid;
  b uuid := current_setting('brewsip.t_owner_b')::uuid; BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub',a,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    UPDATE public.user_roles SET user_id = b WHERE user_id = a AND role='owner';
    GET DIAGNOSTICS n = ROW_COUNT;
    RAISE NOTICE 'FAIL ca 9f-update: không có lỗi (rows=%)', n;
  EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 9f-update';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 9f-update: lỗi khác % %', SQLSTATE, SQLERRM; END;
  BEGIN
    INSERT INTO public.user_roles(user_id, role) VALUES (b, 'owner');
    DELETE FROM public.user_roles WHERE user_id = a AND role='owner';
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n = 1 THEN RAISE NOTICE 'PASS ca 9f-transfer';
    ELSE RAISE NOTICE 'FAIL ca 9f-transfer: DELETE rows=%', n; END IF;
  EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'FAIL ca 9f-transfer: % %', SQLSTATE, SQLERRM; END;
END $$;
ROLLBACK;

RESET request.jwt.claims;
\echo 'Kết thúc. Kỳ vọng: 1 PASS pre + 15 PASS ca, 0 FAIL.'

-- Ca 5 (HAI PHIÊN, làm tay; hệ có đúng 2 Owner active, cài trước rồi xóa sau khi test):
--   Phiên 1: BEGIN; SELECT set_config('request.jwt.claims','{"sub":"<owner_a>","role":"authenticated"}',true);
--            SET LOCAL ROLE authenticated; DELETE FROM public.user_roles WHERE user_id='<owner_a>';
--   Phiên 2: tương tự với owner_b -> phải CHỜ advisory lock.
--   Phiên 1: COMMIT; -> Phiên 2 nhận lỗi check_violation, ROLLBACK. Cuối: đúng 1 Owner active.
--   Lặp lại với BEGIN ISOLATION LEVEL REPEATABLE READ: bị từ chối ngay.
-- Ca 6 (QUY TRÌNH): bootstrap chạy trước khi cài guard; sau khi cài guard, postgres không
--   JWT INSERT Owner vẫn hợp lệ (đã gián tiếp kiểm ở bước chuẩn bị ca 1, 8, 9c, 9d).
