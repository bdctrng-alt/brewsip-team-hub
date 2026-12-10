-- BREWSIP — KIỂM THỬ LAST-OWNER GUARD TRÊN STAGING. BẢN NHÁP, KHÔNG CHẠY PRODUCTION.
-- Cách chạy (user postgres, dùng biến kết nối Staging đang có, không tạo/gửi lại mật khẩu):
--   set -o pipefail   # để mã thoát của pipeline phản ánh lỗi psql, không phải của tee
--   psql "$SUPABASE_DB_URL" -v ON_ERROR_STOP=1 -f phase-1-last-owner-tests.sql 2>&1 | tee last-owner.log
--   Trước khi chạy: xác minh $SUPABASE_DB_URL trỏ tới host/ref Staging (tosgmbcoylnkkktkqtwp).
-- THỨ TỰ: Migration -> Bootstrap -> Last-Owner Guard -> FILE NÀY -> Service-role Part A.
--   Chạy TRƯỚC mọi thay đổi quyền service_role (Part B, chưa duyệt).
-- CƠ CHẾ:
--   ON_ERROR_STOP on: precheck lỗi, lỗi hạ tầng/cú pháp, hoặc bất kỳ FAIL nào -> RAISE EXCEPTION
--   -> psql dừng ngay, các ca sau KHÔNG chạy. Không có "FAIL rồi tiếp tục".
--   Ca kỳ vọng bị từ chối chỉ PASS khi đúng SQLSTATE (và đúng thông điệp khi ghi rõ).
--   Mọi lỗi khác được ném lại (không bắt WHEN OTHERS để coi là thành công).
--   Mỗi ca: BEGIN; DO; ROLLBACK; -> không để lại dữ liệu.
-- Ca 5 (hai phiên đồng thời) và ca 6 (quy trình) làm tay, xem cuối file.

\set ON_ERROR_STOP on
\set QUIET on
-- >>> THAY 5 GIÁ TRỊ bằng user_id THẬT của 5 tài khoản thử trên Staging.
-- Không dùng UUID giả, không dùng tài khoản Production. Precheck dừng nếu không khớp.
-- UUID thử nghiệm CHỈ cho Staging tosgmbcoylnkkktkqtwp, không dùng cho Production.
\set owner_a '9bc7650b-59bb-441c-afb9-9dde2c006ddf'
\set owner_b 'e62d1eaa-4229-4a12-8f93-142f3bc4bd19'
\set partner '16169494-c99b-4809-8e7d-9bc4e8d75401'
\set manager '13e4ec70-680a-46a5-96a9-e7268388d256'
\set other   'aaf7c8a9-2e32-47d8-a69f-5b6dd4744285'

-- Biến psql không thay thế được trong $$...$$ nên nạp vào GUC cấp phiên.
-- Ép kiểu ::uuid ngay tại đây: giá trị chưa thay -> lỗi -> dừng.
SELECT set_config('brewsip.t_owner_a', (:'owner_a')::uuid::text, false),
       set_config('brewsip.t_owner_b', (:'owner_b')::uuid::text, false),
       set_config('brewsip.t_partner', (:'partner')::uuid::text, false),
       set_config('brewsip.t_manager', (:'manager')::uuid::text, false),
       set_config('brewsip.t_other',   (:'other')::uuid::text,   false);

-- ============================ PRECHECK (chỉ đọc) ============================
BEGIN;
DO $$ DECLARE
  a uuid := current_setting('brewsip.t_owner_a')::uuid;
  b uuid := current_setting('brewsip.t_owner_b')::uuid;
  p uuid := current_setting('brewsip.t_partner')::uuid;
  m uuid := current_setting('brewsip.t_manager')::uuid;
  o uuid := current_setting('brewsip.t_other')::uuid;
  ids uuid[]; r record; v_uid uuid; v_role text;
