-- 22 — Đăng nhập bằng số điện thoại (phone + password, no email). Runs after 20 (independent of 21 kiosk lock).
-- Owner request (2026-12-18): staff log in with their phone number and a password; no email, no
-- SMS. Quản lý trở lên (Manager, Operating Partner, Partner, Owner) create the login from the
-- staff profile and hand over a temporary password; when someone forgets their password, the
-- manager presses "Đặt lại mật khẩu" and gets a new temporary password. On the next sign-in the app
-- makes the person choose their own password.
--
-- How: the Auth account's login is a fixed placeholder address <0xxxxxxxxx>@sdt.brewsip.invalid
-- (reserved .invalid domain, never mailed). The login page turns a typed phone number into that
-- address, so Supabase's normal email+password sign-in is used and no mail/SMS is ever sent.
-- The accounts are written here (SECURITY DEFINER, same shape as accounts Supabase creates:
-- auth.users + auth.identities, bcrypt hash from pgcrypto) so no service-role key is needed.
-- raw_app_meta_data.must_change_password = true marks a temporary password (users cannot edit
-- app_metadata; the app routes such users to /doi-mat-khau until brewsip_password_changed()).
--
-- Who may act on an employee: an active caller at the employee's (active) store with rank ≥
-- Quản lý and strictly above the employee's rank; the Owner on anyone but themselves. Never on
-- their own account. Every create/reset goes to audit_logs (who, when, which employee).
-- A reset also signs the person out everywhere (their sessions and refresh tokens are removed).

BEGIN;
DO $$ BEGIN
  IF to_regprocedure('public.brewsip_payroll_contract()') IS NULL THEN RAISE EXCEPTION 'Run 20 first'; END IF;
  IF to_regprocedure('public.brewsip_login_contract()') IS NOT NULL THEN RAISE EXCEPTION '22 already applied'; END IF;
END $$;

CREATE FUNCTION public.brewsip_login_contract() RETURNS int LANGUAGE sql IMMUTABLE AS $$ SELECT 22 $$;

