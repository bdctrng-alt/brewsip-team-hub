-- BREWSIP ĐỢT 1 — BOOTSTRAP OWNER ĐẦU TIÊN. BẢN NHÁP, CHƯA CHẠY Ở ĐÂU CẢ.
-- Chính sách (đang áp dụng, chờ xác nhận): cho phép NHIỀU Owner. Script này chỉ tạo
-- Owner ĐẦU TIÊN, đúng một lần. Owner tiếp theo do Owner đang active cấp qua
-- user_roles (policy roles_owner_all), có audit trigger.
-- Không phải function: không tồn tại object nào để client/service_role gọi lại.
-- Chạy bằng postgres qua SQL Editor hoặc kết nối database trực tiếp, SAU migration Đợt 1.
-- Trước khi chạy: thay địa chỉ email trong set_config bên dưới. Tài khoản phải đã
-- được mời, đã xác nhận email và đã đặt mật khẩu.
BEGIN;
SET LOCAL search_path = '';
SELECT pg_catalog.set_config('brewsip.bootstrap_email', 'THAY_EMAIL_OWNER_O_DAY', true);

DO $$
DECLARE
  _email text := lower(trim(current_setting('brewsip.bootstrap_email')));
  _target uuid;
BEGIN
  -- Chỉ DB admin; Data API luôn có session_user=authenticator nên không vượt được.
  IF session_user <> 'postgres' OR current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Bootstrap chỉ chạy bằng postgres'; END IF;
  IF auth.uid() IS NOT NULL OR auth.role() IS NOT NULL THEN
    RAISE EXCEPTION 'Bootstrap không được chạy trong ngữ cảnh JWT'; END IF;
  IF _email = '' OR _email = 'thay_email_owner_o_day' THEN
    RAISE EXCEPTION 'Chưa điền email Owner'; END IF;
  -- Đợt 1 phải đã áp dụng (user_roles chỉ còn role owner).
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_constraint
      WHERE conname='user_roles_owner_only' AND conrelid='public.user_roles'::regclass) THEN
    RAISE EXCEPTION 'Đợt 1 chưa được áp dụng'; END IF;

  -- Chống chạy đồng thời: advisory lock giao dịch + khóa bảng chặn INSERT song song.
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('brewsip.bootstrap_first_owner'));
  LOCK TABLE public.user_roles IN SHARE ROW EXCLUSIVE MODE;

  -- Fail-closed: đã có Owner (kể cả bootstrap trước đó) thì dừng vĩnh viễn.
  IF EXISTS (SELECT 1 FROM public.user_roles WHERE role='owner')
  OR EXISTS (SELECT 1 FROM public.audit_logs WHERE action='BOOTSTRAP_OWNER') THEN
    RAISE EXCEPTION 'Đã có Owner hoặc đã bootstrap; cấp Owner tiếp theo qua Owner hiện có'; END IF;

  SELECT u.id INTO _target FROM auth.users u
  JOIN public.profiles p ON p.id = u.id
  WHERE lower(u.email) = _email AND u.email_confirmed_at IS NOT NULL
    AND u.deleted_at IS NULL AND p.is_active;
  IF _target IS NULL THEN
    RAISE EXCEPTION 'Không có tài khoản đã xác nhận, đang active với email này'; END IF;

  INSERT INTO public.user_roles(user_id, role) VALUES (_target, 'owner');
  -- Trigger write_audit_log đã ghi INSERT user_roles với actor_id NULL (không có JWT).
  -- Ghi thêm bản ghi bootstrap: actor_id NULL (không giả mạo thành target),
  -- người thực hiện là session_user, người nhận là target_user_id.
  INSERT INTO public.audit_logs(actor_id, action, table_name, record_id, new_data)
  VALUES (NULL, 'BOOTSTRAP_OWNER', 'user_roles', _target,
    jsonb_build_object('executed_by_db_role', session_user, 'target_user_id', _target,
      'role', 'owner', 'executed_at', now()));

  IF (SELECT count(*) FROM public.user_roles WHERE role='owner') <> 1 THEN
    RAISE EXCEPTION 'Sau bootstrap phải có đúng 1 Owner'; END IF;
END $$;
COMMIT;
-- Chạy lại script lần hai phải dừng với "Đã có Owner hoặc đã bootstrap".