BEGIN
  ids := ARRAY[a,b,p,m,o];
  IF session_user <> 'postgres' THEN RAISE EXCEPTION 'FAIL pre: phải chạy bằng postgres'; END IF;
  IF (SELECT count(DISTINCT x) FROM unnest(ids) x) <> 5 THEN
    RAISE EXCEPTION 'FAIL pre: 5 user_id phải là 5 tài khoản khác nhau'; END IF;
  IF (SELECT count(*) FROM public.profiles WHERE is_active AND id = ANY(ids)) <> 5 THEN
    RAISE EXCEPTION 'FAIL pre: cả 5 profile phải tồn tại và active'; END IF;
  IF (SELECT count(*) FROM public.user_roles ur JOIN public.profiles pr ON pr.id=ur.user_id
      WHERE ur.role='owner' AND pr.is_active) <> 1
     OR NOT EXISTS (SELECT 1 FROM public.user_roles WHERE role='owner' AND user_id=a) THEN
    RAISE EXCEPTION 'FAIL pre: owner_a phải là Owner active DUY NHẤT'; END IF;
  IF EXISTS (SELECT 1 FROM public.user_roles WHERE role='owner' AND user_id = ANY(ARRAY[b,p,m,o])) THEN
    RAISE EXCEPTION 'FAIL pre: owner_b/partner/manager/other không được có role owner'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.user_store_access WHERE user_id=m AND role='manager') THEN
    RAISE EXCEPTION 'FAIL pre: manager chưa có quyền manager tại cửa hàng nào'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.user_store_access WHERE user_id=p AND role='partner') THEN
    RAISE EXCEPTION 'FAIL pre: partner chưa có quyền partner tại cửa hàng nào'; END IF;
  FOR r IN SELECT * FROM (VALUES ('trg_last_owner_roles','public.user_roles'),
                                 ('trg_last_owner_profiles','public.profiles')) v(tg, tbl) LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger t
        WHERE t.tgname = r.tg AND t.tgrelid = r.tbl::regclass AND NOT t.tgisinternal
          AND t.tgfoid = 'private.guard_last_owner()'::regprocedure AND t.tgenabled = 'O') THEN
      RAISE EXCEPTION 'FAIL pre: trigger % thiếu/sai bảng/sai function/không bật', r.tg; END IF;
  END LOOP;
  -- Kiểm riêng từng quyền: has_table_privilege với chuỗi nhiều quyền trả true khi có BẤT KỲ quyền nào.
  -- SELECT cần cho UPDATE/DELETE có WHERE; thiếu quyền -> ca bị chặn có thể PASS giả.
  FOR r IN SELECT * FROM (VALUES
      ('authenticated','public.user_roles','SELECT'),('authenticated','public.user_roles','INSERT'),
      ('authenticated','public.user_roles','UPDATE'),('authenticated','public.user_roles','DELETE'),
      ('service_role','public.user_roles','SELECT'),('service_role','public.user_roles','INSERT'),
      ('service_role','public.user_roles','UPDATE'),('service_role','public.user_roles','DELETE'),
      ('authenticated','public.user_store_access','SELECT'),('authenticated','public.user_store_access','UPDATE'),
      ('authenticated','public.profiles','SELECT'),('authenticated','public.profiles','UPDATE')
    ) v(rl, tbl, pv) LOOP
    IF NOT has_table_privilege(r.rl, r.tbl, r.pv) THEN
      RAISE EXCEPTION 'FAIL pre: % thiếu quyền % trên % (ca bị chặn sẽ PASS giả)', r.rl, r.pv, r.tbl; END IF;
  END LOOP;
  IF NOT (SELECT rolbypassrls FROM pg_catalog.pg_roles WHERE rolname='service_role') THEN
    RAISE EXCEPTION 'FAIL pre: service_role không có BYPASSRLS'; END IF;
  -- Mô phỏng JWT phải được auth.uid()/auth.role() đọc đúng.
  PERFORM set_config('request.jwt.claims', json_build_object('sub',a,'role','authenticated')::text, true);
  v_uid := auth.uid(); v_role := auth.role();
  IF v_uid IS DISTINCT FROM a OR v_role IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'FAIL pre: giả lập JWT authenticated không khớp (uid=%, role=%)', v_uid, v_role; END IF;
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  IF auth.role() IS DISTINCT FROM 'service_role' OR auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL pre: giả lập JWT service_role không khớp'; END IF;
  RAISE NOTICE 'PASS pre: tiền điều kiện đạt';