-- 0912 345 678 / +84 912 345 678 / 84912345678 → 0912345678; NULL when not a 10-digit VN number.
CREATE FUNCTION private.v1_login_phone(_raw text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT CASE WHEN d ~ '^0[0-9]{9}$' THEN d END
  FROM (SELECT CASE WHEN x ~ '^84[0-9]{9}$' THEN '0'||substr(x,3) ELSE x END AS d
        FROM (SELECT regexp_replace(coalesce(_raw,''), '[^0-9]', '', 'g') AS x) a) b
$$;
CREATE FUNCTION private.v1_phone_email(_phone text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT _phone || '@sdt.brewsip.invalid'
$$;

-- Caller may create / reset the login of this employee.
CREATE FUNCTION private.v1_can_manage_login(_employee uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT auth.uid() IS NOT NULL AND private.is_active_user() AND EXISTS (
    SELECT 1 FROM public.employees e
    WHERE e.id=_employee AND e.user_id IS DISTINCT FROM auth.uid()
      AND (private.is_owner() OR (
        private.v1_store_active(e.store_id)
        AND private.v1_my_rank(e.store_id) >= 30
        AND private.v1_my_rank(e.store_id) > private.v1_employee_rank(e.id)
        AND NOT EXISTS (SELECT 1 FROM public.user_roles r WHERE r.user_id=e.user_id AND r.role='owner'))))
$$;

-- The Phase 1 guards let only the Owner link an account to an employee or grant a store role.
-- brewsip_create_phone_login (and only it) sets the transaction-local flag brewsip.login_grant to
-- the new account id; the guards then accept exactly two writes for that account: employees.user_id
-- NULL → new id (nothing else changed) and one user_store_access INSERT without salary/approval
-- flags and not Owner. Clients cannot set custom settings through the Data API.
CREATE FUNCTION private.v1_login_grant_ok(_table text, _op text, _old jsonb, _new jsonb) RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path='' AS $$
DECLARE g text := nullif(current_setting('brewsip.login_grant', true), '');
BEGIN
  IF g IS NULL THEN RETURN false; END IF;
  IF _table='employees' AND _op='UPDATE' THEN
    RETURN _old->>'user_id' IS NULL AND _new->>'user_id' = g
      AND (_new - 'user_id' - 'updated_at') = (_old - 'user_id' - 'updated_at');
  ELSIF _table='user_store_access' AND _op='INSERT' THEN
    RETURN _new->>'user_id' = g AND _new->>'role' <> 'owner'
      AND NOT coalesce((_new->>'can_view_compensation')::boolean, false)
      AND NOT coalesce((_new->>'can_approve')::boolean, false);
  END IF;
  RETURN false;
END $$;
REVOKE ALL ON FUNCTION private.v1_login_grant_ok(text,text,jsonb,jsonb) FROM PUBLIC, anon, authenticated, service_role;
-- Patch the two guards in place (their bodies differ slightly between Staging and Production):
-- one line right after the first BEGIN.
DO $$ DECLARE f text; d text; n text;
BEGIN
  FOREACH f IN ARRAY ARRAY['private.guard_employee_identity()','private.guard_store_permission()'] LOOP
    d := pg_get_functiondef(f::regprocedure);
    IF position('v1_login_grant_ok' IN d) > 0 THEN RAISE EXCEPTION '% already patched', f; END IF;
    IF position(E'\nBEGIN\n' IN d) = 0 THEN RAISE EXCEPTION '% has unexpected shape; review 22', f; END IF;
    n := regexp_replace(d, E'\nBEGIN\n',
      E'\nBEGIN\n  IF private.v1_login_grant_ok(TG_TABLE_NAME, TG_OP, CASE WHEN TG_OP<>''INSERT'' THEN to_jsonb(OLD) END, to_jsonb(NEW)) THEN RETURN NEW; END IF; -- 22 phone login\n');
    EXECUTE n;
  END LOOP;
END $$;

-- 8 easy-to-read characters (no 0/O/1/l/I).
CREATE FUNCTION private.v1_temp_password() RETURNS text LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE a text := 'abcdefghjkmnpqrstuvwxyz23456789'; b bytea := extensions.gen_random_bytes(8); r text := ''; i int;
BEGIN
  FOR i IN 0..7 LOOP r := r || substr(a, 1 + (get_byte(b, i) % length(a)), 1); END LOOP;
  RETURN r;
END $$;

-- Login state for employee profiles the caller can see: who has a login, how they log in, and
-- whether the caller may create / reset it.
CREATE FUNCTION public.brewsip_login_status(_employees uuid[]) RETURNS TABLE(employee_id uuid, has_login boolean,
  login text, login_kind text, must_change boolean, can_manage boolean, phone_ok boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT e.id, e.user_id IS NOT NULL,
    CASE WHEN u.email LIKE '%@sdt.brewsip.invalid' THEN split_part(u.email,'@',1) ELSE u.email::text END,
    CASE WHEN u.id IS NULL THEN NULL WHEN u.email LIKE '%@sdt.brewsip.invalid' THEN 'phone' ELSE 'email' END,
    coalesce((u.raw_app_meta_data->>'must_change_password')::boolean, false),
    private.v1_can_manage_login(e.id),
    private.v1_login_phone(e.phone) IS NOT NULL
  FROM public.employees e LEFT JOIN auth.users u ON u.id=e.user_id
  WHERE e.id = ANY(_employees[1:200]) AND private.is_active_user()
    AND (e.user_id=auth.uid() OR private.v1_can_manage_login(e.id))
$$;

-- Create a phone login for an employee without an account. Returns the login phone and a one-time
-- temporary password (shown once to the manager; only its hash is stored).
CREATE FUNCTION public.brewsip_create_phone_login(_employee uuid, _role public.app_role) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE e public.employees; p text; mail text; pw text := private.v1_temp_password(); uid uuid := gen_random_uuid();
BEGIN
  IF NOT private.v1_can_manage_login(_employee) THEN
    RAISE EXCEPTION 'Bạn không có quyền tạo tài khoản cho nhân viên này.' USING ERRCODE='P0001';
  END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF e.user_id IS NOT NULL THEN RAISE EXCEPTION 'Nhân viên này đã có tài khoản. Dùng "Đặt lại mật khẩu" nếu quên.' USING ERRCODE='P0001'; END IF;
  IF e.status <> 'active' THEN RAISE EXCEPTION 'Chỉ tạo tài khoản cho nhân viên đang làm.' USING ERRCODE='P0001'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.stores WHERE id=e.store_id AND is_active) THEN RAISE EXCEPTION 'Cửa hàng đã ngừng hoạt động.' USING ERRCODE='P0001'; END IF;
  IF _role = 'owner' THEN RAISE EXCEPTION 'Không tạo tài khoản Chủ thương hiệu ở đây.' USING ERRCODE='P0001'; END IF;
  IF NOT private.is_owner() AND private.v1_role_rank(_role::text) >= private.v1_my_rank(e.store_id) THEN
    RAISE EXCEPTION 'Chỉ được tạo tài khoản có vai trò thấp hơn vai trò của bạn.' USING ERRCODE='P0001';
  END IF;
  p := private.v1_login_phone(e.phone);
  IF p IS NULL THEN RAISE EXCEPTION 'Số điện thoại trong hồ sơ chưa đúng (cần 10 số, ví dụ 0912345678). Sửa hồ sơ trước.' USING ERRCODE='P0001'; END IF;
  mail := private.v1_phone_email(p);
  IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email)=mail) THEN
    RAISE EXCEPTION 'Số điện thoại % đã được dùng cho một tài khoản khác.', p USING ERRCODE='P0001';
  END IF;

  INSERT INTO auth.users(instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, recovery_token, email_change_token_new, email_change, email_change_token_current,
    phone_change, phone_change_token, reauthentication_token)
  VALUES ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', mail,
    extensions.crypt(pw, extensions.gen_salt('bf')), now(),
    jsonb_build_object('provider','email','providers',jsonb_build_array('email'),'must_change_password',true,'login_phone',p),
    jsonb_build_object('full_name', e.full_name), now(), now(), '', '', '', '', '', '', '', '');
  INSERT INTO auth.identities(id, user_id, provider, provider_id, identity_data, created_at, updated_at, last_sign_in_at)
  VALUES (gen_random_uuid(), uid, 'email', uid::text,
    jsonb_build_object('sub', uid::text, 'email', mail, 'email_verified', true), now(), now(), NULL);

  -- handle_new_user() created the profile; keep its name/phone in step with the employee record.
  UPDATE public.profiles SET full_name=e.full_name, phone=p WHERE id=uid;
  PERFORM set_config('brewsip.login_grant', uid::text, true);
  UPDATE public.employees SET user_id=uid WHERE id=e.id;
  INSERT INTO public.user_store_access(user_id, store_id, role, can_view_compensation)
  VALUES (uid, e.store_id, _role, false) ON CONFLICT (user_id, store_id) DO NOTHING;
  PERFORM set_config('brewsip.login_grant', '', true);
  PERFORM private.v1_admin_audit('phone_login_created','employees',e.id,
    jsonb_build_object('user',uid,'login',p,'role',_role,'store',e.store_id),NULL);
  RETURN jsonb_build_object('login', p, 'temp_password', pw, 'user_id', uid);
