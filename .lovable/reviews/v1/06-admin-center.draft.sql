-- CANONICAL ADDITIVE V1 DRAFT 06 — OWNER ADMIN CENTER. NOT APPROVED. NEVER EXECUTED IN THIS TASK.
-- Order: historical migrations → Phase 1 → last-owner guard → V1 01..05 → 06.
-- No accounts, Owner bootstrap, demo rows, bucket writes or service-role DML.
-- Authorization is enforced HERE (every RPC re-checks the active Owner); the app's
-- server-side Owner check is only an additional layer. Contract 4 is a capability probe,
-- never a permission.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $$ BEGIN
  IF to_regprocedure('private.is_owner()') IS NULL
    OR to_regprocedure('private.is_active_user()') IS NULL
    OR to_regprocedure('private.guard_last_owner()') IS NULL
    OR to_regprocedure('public.brewsip_performance_contract()') IS NULL THEN
    RAISE EXCEPTION 'Phase 1, last-owner guard and V1 01..05 are required before 06';
  END IF;
  IF to_regclass('public.account_invitations') IS NOT NULL THEN
    RAISE EXCEPTION '06 already applied or schema drift';
  END IF;
  -- Store codes must already be unique case-insensitively before the stricter index.
  IF EXISTS (SELECT upper(store_code) FROM public.stores GROUP BY 1 HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Duplicate store codes (case-insensitive) must be resolved first';
  END IF;
  IF EXISTS (SELECT user_id FROM public.employees WHERE user_id IS NOT NULL GROUP BY 1 HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'An Auth user is linked to several employee profiles; resolve before 06';
  END IF;
END $$;

-- 1. STORES: unique code (also case-insensitive), no hard delete, updated_at for stale-write guard.
ALTER TABLE public.stores ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE public.stores ADD CONSTRAINT stores_code_format CHECK (store_code ~ '^[A-Z0-9-]{2,20}$') NOT VALID;
CREATE UNIQUE INDEX stores_code_ci ON public.stores (upper(store_code));
REVOKE DELETE ON public.stores FROM PUBLIC, anon, authenticated, service_role;
CREATE FUNCTION private.v1_no_store_delete() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN RAISE EXCEPTION 'Stores are never deleted; set is_active = false' USING ERRCODE='P0001'; END $$;
CREATE TRIGGER trg_store_no_delete BEFORE DELETE ON public.stores FOR EACH ROW EXECUTE FUNCTION private.v1_no_store_delete();
CREATE TRIGGER trg_store_updated BEFORE UPDATE ON public.stores FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- History stays readable for inactive stores; only writes/new assignments require an active store.
CREATE FUNCTION private.v1_store_readable(_store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT private.is_active_user() AND EXISTS(SELECT 1 FROM public.stores WHERE id=_store)
$$;
REVOKE ALL ON FUNCTION private.v1_store_readable(uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION private.v1_store_readable(uuid) TO authenticated;
DO $$ DECLARE p record; BEGIN
  FOR p IN SELECT schemaname, tablename, policyname, qual FROM pg_policies
           WHERE schemaname IN ('public','storage') AND cmd='SELECT' AND qual LIKE '%v1_store_active%' LOOP
    EXECUTE format('ALTER POLICY %I ON %I.%I USING (%s)', p.policyname, p.schemaname, p.tablename,
                   replace(p.qual, 'v1_store_active', 'v1_store_readable'));
  END LOOP;
END $$;

-- New assignments to an inactive store are refused at the database.
CREATE FUNCTION private.v1_require_active_store() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF (TG_OP='INSERT' OR NEW.store_id IS DISTINCT FROM OLD.store_id)
     AND NOT EXISTS (SELECT 1 FROM public.stores WHERE id=NEW.store_id AND is_active) THEN
    RAISE EXCEPTION 'Store is inactive; new assignments are not allowed' USING ERRCODE='P0001';
  END IF;
  RETURN NEW;
END $$;
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['user_store_access','employees','training_assignments','checklist_shift_runs'] LOOP
    IF to_regclass('public.'||t) IS NOT NULL THEN
      EXECUTE format('CREATE TRIGGER trg_active_store_%1$s BEFORE INSERT OR UPDATE OF store_id ON public.%1$I FOR EACH ROW EXECUTE FUNCTION private.v1_require_active_store()', t);
    END IF;
  END LOOP;
END $$;

-- 2. ACCOUNTS: employee ↔ Auth user strictly one-to-one.
CREATE UNIQUE INDEX employees_user_unique ON public.employees(user_id) WHERE user_id IS NOT NULL;

CREATE TABLE public.account_invitations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.employees(id),
  email text NOT NULL CHECK (email = lower(email) AND position('@' in email) > 1),
  store_id uuid NOT NULL REFERENCES public.stores(id),
  role public.app_role NOT NULL CHECK (role <> 'owner'),
  auth_user_id uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','sent','link_failed','accepted','cancelled')),
  invited_by uuid NOT NULL,
  sent_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
-- Idempotency: at most one open invitation per employee and per email.
CREATE UNIQUE INDEX invitations_open_employee ON public.account_invitations(employee_id) WHERE status IN ('pending','sent','link_failed');
CREATE UNIQUE INDEX invitations_open_email ON public.account_invitations(email) WHERE status IN ('pending','sent','link_failed');
ALTER TABLE public.account_invitations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.account_invitations FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.account_invitations TO authenticated;
CREATE POLICY inv_owner_read ON public.account_invitations FOR SELECT TO authenticated USING (private.is_owner());
CREATE TRIGGER trg_inv_updated BEFORE UPDATE ON public.account_invitations FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_audit_account_invitations AFTER INSERT OR UPDATE OR DELETE ON public.account_invitations FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

-- Reason-bearing admin audit (in addition to row triggers).
ALTER TABLE public.audit_logs ADD COLUMN reason text;
CREATE FUNCTION private.v1_admin_audit(_action text, _table text, _record uuid, _new jsonb, _reason text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
 INSERT INTO public.audit_logs(actor_id, action, table_name, record_id, new_data, reason)
 VALUES (auth.uid(), _action, _table, _record, _new, _reason)
$$;
REVOKE ALL ON FUNCTION private.v1_admin_audit(text,text,uuid,jsonb,text) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION private.v1_require_owner() RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() OR NOT private.is_owner() THEN
    RAISE EXCEPTION 'Only an active Owner may perform this action' USING ERRCODE='42501';
  END IF;
END $$;
REVOKE ALL ON FUNCTION private.v1_require_owner() FROM PUBLIC, anon, authenticated, service_role;

-- 3. RPCs (all SECURITY DEFINER, all re-check the active Owner, EXECUTE only to authenticated).
CREATE FUNCTION public.brewsip_admin_contract() RETURNS int LANGUAGE sql IMMUTABLE AS $$ SELECT 4 $$;

CREATE FUNCTION public.brewsip_admin_stores() RETURNS TABLE(id uuid, store_code text, store_name text, address text, is_active boolean, updated_at timestamptz, employee_count bigint, managers text[], partners text[])
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN QUERY
  SELECT s.id, s.store_code, s.store_name, s.address, s.is_active, s.updated_at,
    (SELECT count(*) FROM public.employees e WHERE e.store_id=s.id AND e.status='active'),
    coalesce((SELECT array_agg(coalesce(e.full_name, p.full_name, 'Chưa đặt tên') ORDER BY 1) FROM public.user_store_access a JOIN public.profiles p ON p.id=a.user_id LEFT JOIN public.employees e ON e.user_id=a.user_id WHERE a.store_id=s.id AND a.role='manager'), '{}'),
    coalesce((SELECT array_agg(coalesce(e.full_name, p.full_name, 'Chưa đặt tên') ORDER BY 1) FROM public.user_store_access a JOIN public.profiles p ON p.id=a.user_id LEFT JOIN public.employees e ON e.user_id=a.user_id WHERE a.store_id=s.id AND a.role='partner'), '{}')
  FROM public.stores s ORDER BY s.is_active DESC, s.store_code;
END $$;

CREATE FUNCTION public.brewsip_admin_save_store(_id uuid, _code text, _name text, _address text, _active boolean, _expected_updated_at timestamptz)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r uuid;
BEGIN
  PERFORM private.v1_require_owner();
  IF _id IS NULL THEN
    INSERT INTO public.stores(store_code, store_name, address, is_active) VALUES (upper(trim(_code)), trim(_name), nullif(trim(_address),''), _active) RETURNING id INTO r;
  ELSE
    UPDATE public.stores SET store_code=upper(trim(_code)), store_name=trim(_name), address=nullif(trim(_address),''), is_active=_active
     WHERE id=_id AND updated_at=_expected_updated_at RETURNING id INTO r;
    IF r IS NULL THEN RAISE EXCEPTION 'Cửa hàng đã được người khác cập nhật. Tải lại rồi thử lại.' USING ERRCODE='P0001'; END IF;
  END IF;
  RETURN r;
END $$;

CREATE FUNCTION public.brewsip_admin_accounts(_q text) RETURNS TABLE(user_id uuid, employee_id uuid, full_name text, email text, employee_store_id uuid, is_active boolean, owner boolean, roles jsonb, invitation jsonb)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN QUERY
  WITH people AS (
    SELECT e.user_id AS uid, e.id AS eid, e.full_name AS name, e.store_id AS sid FROM public.employees e
    UNION ALL
    SELECT p.id, NULL, coalesce(p.full_name, 'Chưa đặt tên'), NULL FROM public.profiles p
     WHERE NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.user_id=p.id)
  )
  SELECT x.uid, x.eid, x.name, u.email::text, x.sid, p.is_active,
    EXISTS(SELECT 1 FROM public.user_roles r WHERE r.user_id=x.uid AND r.role='owner'),
    coalesce((SELECT jsonb_agg(jsonb_build_object('store_id',a.store_id,'role',a.role,'can_view_compensation',a.can_view_compensation)) FROM public.user_store_access a WHERE a.user_id=x.uid), '[]'),
    (SELECT jsonb_build_object('id',i.id,'status',i.status,'sent_at',i.sent_at) FROM public.account_invitations i WHERE i.employee_id=x.eid ORDER BY i.created_at DESC LIMIT 1)
  FROM people x LEFT JOIN auth.users u ON u.id=x.uid LEFT JOIN public.profiles p ON p.id=x.uid
  WHERE _q='' OR x.name ILIKE '%'||_q||'%' OR u.email ILIKE '%'||_q||'%'
  ORDER BY x.name LIMIT 500;
END $$;

-- Begin is idempotent: locks the employee row, reuses the open invitation, never creates users.
CREATE FUNCTION public.brewsip_admin_begin_invitation(_employee uuid, _email text, _role public.app_role)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE e public.employees; i public.account_invitations;
BEGIN
  PERFORM private.v1_require_owner();
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy hồ sơ nhân viên.' USING ERRCODE='P0001'; END IF;
  IF e.user_id IS NOT NULL THEN RAISE EXCEPTION 'Hồ sơ đã liên kết tài khoản; không mời lại.' USING ERRCODE='P0001'; END IF;
  IF e.status <> 'active' THEN RAISE EXCEPTION 'Chỉ mời nhân viên đang làm việc.' USING ERRCODE='P0001'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.stores WHERE id=e.store_id AND is_active) THEN RAISE EXCEPTION 'Cửa hàng đã ngừng hoạt động.' USING ERRCODE='P0001'; END IF;
  IF _role='owner' THEN RAISE EXCEPTION 'Owner không được cấp qua lời mời.' USING ERRCODE='P0001'; END IF;
  SELECT * INTO i FROM public.account_invitations WHERE employee_id=_employee AND status IN ('pending','sent','link_failed') FOR UPDATE;
  IF FOUND THEN
    IF i.email <> lower(_email) THEN RAISE EXCEPTION 'Đã có lời mời mở với email khác; hủy trước khi đổi email.' USING ERRCODE='P0001'; END IF;
  ELSE
    INSERT INTO public.account_invitations(employee_id, email, store_id, role, invited_by)
    VALUES (_employee, lower(_email), e.store_id, _role, auth.uid()) RETURNING * INTO i;
  END IF;
  RETURN jsonb_build_object('id',i.id,'auth_user_id',i.auth_user_id,'email',i.email);
END $$;

CREATE FUNCTION public.brewsip_admin_open_invitation(_id uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE i public.account_invitations;
BEGIN
  PERFORM private.v1_require_owner();
  SELECT * INTO i FROM public.account_invitations WHERE id=_id AND status IN ('pending','sent','link_failed') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Lời mời đã đóng.' USING ERRCODE='P0001'; END IF;
  RETURN jsonb_build_object('id',i.id,'auth_user_id',i.auth_user_id,'email',i.email);
END $$;

CREATE FUNCTION public.brewsip_admin_record_invited_user(_id uuid, _user uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.account_invitations SET auth_user_id=_user, status='sent', sent_at=now()
   WHERE id=_id AND status IN ('pending','sent','link_failed') AND (auth_user_id IS NULL OR auth_user_id=_user);
  IF NOT FOUND THEN RAISE EXCEPTION 'Lời mời không khớp tài khoản đã ghi.' USING ERRCODE='P0001'; END IF;
END $$;

-- Linking: one transaction for employee.user_id + store role; failure leaves nothing half-done.
CREATE FUNCTION public.brewsip_admin_link_invitation(_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE i public.account_invitations;
BEGIN
  PERFORM private.v1_require_owner();
  SELECT * INTO i FROM public.account_invitations WHERE id=_id AND status IN ('sent','link_failed') AND auth_user_id IS NOT NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Lời mời chưa gửi hoặc đã đóng.' USING ERRCODE='P0001'; END IF;
  UPDATE public.employees SET user_id=i.auth_user_id WHERE id=i.employee_id AND (user_id IS NULL OR user_id=i.auth_user_id);
  IF NOT FOUND THEN RAISE EXCEPTION 'Hồ sơ đã liên kết với tài khoản khác.' USING ERRCODE='P0001'; END IF;
  INSERT INTO public.user_store_access(user_id, store_id, role, can_view_compensation)
  VALUES (i.auth_user_id, i.store_id, i.role, false)
  ON CONFLICT (user_id, store_id) DO NOTHING;
  UPDATE public.account_invitations SET status='sent' WHERE id=_id;
  PERFORM private.v1_admin_audit('invitation_linked','account_invitations',_id,jsonb_build_object('employee',i.employee_id,'role',i.role,'store',i.store_id),NULL);
END $$;

CREATE FUNCTION public.brewsip_admin_mark_link_failed(_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.account_invitations SET status='link_failed' WHERE id=_id AND status IN ('pending','sent');
END $$;

-- Cancel: never deletes an Auth user or profile. Unlinks only a never-signed-in invited user,
-- removes only the store role this invitation granted, and locks that unaccepted login.
CREATE FUNCTION public.brewsip_admin_cancel_invitation(_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE i public.account_invitations; accepted boolean;
BEGIN
  PERFORM private.v1_require_owner();
  SELECT * INTO i FROM public.account_invitations WHERE id=_id AND status IN ('pending','sent','link_failed') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Lời mời đã đóng hoặc đã được chấp nhận.' USING ERRCODE='P0001'; END IF;
  SELECT (u.email_confirmed_at IS NOT NULL OR u.last_sign_in_at IS NOT NULL) INTO accepted FROM auth.users u WHERE u.id=i.auth_user_id;
  IF coalesce(accepted,false) THEN
    UPDATE public.account_invitations SET status='accepted', closed_at=now() WHERE id=_id;
    RAISE EXCEPTION 'Tài khoản đã chấp nhận lời mời; dùng Khóa tài khoản thay vì hủy.' USING ERRCODE='P0001';
  END IF;
  IF i.auth_user_id IS NOT NULL THEN
    UPDATE public.employees SET user_id=NULL WHERE id=i.employee_id AND user_id=i.auth_user_id;
    DELETE FROM public.user_store_access WHERE user_id=i.auth_user_id AND store_id=i.store_id AND role=i.role
      AND NOT EXISTS (SELECT 1 FROM public.user_roles r WHERE r.user_id=i.auth_user_id);
    UPDATE public.profiles SET is_active=false WHERE id=i.auth_user_id;
  END IF;
  UPDATE public.account_invitations SET status='cancelled', closed_at=now() WHERE id=_id;
END $$;

CREATE FUNCTION public.brewsip_admin_link_account(_employee uuid, _user uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id=_user) THEN RAISE EXCEPTION 'Tài khoản không tồn tại.' USING ERRCODE='P0001'; END IF;
  IF EXISTS (SELECT 1 FROM public.employees WHERE user_id=_user) THEN RAISE EXCEPTION 'Tài khoản đã liên kết với hồ sơ khác.' USING ERRCODE='P0001'; END IF;
  UPDATE public.employees SET user_id=_user WHERE id=_employee AND user_id IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Hồ sơ đã có tài khoản.' USING ERRCODE='P0001'; END IF;
  PERFORM private.v1_admin_audit('account_linked','employees',_employee,jsonb_build_object('user',_user),NULL);
END $$;

CREATE FUNCTION public.brewsip_admin_set_active(_user uuid, _active boolean, _reason text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF _user=auth.uid() THEN RAISE EXCEPTION 'Không thể tự khóa tài khoản.' USING ERRCODE='P0001'; END IF;
  -- private.guard_last_owner (trigger on profiles) blocks locking the last active Owner.
  UPDATE public.profiles SET is_active=_active WHERE id=_user;
  IF NOT FOUND THEN RAISE EXCEPTION 'Tài khoản không tồn tại.' USING ERRCODE='P0001'; END IF;
  PERFORM private.v1_admin_audit(CASE WHEN _active THEN 'account_reactivated' ELSE 'account_locked' END,'profiles',_user,NULL,_reason);
END $$;

CREATE FUNCTION public.brewsip_admin_set_store_role(_user uuid, _store uuid, _role public.app_role, _can_view_compensation boolean, _reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF _user=auth.uid() THEN RAISE EXCEPTION 'Không thể tự thay đổi quyền.' USING ERRCODE='P0001'; END IF;
  IF _role='owner' THEN RAISE EXCEPTION 'Owner là vai trò toàn chuỗi.' USING ERRCODE='P0001'; END IF;
  IF _can_view_compensation AND _role IS DISTINCT FROM 'manager' THEN RAISE EXCEPTION 'Chỉ Store Manager được xem lương.' USING ERRCODE='P0001'; END IF;
  IF _role IS NULL THEN
    DELETE FROM public.user_store_access WHERE user_id=_user AND store_id=_store;
  ELSE
    INSERT INTO public.user_store_access(user_id, store_id, role, can_view_compensation) VALUES (_user,_store,_role,_can_view_compensation)
    ON CONFLICT (user_id, store_id) DO UPDATE SET role=EXCLUDED.role, can_view_compensation=EXCLUDED.can_view_compensation;
  END IF;
  PERFORM private.v1_admin_audit('store_role_changed','user_store_access',_user,jsonb_build_object('store',_store,'role',_role,'can_view_compensation',_can_view_compensation),_reason);
END $$;

-- Owner grant/revoke. Concurrency: transaction-scoped advisory lock serializes every Owner
-- change; guard_last_owner (Phase 1) remains the authoritative trigger on user_roles/profiles.
CREATE FUNCTION public.brewsip_admin_set_owner(_user uuid, _grant boolean, _reason text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE remaining int;
BEGIN
  PERFORM private.v1_require_owner();
  IF current_setting('transaction_isolation') <> 'read committed' THEN RAISE EXCEPTION 'Owner changes require READ COMMITTED' USING ERRCODE='P0001'; END IF;
  IF _user=auth.uid() THEN RAISE EXCEPTION 'Không thể tự cấp hoặc thu hồi Owner.' USING ERRCODE='P0001'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('brewsip.owner_roles'));
  PERFORM 1 FROM public.user_roles WHERE role='owner' FOR UPDATE;
  IF _grant THEN
    IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id=_user AND is_active) THEN RAISE EXCEPTION 'Chỉ cấp Owner cho tài khoản đang hoạt động.' USING ERRCODE='P0001'; END IF;
    INSERT INTO public.user_roles(user_id, role) VALUES (_user,'owner') ON CONFLICT DO NOTHING;
  ELSE
    SELECT count(*) INTO remaining FROM public.user_roles r JOIN public.profiles p ON p.id=r.user_id WHERE r.role='owner' AND p.is_active AND r.user_id<>_user;
    IF remaining < 1 THEN RAISE EXCEPTION 'Không thể thu hồi Owner cuối cùng.' USING ERRCODE='P0001'; END IF;
    DELETE FROM public.user_roles WHERE user_id=_user AND role='owner';
  END IF;
  PERFORM private.v1_admin_audit(CASE WHEN _grant THEN 'owner_granted' ELSE 'owner_revoked' END,'user_roles',_user,NULL,_reason);
END $$;

CREATE FUNCTION public.brewsip_admin_audit(_q text, _table text, _offset int, _limit int)
RETURNS TABLE(id uuid, action text, table_name text, record_id uuid, actor_name text, created_at timestamptz, reason text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN QUERY SELECT l.id, l.action, l.table_name, l.record_id,
    coalesce(e.full_name, p.full_name), l.created_at, l.reason
  FROM public.audit_logs l LEFT JOIN public.employees e ON e.user_id=l.actor_id LEFT JOIN public.profiles p ON p.id=l.actor_id
  WHERE (_table='' OR l.table_name=_table) AND (_q='' OR l.action ILIKE '%'||_q||'%' OR coalesce(e.full_name,p.full_name,'') ILIKE '%'||_q||'%')
  ORDER BY l.created_at DESC OFFSET greatest(_offset,0) LIMIT least(greatest(_limit,1),101);
END $$;

-- 4. MULTI-STORE TRAINING MATERIALS (additional stores beyond the owning store).
CREATE TABLE public.training_material_stores (
  material_id uuid NOT NULL REFERENCES public.training_materials(id),
  store_id uuid NOT NULL REFERENCES public.stores(id),
  added_by uuid NOT NULL DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (material_id, store_id)
);
ALTER TABLE public.training_material_stores ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.training_material_stores FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.training_material_stores TO authenticated;
CREATE POLICY tms_read ON public.training_material_stores FOR SELECT TO authenticated USING (private.v1_store_readable(store_id) AND private.has_store_access(store_id));
CREATE TRIGGER trg_active_store_training_material_stores BEFORE INSERT ON public.training_material_stores FOR EACH ROW EXECUTE FUNCTION private.v1_require_active_store();
CREATE TRIGGER trg_audit_training_material_stores AFTER INSERT OR UPDATE OR DELETE ON public.training_material_stores FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
-- Published materials become readable at linked stores for their target roles.
CREATE POLICY tm_read_linked ON public.training_materials FOR SELECT TO authenticated USING (
  status='published' AND EXISTS (SELECT 1 FROM public.training_material_stores l
    WHERE l.material_id=training_materials.id AND private.v1_store_readable(l.store_id) AND private.has_store_role(l.store_id, training_materials.target_roles)));

CREATE FUNCTION public.brewsip_admin_store_scope(_store uuid) RETURNS TABLE(kind text, id uuid, title text, owner_store uuid, applies boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN QUERY
  SELECT 'material', m.id, m.title, m.store_id, (m.store_id=_store OR EXISTS(SELECT 1 FROM public.training_material_stores l WHERE l.material_id=m.id AND l.store_id=_store))
    FROM public.training_materials m WHERE m.status <> 'archived'
  UNION ALL
  SELECT 'template', t.id, t.name, t.store_id, t.store_id=_store FROM public.checklist_templates t WHERE t.store_id=_store
  ORDER BY 1, 3 LIMIT 500;
END $$;

CREATE FUNCTION public.brewsip_admin_set_material_store(_material uuid, _store uuid, _applies boolean) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF EXISTS (SELECT 1 FROM public.training_materials WHERE id=_material AND store_id=_store) THEN
    RAISE EXCEPTION 'Cửa hàng sở hữu tài liệu luôn được áp dụng.' USING ERRCODE='P0001';
  END IF;
  IF _applies THEN INSERT INTO public.training_material_stores(material_id, store_id) VALUES (_material,_store) ON CONFLICT DO NOTHING;
  ELSE DELETE FROM public.training_material_stores WHERE material_id=_material AND store_id=_store; END IF;
END $$;

-- 5. DISPLAY NAMES: returns names only for people whose employee rows the caller can already
-- read via RLS, or colleagues at the caller's stores (operational name only, no other fields).
CREATE FUNCTION public.brewsip_person_names(_ids uuid[]) RETURNS TABLE(user_id uuid, full_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT e.user_id, e.full_name FROM public.employees e
  WHERE private.is_active_user() AND e.user_id = ANY(_ids[1:200])
    AND (e.user_id=auth.uid() OR private.has_store_access(e.store_id))
$$;

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY[
    'brewsip_admin_contract()','brewsip_admin_stores()','brewsip_admin_save_store(uuid,text,text,text,boolean,timestamptz)',
    'brewsip_admin_accounts(text)','brewsip_admin_begin_invitation(uuid,text,public.app_role)','brewsip_admin_open_invitation(uuid)',
    'brewsip_admin_record_invited_user(uuid,uuid)','brewsip_admin_link_invitation(uuid)','brewsip_admin_mark_link_failed(uuid)',
    'brewsip_admin_cancel_invitation(uuid)','brewsip_admin_link_account(uuid,uuid)','brewsip_admin_set_active(uuid,boolean,text)',
    'brewsip_admin_set_store_role(uuid,uuid,public.app_role,boolean,text)','brewsip_admin_set_owner(uuid,boolean,text)',
    'brewsip_admin_audit(text,text,int,int)','brewsip_admin_store_scope(uuid)','brewsip_admin_set_material_store(uuid,uuid,boolean)',
    'brewsip_person_names(uuid[])'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, service_role', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $$;
COMMIT;