END $$;
ROLLBACK;

-- Ca 1: Hai Owner; owner_a (JWT) thu hồi owner_b -> thành công; audit đúng actor và đúng dòng.
BEGIN;
DO $$ DECLARE n int; rid uuid; a uuid := current_setting('brewsip.t_owner_a')::uuid;
  b uuid := current_setting('brewsip.t_owner_b')::uuid; BEGIN
  INSERT INTO public.user_roles(user_id, role) VALUES (b, 'owner') RETURNING id INTO rid;
  PERFORM set_config('request.jwt.claims', json_build_object('sub',a,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  DELETE FROM public.user_roles WHERE id = rid;
  GET DIAGNOSTICS n = ROW_COUNT;
  RESET ROLE;
  IF n <> 1 THEN RAISE EXCEPTION 'FAIL ca 1: DELETE rows=%', n; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.audit_logs WHERE table_name='user_roles' AND action='DELETE'
       AND actor_id = a AND record_id = rid AND (old_data->>'user_id')::uuid = b) THEN
    RAISE EXCEPTION 'FAIL ca 1: thiếu audit actor=owner_a, record=dòng Owner của owner_b'; END IF;
  RAISE NOTICE 'PASS ca 1';
END $$;
ROLLBACK;

-- Ca 2: owner_a (JWT) xóa role Owner cuối cùng -> check_violation.
BEGIN;
DO $$ DECLARE a uuid := current_setting('brewsip.t_owner_a')::uuid; BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub',a,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    DELETE FROM public.user_roles WHERE user_id = a AND role='owner';
    RAISE EXCEPTION 'FAIL ca 2: xóa được Owner cuối cùng';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS ca 2'; END;
END $$;
ROLLBACK;

-- Ca 3: owner_a (JWT) tự khóa is_active khi là Owner cuối cùng -> check_violation.
BEGIN;
DO $$ DECLARE a uuid := current_setting('brewsip.t_owner_a')::uuid; BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub',a,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    UPDATE public.profiles SET is_active = false WHERE id = a;
    RAISE EXCEPTION 'FAIL ca 3: tự khóa được Owner cuối cùng';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS ca 3'; END;
END $$;
ROLLBACK;

-- Ca 4: DB admin xóa auth.users của Owner cuối cùng (cascade) -> check_violation.
BEGIN;
DO $$ BEGIN
  BEGIN
    DELETE FROM auth.users WHERE id = current_setting('brewsip.t_owner_a')::uuid;
    RAISE EXCEPTION 'FAIL ca 4: xóa được tài khoản Owner cuối cùng';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS ca 4'; END;
END $$;
ROLLBACK;

-- Ca 7a: Manager (JWT) tự cấp Owner -> insufficient_privilege (guard) hoặc RLS 42501.
BEGIN;
DO $$ DECLARE m uuid := current_setting('brewsip.t_manager')::uuid; BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub',m,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    INSERT INTO public.user_roles(user_id, role) VALUES (m, 'owner');
    RAISE EXCEPTION 'FAIL ca 7a: Manager tự cấp được Owner';
  EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 7a'; END;
END $$;
ROLLBACK;

-- Ca 7b: Partner (JWT) tự cấp Owner -> insufficient_privilege.
BEGIN;
DO $$ DECLARE p uuid := current_setting('brewsip.t_partner')::uuid; BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub',p,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    INSERT INTO public.user_roles(user_id, role) VALUES (p, 'owner');
    RAISE EXCEPTION 'FAIL ca 7b: Partner tự cấp được Owner';
  EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 7b'; END;
END $$;
ROLLBACK;

-- Ca 7c: Partner (JWT) tự đổi role cửa hàng thành manager -> bị chặn.
--   PASS chỉ khi: P0001 với đúng thông điệp guard_store_permission(), hoặc RLS 0 dòng
--   trong khi Partner thực sự có dòng user_store_access (precheck đã xác nhận).
BEGIN;
DO $$ DECLARE n int; msg text; st text; p uuid := current_setting('brewsip.t_partner')::uuid; BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub',p,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    UPDATE public.user_store_access SET role = 'manager' WHERE user_id = p AND role='partner';
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL ca 7c: Partner tự nâng quyền % dòng', n; END IF;
    RESET ROLE;
    IF NOT EXISTS (SELECT 1 FROM public.user_store_access WHERE user_id=p AND role='partner') THEN
      RAISE EXCEPTION 'FAIL ca 7c: 0 dòng nhưng Partner không có dòng phân quyền (không chứng minh được)'; END IF;
    RAISE NOTICE 'PASS ca 7c (RLS: 0 dòng)';
  EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS msg = MESSAGE_TEXT, st = RETURNED_SQLSTATE;
    IF st = 'P0001' AND msg = 'Chỉ Owner được cấp hoặc thu hồi quyền cửa hàng/lương' THEN
      RAISE NOTICE 'PASS ca 7c (guard_store_permission)';
    ELSE RAISE; END IF;
  END;
END $$;
ROLLBACK;

-- Ca 8: Owner bị khóa (owner_b, is_active=false) không cấp được Owner mới.
--   Chuẩn bị bằng postgres; nếu chuẩn bị lỗi -> lỗi thật, script dừng (không PASS giả).
BEGIN;
DO $$ DECLARE b uuid := current_setting('brewsip.t_owner_b')::uuid;
  o uuid := current_setting('brewsip.t_other')::uuid; BEGIN
  INSERT INTO public.user_roles(user_id, role) VALUES (b, 'owner');
  UPDATE public.profiles SET is_active = false WHERE id = b;
  PERFORM set_config('request.jwt.claims', json_build_object('sub',b,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    INSERT INTO public.user_roles(user_id, role) VALUES (o, 'owner');
    RAISE EXCEPTION 'FAIL ca 8: Owner bị khóa vẫn cấp được Owner';
  EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 8'; END;
END $$;
ROLLBACK;

-- Ca 9: service_role (BYPASSRLS): claims role=service_role + SET ROLE service_role.
-- 9a. Một Owner: service_role INSERT Owner -> insufficient_privilege.
BEGIN;
DO $$ BEGIN
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  SET LOCAL ROLE service_role;
  BEGIN
    INSERT INTO public.user_roles(user_id, role) VALUES (current_setting('brewsip.t_other')::uuid, 'owner');
    RAISE EXCEPTION 'FAIL ca 9a: service_role cấp được Owner';
  EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 9a'; END;
END $$;
ROLLBACK;

-- 9b. Một Owner: service_role UPDATE user_id của owner_a sang other -> insufficient_privilege.
BEGIN;
DO $$ BEGIN
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  SET LOCAL ROLE service_role;
  BEGIN
    UPDATE public.user_roles SET user_id = current_setting('brewsip.t_other')::uuid
    WHERE user_id = current_setting('brewsip.t_owner_a')::uuid AND role='owner';
    RAISE EXCEPTION 'FAIL ca 9b: service_role chuyển được Owner';
  EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 9b'; END;
END $$;
ROLLBACK;

-- 9c. Hai Owner: service_role UPDATE user_id của owner_b sang other -> insufficient_privilege.
BEGIN;
DO $$ DECLARE b uuid := current_setting('brewsip.t_owner_b')::uuid;
  o uuid := current_setting('brewsip.t_other')::uuid; BEGIN
  INSERT INTO public.user_roles(user_id, role) VALUES (b, 'owner');
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  SET LOCAL ROLE service_role;
  BEGIN
    UPDATE public.user_roles SET user_id = o WHERE user_id = b AND role='owner';
    RAISE EXCEPTION 'FAIL ca 9c: service_role chuyển được Owner';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
  IF EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = o AND role='owner') THEN
    RAISE EXCEPTION 'FAIL ca 9c: other đã thành Owner'; END IF;
  RAISE NOTICE 'PASS ca 9c';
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
  IF n <> 1 OR (SELECT count(*) FROM public.user_roles WHERE role='owner') <> 1 THEN
    RAISE EXCEPTION 'FAIL ca 9d: rows=%', n; END IF;
  RAISE NOTICE 'PASS ca 9d';
END $$;
ROLLBACK;

-- 9e. Một Owner: service_role DELETE Owner cuối cùng -> check_violation.
BEGIN;
DO $$ BEGIN
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  SET LOCAL ROLE service_role;
  BEGIN
    DELETE FROM public.user_roles
    WHERE user_id = current_setting('brewsip.t_owner_a')::uuid AND role='owner';
    RAISE EXCEPTION 'FAIL ca 9e: xóa được Owner cuối cùng';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS ca 9e'; END;
END $$;
ROLLBACK;

-- 9f. owner_a (JWT) đổi user_id sang owner_b -> insufficient_privilege;
--     chuyển quyền hợp lệ (INSERT owner_b rồi DELETE owner_a) -> thành công.
BEGIN;
DO $$ DECLARE n int; a uuid := current_setting('brewsip.t_owner_a')::uuid;
  b uuid := current_setting('brewsip.t_owner_b')::uuid; BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub',a,'role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    UPDATE public.user_roles SET user_id = b WHERE user_id = a AND role='owner';
    RAISE EXCEPTION 'FAIL ca 9f-update: đổi được user_id của Owner';
  EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS ca 9f-update'; END;
  INSERT INTO public.user_roles(user_id, role) VALUES (b, 'owner');
  DELETE FROM public.user_roles WHERE user_id = a AND role='owner';
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n <> 1 THEN RAISE EXCEPTION 'FAIL ca 9f-transfer: DELETE rows=%', n; END IF;
  RAISE NOTICE 'PASS ca 9f-transfer';
END $$;
ROLLBACK;

RESET request.jwt.claims;
\echo 'Script chạy hết. Chưa phải kết luận: kiểm log bằng'
\echo '  grep -c "PASS pre" last-owner.log  -> phải = 1'
\echo '  grep -c "PASS ca"  last-owner.log  -> phải = 15'
\echo '  grep -c "FAIL"     last-owner.log  -> phải = 0'

-- Ca 5 (HAI PHIÊN, làm tay; cần đúng 2 Owner active, chuẩn bị trước rồi dọn sau):
--   Phiên 1: BEGIN; SELECT set_config('request.jwt.claims','{"sub":"<owner_a>","role":"authenticated"}',true);
--            SET LOCAL ROLE authenticated; DELETE FROM public.user_roles WHERE user_id='<owner_a>';
--   Phiên 2: tương tự với owner_b -> phải CHỜ advisory lock.
--   Phiên 1: COMMIT; -> Phiên 2 nhận check_violation, ROLLBACK. Cuối: đúng 1 Owner active.
--   Lặp lại với BEGIN ISOLATION LEVEL REPEATABLE READ: bị từ chối ngay.
-- Ca 6 (QUY TRÌNH): bootstrap chạy trước khi cài guard; sau khi cài guard, postgres không
--   JWT INSERT Owner vẫn hợp lệ (gián tiếp kiểm ở bước chuẩn bị ca 1, 8, 9c, 9d).