END $$;

-- New temporary password for an employee's existing login (phone or email); signs them out.
CREATE FUNCTION public.brewsip_reset_login_password(_employee uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE e public.employees; u auth.users; pw text := private.v1_temp_password();
BEGIN
  IF NOT private.v1_can_manage_login(_employee) THEN
    RAISE EXCEPTION 'Bạn không có quyền đặt lại mật khẩu cho nhân viên này.' USING ERRCODE='P0001';
  END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee;
  SELECT * INTO u FROM auth.users WHERE id=e.user_id FOR UPDATE;
  IF u.id IS NULL THEN RAISE EXCEPTION 'Nhân viên này chưa có tài khoản đăng nhập.' USING ERRCODE='P0001'; END IF;
  UPDATE auth.users SET encrypted_password=extensions.crypt(pw, extensions.gen_salt('bf')),
    raw_app_meta_data=coalesce(raw_app_meta_data,'{}'::jsonb) || jsonb_build_object('must_change_password',true),
    recovery_token='', updated_at=now()
   WHERE id=u.id;
  DELETE FROM auth.refresh_tokens WHERE user_id=u.id::text;
  DELETE FROM auth.sessions WHERE user_id=u.id;
  PERFORM private.v1_admin_audit('login_password_reset','employees',e.id,jsonb_build_object('user',u.id),NULL);
  RETURN jsonb_build_object(
    'login', CASE WHEN u.email LIKE '%@sdt.brewsip.invalid' THEN split_part(u.email,'@',1) ELSE u.email::text END,
    'temp_password', pw);
END $$;

-- The signed-in person replaced their temporary password (called right after auth.updateUser).
CREATE FUNCTION public.brewsip_password_changed() RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
  UPDATE auth.users SET raw_app_meta_data = raw_app_meta_data - 'must_change_password', updated_at=now()
   WHERE id=auth.uid() AND raw_app_meta_data ? 'must_change_password';
$$;

REVOKE ALL ON FUNCTION private.v1_login_phone(text), private.v1_phone_email(text), private.v1_can_manage_login(uuid),
  private.v1_temp_password() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.v1_can_manage_login(uuid) TO authenticated;
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['brewsip_login_contract()','brewsip_login_status(uuid[])',
    'brewsip_create_phone_login(uuid,public.app_role)','brewsip_reset_login_password(uuid)',
    'brewsip_password_changed()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, service_role', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $$;
COMMIT;
