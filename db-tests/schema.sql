SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;
CREATE SCHEMA auth;
CREATE SCHEMA extensions;
CREATE SCHEMA private;
CREATE SCHEMA storage;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;
COMMENT ON EXTENSION pgcrypto IS 'cryptographic functions';
CREATE TYPE public.app_role AS ENUM (
    'owner',
    'partner',
    'operating_partner',
    'manager',
    'shift_leader',
    'staff'
);
CREATE TYPE public.employee_status AS ENUM (
    'active',
    'inactive',
    'resigned'
);
CREATE TYPE public.employment_type AS ENUM (
    'part_time',
    'full_time'
);
CREATE TYPE public.violation_severity AS ENUM (
    'V1',
    'V2',
    'V3',
    'V4'
);
CREATE TYPE public.violation_status AS ENUM (
    'pending',
    'approved',
    'rejected'
);
CREATE FUNCTION auth.uid() RETURNS uuid
    LANGUAGE sql STABLE
    AS $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
CREATE FUNCTION private.active_owner_count_excluding(_user uuid) RETURNS integer
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT count(DISTINCT ur.user_id)::int
  FROM public.user_roles ur JOIN public.profiles p ON p.id = ur.user_id
  WHERE ur.role = 'owner' AND p.is_active AND ur.user_id <> _user;
$$;
CREATE FUNCTION private.assert_active_writer(_table text DEFAULT NULL::text, _op text DEFAULT NULL::text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF private.is_auth_lifecycle(_table, _op) THEN
    RETURN;
  ELSIF auth.uid() IS NOT NULL THEN
    IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản bị khóa'; END IF;
  ELSIF auth.role() = 'service_role' THEN
    RETURN;
  ELSIF auth.role() IS NULL AND session_user IN ('postgres','supabase_admin') THEN
    RETURN; -- migration/DB admin trực tiếp, không phải authenticated client
  ELSE
    RAISE EXCEPTION 'Không có người dùng hoặc backend hợp lệ';
  END IF;
END $$;
CREATE FUNCTION private.assign_employee_code() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE candidate text;
BEGIN
  IF NEW.employee_code IS NOT NULL AND btrim(NEW.employee_code) <> '' THEN RETURN NEW; END IF;
  LOOP
    candidate := 'NV' || lpad(nextval('private.employee_code_seq')::text, 4, '0');
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.employee_code = candidate);
  END LOOP;
  NEW.employee_code := candidate;
  RETURN NEW;
END $$;
CREATE FUNCTION private.assign_rule_code() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE candidate text;
BEGIN
  IF NEW.violation_code IS NOT NULL AND btrim(NEW.violation_code) <> '' THEN RETURN NEW; END IF;
  LOOP
    candidate := 'VP' || lpad(nextval('private.rule_code_seq')::text, 3, '0');
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.violation_rules r WHERE r.violation_code = candidate);
  END LOOP;
  NEW.violation_code := candidate;
  RETURN NEW;
END $$;
CREATE FUNCTION private.can_edit_compensation(_employee_id uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_owner()
    OR (private.is_active_user() AND EXISTS (
      SELECT 1 FROM public.employees e
      WHERE e.id=_employee_id AND e.user_id IS DISTINCT FROM auth.uid()
        AND private.v1_store_active(e.store_id)
        AND (
          (private.v1_role_exact(e.store_id, ARRAY['partner']::public.app_role[])
            AND private.v1_employee_rank(e.id) < 40)
          OR (private.v1_role_exact(e.store_id, ARRAY['operating_partner']::public.app_role[])
            AND private.v1_user_top_rank(e.user_id) < 50))))
$$;
CREATE FUNCTION private.can_view_compensation(_employee_id uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_owner()
     OR (private.is_active_user() AND EXISTS (
       SELECT 1 FROM public.employees e
       WHERE e.id = _employee_id AND (
         e.user_id = auth.uid()
         OR EXISTS (SELECT 1 FROM public.user_store_access usa
           WHERE usa.store_id = e.store_id AND usa.user_id = auth.uid()
             AND (usa.role IN ('operating_partner','partner')
                  OR (usa.role = 'manager' AND usa.can_view_compensation AND private.v1_user_top_rank(e.user_id) <= 30))))));
$$;
CREATE FUNCTION private.guard_business_write() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
CREATE FUNCTION private.guard_employee_identity() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF private.v1_login_grant_ok(TG_TABLE_NAME, TG_OP, CASE WHEN TG_OP<>'INSERT' THEN to_jsonb(OLD) END, to_jsonb(NEW)) THEN RETURN NEW; END IF; -- 21 phone login
  IF private.is_auth_lifecycle('employees', TG_OP) THEN
    IF NEW.user_id IS NOT NULL
       OR (to_jsonb(NEW) - 'user_id' - 'updated_at') <> (to_jsonb(OLD) - 'user_id' - 'updated_at') THEN
      RAISE EXCEPTION 'Auth backend chỉ được gỡ liên kết login khi xóa tài khoản';
    END IF;
    RETURN NEW;
  END IF;
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  -- Không xóa hồ sơ qua tài khoản ứng dụng. Nghỉ việc dùng status='resigned';
  -- giữ nhân sự, lương, biên bản và audit để truy vết. FK RESTRICT vẫn bảo vệ admin.
  IF TG_OP='DELETE' THEN
    IF auth.uid() IS NOT NULL THEN
      RAISE EXCEPTION 'Không xóa hồ sơ nhân sự; cập nhật trạng thái resigned';
    END IF;
    RETURN OLD;
  END IF;
  IF auth.uid() IS NOT NULL AND NOT private.is_owner() THEN
    IF TG_OP='INSERT' AND NEW.user_id IS NOT NULL THEN
      RAISE EXCEPTION 'Chỉ Owner được liên kết tài khoản nhân viên';
    ELSIF TG_OP='UPDATE' AND (NEW.user_id IS DISTINCT FROM OLD.user_id
      OR NEW.store_id IS DISTINCT FROM OLD.store_id) THEN
      RAISE EXCEPTION 'Chỉ Owner được đổi liên kết tài khoản hoặc cửa hàng';
    END IF;
    -- 56: only people below you.
    IF TG_OP='UPDATE' AND OLD.user_id IS DISTINCT FROM auth.uid()
       AND private.v1_user_top_rank(OLD.user_id) >= private.v1_my_rank(OLD.store_id) THEN
      RAISE EXCEPTION 'Chỉ sửa được hồ sơ của người có cấp thấp hơn bạn' USING ERRCODE='42501';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.guard_last_owner() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
CREATE FUNCTION private.guard_store_permission() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF private.v1_login_grant_ok(TG_TABLE_NAME, TG_OP, CASE WHEN TG_OP<>'INSERT' THEN to_jsonb(OLD) END, to_jsonb(NEW)) THEN RETURN NEW; END IF; -- 21 phone login
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  IF auth.uid() IS NOT NULL AND NOT private.is_owner() THEN
    RAISE EXCEPTION 'Chỉ Owner được cấp hoặc thu hồi quyền cửa hàng/lương';
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
CREATE FUNCTION private.has_any_access() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_owner()
     OR (
       private.is_active_user()
       AND EXISTS (
         SELECT 1 FROM public.user_store_access WHERE user_id = auth.uid()
       )
     );
$$;
CREATE FUNCTION private.has_store_access(_store_id uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_owner()
     OR (
       private.is_active_user()
       AND EXISTS (
         SELECT 1 FROM public.user_store_access
         WHERE user_id = auth.uid() AND store_id = _store_id
       )
     );
$$;
CREATE FUNCTION private.has_store_role(_store_id uuid, _roles public.app_role[]) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_owner()
     OR (private.is_active_user() AND EXISTS (
       SELECT 1 FROM public.user_store_access
       WHERE user_id = auth.uid() AND store_id = _store_id
         AND (role = ANY(_roles) OR (role = 'operating_partner' AND 'manager' = ANY(_roles)))));
$$;
CREATE FUNCTION private.is_active_user() RETURNS boolean
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  RETURN EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid() AND is_active = true
  ) AND NOT EXISTS (
    -- 55: a login locked on resignation stops at once, not when its session expires.
    SELECT 1 FROM auth.users u WHERE u.id = auth.uid() AND u.banned_until > now()
  );
END $$;
CREATE FUNCTION private.is_auth_lifecycle(_table text, _op text) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT auth.uid() IS NULL AND session_user = 'supabase_auth_admin'
    AND ((_table='profiles' AND _op IN ('INSERT','DELETE'))
      OR (_table IN ('user_roles','user_store_access') AND _op='DELETE')
      OR (_table='employees' AND _op='UPDATE')); -- FK ON DELETE SET NULL user_id
$$;
CREATE FUNCTION private.is_own_employee(_employee_id uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_active_user()
     AND EXISTS (
       SELECT 1 FROM public.employees
       WHERE id = _employee_id AND user_id = auth.uid()
     );
$$;
CREATE FUNCTION private.is_owner() RETURNS boolean
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  RETURN private.is_active_user()
     AND EXISTS (
       SELECT 1 FROM public.user_roles
       WHERE user_id = auth.uid() AND role = 'owner'
     );
END $$;
CREATE FUNCTION private.lock_employee_code() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
BEGIN
  IF NEW.employee_code IS DISTINCT FROM OLD.employee_code THEN RAISE EXCEPTION 'Mã nhân viên không được sửa'; END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.lock_rule_code() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
BEGIN
  IF NEW.violation_code IS DISTINCT FROM OLD.violation_code THEN RAISE EXCEPTION 'Mã quy tắc không được sửa'; END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.v1_admin_audit(_action text, _table text, _record uuid, _new jsonb, _reason text) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
 INSERT INTO public.audit_logs(actor_id, action, table_name, record_id, new_data, reason)
 VALUES (auth.uid(), _action, _table, _record, _new, _reason)
$$;
SET default_tablespace = '';
SET default_table_access_method = heap;
CREATE TABLE public.salary_advances (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    month text NOT NULL,
    amount numeric(14,0) NOT NULL,
    reason text,
    earned_snapshot numeric(14,0) NOT NULL,
    limit_snapshot numeric(14,0) NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL,
    requested_by uuid NOT NULL,
    requested_at timestamp with time zone DEFAULT now() NOT NULL,
    decided_by uuid,
    decided_at timestamp with time zone,
    decision_note text,
    CONSTRAINT salary_advances_amount_check CHECK ((amount > (0)::numeric)),
    CONSTRAINT salary_advances_decision_note_check CHECK (((decision_note IS NULL) OR (length(decision_note) <= 1000))),
    CONSTRAINT salary_advances_month_check CHECK ((month ~ '^\d{4}-(0[1-9]|1[0-2])$'::text)),
    CONSTRAINT salary_advances_reason_check CHECK (((reason IS NULL) OR (length(reason) <= 500))),
    CONSTRAINT salary_advances_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text, 'cancelled'::text])))
);
CREATE FUNCTION private.v1_advance_json(a public.salary_advances) RETURNS jsonb
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$
  SELECT jsonb_build_object('id', a.id, 'store_id', a.store_id, 'employee_id', a.employee_id,
    'full_name', (SELECT e.full_name FROM public.employees e WHERE e.id=a.employee_id), 'month', a.month,
    'amount', a.amount, 'reason', a.reason, 'earned', a.earned_snapshot, 'limit', a.limit_snapshot, 'status', a.status,
    'requested_at', a.requested_at, 'decided_by_name', private.v1_person_label(a.decided_by), 'decided_at', a.decided_at,
    'decision_note', a.decision_note)
$$;
CREATE FUNCTION private.v1_advance_quote(_employee uuid, _store uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE today date := private.v1_now_vn()::date; d0 date; dim int; st public.payroll_settings;
  rate numeric; salary numeric; mins numeric; ot numeric; earned numeric; lim numeric; used int; why text;
BEGIN
  SELECT * INTO st FROM public.payroll_settings LIMIT 1;
  d0 := date_trunc('month', today)::date;
  dim := extract(day FROM (d0 + interval '1 month' - interval '1 day'))::int;
  -- 55: same calculation as Bảng lương and "Lương của bạn".
  SELECT c.hours * 60, c.base_earned + c.hour_pay + round(c.ot_base * st.ot_multiplier) INTO mins, earned
  FROM private.v1_pay_calc(_employee, _store, d0, today) c;
  lim := floor(earned * st.advance_percent / 100 / 1000) * 1000;
  SELECT count(*) INTO used FROM public.salary_advances a WHERE a.employee_id=_employee AND a.store_id=_store AND a.month=to_char(today,'YYYY-MM') AND a.status IN ('pending','approved');
  why := CASE
    WHEN extract(day FROM today) < st.advance_from_day THEN 'Chỉ ứng lương được từ ngày ' || st.advance_from_day || ' hằng tháng'
    WHEN used >= st.advance_per_month THEN 'Tháng này bạn đã gửi yêu cầu ứng lương rồi (tối đa ' || st.advance_per_month || ' lần/tháng)'
    WHEN EXISTS (SELECT 1 FROM public.payroll_sheets p WHERE p.store_id=_store AND p.month=to_char(today,'YYYY-MM') AND p.status IN ('submitted','approved'))
      THEN 'Bảng lương tháng này đã gửi duyệt hoặc đã chốt'
    WHEN lim < 1000 THEN 'Lương đã làm được tháng này chưa đủ để ứng'
    ELSE NULL END;
  RETURN jsonb_build_object('month', to_char(today,'YYYY-MM'), 'today', today, 'earned', earned, 'limit', lim,
    'percent', st.advance_percent, 'from_day', st.advance_from_day, 'per_month', st.advance_per_month,
    'hours', round(mins / 60.0, 2), 'can_request', why IS NULL, 'blocked_reason', why);
END $$;
CREATE FUNCTION private.v1_asset_access(_bucket text, _path text, _write boolean) RETURNS boolean
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE s uuid; record_id uuid;
BEGIN
 IF NOT private.is_active_user() OR _path !~ '^[a-f0-9-]{36}/(materials|runs)/[a-f0-9-]{36}/[a-f0-9-]{36}\.(pdf|jpg|png|webp|mp4|webm)$' THEN RETURN false; END IF;
 BEGIN s:=split_part(_path,'/',1)::uuid; record_id:=split_part(_path,'/',3)::uuid; EXCEPTION WHEN invalid_text_representation THEN RETURN false; END;
 IF NOT private.v1_store_active(s) THEN RETURN false; END IF;
 IF _bucket='brewsip-training' AND split_part(_path,'/',2)='materials' THEN
  IF _write THEN RETURN private.has_store_role(s,ARRAY['manager']::public.app_role[]) AND EXISTS(SELECT 1 FROM public.training_materials m WHERE m.id=record_id AND m.store_id=s); END IF;
  RETURN (private.has_store_role(s,ARRAY['manager']::public.app_role[]) AND EXISTS(SELECT 1 FROM public.training_materials m WHERE m.id=record_id AND m.store_id=s))
   OR (private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.training_materials m WHERE m.id=record_id AND m.store_id=s AND _path=ANY(m.attachment_paths) AND m.status='published' AND private.has_store_role(s,m.target_roles)))
   OR (private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.training_completions c WHERE c.material_id=record_id AND c.store_id=s AND c.user_id=auth.uid() AND c.material_snapshot->'attachment_paths' ? _path));
 ELSIF _bucket='brewsip-checklists' AND split_part(_path,'/',2)='runs' AND _path ~ '\.(jpg|png|webp)$' THEN
  IF _write THEN RETURN private.has_store_role(s,ARRAY['manager','shift_leader','staff']::public.app_role[]) AND EXISTS(SELECT 1 FROM public.checklist_shift_runs r WHERE r.id=record_id AND r.store_id=s AND r.status='open'); END IF;
  RETURN private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.checklist_shift_runs r WHERE r.id=record_id AND r.store_id=s);
 END IF;
 RETURN false;
END $_$;
CREATE FUNCTION private.v1_at_store(_employee uuid, _store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee AND (e.store_id=_store
    OR EXISTS (SELECT 1 FROM public.employee_store_links l WHERE l.employee_id=e.id AND l.store_id=_store))) $$;
CREATE TABLE public.attendance_records (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    work_date date NOT NULL,
    assignment_id uuid,
    shift_name text,
    sched_start time without time zone,
    sched_end time without time zone,
    check_in_at timestamp with time zone,
    check_out_at timestamp with time zone,
    in_source text,
    out_source text,
    in_device uuid,
    out_device uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    ot_minutes integer DEFAULT 0 NOT NULL,
    ot_reason text,
    ot_by uuid,
    ot_at timestamp with time zone,
    late_status text,
    late_reason text,
    late_by uuid,
    late_at timestamp with time zone,
    late_violation_id uuid,
    ot_note text,
    ot_note_at timestamp with time zone,
    early_note text,
    early_note_at timestamp with time zone,
    early_status text,
    early_reason text,
    early_by uuid,
    early_at timestamp with time zone,
    early_violation_id uuid,
    pay_minutes integer,
    pay_by uuid,
    pay_at timestamp with time zone,
    pay_note text,
    CONSTRAINT attendance_records_check CHECK (((check_out_at IS NULL) OR (check_in_at IS NULL) OR (check_out_at > check_in_at))),
    CONSTRAINT attendance_records_early_status_check CHECK ((early_status = ANY (ARRAY['excused'::text, 'unexcused'::text]))),
    CONSTRAINT attendance_records_in_source_check CHECK ((in_source = ANY (ARRAY['qr'::text, 'manual'::text]))),
    CONSTRAINT attendance_records_late_status_check CHECK ((late_status = ANY (ARRAY['excused'::text, 'unexcused'::text]))),
    CONSTRAINT attendance_records_ot_minutes_check CHECK (((ot_minutes >= 0) AND (ot_minutes <= 720))),
    CONSTRAINT attendance_records_ot_reason_check CHECK (((ot_reason IS NULL) OR (length(ot_reason) <= 500))),
    CONSTRAINT attendance_records_out_source_check CHECK ((out_source = ANY (ARRAY['qr'::text, 'manual'::text]))),
    CONSTRAINT attendance_records_pay_minutes_check CHECK ((pay_minutes >= 0))
);
CREATE FUNCTION private.v1_att_early(r public.attendance_records) RETURNS integer
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
BEGIN
  RETURN CASE WHEN r.check_out_at IS NULL THEN 0 ELSE private.v1_att_early_at(r, r.check_out_at) END;
END $$;
CREATE FUNCTION private.v1_att_early_at(o public.attendance_records, t timestamp with time zone) RETURNS integer
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
BEGIN
  RETURN CASE WHEN o.assignment_id IS NULL OR o.sched_end IS NULL OR o.check_in_at IS NULL OR t IS NULL THEN 0
    ELSE greatest(0, round(extract(epoch FROM private.v1_vn_ts(o.work_date, o.sched_end) - greatest(t, o.check_in_at)) / 60)::int) END;
END $$;
CREATE FUNCTION private.v1_att_json(r public.attendance_records) RETURNS jsonb
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
BEGIN
  RETURN jsonb_build_object('id', r.id, 'store_id', r.store_id, 'employee_id', r.employee_id, 'date', r.work_date, 'assignment_id', r.assignment_id,
    'shift_name', r.shift_name, 'start', to_char(r.sched_start,'HH24:MI'), 'end', to_char(r.sched_end,'HH24:MI'),
    'check_in', r.check_in_at, 'check_out', r.check_out_at, 'in_source', r.in_source, 'out_source', r.out_source,
    'auto_in', r.in_source = 'qr' AND r.in_device IS NULL AND r.check_in_at IS NOT NULL,
    'auto_out', r.out_source = 'qr' AND r.out_device IS NULL AND r.check_out_at IS NOT NULL,
    'late_minutes', private.v1_att_late(r),
    'late', private.v1_att_late(r) > 10,
    'late_status', r.late_status, 'late_reason', r.late_reason, 'late_at', r.late_at,
    'late_by_name', CASE WHEN r.late_by IS NULL THEN NULL ELSE private.v1_person_label(r.late_by) END,
    'late_violation_id', r.late_violation_id,
    'early_minutes', private.v1_att_early(r),
    'early', private.v1_att_early(r) > private.v1_ot_auto_max(),
    'early_note', r.early_note, 'early_note_at', r.early_note_at,
    'early_status', r.early_status, 'early_reason', r.early_reason, 'early_at', r.early_at,
    'early_by_name', CASE WHEN r.early_by IS NULL THEN NULL ELSE private.v1_person_label(r.early_by) END,
    'early_violation_id', r.early_violation_id,
    'paid_minutes', private.v1_att_minutes(r), 'pay_status', private.v1_att_pay_status(r), 'pay_note', r.pay_note, 'pay_by_name', CASE WHEN r.pay_by IS NULL THEN NULL ELSE private.v1_person_label(r.pay_by) END, 'self', private.v1_is_self(r.employee_id),
    'ot_minutes', private.v1_att_ot(r), 'ot_auto', r.ot_reason IS NULL AND private.v1_att_ot(r) > 0, 'ot_reason', r.ot_reason,
    'ot_note', r.ot_note, 'ot_note_at', r.ot_note_at,
    'forgot_out', r.check_out_at IS NULL AND r.sched_end IS NOT NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end),
    'corrections', coalesce((SELECT jsonb_agg(jsonb_build_object('old_in',c.old_in,'old_out',c.old_out,'new_in',c.new_in,'new_out',c.new_out,
        'reason',c.reason,'by',c.corrected_by,'at',c.corrected_at) ORDER BY c.corrected_at)
        FROM public.attendance_corrections c WHERE c.record_id = r.id), '[]'::jsonb));
END $$;
CREATE FUNCTION private.v1_att_late(r public.attendance_records) RETURNS integer
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
BEGIN
  RETURN CASE WHEN r.check_in_at IS NULL OR r.sched_start IS NULL THEN 0
    ELSE greatest(0, floor(extract(epoch FROM r.check_in_at - private.v1_vn_ts(r.work_date, r.sched_start)) / 60)::int) END;
END $$;
CREATE FUNCTION private.v1_att_minutes(r public.attendance_records) RETURNS integer
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
BEGIN
  RETURN CASE
    -- 54: no Ra ca = nothing to pay yet (a manager confirms the time first).
    WHEN r.check_in_at IS NULL OR r.check_out_at IS NULL THEN 0
    -- 54: off-schedule = only the minutes a manager approved, never more than was worked.
    WHEN r.sched_start IS NULL THEN
      CASE WHEN r.pay_by IS NULL THEN 0
           ELSE least(coalesce(r.pay_minutes, 0), floor(extract(epoch FROM r.check_out_at - r.check_in_at) / 60)::int) END
    ELSE greatest(0, floor(extract(epoch FROM
      least(r.check_out_at, private.v1_vn_ts(r.work_date, r.sched_end))
      - greatest(r.check_in_at, private.v1_vn_ts(r.work_date, r.sched_start))) / 60)::int)
  END;
END $$;
CREATE FUNCTION private.v1_att_ot(r public.attendance_records) RETURNS integer
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
BEGIN
  RETURN CASE
    WHEN r.assignment_id IS NOT NULL AND r.ot_reason IS NOT NULL THEN coalesce(r.ot_minutes, 0)
    WHEN r.assignment_id IS NULL OR r.sched_start IS NULL OR r.check_in_at IS NULL OR r.check_out_at IS NULL THEN 0
    ELSE (SELECT CASE WHEN x.extra BETWEEN 1 AND private.v1_ot_auto_max() THEN x.extra ELSE 0 END
          FROM (SELECT floor(extract(epoch FROM r.check_out_at - r.check_in_at) / 60)::int - private.v1_att_minutes(r) AS extra) x)
  END;
END $$;
CREATE FUNCTION private.v1_att_outside_at(o public.attendance_records, t timestamp with time zone) RETURNS integer
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
DECLARE r public.attendance_records := o;
BEGIN
  IF o.check_in_at IS NULL OR o.assignment_id IS NULL OR o.sched_start IS NULL THEN RETURN 0; END IF;
  r.check_out_at := greatest(t, o.check_in_at);
  RETURN greatest(0, round(extract(epoch FROM r.check_out_at - r.check_in_at) / 60)::int - private.v1_att_minutes(r));
END $$;
CREATE FUNCTION private.v1_att_pay_by_fix(_record uuid) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  UPDATE public.attendance_records SET
    pay_minutes = CASE WHEN check_out_at IS NULL THEN NULL ELSE floor(extract(epoch FROM check_out_at - check_in_at) / 60)::int END,
    pay_by = CASE WHEN check_out_at IS NULL THEN NULL ELSE auth.uid() END,
    pay_at = CASE WHEN check_out_at IS NULL THEN NULL ELSE now() END,
    pay_note = NULL
  WHERE id=_record AND assignment_id IS NULL
$$;
CREATE FUNCTION private.v1_att_pay_status(r public.attendance_records) RETURNS text
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
BEGIN
  RETURN CASE WHEN private.v1_att_pending(r) THEN 'pending'
    WHEN r.sched_start IS NULL AND r.check_out_at IS NOT NULL THEN CASE WHEN r.pay_minutes > 0 THEN 'approved' ELSE 'refused' END END;
END $$;
CREATE FUNCTION private.v1_att_pending(r public.attendance_records) RETURNS boolean
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
BEGIN
  RETURN r.check_in_at IS NOT NULL AND CASE
    WHEN r.sched_start IS NOT NULL THEN r.check_out_at IS NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end)
    WHEN r.check_out_at IS NULL THEN r.work_date < private.v1_now_vn()::date
    ELSE r.pay_by IS NULL END;
END $$;
CREATE FUNCTION private.v1_att_punch(_code text, _action text, _note text, _require_note boolean) RETURNS jsonb
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
DECLARE k public.kiosk_devices; me uuid; t timestamptz; nowvn timestamp; today date;
  o public.attendance_records; a public.schedule_assignments; r public.attendance_records;
  n text := nullif(btrim(coalesce(_note, '')), '');
  outside int; early int;
BEGIN
  k := private.v1_qr_check(_code);
  t := private.v1_qr_time(_code);
  nowvn := t AT TIME ZONE 'Asia/Ho_Chi_Minh';
  today := nowvn::date;
  me := private.v1_my_employee(k.store_id);
  IF me IS NULL THEN RAISE EXCEPTION 'Tài khoản của bạn không thuộc cửa hàng này'; END IF;
  -- 55: two taps at once wait for each other, so only one punch stays open.
  PERFORM pg_advisory_xact_lock(hashtextextended('punch:' || me, 0));
  -- Back-to-back shifts (39): move an open punch on to the next shift before anything else.
  PERFORM private.v1_att_roll(me);
  SELECT * INTO o FROM public.attendance_records WHERE employee_id=me AND check_in_at IS NOT NULL AND check_out_at IS NULL
    AND work_date >= today - 1 ORDER BY check_in_at DESC LIMIT 1 FOR UPDATE;
  IF _action = 'in' THEN
    IF o.id IS NOT NULL THEN
      RAISE EXCEPTION 'Bạn đang trong ca % (vào lúc %). Bấm Ra ca trước.', coalesce(o.shift_name,'ngoài lịch'),
        to_char(o.check_in_at AT TIME ZONE 'Asia/Ho_Chi_Minh','HH24:MI');
    END IF;
    -- 48: an earlier punch of this person must not end after the scanned time.
    IF EXISTS (SELECT 1 FROM public.attendance_records y WHERE y.employee_id=me AND y.check_out_at > t) THEN
      t := now(); nowvn := t AT TIME ZONE 'Asia/Ho_Chi_Minh'; today := nowvn::date;
    END IF;
    -- The published shift that day whose window (60 min before start → end) contains the scan time, not yet used.
    SELECT x.* INTO a FROM public.schedule_assignments x JOIN public.schedule_weeks w ON w.id=x.week_id AND w.status='published'
    WHERE x.employee_id=me AND x.store_id=k.store_id AND x.work_date=today
      AND nowvn::time >= x.start_time - interval '60 minutes' AND nowvn::time < x.end_time
      AND NOT EXISTS (SELECT 1 FROM public.attendance_records y WHERE y.assignment_id=x.id)
    ORDER BY x.start_time LIMIT 1;
    INSERT INTO public.attendance_records(store_id, employee_id, work_date, assignment_id, shift_name, sched_start, sched_end,
      check_in_at, in_source, in_device, updated_by)
    VALUES (k.store_id, me, today, a.id, a.shift_name, a.start_time, a.end_time, t, 'qr', k.id, auth.uid())
    RETURNING * INTO r;
  ELSIF _action = 'out' THEN
    IF o.id IS NULL THEN RAISE EXCEPTION 'Bạn chưa bấm Vào ca, nên chưa Ra ca được. Báo Quản lý nếu quên.'; END IF;
    IF o.store_id <> k.store_id THEN RAISE EXCEPTION 'Bạn vào ca ở cửa hàng khác. Quét mã ở cửa hàng đó.'; END IF;
    outside := private.v1_att_outside_at(o, t);
    early := private.v1_att_early_at(o, t);
    -- 51: leaving more than 10 minutes before the shift end needs the reason too.
    IF _require_note AND n IS NULL AND early > private.v1_ot_auto_max() THEN
      RAISE EXCEPTION 'Bạn về sớm % phút so với giờ hết ca. Ghi lý do rồi bấm Ra ca.', early;
    END IF;
    -- 50: more than 10 minutes outside the shift needs the staff member's reason.
    IF _require_note AND n IS NULL AND outside > private.v1_ot_auto_max() THEN
      RAISE EXCEPTION 'Bạn làm ngoài giờ ca quá % phút. Ghi lý do rồi bấm Ra ca.', private.v1_ot_auto_max();
    END IF;
    IF n IS NOT NULL AND length(n) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
    UPDATE public.attendance_records SET check_out_at=greatest(t, o.check_in_at), out_source='qr', out_device=k.id,
      ot_note=CASE WHEN n IS NOT NULL AND ot_reason IS NULL AND (early <= private.v1_ot_auto_max() OR outside > private.v1_ot_auto_max()) THEN n ELSE ot_note END,
      ot_note_at=CASE WHEN n IS NOT NULL AND ot_reason IS NULL AND (early <= private.v1_ot_auto_max() OR outside > private.v1_ot_auto_max()) THEN now() ELSE ot_note_at END,
      early_note=CASE WHEN n IS NOT NULL AND early > private.v1_ot_auto_max() THEN n ELSE early_note END,
      early_note_at=CASE WHEN n IS NOT NULL AND early > private.v1_ot_auto_max() THEN now() ELSE early_note_at END,
      updated_by=auth.uid(), updated_at=now()
    WHERE id=o.id RETURNING * INTO r;
  ELSE
    RAISE EXCEPTION 'Thao tác không hợp lệ';
  END IF;
  RETURN private.v1_att_json(r);
END $$;
CREATE FUNCTION private.v1_att_remark(_record uuid, _old_in timestamp with time zone, _old_out timestamp with time zone) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE r public.attendance_records; was text; why text; n int;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id=_record;
  IF r.assignment_id IS NULL THEN RETURN; END IF;
  IF r.late_status IS NOT NULL AND r.check_in_at IS DISTINCT FROM _old_in THEN
    was := r.late_status; why := r.late_reason; n := private.v1_att_late(r);
    IF was = 'unexcused' OR n <= 10 THEN
      PERFORM public.brewsip_attendance_late(r.id, 'clear', 'sửa giờ chấm công');
      IF n > 10 THEN PERFORM public.brewsip_attendance_late(r.id, was, why); END IF;
    END IF;
  END IF;
  IF r.early_status IS NOT NULL AND r.check_out_at IS DISTINCT FROM _old_out THEN
    was := r.early_status; why := r.early_reason; n := private.v1_att_early(r);
    IF was = 'unexcused' OR n <= private.v1_ot_auto_max() THEN
      PERFORM public.brewsip_attendance_early(r.id, 'clear', 'sửa giờ chấm công');
      IF n > private.v1_ot_auto_max() THEN PERFORM public.brewsip_attendance_early(r.id, was, why); END IF;
    END IF;
  END IF;
  -- An overtime decision was about the old times, so it is asked again.
  IF r.ot_reason IS NOT NULL AND (r.check_in_at, r.check_out_at) IS DISTINCT FROM (_old_in, _old_out) THEN
    UPDATE public.attendance_records SET ot_minutes=0, ot_reason=NULL, ot_by=NULL, ot_at=NULL WHERE id=r.id;
  END IF;
END $$;
CREATE FUNCTION private.v1_att_roll(_employee uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE o public.attendance_records; a public.schedule_assignments; i int := 0;
BEGIN
  LOOP
    i := i + 1;
    EXIT WHEN i > 8;
    o := NULL; a := NULL;
    SELECT * INTO o FROM public.attendance_records
    WHERE employee_id=_employee AND check_in_at IS NOT NULL AND check_out_at IS NULL
      AND assignment_id IS NOT NULL AND sched_end IS NOT NULL
      AND work_date >= private.v1_now_vn()::date - 1
      AND check_in_at < private.v1_vn_ts(work_date, sched_end)
    ORDER BY check_in_at DESC LIMIT 1 FOR UPDATE;
    EXIT WHEN o.id IS NULL;
    SELECT x.* INTO a FROM public.schedule_assignments x JOIN public.schedule_weeks w ON w.id=x.week_id AND w.status='published'
    WHERE x.employee_id=_employee AND x.store_id=o.store_id AND x.work_date=o.work_date
      AND x.leave_reason IS NULL
      AND x.start_time >= o.sched_end AND x.start_time <= o.sched_end + interval '15 minutes'
      AND now() >= private.v1_vn_ts(x.work_date, x.start_time) + interval '15 minutes'
      AND NOT EXISTS (SELECT 1 FROM public.attendance_records y WHERE y.assignment_id=x.id)
    ORDER BY x.start_time LIMIT 1;
    EXIT WHEN a.id IS NULL;
    UPDATE public.attendance_records SET check_out_at=private.v1_vn_ts(o.work_date, o.sched_end), out_source='qr', out_device=NULL,
      updated_at=now()
    WHERE id=o.id;
    INSERT INTO public.attendance_records(store_id, employee_id, work_date, assignment_id, shift_name, sched_start, sched_end,
      check_in_at, in_source, in_device, updated_by)
    VALUES (o.store_id, _employee, o.work_date, a.id, a.shift_name, a.start_time, a.end_time,
      private.v1_vn_ts(a.work_date, a.start_time), 'qr', NULL, NULL);
  END LOOP;
END $$;
CREATE FUNCTION private.v1_bonus_compute(_store uuid, _month text) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  cfg jsonb := private.v1_bonus_settings(_store);
  d0 date := to_date(_month || '-01', 'YYYY-MM-DD');
  d1 date := (to_date(_month || '-01', 'YYYY-MM-DD') + interval '1 month')::date;
  k public.revenue_kpis%ROWTYPE;
  target numeric; actual numeric; reached boolean;
  people jsonb; perf jsonb; rev jsonb; att jsonb; shifts jsonb;
  rev_fund numeric; total_hours numeric;
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE store_id=_store AND month=_month;
  target := CASE WHEN k.id IS NOT NULL AND k.target_status='approved' THEN k.target_revenue ELSE (cfg->>'revenue_target')::numeric END;
  actual := k.actual_revenue;
  reached := actual IS NOT NULL AND actual >= target;
  rev_fund := CASE WHEN reached THEN (cfg->>'revenue_fund')::numeric ELSE 0 END;
  people := private.v1_kpi_people(_store, _month);
  SELECT coalesce(sum((p->>'hours')::numeric), 0) INTO total_hours FROM jsonb_array_elements(people) p;
  perf := private.v1_split_fund((cfg->>'performance_fund')::numeric, (SELECT jsonb_agg(jsonb_build_object('id', p->>'employee_id', 'hours', p->'hours', 'coef', p->'coef', 'eligible', p->'eligible')) FROM jsonb_array_elements(people) p));
  rev := private.v1_split_fund(rev_fund, (SELECT jsonb_agg(jsonb_build_object('id', p->>'employee_id', 'hours', p->'hours', 'coef', p->'coef', 'eligible', p->'eligible')) FROM jsonb_array_elements(people) p));
  att := private.v1_split_fund((cfg->>'attendance_fund')::numeric, (SELECT jsonb_agg(jsonb_build_object('id', p->>'employee_id', 'hours', p->'hours', 'coef', p->'attendance_coef', 'eligible', p->'attendance_ok')) FROM jsonb_array_elements(people) p));
  WITH runs AS (
    SELECT r.id, r.run_date, r.shift, r.status, r.template_snapshot, sd.staff_ids, sd.shift_revenue,
      CASE WHEN r.shift ILIKE '%tối%' THEN (cfg->>'shift_target_evening')::numeric ELSE (cfg->>'shift_target')::numeric END AS target
    FROM public.checklist_shift_runs r JOIN public.shift_run_details sd ON sd.run_id=r.id
    WHERE r.store_id=_store AND r.run_date >= d0 AND r.run_date < d1),
  per AS (
    SELECT run.id AS run_id, run.run_date, run.shift, run.shift_revenue, run.target, who,
      run.shift_revenue IS NOT NULL AND run.shift_revenue >= run.target AS reached,
      NOT EXISTS (
        SELECT 1 FROM jsonb_array_elements(run.template_snapshot->'items') x
        LEFT JOIN public.checklist_task_results tr ON tr.run_id=run.id AND tr.item_id=(x->>'id')::uuid
        LEFT JOIN public.checklist_item_responses q ON q.run_id=run.id AND q.item_id=(x->>'id')::uuid
        WHERE (tr.assigned_to IS NULL OR tr.assigned_to=who)
          AND coalesce(tr.result, CASE WHEN q.completed THEN 'done' ELSE 'missed' END) NOT IN ('done','exempt')) AS cl_ok,
      EXISTS (SELECT 1 FROM public.violation_records v WHERE v.employee_id=who AND v.status='approved' AND v.incident_date=run.run_date) AS violated
    FROM runs run CROSS JOIN LATERAL unnest(run.staff_ids) who)
  SELECT coalesce(jsonb_agg(jsonb_build_object('run_id', per.run_id, 'date', per.run_date, 'shift', per.shift,
      'revenue', per.shift_revenue, 'target', per.target, 'employee_id', who,
      'amount', CASE WHEN reason IS NULL THEN (cfg->>'shift_bonus')::numeric ELSE 0 END, 'reason', reason) ORDER BY per.run_date, per.shift), '[]'::jsonb)
  INTO shifts
  FROM per CROSS JOIN LATERAL (SELECT CASE
      WHEN NOT per.reached THEN 'Ca chưa đạt doanh thu'
      WHEN NOT EXISTS (SELECT 1 FROM jsonb_array_elements(people) p WHERE p->>'employee_id'=per.who::text AND p->>'kind'<>'probation') THEN 'Không thuộc diện xét thưởng'
      WHEN NOT per.cl_ok THEN 'Chưa hoàn thành checklist được giao'
      WHEN per.violated THEN 'Có vi phạm trong ca' END AS reason) rs;
  SELECT jsonb_agg(p || jsonb_build_object(
      'performance_bonus', coalesce((perf->>(p->>'employee_id'))::numeric, 0),
      'revenue_bonus', coalesce((rev->>(p->>'employee_id'))::numeric, 0),
      'attendance_bonus', coalesce((att->>(p->>'employee_id'))::numeric, 0),
      'shift_bonus', coalesce((SELECT sum((s->>'amount')::numeric) FROM jsonb_array_elements(shifts) s WHERE s->>'employee_id'=p->>'employee_id'), 0),
      'shift_awards', coalesce((SELECT jsonb_agg(s) FROM jsonb_array_elements(shifts) s WHERE s->>'employee_id'=p->>'employee_id'), '[]'::jsonb),
      'birthday_bonus', CASE WHEN (p->>'birthday')::boolean THEN 100000 ELSE 0 END) ORDER BY p->>'full_name')
  INTO people FROM jsonb_array_elements(people) p;
  people := coalesce((SELECT jsonb_agg(p || jsonb_build_object('total',
      (p->>'performance_bonus')::numeric + (p->>'revenue_bonus')::numeric + (p->>'attendance_bonus')::numeric
      + (p->>'shift_bonus')::numeric + (p->>'birthday_bonus')::numeric)) FROM jsonb_array_elements(people) p), '[]'::jsonb);
  RETURN jsonb_build_object('store_id', _store, 'month', _month, 'settings', cfg,
    'total_hours', total_hours, 'revenue_target', target, 'revenue_actual', actual, 'revenue_reached', reached,
    'revenue_fund', rev_fund, 'people', people,
    'performance_paid', (SELECT coalesce(sum((p->>'performance_bonus')::numeric), 0) FROM jsonb_array_elements(people) p),
    'revenue_paid', (SELECT coalesce(sum((p->>'revenue_bonus')::numeric), 0) FROM jsonb_array_elements(people) p),
    'attendance_paid', (SELECT coalesce(sum((p->>'attendance_bonus')::numeric), 0) FROM jsonb_array_elements(people) p),
    'shift_paid', (SELECT coalesce(sum((p->>'shift_bonus')::numeric), 0) FROM jsonb_array_elements(people) p));
END $$;
CREATE FUNCTION private.v1_bonus_lock_guard() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
DECLARE st text;
BEGIN
  SELECT status INTO st FROM public.monthly_bonus_sheets WHERE id = coalesce(NEW.sheet_id, OLD.sheet_id);
  IF st = 'approved' THEN RAISE EXCEPTION 'Bảng thưởng đã chốt, không sửa được' USING ERRCODE='42501'; END IF;
  RETURN coalesce(NEW, OLD);
END $$;
CREATE FUNCTION private.v1_bonus_settings(_store uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT to_jsonb(b) - 'id' - 'updated_by' - 'updated_at'
  FROM public.bonus_settings b WHERE b.store_id = _store OR b.store_id IS NULL
  ORDER BY b.store_id NULLS LAST LIMIT 1
$$;
CREATE FUNCTION private.v1_can_approve(_store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_owner() OR (private.is_active_user() AND private.v1_store_active(_store) AND EXISTS (
    SELECT 1 FROM public.user_store_access WHERE user_id=auth.uid() AND store_id=_store
      AND role='operating_partner' AND can_approve))
$$;
CREATE FUNCTION private.v1_can_decide_raise(_store uuid, _employee uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_owner() OR (private.v1_store_active(_store)
    AND private.v1_role_exact(_store, ARRAY['partner']::public.app_role[])
    AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee AND e.store_id=_store
                AND e.user_id IS DISTINCT FROM auth.uid())
    AND private.v1_employee_rank(_employee) < 40) $$;
CREATE FUNCTION private.v1_can_manage_login(_employee uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT auth.uid() IS NOT NULL AND private.is_active_user() AND EXISTS (
    SELECT 1 FROM public.employees e
    WHERE e.id=_employee AND e.user_id IS DISTINCT FROM auth.uid()
      AND private.v1_user_top_rank(e.user_id) < 60
      AND (private.is_owner() OR (
        private.v1_store_active(e.store_id)
        AND private.v1_my_rank(e.store_id) >= 30
        AND private.v1_user_top_rank(e.user_id) < 40
        AND private.v1_my_rank(e.store_id) > private.v1_user_top_rank(e.user_id))))
$$;
CREATE FUNCTION private.v1_can_rehire(_store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_owner() OR (private.v1_store_active(_store) AND private.v1_role_exact(_store, ARRAY['partner']::public.app_role[])) $$;
CREATE FUNCTION private.v1_check_week(_week date) RETURNS void
    LANGUAGE plpgsql IMMUTABLE
    SET search_path TO ''
    AS $$
BEGIN
  IF _week IS NULL OR extract(isodow FROM _week) <> 1 THEN RAISE EXCEPTION 'Tuần phải bắt đầu từ thứ Hai'; END IF;
END $$;
CREATE FUNCTION private.v1_checklist_on_shift_guard() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF auth.uid() IS NULL OR private.v1_sched_admin(NEW.store_id) THEN RETURN NEW; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.kiosk_devices k WHERE k.store_id=NEW.store_id AND k.revoked_at IS NULL) THEN RETURN NEW; END IF;
  IF NOT private.v1_on_shift(NEW.store_id) THEN
    RAISE EXCEPTION 'Bạn cần quét QR ở quầy và bấm Vào ca trước khi tick checklist.' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.v1_comp_history() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE src text := nullif(current_setting('brewsip.comp_source', true), '');
BEGIN
  IF TG_OP='UPDATE' AND NEW.base_salary IS NOT DISTINCT FROM OLD.base_salary
     AND NEW.hourly_rate IS NOT DISTINCT FROM OLD.hourly_rate THEN RETURN NEW; END IF;
  INSERT INTO public.employee_compensation_history(employee_id, store_id, old_base_salary, old_hourly_rate,
    base_salary, hourly_rate, effective_date, source, raise_id, note, changed_by, changed_by_role)
  SELECT NEW.employee_id, e.store_id,
    CASE WHEN TG_OP='UPDATE' THEN OLD.base_salary END, CASE WHEN TG_OP='UPDATE' THEN OLD.hourly_rate END,
    NEW.base_salary, NEW.hourly_rate,
    coalesce(nullif(current_setting('brewsip.comp_effective', true), '')::date, private.v1_now_vn()::date),
    coalesce(src, CASE WHEN TG_OP='INSERT' THEN 'initial' ELSE 'manual' END),
    nullif(current_setting('brewsip.comp_raise', true), '')::uuid,
    nullif(current_setting('brewsip.comp_note', true), ''),
    auth.uid(), private.v1_user_role_at(auth.uid(), e.store_id)
  FROM public.employees e WHERE e.id=NEW.employee_id;
  RETURN NEW;
END $$;
CREATE FUNCTION private.v1_comp_history_guard() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
BEGIN RAISE EXCEPTION 'Lịch sử lương không được sửa hoặc xóa'; END $$;
CREATE FUNCTION private.v1_early_tier_match(_name text, _minutes integer) RETURNS boolean
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$
  SELECT CASE
    WHEN m1 IS NOT NULL THEN _minutes BETWEEN m1[1]::int AND m1[2]::int
    WHEN m2 IS NOT NULL THEN _minutes > m2[1]::int
    ELSE false END
  FROM (SELECT regexp_match(lower(coalesce(_name, '')), 'sớm\s*(\d+)\s*[-–—]\s*(\d+)\s*phút') AS m1,
               regexp_match(lower(coalesce(_name, '')), 'sớm\s*trên\s*(\d+)\s*phút') AS m2) x
$$;
CREATE FUNCTION private.v1_employee_metrics(_employee uuid, _from date, _to date) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
 SELECT jsonb_build_object('employee_id',e.id,'full_name',e.full_name,'store_id',e.store_id,
 'checklist_assigned',NULL,
 'checklist_contributions',(SELECT count(*) FROM public.checklist_item_responses i JOIN public.checklist_shift_runs r ON r.id=i.run_id WHERE i.performed_by=e.user_id AND r.store_id=e.store_id AND r.run_date BETWEEN _from AND _to),
 'checklist_completed_contributions',(SELECT count(*) FROM public.checklist_item_responses i JOIN public.checklist_shift_runs r ON r.id=i.run_id WHERE i.performed_by=e.user_id AND i.completed AND r.store_id=e.store_id AND r.run_date BETWEEN _from AND _to),
 'training_assigned',(SELECT count(*) FROM public.training_materials m WHERE m.store_id=e.store_id AND m.status='published' AND EXISTS(SELECT 1 FROM public.training_assignments a JOIN public.user_store_access u ON u.store_id=a.store_id AND u.role=a.role AND u.user_id=e.user_id WHERE a.material_id=m.id AND a.is_active)),
 'training_completed',(SELECT count(*) FROM public.training_materials m WHERE m.store_id=e.store_id AND m.status='published' AND EXISTS(SELECT 1 FROM public.training_assignments a JOIN public.user_store_access u ON u.store_id=a.store_id AND u.role=a.role AND u.user_id=e.user_id WHERE a.material_id=m.id AND a.is_active) AND EXISTS(SELECT 1 FROM public.training_completions c WHERE c.material_id=m.id AND c.material_revision=m.revision AND c.user_id=e.user_id)),
 'training_historical_completed',(SELECT count(*) FROM public.training_completions c WHERE c.store_id=e.store_id AND c.user_id=e.user_id AND (c.completed_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date BETWEEN _from AND _to),
 'pending',(SELECT count(*) FROM public.violation_records v WHERE v.employee_id=e.id AND v.store_id=e.store_id AND v.incident_date BETWEEN _from AND _to AND v.status='pending'),
 'approved',(SELECT count(*) FROM public.violation_records v WHERE v.employee_id=e.id AND v.store_id=e.store_id AND v.incident_date BETWEEN _from AND _to AND v.status='approved'),
 'points',(SELECT coalesce(sum((v.rule_snapshot->>'point_deduction')::integer),0) FROM public.violation_records v WHERE v.employee_id=e.id AND v.store_id=e.store_id AND v.incident_date BETWEEN _from AND _to AND v.status='approved'))
 FROM public.employees e WHERE e.id=_employee
$$;
CREATE FUNCTION private.v1_employee_rank(_employee uuid) RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT greatest(10, private.v1_role_rank(private.v1_user_role_at(e.user_id, e.store_id)))
  FROM public.employees e WHERE e.id=_employee $$;
CREATE FUNCTION private.v1_explain_days() RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT 3 $$;
CREATE FUNCTION private.v1_guard_content() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
BEGIN
 PERFORM private.assert_active_writer(TG_TABLE_NAME,TG_OP);
 IF auth.uid() IS NULL OR NOT private.has_store_role(NEW.store_id,ARRAY['manager']::public.app_role[]) OR NOT private.v1_store_active(NEW.store_id) THEN RAISE EXCEPTION 'Content management denied'; END IF;
 IF TG_OP='INSERT' THEN NEW.created_by:=auth.uid(); NEW.created_at:=now();
 ELSE
  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.store_id IS DISTINCT FROM OLD.store_id OR NEW.created_by IS DISTINCT FROM OLD.created_by OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN RAISE EXCEPTION 'Content identity immutable'; END IF;
 END IF;
 IF TG_TABLE_NAME='training_materials' THEN
  IF cardinality(NEW.target_roles)=0 OR 'owner'::public.app_role=ANY(NEW.target_roles) THEN RAISE EXCEPTION 'Invalid assignment roles'; END IF;
  IF TG_OP='INSERT' THEN NEW.revision:=1;
  ELSIF (to_jsonb(NEW)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at'-'review_note'-'reviewed_by'-'reviewed_at') IS DISTINCT FROM (to_jsonb(OLD)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at'-'review_note'-'reviewed_by'-'reviewed_at') THEN NEW.revision:=OLD.revision+1;
  ELSE NEW.revision:=OLD.revision; END IF;
  IF EXISTS(SELECT 1 FROM unnest(NEW.attachment_paths) p WHERE p !~ ('^'||NEW.store_id::text||'/materials/'||NEW.id::text||'/[a-f0-9-]{36}\.(pdf|jpg|png|webp|mp4|webm)$') OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='brewsip-training' AND o.name=p)) THEN RAISE EXCEPTION 'Invalid material attachment'; END IF;
 ELSIF TG_TABLE_NAME='checklist_templates' THEN
  IF TG_OP='INSERT' THEN NEW.version:=1;
  ELSE
   IF EXISTS(SELECT 1 FROM public.checklist_shift_runs r CROSS JOIN LATERAL jsonb_array_elements(r.template_snapshot->'items') i WHERE r.template_id=OLD.id AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(NEW.items) n WHERE n->>'id'=i->>'id')) THEN RAISE EXCEPTION 'Cannot delete previously used item'; END IF;
   IF (to_jsonb(NEW)-'is_active'-'updated_at'-'version') IS DISTINCT FROM (to_jsonb(OLD)-'is_active'-'updated_at'-'version') THEN NEW.version:=OLD.version+1; ELSE NEW.version:=OLD.version; END IF;
  END IF;
  IF jsonb_typeof(NEW.items)<>'array' OR jsonb_array_length(NEW.items)=0 OR jsonb_array_length(NEW.items)>100 THEN RAISE EXCEPTION 'Template needs 1-100 items'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(NEW.items) x WHERE coalesce(btrim(x->>'label'),'')='' OR jsonb_typeof(x->'required') IS DISTINCT FROM 'boolean' OR jsonb_typeof(x->'evidence_required') IS DISTINCT FROM 'boolean'
    OR (x ? 'time' AND (jsonb_typeof(x->'time') <> 'string' OR length(x->>'time') > 20))
    OR (x ? 'weekdays' AND (jsonb_typeof(x->'weekdays') <> 'array' OR jsonb_array_length(x->'weekdays') > 7
        OR EXISTS (SELECT 1 FROM jsonb_array_elements(x->'weekdays') w WHERE w::text NOT IN ('1','2','3','4','5','6','7'))))) THEN RAISE EXCEPTION 'Invalid checklist item'; END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(NEW.items))<>(SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(NEW.items) x) THEN RAISE EXCEPTION 'Duplicate item ids'; END IF;
  PERFORM (x->>'id')::uuid FROM jsonb_array_elements(NEW.items) x;
 END IF;
 RETURN NEW;
END $_$;
CREATE FUNCTION private.v1_guard_history() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE m public.training_materials; t public.checklist_templates; r public.checklist_shift_runs; item jsonb; v uuid;
BEGIN
 PERFORM private.assert_active_writer(TG_TABLE_NAME,TG_OP);
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Feature write requires verified caller'; END IF;
 IF TG_OP='UPDATE' AND (NEW.id IS DISTINCT FROM OLD.id OR NEW.created_at IS DISTINCT FROM OLD.created_at OR NEW.created_by IS DISTINCT FROM OLD.created_by) THEN RAISE EXCEPTION 'Historical identity immutable'; END IF;
 IF TG_TABLE_NAME='training_completions' THEN
  IF TG_OP<>'INSERT' THEN RAISE EXCEPTION 'Completion append-only'; END IF;
  SELECT * INTO STRICT m FROM public.training_materials WHERE id=NEW.material_id AND store_id=NEW.store_id FOR SHARE;
  IF m.status<>'published' OR NEW.material_revision<>m.revision OR NEW.user_id<>auth.uid() OR NOT private.v1_store_active(m.store_id) OR NOT private.has_store_role(m.store_id,m.target_roles) THEN RAISE EXCEPTION 'Training acknowledgment denied or stale'; END IF;
  SELECT id INTO STRICT v FROM public.training_material_versions WHERE material_id=m.id AND revision=m.revision;
  NEW.material_version_id:=v; NEW.material_snapshot:=to_jsonb(m); NEW.completed_at:=now(); NEW.created_by:=auth.uid(); NEW.created_at:=now();
 ELSIF TG_TABLE_NAME='checklist_shift_runs' THEN
  IF TG_OP='INSERT' THEN
   SELECT * INTO STRICT t FROM public.checklist_templates WHERE id=NEW.template_id AND store_id=NEW.store_id FOR UPDATE;
   IF NOT t.is_active THEN RAISE EXCEPTION 'Inactive template'; END IF;
   SELECT id INTO STRICT v FROM public.checklist_template_versions WHERE template_id=t.id AND version=t.version;
   NEW.template_version_id:=v; NEW.kind:=t.kind; NEW.template_snapshot:=jsonb_set(to_jsonb(t), '{items}', coalesce((
     SELECT jsonb_agg(x ORDER BY o) FROM jsonb_array_elements(t.items) WITH ORDINALITY AS i(x, o)
     WHERE NOT (x ? 'weekdays') OR jsonb_array_length(x->'weekdays') = 0
        OR (x->'weekdays') @> to_jsonb(extract(isodow FROM NEW.run_date)::int)), '[]'::jsonb)); NEW.created_by:=auth.uid(); NEW.created_at:=now(); NEW.status:='open'; NEW.completed_at:=NULL;
  ELSE
   IF OLD.status='completed' OR (to_jsonb(NEW)-'status'-'completed_at'-'updated_at'-'busy'-'note') IS DISTINCT FROM (to_jsonb(OLD)-'status'-'completed_at'-'updated_at'-'busy'-'note') THEN RAISE EXCEPTION 'Run history immutable'; END IF;
   IF NEW.status='completed' THEN
    IF NOT private.has_store_role(OLD.store_id, ARRAY['manager','shift_leader']::public.app_role[]) THEN RAISE EXCEPTION 'Chỉ Trưởng ca hoặc Quản lý được xác nhận hoàn thành và đóng ca'; END IF;
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(OLD.template_snapshot->'items') x WHERE (x->>'required')::boolean AND NOT EXISTS(SELECT 1 FROM public.checklist_item_responses q WHERE q.run_id=OLD.id AND q.item_id=(x->>'id')::uuid AND q.completed AND (NOT (x->>'evidence_required')::boolean OR cardinality(q.evidence_paths)>0))) THEN RAISE EXCEPTION 'Mandatory items incomplete'; END IF;
    NEW.completed_at:=now();
   ELSE NEW.completed_at:=NULL; END IF;
  END IF;
 ELSE
  SELECT * INTO STRICT r FROM public.checklist_shift_runs WHERE id=NEW.run_id AND store_id=NEW.store_id FOR UPDATE;
  IF r.status<>'open' THEN RAISE EXCEPTION 'Completed run immutable'; END IF;
  IF TG_OP='UPDATE' AND (NEW.run_id IS DISTINCT FROM OLD.run_id OR NEW.store_id IS DISTINCT FROM OLD.store_id OR NEW.item_id IS DISTINCT FROM OLD.item_id) THEN RAISE EXCEPTION 'Response identity immutable'; END IF;
  SELECT x INTO item FROM jsonb_array_elements(r.template_snapshot->'items') x WHERE x->>'id'=NEW.item_id::text;
  IF item IS NULL THEN RAISE EXCEPTION 'Item not in run snapshot'; END IF;
  IF NEW.completed AND (item->>'evidence_required')::boolean AND cardinality(NEW.evidence_paths)=0 THEN RAISE EXCEPTION 'Evidence required'; END IF;
  IF EXISTS(SELECT 1 FROM unnest(NEW.evidence_paths) p WHERE p !~ ('^'||r.store_id::text||'/runs/'||r.id::text||'/[a-f0-9-]{36}\.(jpg|png|webp)$') OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='brewsip-checklists' AND o.name=p)) THEN RAISE EXCEPTION 'Invalid evidence object'; END IF;
  IF TG_OP='INSERT' THEN NEW.created_by:=auth.uid(); NEW.created_at:=now(); END IF;
  -- 56: a second tick (note, photo or double tap) keeps who did it first and when.
  IF TG_OP='UPDATE' AND OLD.completed AND NEW.completed THEN NEW.performed_by:=OLD.performed_by; NEW.performed_at:=OLD.performed_at;
  ELSE NEW.performed_by:=auth.uid(); NEW.performed_at:=now(); END IF;
 END IF;
 RETURN NEW;
END $_$;
CREATE FUNCTION private.v1_guard_violation() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE r public.violation_rules%ROWTYPE;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Violation history cannot be deleted'; END IF;
 IF NOT private.v1_store_active(NEW.store_id) THEN RAISE EXCEPTION 'Inactive store or account'; END IF;
 -- 55: points of a month whose bonus sheet is submitted or closed no longer change.
 IF ((TG_OP='INSERT' AND NEW.status='approved') OR (TG_OP='UPDATE' AND NEW.status<>OLD.status AND 'approved' IN (NEW.status::text, OLD.status::text)))
    AND EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=NEW.store_id AND b.month=to_char(NEW.incident_date,'YYYY-MM') AND b.status IN ('submitted','approved')) THEN
  RAISE EXCEPTION 'Bảng thưởng tháng % đã gửi duyệt hoặc đã chốt nên điểm vi phạm không đổi được. Mở lại bảng thưởng trước.', to_char(NEW.incident_date,'MM/YYYY');
 END IF;
 IF TG_OP='INSERT' THEN
  IF NOT private.has_store_role(NEW.store_id,ARRAY['manager','shift_leader']::public.app_role[]) THEN RAISE EXCEPTION 'Report permission required'; END IF;
  IF greatest(private.v1_employee_rank(NEW.employee_id), (SELECT private.v1_role_rank(private.v1_user_role_at(e.user_id, NEW.store_id))
       FROM public.employees e WHERE e.id=NEW.employee_id)) > private.v1_my_rank(NEW.store_id) THEN RAISE EXCEPTION 'Cấp dưới không được lập biên bản vi phạm đối với cấp trên'; END IF;
  SELECT * INTO r FROM public.violation_rules WHERE id=NEW.violation_rule_id AND active AND (store_id IS NULL OR store_id=NEW.store_id) FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Rule is inactive or belongs to another store'; END IF;
  NEW.rule_snapshot:=jsonb_build_object('violation_code',r.violation_code,'violation_name',r.violation_name,'category',r.category,'severity',r.severity,'point_deduction',r.point_deduction);
  NEW.decision_reason:=CASE WHEN coalesce(current_setting('brewsip.late_violation', true), '') = NEW.id::text THEN NEW.decision_reason ELSE NULL END;
 ELSE
  -- SQL 37: undo of a late-check-in violation (approved -> rejected), only through brewsip_attendance_late.
  IF coalesce(current_setting('brewsip.late_violation', true), '') = OLD.id::text THEN
   IF NOT (OLD.status='approved' AND NEW.status='rejected') OR NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot
      OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date
      OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls
      OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN
    RAISE EXCEPTION 'Invalid late-violation undo';
   END IF;
   RETURN NEW;
  END IF;
  -- SQL 42: explanation on an approved record, only through brewsip_explain_violation.
  IF coalesce(current_setting('brewsip.violation_explain', true), '') = OLD.id::text THEN
   IF NOT private.is_own_employee(OLD.employee_id) OR OLD.status::text NOT IN ('pending','approved')
      OR NEW.status<>OLD.status OR NEW.decision_reason IS DISTINCT FROM OLD.decision_reason
      OR NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot OR NEW.violation_rule_id<>OLD.violation_rule_id
      OR NEW.incident_date<>OLD.incident_date OR NEW.description IS DISTINCT FROM OLD.description
      OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls THEN
    RAISE EXCEPTION 'Invalid explanation';
   END IF;
   RETURN NEW;
  END IF;
  -- SQL 42: "Hủy trừ điểm" (approved -> rejected), only through brewsip_violation_cancel.
  IF coalesce(current_setting('brewsip.violation_cancel', true), '') = OLD.id::text THEN
   IF NOT (OLD.status='approved' AND NEW.status='rejected') OR NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot
      OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date
      OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls
      OR NEW.employee_explanation IS DISTINCT FROM OLD.employee_explanation
      OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN
    RAISE EXCEPTION 'Invalid cancel';
   END IF;
   RETURN NEW;
  END IF;
  IF OLD.status<>'pending' THEN RAISE EXCEPTION 'Processed violation is immutable'; END IF;
  IF NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls THEN RAISE EXCEPTION 'Report facts and snapshot are immutable'; END IF;
  IF NEW.employee_explanation IS DISTINCT FROM OLD.employee_explanation AND NOT private.is_own_employee(OLD.employee_id) THEN RAISE EXCEPTION 'Only affected employee may explain'; END IF;
  IF NEW.status<>OLD.status THEN
   IF NOT (private.is_owner() OR private.v1_role_exact(OLD.store_id,ARRAY['manager']::public.app_role[]) OR private.v1_can_approve(OLD.store_id)) THEN RAISE EXCEPTION 'Cần Quản lý, Owner hoặc người được ủy quyền để duyệt biên bản'; END IF;
   IF private.is_own_employee(OLD.employee_id) AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự quyết định biên bản về chính mình'; END IF;
   IF OLD.reported_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt biên bản do chính mình lập'; END IF;
   IF NEW.status::text NOT IN ('approved','rejected') OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN RAISE EXCEPTION 'Manager permission and decision reason required'; END IF;
  ELSIF NEW.decision_reason IS DISTINCT FROM OLD.decision_reason THEN RAISE EXCEPTION 'Reason may change only with decision'; END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE FUNCTION private.v1_home_history() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF NEW.store_id IS DISTINCT FROM OLD.store_id THEN
    INSERT INTO private.employee_home_history(employee_id, old_store_id, store_id, from_date)
    VALUES (NEW.id, OLD.store_id, NEW.store_id, private.v1_now_vn()::date);
  END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.v1_is_self(_employee uuid) RETURNS boolean
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  -- True when a non-Owner looks at their own employee record.
  RETURN NOT private.is_owner() AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee AND e.user_id=auth.uid());
END $$;
CREATE FUNCTION private.v1_kpi_can(_store uuid, _roles public.app_role[]) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_active_user() AND private.v1_store_active(_store) AND private.has_store_role(_store, _roles)
$$;
CREATE FUNCTION private.v1_kpi_clean_tiers(_tiers jsonb) RETURNS jsonb
    LANGUAGE plpgsql IMMUTABLE
    SET search_path TO ''
    AS $$
DECLARE res jsonb;
BEGIN
  IF jsonb_typeof(_tiers) <> 'array' OR jsonb_array_length(_tiers) NOT BETWEEN 1 AND 10 THEN
    RAISE EXCEPTION 'Cần từ 1 đến 10 mốc thưởng';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(_tiers) t
             WHERE jsonb_typeof(t->'percent') <> 'number' OR jsonb_typeof(t->'pool') <> 'number'
                OR (t->>'percent')::numeric NOT BETWEEN 1 AND 1000 OR (t->>'pool')::numeric NOT BETWEEN 0 AND 10000000000) THEN
    RAISE EXCEPTION 'Mốc thưởng không hợp lệ: phần trăm từ 1 đến 1000, tiền thưởng từ 0';
  END IF;
  IF (SELECT count(DISTINCT (t->>'percent')::numeric) FROM jsonb_array_elements(_tiers) t) <> jsonb_array_length(_tiers) THEN
    RAISE EXCEPTION 'Các mốc phần trăm không được trùng nhau';
  END IF;
  SELECT jsonb_agg(jsonb_build_object('percent', round((t->>'percent')::numeric, 1), 'pool', round((t->>'pool')::numeric)) ORDER BY (t->>'percent')::numeric)
    INTO res FROM jsonb_array_elements(_tiers) t;
  RETURN res;
END $$;
CREATE FUNCTION private.v1_kpi_coef(_score numeric, _bands jsonb) RETURNS numeric
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$
  SELECT coalesce((SELECT least(1, greatest(0, (b->>'coef')::numeric)) FROM jsonb_array_elements(_bands) b
                   WHERE floor(_score) >= (b->>'min')::numeric ORDER BY (b->>'min')::numeric DESC LIMIT 1), 0)
$$;
CREATE FUNCTION private.v1_kpi_people(_store uuid, _month text, _only uuid DEFAULT NULL::uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  cfg jsonb := private.v1_bonus_settings(_store);
  d0 date := to_date(_month || '-01', 'YYYY-MM-DD');
  d1 date := (to_date(_month || '-01', 'YYYY-MM-DD') + interval '1 month')::date;
  people jsonb;
BEGIN
  WITH emp AS (
    SELECT e.id, e.full_name, e.employee_code, private.v1_position_at(e.id, _store) AS position,
      CASE WHEN e.store_id=_store THEN e.date_of_birth END AS date_of_birth,
      CASE WHEN e.is_probation THEN 'probation' ELSE e.employment_type::text END AS kind,
      coalesce(ts.hours, 0) AS hours, coalesce(ts.ot_hours, 0) AS ot_hours,
      coalesce(ts.late_count, 0) AS late_count, coalesce(ts.late_minutes, 0) AS late_minutes,
      coalesce(ts.unexcused_absences, 0) AS absences, coalesce(ts.abandoned_shifts, 0) AS abandoned,
      coalesce(ts.approved_leave_days, 0) AS leave_days, ts.id IS NOT NULL AS has_hours
    FROM public.employees e
    LEFT JOIN public.monthly_timesheets ts ON ts.employee_id=e.id AND ts.store_id=_store AND ts.month=_month
    WHERE private.v1_at_store(e.id, _store)
      AND greatest(10, private.v1_role_rank(private.v1_user_role_at(e.user_id, _store))) < 30
      AND (private.v1_works_at(e.id, _store) OR ts.id IS NOT NULL)
      AND (_only IS NULL OR e.id=_only)),
  runs AS (
    SELECT r.id, r.run_date, r.shift, r.status, r.template_snapshot, coalesce(sd.staff_ids, '{}') AS staff_ids, sd.shift_revenue
    FROM public.checklist_shift_runs r LEFT JOIN public.shift_run_details sd ON sd.run_id=r.id
    WHERE r.store_id=_store AND r.run_date >= d0 AND r.run_date < d1),
  tasks AS (
    SELECT run.id AS run_id, run.run_date, run.shift, (x->>'id')::uuid AS item_id, x->>'label' AS label,
      least(3, greatest(1, coalesce((x->>'weight')::int, 2))) AS weight,
      coalesce(tr.result, CASE WHEN q.completed THEN 'done' WHEN run.status='completed' THEN 'missed' END) AS result,
      tr.result_reason, tr.verified_by IS NOT NULL AS verified, who
    FROM runs run
    CROSS JOIN LATERAL jsonb_array_elements(run.template_snapshot->'items') x
    LEFT JOIN public.checklist_task_results tr ON tr.run_id=run.id AND tr.item_id=(x->>'id')::uuid
    LEFT JOIN public.checklist_item_responses q ON q.run_id=run.id AND q.item_id=(x->>'id')::uuid
    CROSS JOIN LATERAL unnest(CASE WHEN tr.assigned_to IS NOT NULL THEN ARRAY[tr.assigned_to] ELSE run.staff_ids END) who
    WHERE _only IS NULL OR who=_only),
  tsum AS (
    SELECT who, sum(weight) FILTER (WHERE result IS NOT NULL AND result<>'exempt') AS w_assigned,
      sum(weight) FILTER (WHERE result='done') AS w_done,
      count(*) FILTER (WHERE result IS NOT NULL AND result<>'exempt') AS n_assigned,
      count(*) FILTER (WHERE result='done') AS n_done,
      jsonb_agg(jsonb_build_object('date', run_date, 'shift', shift, 'label', label, 'weight', weight,
        'result', coalesce(result, 'pending'), 'reason', result_reason, 'verified', verified) ORDER BY run_date, shift) AS items
    FROM tasks GROUP BY who),
  vio AS (
    SELECT v.employee_id, count(*) AS n, coalesce(sum((v.rule_snapshot->>'point_deduction')::int), 0) AS pts,
      bool_or(coalesce(vr.disqualifies_bonus, false)) AS disq,
      jsonb_agg(jsonb_build_object('date', v.incident_date, 'name', v.rule_snapshot->>'violation_name',
        'points', (v.rule_snapshot->>'point_deduction')::int, 'disqualifies', coalesce(vr.disqualifies_bonus, false)) ORDER BY v.incident_date) AS items
    FROM public.violation_records v LEFT JOIN public.violation_rules vr ON vr.id=v.violation_rule_id
    WHERE v.store_id=_store AND v.status='approved' AND v.incident_date >= d0 AND v.incident_date < d1
      AND (_only IS NULL OR v.employee_id=_only)
    GROUP BY v.employee_id),
  calc AS (
    SELECT emp.*, coalesce(ts.w_assigned, 0) AS w_assigned, coalesce(ts.w_done, 0) AS w_done,
      coalesce(ts.n_assigned, 0) AS n_assigned, coalesce(ts.n_done, 0) AS n_done, coalesce(ts.items, '[]') AS task_items,
      coalesce(vio.n, 0) AS v_count, coalesce(vio.pts, 0) AS v_points, coalesce(vio.disq, false) AS disq, coalesce(vio.items, '[]') AS v_items,
      CASE WHEN coalesce(ts.w_assigned, 0) > 0 THEN round(ts.w_done * 100.0 / ts.w_assigned, 2) END AS cl_score
    FROM emp LEFT JOIN tsum ts ON ts.who=emp.id LEFT JOIN vio ON vio.employee_id=emp.id),
  calc2 AS (
    SELECT c.*, greatest(0, coalesce(c.cl_score, 100) - c.v_points) AS kpi,
      c.kind <> 'probation' AND NOT c.disq AND c.hours > 0 AS eligible,
      CASE WHEN c.kind='probation' THEN 'Thử việc' WHEN c.disq THEN 'Vi phạm loại khỏi xét thưởng'
           WHEN c.hours <= 0 THEN 'Chưa có giờ làm' END AS why_not,
      CASE WHEN c.kind='probation' THEN NULL
           WHEN c.hours < CASE WHEN c.kind='full_time' THEN (cfg->>'full_time_hours')::numeric ELSE (cfg->>'part_time_min_hours')::numeric END
             THEN 'Chưa đủ ' || trim(to_char(CASE WHEN c.kind='full_time' THEN (cfg->>'full_time_hours')::numeric ELSE (cfg->>'part_time_min_hours')::numeric END, 'FM999990.##')) || ' giờ'
           WHEN (cfg->>'attendance_zero_on_absence')::boolean AND (c.absences > 0 OR c.abandoned > 0) THEN 'Nghỉ không phép / bỏ ca'
           WHEN 1 - c.late_count * (cfg->>'attendance_late_step')::numeric <= 0 THEN 'Đi muộn nhiều lần' END AS att_why
    FROM calc c)
  SELECT jsonb_agg(jsonb_build_object(
      'employee_id', id, 'full_name', full_name, 'employee_code', employee_code, 'position', position, 'kind', kind,
      'hours', hours, 'ot_hours', ot_hours, 'late_count', late_count, 'late_minutes', late_minutes,
      'absences', absences, 'abandoned', abandoned, 'leave_days', leave_days, 'has_hours', has_hours,
      'tasks_assigned', n_assigned, 'tasks_done', n_done, 'weight_assigned', w_assigned, 'weight_done', w_done,
      'checklist_score', cl_score, 'violation_count', v_count, 'violation_points', v_points,
      'kpi_score', kpi, 'coef', CASE WHEN eligible THEN private.v1_kpi_coef(kpi, cfg->'coef_bands') ELSE 0 END,
      'eligible', eligible, 'ineligible_reason', why_not,
      'attendance_ok', kind <> 'probation' AND att_why IS NULL, 'attendance_reason', CASE WHEN kind='probation' THEN 'Thử việc' ELSE att_why END,
      'attendance_coef', CASE WHEN kind <> 'probation' AND att_why IS NULL THEN round(1 - late_count * (cfg->>'attendance_late_step')::numeric, 2) ELSE 0 END,
      'birthday', kind <> 'probation' AND coalesce(extract(month FROM date_of_birth)::int = extract(month FROM d0)::int, false),
      'tasks', task_items, 'violations', v_items) ORDER BY full_name)
  INTO people FROM calc2;
  RETURN coalesce(people, '[]'::jsonb);
END $$;
CREATE FUNCTION private.v1_kpi_reached(_target numeric, _actual numeric, _tiers jsonb) RETURNS jsonb
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$
  SELECT CASE WHEN _actual IS NULL THEN NULL ELSE jsonb_build_object(
    'percent_achieved', round(_actual * 100 / _target, 1),
    'tier', (SELECT t FROM jsonb_array_elements(_tiers) t WHERE (t->>'percent')::numeric <= _actual * 100 / _target ORDER BY (t->>'percent')::numeric DESC LIMIT 1),
    'pool', coalesce((SELECT (t->>'pool')::numeric FROM jsonb_array_elements(_tiers) t WHERE (t->>'percent')::numeric <= _actual * 100 / _target ORDER BY (t->>'percent')::numeric DESC LIMIT 1), 0)) END
$$;
CREATE FUNCTION private.v1_last_raise(_employee uuid) RETURNS date
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT greatest(
    (SELECT max(coalesce(r.effective_date, r.decided_at::date)) FROM public.raise_proposals r
      WHERE r.employee_id=_employee AND r.status='approved'),
    (SELECT max(h.effective_date) FROM public.employee_compensation_history h
      WHERE h.employee_id=_employee AND h.source IN ('manual','raise')
        AND ((h.old_hourly_rate > 0 AND h.hourly_rate > h.old_hourly_rate)
          OR (h.old_base_salary > 0 AND h.base_salary > h.old_base_salary))))
$$;
CREATE FUNCTION private.v1_late_tier_match(_name text, _minutes integer) RETURNS boolean
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$
  SELECT CASE
    WHEN m1 IS NOT NULL THEN _minutes BETWEEN m1[1]::int AND m1[2]::int
    WHEN m2 IS NOT NULL THEN _minutes > m2[1]::int
    ELSE false END
  FROM (SELECT regexp_match(lower(coalesce(_name, '')), 'muộn\s*(\d+)\s*[-–—]\s*(\d+)\s*phút') AS m1,
               regexp_match(lower(coalesce(_name, '')), 'muộn\s*trên\s*(\d+)\s*phút') AS m2) x
$$;
CREATE FUNCTION private.v1_link_can_edit(_employee uuid, _store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_owner() OR EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee
    AND e.user_id IS DISTINCT FROM auth.uid()
    AND private.v1_pay_approver(e.store_id) AND private.v1_pay_approver(_store)) $$;
CREATE FUNCTION private.v1_link_guard() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.employees e WHERE e.id=NEW.employee_id AND e.store_id=NEW.store_id) THEN
    RAISE EXCEPTION 'Đây đã là cửa hàng chính của nhân viên';
  END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.v1_link_pay_history() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE eff date := nullif(current_setting('brewsip.link_effective', true), '')::date; today date := private.v1_now_vn()::date;
  ob numeric; nb numeric := CASE WHEN NEW.is_active THEN NEW.base_salary ELSE 0 END;
BEGIN
  IF TG_OP = 'INSERT' THEN
    -- No date given: the pay counts for the whole month, as before.
    IF eff IS NOT NULL THEN
      INSERT INTO private.store_link_pay_history(employee_id, store_id, old_base_salary, old_hourly_rate, base_salary, hourly_rate, effective_date, changed_by)
      VALUES (NEW.employee_id, NEW.store_id, 0, NEW.hourly_rate, nb, NEW.hourly_rate, eff, auth.uid());
    END IF;
    RETURN NEW;
  END IF;
  ob := CASE WHEN OLD.is_active THEN OLD.base_salary ELSE 0 END;
  IF ob IS DISTINCT FROM nb OR OLD.hourly_rate IS DISTINCT FROM NEW.hourly_rate THEN
    INSERT INTO private.store_link_pay_history(employee_id, store_id, old_base_salary, old_hourly_rate, base_salary, hourly_rate, effective_date, changed_by)
    VALUES (NEW.employee_id, NEW.store_id, ob, OLD.hourly_rate, nb, NEW.hourly_rate,
      coalesce(eff, CASE WHEN OLD.is_active AND NOT NEW.is_active THEN today + 1 ELSE today END), auth.uid());
  END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.v1_login_grant_ok(_table text, _op text, _old jsonb, _new jsonb) RETURNS boolean
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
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
CREATE FUNCTION private.v1_login_phone(_raw text) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $_$
  SELECT CASE WHEN d ~ '^0[0-9]{9}$' THEN d END
  FROM (SELECT CASE WHEN x ~ '^84[0-9]{9}$' THEN '0'||substr(x,3) ELSE x END AS d
        FROM (SELECT regexp_replace(coalesce(_raw,''), '[^0-9]', '', 'g') AS x) a) b
$_$;
CREATE FUNCTION private.v1_mark_extra(_week_id uuid) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  UPDATE public.schedule_assignments a SET
    extra = x.ex,
    seen_at = CASE WHEN x.ex AND NOT a.extra THEN NULL ELSE a.seen_at END
  FROM (SELECT id, NOT private.v1_reg_covers(employee_id, work_date, start_time, end_time) AS ex
        FROM public.schedule_assignments WHERE week_id = _week_id) x
  WHERE a.id = x.id AND a.extra IS DISTINCT FROM x.ex
$$;
CREATE FUNCTION private.v1_mark_temp_password(_user uuid) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  INSERT INTO private.login_temp_marks(user_id, mark) SELECT id, md5(encrypted_password) FROM auth.users WHERE id=_user
  ON CONFLICT (user_id) DO UPDATE SET mark=EXCLUDED.mark, created_at=now()
$$;
CREATE FUNCTION private.v1_money(_n numeric) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT replace(to_char(round(_n), 'FM999,999,999,999'), ',', '.') $$;
CREATE FUNCTION private.v1_month_locked(_store uuid, _date date) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=_store AND b.month=to_char(_date,'YYYY-MM') AND b.status IN ('submitted','approved'))
    OR EXISTS (SELECT 1 FROM public.payroll_sheets p WHERE p.store_id=_store AND p.month=to_char(_date,'YYYY-MM') AND p.status IN ('submitted','approved'))
$$;
CREATE FUNCTION private.v1_my_employee(_store uuid) RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT e.id FROM public.employees e
  WHERE e.user_id = auth.uid() AND private.v1_works_at(e.id, _store) AND private.is_active_user()
  LIMIT 1
$$;
CREATE FUNCTION private.v1_my_rank(_store uuid) RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT CASE WHEN private.is_owner() THEN 60 WHEN NOT private.is_active_user() THEN 0
    ELSE private.v1_role_rank(private.v1_user_role_at(auth.uid(), _store)) END $$;
CREATE FUNCTION private.v1_next_week() RETURNS date
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$
  SELECT (date_trunc('week', private.v1_now_vn())::date + 7)
$$;
CREATE FUNCTION private.v1_no_change() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
BEGIN RAISE EXCEPTION 'Lịch sử sửa chấm công không được sửa hoặc xóa' USING ERRCODE='42501'; END $$;
CREATE FUNCTION private.v1_no_history_change() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$ BEGIN RAISE EXCEPTION 'Historical versions and completions are append-only'; END $$;
CREATE FUNCTION private.v1_no_store_delete() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
BEGIN RAISE EXCEPTION 'Stores are never deleted; set is_active = false' USING ERRCODE='P0001'; END $$;
CREATE FUNCTION private.v1_not_self(_employee uuid) RETURNS void
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF private.v1_is_self(_employee) THEN
    RAISE EXCEPTION 'Không tự sửa hoặc duyệt cho chính mình được; nhờ quản lý khác, Partner hoặc Owner' USING ERRCODE='42501';
  END IF;
END $$;
CREATE FUNCTION private.v1_now_vn() RETURNS timestamp without time zone
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
BEGIN
  RETURN now() AT TIME ZONE 'Asia/Ho_Chi_Minh';
END $$;
CREATE FUNCTION private.v1_on_shift(_store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id AND e.user_id=auth.uid()
    WHERE r.store_id=_store AND r.work_date BETWEEN private.v1_now_vn()::date - 1 AND private.v1_now_vn()::date
      AND r.check_in_at IS NOT NULL AND r.check_in_at <= now() + interval '5 minutes'
      AND ((r.check_out_at IS NULL AND r.check_in_at > now() - interval '16 hours'
            AND (r.sched_end IS NULL OR now() <= private.v1_vn_ts(r.work_date, r.sched_end) + interval '60 minutes'
                 -- back-to-back shifts (39): still punched in and another shift of theirs here is running
                 OR EXISTS (SELECT 1 FROM public.schedule_assignments x JOIN public.schedule_weeks w ON w.id=x.week_id AND w.status='published'
                            WHERE x.employee_id=r.employee_id AND x.store_id=_store AND x.work_date=r.work_date
                              AND now() >= private.v1_vn_ts(x.work_date, x.start_time) - interval '60 minutes'
                              AND now() <= private.v1_vn_ts(x.work_date, x.end_time) + interval '60 minutes')))
           OR r.check_out_at > now() - interval '30 minutes'))
$$;
CREATE FUNCTION private.v1_ot_auto_max() RETURNS integer
    LANGUAGE plpgsql IMMUTABLE
    SET search_path TO ''
    AS $$
BEGIN
  RETURN 10;
END $$;
CREATE FUNCTION private.v1_pay_admin(_store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_owner() OR (private.v1_store_active(_store) AND (
    private.v1_role_exact(_store, ARRAY['partner','operating_partner']::public.app_role[])
    OR (private.is_active_user() AND EXISTS (SELECT 1 FROM public.user_store_access u
         WHERE u.user_id=auth.uid() AND u.store_id=_store AND u.role = 'manager' AND u.can_view_compensation))))
$$;
CREATE FUNCTION private.v1_pay_approver(_store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_owner() OR (private.v1_store_active(_store) AND private.v1_role_exact(_store, ARRAY['partner']::public.app_role[]))
$$;
CREATE FUNCTION private.v1_pay_calc(_employee uuid, _store uuid, _d0 date, _upto date) RETURNS TABLE(rate numeric, salary numeric, base_days integer, base_earned numeric, hours numeric, ot_hours numeric, hour_pay numeric, ot_base numeric, pay_note text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  WITH dim AS (SELECT extract(day FROM (_d0 + interval '1 month' - interval '1 day'))::int AS n),
  d AS MATERIALIZED (SELECT * FROM private.v1_pay_days(_employee, _store, _d0, _upto)),
  b AS (
    SELECT count(*) FILTER (WHERE d.counts AND d.base > 0)::int AS days, coalesce(sum(d.base) FILTER (WHERE d.counts), 0) AS total,
      (array_agg(d.hourly ORDER BY d.day DESC))[1] AS hourly, (array_agg(d.base ORDER BY d.day DESC))[1] AS base, max(d.base) AS top
    FROM d),
  q AS (
    SELECT coalesce(sum(z.mins), 0) AS mins, coalesce(sum(z.ot), 0) AS ot,
      coalesce(sum(z.mins * z.hourly), 0) AS mins_pay, coalesce(sum(z.ot * z.hourly), 0) AS ot_pay
    FROM (SELECT private.v1_att_minutes(r) AS mins, private.v1_att_ot(r) AS ot, d.hourly
          FROM public.attendance_records r JOIN d ON d.day = r.work_date
          WHERE r.employee_id = _employee AND r.store_id = _store AND r.work_date BETWEEN _d0 AND _upto AND r.check_in_at IS NOT NULL) z),
  -- Saved "Nhập giờ làm" (checked by a manager) wins over QR; its hours are paid at the average rate of the days worked.
  t AS (SELECT x.hours, x.ot_hours FROM public.monthly_timesheets x
        WHERE x.employee_id = _employee AND x.store_id = _store AND x.month = to_char(_d0, 'YYYY-MM')),
  v AS (
    SELECT coalesce((SELECT t.hours FROM t), round(q.mins / 60.0, 2)) AS hours, coalesce((SELECT t.ot_hours FROM t), round(q.ot / 60.0, 2)) AS ot_hours,
      CASE WHEN q.mins > 0 THEN q.mins_pay / q.mins ELSE b.hourly END AS avg_rate,
      CASE WHEN q.ot > 0 THEN q.ot_pay / q.ot WHEN q.mins > 0 THEN q.mins_pay / q.mins ELSE b.hourly END AS avg_ot
    FROM q, b),
  c AS (
    SELECT d.day, d.hourly, d.base, lag(d.hourly) OVER w AS h0, lag(d.base) OVER w AS b0 FROM d WINDOW w AS (ORDER BY d.day))
  SELECT b.hourly, b.base, b.days, round(b.total / dim.n), v.hours, v.ot_hours, round(v.hours * v.avg_rate), v.ot_hours * v.avg_ot,
    nullif(concat_ws('; ',
      (SELECT string_agg(format('Lương giờ từ %s: %s → %s đ', to_char(c.day, 'DD/MM'), private.v1_money(c.h0), private.v1_money(c.hourly)), '; ' ORDER BY c.day)
       FROM c WHERE c.h0 IS NOT NULL AND c.h0 <> c.hourly),
      (SELECT string_agg(format('Lương cứng từ %s: %s → %s đ', to_char(c.day, 'DD/MM'), private.v1_money(c.b0), private.v1_money(c.base)), '; ' ORDER BY c.day)
       FROM c WHERE c.b0 IS NOT NULL AND c.b0 <> c.base),
      CASE WHEN b.top > 0 AND b.days < _upto - _d0 + 1 THEN format('Lương cứng tính %s/%s ngày', b.days, dim.n) END), '')
  FROM b, q, v, dim
$$;
CREATE FUNCTION private.v1_pay_days(_employee uuid, _store uuid, _from date, _to date) RETURNS TABLE(day date, hourly numeric, base numeric, counts boolean)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  WITH e AS (SELECT * FROM public.employees WHERE id = _employee),
  hs AS MATERIALIZED (SELECT * FROM private.v1_pay_segments(_employee, NULL)),
  ls AS MATERIALIZED (SELECT * FROM private.v1_pay_segments(_employee, _store)),
  mv AS MATERIALIZED (SELECT * FROM private.employee_home_history WHERE employee_id = _employee),
  ev AS MATERIALIZED (SELECT * FROM public.employee_status_events WHERE employee_id = _employee),
  d AS (
    SELECT g::date AS day, coalesce(
      (SELECT m.store_id FROM mv m WHERE m.from_date <= g::date ORDER BY m.from_date DESC, m.id DESC LIMIT 1),
      (SELECT m.old_store_id FROM mv m ORDER BY m.id LIMIT 1), (SELECT e.store_id FROM e)) = _store AS home,
      (SELECT e.start_date IS NULL OR e.start_date <= g::date FROM e) AND coalesce(
        (SELECT v.action FROM ev v WHERE (v.action = 'resigned' AND v.effective_date < g::date) OR (v.action = 'rehired' AND v.effective_date <= g::date)
         ORDER BY v.effective_date DESC, v.created_at DESC LIMIT 1), '') <> 'resigned' AS employed
    FROM generate_series(_from, _to, interval '1 day') g)
  SELECT d.day,
    -- Hours worked at a store that is neither home nor a second store that day (after a move) use the home rate.
    coalesce(CASE WHEN NOT d.home AND EXISTS (SELECT 1 FROM ls) THEN l.hourly ELSE h.hourly END, 0),
    coalesce(CASE WHEN d.home THEN h.base ELSE l.base END, 0), d.employed
  FROM d
  LEFT JOIN LATERAL (SELECT hs.hourly, hs.base FROM hs WHERE hs.from_date <= d.day ORDER BY hs.from_date DESC LIMIT 1) h ON true
  LEFT JOIN LATERAL (SELECT ls.hourly, ls.base FROM ls WHERE ls.from_date <= d.day ORDER BY ls.from_date DESC LIMIT 1) l ON true
$$;
CREATE TABLE public.payroll_lines (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    sheet_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    employee_name text NOT NULL,
    pay_type text NOT NULL,
    hourly_rate numeric(12,0) DEFAULT 0 NOT NULL,
    base_salary numeric(14,0) DEFAULT 0 NOT NULL,
    hours numeric(6,2) DEFAULT 0 NOT NULL,
    ot_hours numeric(6,2) DEFAULT 0 NOT NULL,
    base_pay numeric(14,0) DEFAULT 0 NOT NULL,
    ot_pay numeric(14,0) DEFAULT 0 NOT NULL,
    meal_count integer DEFAULT 0 NOT NULL,
    meal_pay numeric(14,0) DEFAULT 0 NOT NULL,
    bonus numeric(14,0) DEFAULT 0 NOT NULL,
    adjust numeric(14,0) DEFAULT 0 NOT NULL,
    adjust_reason text,
    total numeric(14,0) DEFAULT 0 NOT NULL,
    advance numeric(14,0) DEFAULT 0 NOT NULL,
    pay_note text,
    CONSTRAINT payroll_lines_adjust_check CHECK (((adjust >= ('-100000000'::integer)::numeric) AND (adjust <= (100000000)::numeric))),
    CONSTRAINT payroll_lines_adjust_reason_check CHECK (((adjust_reason IS NULL) OR (length(adjust_reason) <= 500))),
    CONSTRAINT payroll_lines_advance_check CHECK ((advance >= (0)::numeric)),
    CONSTRAINT payroll_lines_check CHECK (((adjust = (0)::numeric) OR (length(btrim(COALESCE(adjust_reason, ''::text))) > 0))),
    CONSTRAINT payroll_lines_pay_type_check CHECK ((pay_type = ANY (ARRAY['hourly'::text, 'monthly'::text, 'mixed'::text, 'none'::text])))
);
CREATE FUNCTION private.v1_pay_line_json(l public.payroll_lines) RETURNS jsonb
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$
  SELECT jsonb_build_object('employee_id', l.employee_id, 'full_name', l.employee_name, 'pay_type', l.pay_type,
    'hourly_rate', l.hourly_rate, 'base_salary', l.base_salary, 'hours', l.hours, 'ot_hours', l.ot_hours,
    'base_pay', l.base_pay, 'ot_pay', l.ot_pay, 'meal_count', l.meal_count, 'meal_pay', l.meal_pay, 'bonus', l.bonus,
    'advance', l.advance, 'adjust', l.adjust, 'adjust_reason', l.adjust_reason, 'total', l.total, 'pay_note', l.pay_note)
$$;
CREATE FUNCTION private.v1_pay_segments(_employee uuid, _store uuid) RETURNS TABLE(from_date date, hourly numeric, base numeric)
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE h record; ds date[] := '{}'; hs numeric[] := '{}'; bs numeric[] := '{}'; h0 numeric; b0 numeric; first boolean := true; n int;
BEGIN
  FOR h IN
    SELECT x.old_hourly_rate oh, x.old_base_salary ob, x.hourly_rate nh, x.base_salary nb, x.effective_date d, x.created_at c, x.id::text k
    FROM public.employee_compensation_history x WHERE _store IS NULL AND x.employee_id = _employee
    UNION ALL
    SELECT y.old_hourly_rate, y.old_base_salary, y.hourly_rate, y.base_salary, y.effective_date, y.created_at, lpad(y.id::text, 20, '0')
    FROM private.store_link_pay_history y WHERE _store IS NOT NULL AND y.employee_id = _employee AND y.store_id = _store
    ORDER BY c, k
  LOOP
    IF first THEN
      first := false;
      IF h.oh IS NULL AND h.ob IS NULL THEN h0 := h.nh; b0 := h.nb; ELSE h0 := h.oh; b0 := h.ob; END IF;
    ELSIF h.oh IS NOT DISTINCT FROM h.nh AND h.ob IS NOT DISTINCT FROM h.nb AND cardinality(ds) > 0 THEN
      n := cardinality(ds) - 1; ds := ds[1:n]; hs := hs[1:n]; bs := bs[1:n];
    END IF;
    WHILE cardinality(ds) > 0 AND ds[cardinality(ds)] >= h.d LOOP
      n := cardinality(ds) - 1; ds := ds[1:n]; hs := hs[1:n]; bs := bs[1:n];
    END LOOP;
    ds := ds || h.d; hs := hs || h.nh; bs := bs || h.nb;
  END LOOP;
  IF first THEN
    IF _store IS NULL THEN
      RETURN QUERY SELECT '-infinity'::date, coalesce(c.hourly_rate, 0), coalesce(c.base_salary, 0)
        FROM public.employee_compensation c WHERE c.employee_id = _employee;
    ELSE
      RETURN QUERY SELECT '-infinity'::date, l.hourly_rate, CASE WHEN l.is_active THEN l.base_salary ELSE 0 END
        FROM public.employee_store_links l WHERE l.employee_id = _employee AND l.store_id = _store;
    END IF;
    RETURN;
  END IF;
  RETURN QUERY SELECT '-infinity'::date, coalesce(h0, 0), coalesce(b0, 0)
    UNION ALL SELECT u.d, coalesce(u.h, 0), coalesce(u.b, 0) FROM unnest(ds, hs, bs) AS u(d, h, b);
END $$;
CREATE FUNCTION private.v1_pay_visible(_employee uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.can_view_compensation(_employee) OR private.can_edit_compensation(_employee)
$$;
CREATE FUNCTION private.v1_pay_visible_at(_employee uuid, _store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.v1_pay_visible(_employee) OR (
    EXISTS (SELECT 1 FROM public.employee_store_links l JOIN public.employees e ON e.id=l.employee_id
      WHERE l.employee_id=_employee AND l.store_id=_store AND e.store_id<>_store)
    AND (private.v1_pay_approver(_store) OR (private.v1_pay_admin(_store) AND (private.v1_my_rank(_store) > 30
      OR (SELECT private.v1_user_top_rank(e.user_id) FROM public.employees e WHERE e.id=_employee) <= 30)))) $$;
CREATE FUNCTION private.v1_payroll_compute(_store uuid, _month text) RETURNS TABLE(employee_id uuid, employee_name text, pay_type text, hourly_rate numeric, base_salary numeric, hours numeric, ot_hours numeric, base_pay numeric, ot_pay numeric, meal_count integer, meal_pay numeric, bonus numeric, advance numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT r.employee_id, r.employee_name, r.pay_type, r.hourly_rate, r.base_salary, r.hours, r.ot_hours, r.base_pay, r.ot_pay,
    r.meal_count, r.meal_pay, r.bonus, r.advance FROM private.v1_payroll_rows(_store, _month) r
$$;
CREATE FUNCTION private.v1_payroll_lock_guard() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE st text;
BEGIN
  SELECT status INTO st FROM public.payroll_sheets WHERE id = coalesce(NEW.sheet_id, OLD.sheet_id);
  IF st = 'approved' THEN RAISE EXCEPTION 'Bảng lương đã chốt, không sửa được' USING ERRCODE='42501'; END IF;
  RETURN coalesce(NEW, OLD);
END $$;
CREATE FUNCTION private.v1_payroll_people(_store uuid, _month text) RETURNS TABLE(employee_id uuid, employee_name text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  WITH d AS (SELECT to_date(_month || '-01','YYYY-MM-DD') AS d0, (to_date(_month || '-01','YYYY-MM-DD') + interval '1 month')::date - 1 AS d1)
  SELECT e.id, e.full_name FROM public.employees e, d
  WHERE private.v1_works_at(e.id, _store)
    OR EXISTS (SELECT 1 FROM public.monthly_timesheets t WHERE t.employee_id=e.id AND t.store_id=_store AND t.month=_month)
    OR EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.employee_id=e.id AND r.store_id=_store
                 AND r.work_date BETWEEN d.d0 AND d.d1 AND r.check_in_at IS NOT NULL)
    OR EXISTS (SELECT 1 FROM public.salary_advances v WHERE v.employee_id=e.id AND v.store_id=_store AND v.month=_month AND v.status='approved')
    -- Left or moved during the month: monthly pay up to that day is still owed here.
    OR ((EXISTS (SELECT 1 FROM public.employee_status_events s WHERE s.employee_id=e.id AND s.action='resigned' AND s.effective_date >= d.d0)
         OR EXISTS (SELECT 1 FROM private.employee_home_history h WHERE h.employee_id=e.id AND h.old_store_id=_store AND h.from_date > d.d0))
        AND (e.store_id=_store OR EXISTS (SELECT 1 FROM private.employee_home_history h WHERE h.employee_id=e.id AND h.old_store_id=_store))
        AND (SELECT c.base_earned FROM private.v1_pay_calc(e.id, _store, d.d0, d.d1) c) > 0)
    -- A second store that was switched off during (or after) the month.
    OR (EXISTS (SELECT 1 FROM private.store_link_pay_history h WHERE h.employee_id=e.id AND h.store_id=_store AND h.effective_date > d.d0)
        AND (SELECT c.base_earned FROM private.v1_pay_calc(e.id, _store, d.d0, d.d1) c) > 0)
$$;
CREATE FUNCTION private.v1_payroll_rows(_store uuid, _month text) RETURNS TABLE(employee_id uuid, employee_name text, pay_type text, hourly_rate numeric, base_salary numeric, hours numeric, ot_hours numeric, base_pay numeric, ot_pay numeric, meal_count integer, meal_pay numeric, bonus numeric, advance numeric, pay_note text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  WITH st AS (SELECT * FROM public.payroll_settings LIMIT 1),
  d AS (SELECT to_date(_month || '-01','YYYY-MM-DD') AS d0, (to_date(_month || '-01','YYYY-MM-DD') + interval '1 month')::date - 1 AS d1),
  blk AS (
    -- Meal allowance (40, 56): time worked in published shifts, joined into blocks of back-to-back shifts
    -- (next start at most 15 min after the previous end). Each full meal_min_hours of a block = 1 meal.
    SELECT g.employee_id, sum(g.mins) AS mins FROM (
      SELECT s.employee_id, s.work_date, s.mins,
        sum(s.brk) OVER (PARTITION BY s.employee_id, s.work_date ORDER BY s.start_time) AS grp
      FROM (
        SELECT z.employee_id, z.work_date, z.t0 AS start_time, extract(epoch FROM z.t1 - z.t0) / 60.0 AS mins,
          CASE WHEN z.t0 <= lag(z.t1) OVER w + interval '15 minutes' THEN 0 ELSE 1 END AS brk
        FROM (
          -- 56: real Vào/Ra inside the shift; up to 10 minutes late or early counts as the full shift.
          SELECT a.employee_id, a.work_date,
            CASE WHEN r.t_in <= g.s0 + interval '10 minutes' THEN g.s0 ELSE r.t_in END AS t0,
            CASE WHEN r.t_out >= g.s1 - interval '10 minutes' THEN g.s1 ELSE r.t_out END AS t1
          FROM public.schedule_assignments a JOIN public.schedule_weeks wk ON wk.id=a.week_id AND wk.status='published' CROSS JOIN d
          CROSS JOIN LATERAL (SELECT private.v1_vn_ts(a.work_date, a.start_time) AS s0, private.v1_vn_ts(a.work_date, a.end_time) AS s1) g
          CROSS JOIN LATERAL (SELECT min(x.check_in_at) AS t_in, max(x.check_out_at) AS t_out FROM public.attendance_records x
            WHERE x.assignment_id=a.id AND x.check_in_at IS NOT NULL AND x.check_out_at IS NOT NULL) r
          WHERE a.store_id=_store AND a.work_date BETWEEN d.d0 AND d.d1 AND r.t_in IS NOT NULL) z
        WHERE z.t1 > z.t0
        WINDOW w AS (PARTITION BY z.employee_id, z.work_date ORDER BY z.t0)
      ) s
    ) g GROUP BY g.employee_id, g.work_date, g.grp
  ), meal AS (
    SELECT b.employee_id, sum(CASE WHEN (SELECT meal_min_hours FROM st) <= 0 THEN 1
      ELSE floor(b.mins / 60.0 / (SELECT meal_min_hours FROM st)) END)::int AS meals
    FROM blk b GROUP BY b.employee_id
  ),
  x AS (
    SELECT p.employee_id AS id, p.employee_name, c.*,
      coalesce(m.meals, 0) AS meals,
      coalesce((SELECT l.total FROM public.monthly_bonus_lines l JOIN public.monthly_bonus_sheets b ON b.id=l.sheet_id
        WHERE b.store_id=_store AND b.month=_month AND b.status='approved' AND l.employee_id=p.employee_id), 0) AS bonus,
      coalesce((SELECT sum(v.amount) FROM public.salary_advances v
        WHERE v.employee_id=p.employee_id AND v.store_id=_store AND v.month=_month AND v.status='approved'), 0) AS advance
    FROM private.v1_payroll_people(_store, _month) p CROSS JOIN d
    CROSS JOIN LATERAL private.v1_pay_calc(p.employee_id, _store, d.d0, d.d1) c
    LEFT JOIN meal m ON m.employee_id=p.employee_id
  )
  SELECT x.id, x.employee_name,
    CASE WHEN x.rate > 0 AND (x.salary > 0 OR x.base_earned > 0) THEN 'mixed' WHEN x.rate > 0 THEN 'hourly' WHEN x.salary > 0 OR x.base_earned > 0 THEN 'monthly' ELSE 'none' END,
    x.rate, x.salary, x.hours, x.ot_hours, x.base_earned + x.hour_pay, round(x.ot_base * (SELECT ot_multiplier FROM st)),
    x.meals, x.meals * (SELECT meal_allowance FROM st), x.bonus, x.advance, x.pay_note
  FROM x
$$;
CREATE FUNCTION private.v1_performance_visible(_employee uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
 SELECT EXISTS(SELECT 1 FROM public.employees e WHERE e.id=_employee AND private.v1_store_active(e.store_id) AND (private.has_store_role(e.store_id,ARRAY['partner','manager']::public.app_role[]) OR e.user_id=auth.uid()))
$$;
CREATE FUNCTION private.v1_person_label(_user uuid) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT CASE WHEN _user IS NULL THEN NULL ELSE coalesce(
    (SELECT e.full_name FROM public.employees e WHERE e.user_id=_user ORDER BY e.created_at LIMIT 1),
    CASE WHEN EXISTS (SELECT 1 FROM public.user_roles WHERE user_id=_user AND role='owner') THEN 'Chủ thương hiệu' END,
    'Tài khoản không còn hồ sơ') END $$;
CREATE FUNCTION private.v1_phone_email(_phone text) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$
  SELECT _phone || '@sdt.brewsip.invalid'
$$;
CREATE FUNCTION private.v1_position_at(_employee uuid, _store uuid) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT coalesce((SELECT l.position FROM public.employee_store_links l JOIN public.employees e ON e.id=l.employee_id
      WHERE l.employee_id=_employee AND l.store_id=_store AND e.store_id<>_store),
    (SELECT e.position FROM public.employees e WHERE e.id=_employee)) $$;
CREATE TABLE public.kiosk_devices (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    name text NOT NULL,
    token_hash text NOT NULL,
    code_key bytea NOT NULL,
    created_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    revoked_by uuid,
    revoked_at timestamp with time zone,
    last_seen_at timestamp with time zone,
    bound_hash text,
    bound_at timestamp with time zone,
    CONSTRAINT kiosk_devices_bound_hash_check CHECK (((bound_hash IS NULL) OR (bound_hash ~ '^[0-9a-f]{64}$'::text))),
    CONSTRAINT kiosk_devices_name_check CHECK (((length(btrim(name)) >= 1) AND (length(btrim(name)) <= 60)))
);
CREATE FUNCTION private.v1_qr_check(_code text) RETURNS public.kiosk_devices
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE p text[]; k public.kiosk_devices; w bigint; now_w bigint := private.v1_qr_window(now());
BEGIN
  p := string_to_array(coalesce(_code,''), '.');
  IF cardinality(p) NOT IN (3, 4) OR p[1] !~ '^[0-9a-f-]{36}$' OR p[2] !~ '^\d{1,12}$' OR p[3] !~ '^[0-9a-f]{16}$'
    OR coalesce(p[4], '0000000000000000') !~ '^[0-9a-f]{16}$' THEN
    RAISE EXCEPTION 'Mã QR không đúng. Quét lại mã ở quầy.';
  END IF;
  SELECT * INTO k FROM public.kiosk_devices WHERE id = p[1]::uuid;
  IF NOT FOUND OR k.revoked_at IS NOT NULL THEN RAISE EXCEPTION 'Mã QR này không còn dùng được. Báo Quản lý.'; END IF;
  w := p[2]::bigint;
  IF private.v1_qr_sig(k.code_key, k.id, w) <> p[3]
    OR (cardinality(p) = 4 AND private.v1_qr_sig(k.code_key, k.id, -w) <> p[4]) THEN
    RAISE EXCEPTION 'Mã QR không đúng. Quét lại mã ở quầy.';
  END IF;
  IF cardinality(p) = 4 THEN
    IF w > now_w OR w < now_w - 20 THEN RAISE EXCEPTION 'Đã quá 10 phút từ lúc quét. Quét lại mã mới ở quầy.'; END IF;
  ELSIF w > now_w OR w < now_w - private.v1_qr_max_age_windows() THEN
    RAISE EXCEPTION 'Mã QR đã hết hạn (mỗi mã chỉ dùng được 1 phút). Quét lại mã đang hiện ở quầy.';
  END IF;
  RETURN k;
END $_$;
CREATE FUNCTION private.v1_qr_max_age_windows() RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT 1 $$;
CREATE FUNCTION private.v1_qr_sig(_key bytea, _device uuid, _w bigint) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$
  SELECT left(encode(extensions.hmac(convert_to(_device::text || ':' || _w::text, 'UTF8'), _key, 'sha256'), 'hex'), 16)
$$;
CREATE FUNCTION private.v1_qr_time(_code text) RETURNS timestamp with time zone
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$
  SELECT CASE WHEN w >= private.v1_qr_window(now()) - 2 THEN now() ELSE to_timestamp(w * 30) END
  FROM (SELECT split_part(_code, '.', 2)::bigint AS w) x
$$;
CREATE FUNCTION private.v1_qr_window(_at timestamp with time zone) RETURNS bigint
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$
  SELECT floor(extract(epoch FROM _at) / 30)::bigint
$$;
CREATE FUNCTION private.v1_raise_can_propose(_store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.v1_store_active(_store) AND private.has_store_role(_store, ARRAY['manager','partner']::public.app_role[])
$$;
CREATE FUNCTION private.v1_raise_can_propose_for(_employee uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_owner() OR EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee
    AND e.user_id IS DISTINCT FROM auth.uid()
    AND private.v1_raise_can_propose(e.store_id))
$$;
CREATE FUNCTION private.v1_raise_facts(_employee uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT jsonb_build_object(
    'start_date', e.start_date,
    'months_worked', CASE WHEN e.start_date IS NULL THEN NULL ELSE (extract(year FROM age(private.v1_now_vn()::date, e.start_date))*12 + extract(month FROM age(private.v1_now_vn()::date, e.start_date)))::int END,
    'last_raise_date', private.v1_last_raise(e.id),
    'training_assigned', (m->>'training_assigned')::int,
    'training_completed', (m->>'training_completed')::int,
    'checklist_contributions_90d', (m->>'checklist_completed_contributions')::int,
    'latest_review', (SELECT jsonb_build_object('month', p.month, 'note', left(p.note, 500)) FROM public.performance_reviews p WHERE p.employee_id=e.id ORDER BY p.month DESC, p.revision DESC LIMIT 1))
  FROM public.employees e, LATERAL private.v1_employee_metrics(e.id, private.v1_now_vn()::date-90, private.v1_now_vn()::date) m
  WHERE e.id=_employee
$$;
CREATE FUNCTION private.v1_raise_guard() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
DECLARE dec text[] := ARRAY['status','decided_by','decided_at','decision_note','effective_date','decided_role'];
        body text[] := ARRAY['proposed_base_salary','proposed_hourly_rate','reason','facts','current_base_salary','current_hourly_rate'];
BEGIN
  IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Lịch sử xét tăng lương không được xóa'; END IF;
  IF OLD.status NOT IN ('pending','changes_requested') THEN RAISE EXCEPTION 'Đề xuất đã đóng, không sửa được'; END IF;
  IF OLD.status='changes_requested' AND NEW.status='pending' THEN
    IF (to_jsonb(NEW) - dec - body) IS DISTINCT FROM (to_jsonb(OLD) - dec - body) THEN
      RAISE EXCEPTION 'Chỉ được sửa mức lương và lý do khi gửi lại';
    END IF;
  ELSIF (to_jsonb(NEW) - dec) IS DISTINCT FROM (to_jsonb(OLD) - dec) THEN
    RAISE EXCEPTION 'Nội dung đề xuất không được sửa';
  END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.v1_raise_level(_months jsonb, _since date, _full_time boolean, _cfg jsonb) RETURNS jsonb
    LANGUAGE plpgsql IMMUTABLE
    SET search_path TO ''
    AS $$
DECLARE l jsonb; n int; scored int; fresh int; av numeric; lo numeric; hrs numeric; vio int; miss text[];
  need_h numeric := (_cfg->>CASE WHEN _full_time THEN 'full_time_hours' ELSE 'part_time_hours' END)::numeric;
BEGIN
  FOR l IN SELECT x FROM jsonb_array_elements(_cfg->'levels') WITH ORDINALITY AS t(x, o) ORDER BY o LOOP
    n := (l->>'months')::int;
    SELECT count(*) FILTER (WHERE q.ok), count(*) FILTER (WHERE q.ok AND q.kpi IS NOT NULL),
      avg(q.kpi) FILTER (WHERE q.ok), min(q.kpi) FILTER (WHERE q.ok),
      avg(q.hours) FILTER (WHERE q.ok), coalesce(sum(q.vio) FILTER (WHERE q.ok), 0)
    INTO fresh, scored, av, lo, hrs, vio
    FROM (SELECT (x->>'kpi')::numeric AS kpi, (x->>'hours')::numeric AS hours, (x->>'violations')::int AS vio,
            _since IS NULL OR to_date(x->>'month' || '-01', 'YYYY-MM-DD') >= _since AS ok
          FROM jsonb_array_elements(_months) WITH ORDINALITY AS t(x, o)
          WHERE (x->>'done')::boolean ORDER BY o LIMIT n) q;
    miss := '{}';
    IF scored < n THEN miss := miss || format('Cần %s tháng liền có điểm, mới có %s', n, scored); END IF;
    IF scored > 0 AND av < (l->>'avg_min')::numeric THEN
      miss := miss || format('Điểm trung bình %s, cần từ %s', trim_scale(round(av, 1)), l->>'avg_min'); END IF;
    IF scored > 0 AND lo < (l->>'month_min')::numeric THEN
      miss := miss || format('Có tháng chỉ %s điểm, cần từ %s', trim_scale(round(lo, 1)), l->>'month_min'); END IF;
    IF fresh > 0 AND hrs < need_h THEN
      miss := miss || format('Trung bình %s giờ/tháng, cần từ %s', trim_scale(round(hrs, 1)), trim_scale(need_h)); END IF;
    IF l->>'max_violations' IS NOT NULL AND vio > (l->>'max_violations')::int THEN
      miss := miss || format('Có %s vi phạm, chỉ cho phép %s', vio, l->>'max_violations'); END IF;
    IF cardinality(miss) = 0 THEN
      RETURN jsonb_build_object('level', l->>'key', 'months_used', n, 'hourly_add', l->'hourly_add', 'base_pct', l->'base_pct', 'missing', '[]'::jsonb);
    END IF;
  END LOOP;
  RETURN jsonb_build_object('level', 'none', 'missing', to_jsonb(miss));
END $$;
CREATE FUNCTION private.v1_raise_months(_store uuid, _employee uuid) RETURNS TABLE(employee_id uuid, months jsonb)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  WITH m AS MATERIALIZED (
    SELECT g.n, d.d0, (d.d0 + interval '1 month')::date AS d1, to_char(d.d0, 'YYYY-MM') AS month
    FROM generate_series(0, 6) AS g(n)
    CROSS JOIN LATERAL (SELECT (date_trunc('month', private.v1_now_vn())::date - make_interval(months => g.n))::date AS d0) d
  ), ppl AS (
    SELECT e.id FROM public.employees e
    WHERE e.store_id=_store AND e.status='active' AND (_employee IS NULL OR e.id=_employee)
  ), score AS MATERIALIZED (
    SELECT m.month, (p->>'employee_id')::uuid AS eid, (p->>'kpi_score')::numeric AS kpi
    FROM m CROSS JOIN LATERAL jsonb_array_elements(CASE
      -- 56: an approved bonus sheet is final, so use its lines instead of computing the month again.
      WHEN EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=_store AND b.month=m.month AND b.status='approved')
      THEN coalesce((SELECT jsonb_agg(l.detail) FROM public.monthly_bonus_lines l JOIN public.monthly_bonus_sheets b ON b.id=l.sheet_id
        WHERE b.store_id=_store AND b.month=m.month AND b.status='approved' AND (_employee IS NULL OR l.employee_id=_employee)), '[]'::jsonb)
      WHEN EXISTS (SELECT 1 FROM public.checklist_shift_runs r WHERE r.store_id=_store AND r.run_date >= m.d0 AND r.run_date < m.d1)
      THEN private.v1_kpi_people(_store, m.month, _employee) ELSE '[]'::jsonb END) p
    WHERE (p->>'weight_assigned')::numeric > 0
  ), ts AS (
    SELECT t.employee_id AS eid, t.store_id, t.month, t.hours FROM public.monthly_timesheets t
    WHERE t.employee_id IN (SELECT ppl.id FROM ppl) AND t.month IN (SELECT m.month FROM m)
  ), qr AS (
    SELECT r.employee_id AS eid, r.store_id, to_char(r.work_date, 'YYYY-MM') AS month,
      sum(private.v1_att_minutes(r)) / 60.0 AS hours
    FROM public.attendance_records r
    WHERE r.employee_id IN (SELECT ppl.id FROM ppl) AND r.check_in_at IS NOT NULL
      AND r.work_date >= (SELECT min(m.d0) FROM m)
    GROUP BY 1, 2, 3
  ), hrs AS (
    -- Saved "Nhập giờ làm" wins over QR for that store and month, as in Bảng lương.
    SELECT z.eid, z.month, sum(z.hours) AS hours FROM (
      SELECT ts.eid, ts.month, ts.hours FROM ts
      UNION ALL
      SELECT qr.eid, qr.month, qr.hours FROM qr
      WHERE NOT EXISTS (SELECT 1 FROM ts WHERE ts.eid=qr.eid AND ts.store_id=qr.store_id AND ts.month=qr.month)) z
    GROUP BY 1, 2
  )
  SELECT ppl.id, jsonb_agg(jsonb_build_object('month', m.month, 'done', m.n > 0, 'kpi', s.kpi,
      'hours', round(coalesce(h.hours, 0), 1),
      'violations', (SELECT count(*) FROM public.violation_records v WHERE v.employee_id=ppl.id AND v.status='approved'
                       AND v.incident_date >= m.d0 AND v.incident_date < m.d1)) ORDER BY m.n)
  FROM ppl CROSS JOIN m
  LEFT JOIN score s ON s.eid=ppl.id AND s.month=m.month
  LEFT JOIN hrs h ON h.eid=ppl.id AND h.month=m.month
  GROUP BY ppl.id
$$;
CREATE FUNCTION private.v1_raise_snapshot(_employee uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.v1_raise_facts(e.id) || jsonb_build_object('suggestion', private.v1_raise_suggest(e.id,
    (SELECT x.months FROM private.v1_raise_months(e.store_id, e.id) x)))
  FROM public.employees e WHERE e.id=_employee
$$;
CREATE FUNCTION private.v1_raise_suggest(_employee uuid, _months jsonb) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT jsonb_build_object('months', _months, 'last_raise', lr.d, 'since', greatest(e.start_date, lr.d),
      'pay_kind', CASE WHEN c.hourly_rate > 0 THEN 'hourly' WHEN c.base_salary > 0 THEN 'monthly' ELSE 'none' END)
    || CASE WHEN private.v1_employee_rank(e.id) >= 30
         THEN jsonb_build_object('level', 'none', 'missing', jsonb_build_array('Quản lý trở lên không chấm điểm KPI'))
         ELSE private.v1_raise_level(_months, greatest(e.start_date, lr.d), e.employment_type='full_time',
                (SELECT to_jsonb(s) FROM public.raise_settings s)) END
  FROM public.employees e LEFT JOIN public.employee_compensation c ON c.employee_id=e.id
  CROSS JOIN LATERAL (SELECT private.v1_last_raise(e.id) AS d) lr
  WHERE e.id=_employee
$$;
CREATE FUNCTION private.v1_record_event() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
 IF TG_OP='INSERT' THEN INSERT INTO public.violation_record_events(violation_record_id,store_id,actor_id,event_type,to_status,new_snapshot) VALUES(NEW.id,NEW.store_id,auth.uid(),'reported',NEW.status::text,to_jsonb(NEW));
 ELSIF NEW.status IS DISTINCT FROM OLD.status OR NEW.employee_explanation IS DISTINCT FROM OLD.employee_explanation THEN
 INSERT INTO public.violation_record_events(violation_record_id,store_id,actor_id,event_type,from_status,to_status,explanation,reason,old_snapshot,new_snapshot) VALUES(NEW.id,NEW.store_id,auth.uid(),CASE WHEN NEW.status<>OLD.status THEN 'status' ELSE 'explanation' END,OLD.status::text,NEW.status::text,NEW.employee_explanation,NEW.decision_reason,to_jsonb(OLD),to_jsonb(NEW)); END IF;
 RETURN NEW;
END $$;
CREATE FUNCTION private.v1_reg_covers(_emp uuid, _date date, _start time without time zone, _end time without time zone) RETURNS boolean
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE reach time := _start; r record;
BEGIN
  FOR r IN SELECT t.start_time, t.end_time FROM public.shift_registrations g
           JOIN public.shift_types t ON t.id = g.shift_type_id
           WHERE g.employee_id = _emp AND g.work_date = _date ORDER BY t.start_time LOOP
    EXIT WHEN r.start_time > reach;
    IF r.end_time > reach THEN reach := r.end_time; END IF;
    IF reach >= _end THEN RETURN true; END IF;
  END LOOP;
  RETURN reach >= _end;
END $$;
CREATE FUNCTION private.v1_reg_deadline(_week date) RETURNS timestamp with time zone
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$
  SELECT ((_week - 2)::timestamp AT TIME ZONE 'Asia/Ho_Chi_Minh') - interval '1 second'
$$;
CREATE FUNCTION private.v1_req_busy(_assignment uuid) RETURNS boolean
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$
  SELECT EXISTS (SELECT 1 FROM public.shift_requests x WHERE x.status IN ('waiting_cover','pending')
    AND (x.assignment_id=_assignment OR x.cover_assignment_id=_assignment))
$$;
CREATE TABLE public.schedule_assignments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    week_id uuid NOT NULL,
    store_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    work_date date NOT NULL,
    shift_type_id uuid NOT NULL,
    shift_name text NOT NULL,
    start_time time without time zone NOT NULL,
    end_time time without time zone NOT NULL,
    assigned_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    extra boolean DEFAULT false NOT NULL,
    seen_at timestamp with time zone,
    leave_reason text,
    leave_by uuid,
    leave_at timestamp with time zone,
    CONSTRAINT schedule_assignments_check CHECK ((end_time > start_time)),
    CONSTRAINT schedule_assignments_leave_reason_check CHECK (((leave_reason IS NULL) OR ((length(btrim(leave_reason)) >= 1) AND (length(btrim(leave_reason)) <= 500))))
);
CREATE FUNCTION private.v1_req_check(a public.schedule_assignments, _who text) RETURNS void
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.schedule_weeks w WHERE w.id=a.week_id AND w.status='published') THEN
    RAISE EXCEPTION 'Lịch tuần có % chưa công bố', _who;
  END IF;
  IF now() >= private.v1_vn_ts(a.work_date, a.start_time) - private.v1_req_lead() THEN
    RAISE EXCEPTION '% bắt đầu chưa tới 2 tiếng nữa (hoặc đã qua), không gửi yêu cầu được. Báo trực tiếp Quản lý.', _who;
  END IF;
  IF a.leave_reason IS NOT NULL THEN RAISE EXCEPTION '% đã được ghi nghỉ có phép', _who; END IF;
  IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id) THEN RAISE EXCEPTION '% đã có chấm công', _who; END IF;
  IF private.v1_req_busy(a.id) THEN RAISE EXCEPTION '% đang có yêu cầu khác chờ xử lý', _who; END IF;
END $$;
CREATE FUNCTION private.v1_req_free(_employee uuid, _date date, _start time without time zone, _end time without time zone, _skip uuid) RETURNS boolean
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$
  SELECT NOT EXISTS (SELECT 1 FROM public.schedule_assignments x
    WHERE x.employee_id=_employee AND x.work_date=_date AND x.id IS DISTINCT FROM _skip
      AND x.start_time < _end AND _start < x.end_time)
$$;
CREATE TABLE public.shift_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    assignment_id uuid,
    work_date date NOT NULL,
    shift_name text NOT NULL,
    start_time time without time zone NOT NULL,
    end_time time without time zone NOT NULL,
    kind text NOT NULL,
    requester_id uuid NOT NULL,
    cover_id uuid,
    cover_assignment_id uuid,
    cover_date date,
    cover_shift_name text,
    cover_start time without time zone,
    cover_end time without time zone,
    reason text NOT NULL,
    status text NOT NULL,
    cover_answered_at timestamp with time zone,
    decided_by uuid,
    decided_at timestamp with time zone,
    decision_note text,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT shift_requests_check CHECK (((kind = 'leave'::text) = (cover_id IS NULL))),
    CONSTRAINT shift_requests_check1 CHECK (((kind = 'swap'::text) = (cover_date IS NOT NULL))),
    CONSTRAINT shift_requests_check2 CHECK (((cover_id IS NULL) OR (cover_id <> requester_id))),
    CONSTRAINT shift_requests_decision_note_check CHECK (((decision_note IS NULL) OR (length(decision_note) <= 500))),
    CONSTRAINT shift_requests_kind_check CHECK ((kind = ANY (ARRAY['leave'::text, 'cover'::text, 'swap'::text]))),
    CONSTRAINT shift_requests_reason_check CHECK (((length(btrim(reason)) >= 1) AND (length(btrim(reason)) <= 500))),
    CONSTRAINT shift_requests_status_check CHECK ((status = ANY (ARRAY['waiting_cover'::text, 'pending'::text, 'approved'::text, 'rejected'::text, 'declined'::text, 'cancelled'::text])))
);
CREATE FUNCTION private.v1_req_json(q public.shift_requests) RETURNS jsonb
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$
  SELECT jsonb_build_object('id', q.id, 'store_id', q.store_id, 'assignment_id', q.assignment_id, 'kind', q.kind,
    'date', q.work_date, 'shift_name', q.shift_name, 'start', to_char(q.start_time,'HH24:MI'), 'end', to_char(q.end_time,'HH24:MI'),
    'requester_id', q.requester_id, 'requester_name', (SELECT full_name FROM public.employees WHERE id=q.requester_id),
    'cover_id', q.cover_id, 'cover_name', (SELECT full_name FROM public.employees WHERE id=q.cover_id),
    'cover_date', q.cover_date, 'cover_shift_name', q.cover_shift_name,
    'cover_start', to_char(q.cover_start,'HH24:MI'), 'cover_end', to_char(q.cover_end,'HH24:MI'),
    'reason', q.reason, 'status', q.status, 'cover_answered_at', q.cover_answered_at,
    'decided_by_name', CASE WHEN q.decided_by IS NULL THEN NULL ELSE private.v1_person_label(q.decided_by) END,
    'decided_at', q.decided_at, 'decision_note', q.decision_note, 'created_at', q.created_at)
$$;
CREATE FUNCTION private.v1_req_lead() RETURNS interval
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT interval '2 hours' $$;
CREATE FUNCTION private.v1_require_active_store() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
BEGIN
  IF (TG_OP='INSERT' OR NEW.store_id IS DISTINCT FROM OLD.store_id)
     AND NOT EXISTS (SELECT 1 FROM public.stores WHERE id=NEW.store_id AND is_active) THEN
    RAISE EXCEPTION 'Store is inactive; new assignments are not allowed' USING ERRCODE='P0001';
  END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.v1_require_no_pending(_store uuid, _month text) RETURNS void
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE n int; who text;
BEGIN
  SELECT count(*), string_agg(DISTINCT e.full_name || ' ' || to_char(r.work_date, 'DD/MM'), ', ') INTO n, who
  FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id
  WHERE r.store_id=_store AND to_char(r.work_date, 'YYYY-MM')=_month AND private.v1_att_pending(r);
  IF n > 0 THEN
    RAISE EXCEPTION 'Còn % lượt chấm công chưa được duyệt nên chưa gửi được bảng này: %. Vào Lịch làm → Chấm công để duyệt.', n, left(who, 400);
  END IF;
END $$;
CREATE FUNCTION private.v1_require_open(_store uuid, _date date) RETURNS void
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF private.v1_month_locked(_store, _date) THEN
    RAISE EXCEPTION 'Bảng thưởng hoặc bảng lương tháng % đã gửi duyệt hoặc đã chốt. Mở lại bảng đó trước khi sửa.', to_char(_date, 'MM/YYYY');
  END IF;
END $$;
CREATE FUNCTION private.v1_require_owner() RETURNS void
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() OR NOT private.is_owner() THEN
    RAISE EXCEPTION 'Only an active Owner may perform this action' USING ERRCODE='42501';
  END IF;
END $$;
CREATE FUNCTION private.v1_role_exact(_store uuid, _roles public.app_role[]) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.is_active_user() AND EXISTS (SELECT 1 FROM public.user_store_access
    WHERE user_id=auth.uid() AND store_id=_store AND role = ANY(_roles))
$$;
CREATE FUNCTION private.v1_role_rank(_r text) RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$
  SELECT CASE _r WHEN 'owner' THEN 60 WHEN 'operating_partner' THEN 50 WHEN 'partner' THEN 40
    WHEN 'manager' THEN 30 WHEN 'shift_leader' THEN 20 WHEN 'staff' THEN 10 ELSE 0 END $$;
CREATE FUNCTION private.v1_rule_event() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Verified active actor required'; END IF;
 IF NOT (private.is_owner() OR (NEW.store_id IS NOT NULL AND private.v1_store_active(NEW.store_id) AND private.has_store_role(NEW.store_id,ARRAY['manager']::public.app_role[]))) THEN RAISE EXCEPTION 'Rule management denied'; END IF;
 IF TG_OP='UPDATE' AND NEW.store_id IS DISTINCT FROM OLD.store_id THEN RAISE EXCEPTION 'Rule scope is immutable'; END IF;
 IF TG_OP='UPDATE' AND NOT EXISTS(SELECT 1 FROM public.violation_rule_versions WHERE rule_id=OLD.id) THEN
  INSERT INTO public.violation_rule_versions(rule_id,store_id,actor_id,snapshot) VALUES(OLD.id,OLD.store_id,auth.uid(),to_jsonb(OLD));
 END IF;
 INSERT INTO public.violation_rule_versions(rule_id,store_id,actor_id,snapshot) VALUES(NEW.id,NEW.store_id,auth.uid(),to_jsonb(NEW)); RETURN NEW;
END $$;
CREATE FUNCTION private.v1_run_editable(_run uuid) RETURNS uuid
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE r public.checklist_shift_runs%ROWTYPE;
BEGIN
  SELECT * INTO r FROM public.checklist_shift_runs WHERE id=_run;
  IF NOT FOUND OR NOT private.v1_store_active(r.store_id) OR NOT private.has_store_role(r.store_id, ARRAY['manager','shift_leader']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Trưởng ca trở lên được ghi người làm ca, doanh thu ca và xác nhận kết quả' USING ERRCODE='42501';
  END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=r.store_id AND b.month=to_char(r.run_date,'YYYY-MM') AND b.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
  END IF;
  RETURN r.store_id;
END $$;
CREATE FUNCTION private.v1_sched_admin(_store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[])
$$;
CREATE FUNCTION private.v1_set_login_locked(_user uuid, _locked boolean) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF _user IS NULL OR NOT EXISTS (SELECT 1 FROM auth.users WHERE id=_user) THEN RETURN false; END IF;
  UPDATE auth.users SET banned_until = CASE WHEN _locked THEN now() + interval '100 years' ELSE NULL END,
    updated_at = now() WHERE id=_user;
  IF _locked THEN
    DELETE FROM auth.refresh_tokens WHERE user_id=_user::text;
    DELETE FROM auth.sessions WHERE user_id=_user;
  END IF;
  RETURN true;
END $$;
CREATE FUNCTION private.v1_snapshot_content() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE r public.app_role;
BEGIN
 IF TG_TABLE_NAME='training_materials' THEN
  IF TG_OP='INSERT' OR NEW.revision IS DISTINCT FROM OLD.revision THEN
   INSERT INTO public.training_material_versions(material_id,store_id,revision,snapshot,created_by) VALUES(NEW.id,NEW.store_id,NEW.revision,to_jsonb(NEW),auth.uid());
  END IF;
  UPDATE public.training_assignments SET is_active=false,updated_at=now() WHERE material_id=NEW.id;
  FOREACH r IN ARRAY NEW.target_roles LOOP
   INSERT INTO public.training_assignments(material_id,store_id,role,is_active,sort_order,created_by) VALUES(NEW.id,NEW.store_id,r,NEW.status='published',NEW.sort_order,auth.uid()) ON CONFLICT(material_id,role) DO UPDATE SET is_active=EXCLUDED.is_active,sort_order=EXCLUDED.sort_order,updated_at=now();
  END LOOP;
 ELSE
  IF TG_OP='INSERT' OR NEW.version IS DISTINCT FROM OLD.version THEN
   INSERT INTO public.checklist_template_versions(template_id,store_id,version,snapshot,created_by) VALUES(NEW.id,NEW.store_id,NEW.version,to_jsonb(NEW),auth.uid());
  END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE FUNCTION private.v1_split_fund(_fund numeric, _rows jsonb) RETURNS jsonb
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$
  WITH r AS (
    SELECT x->>'id' AS id, greatest(0, coalesce((x->>'hours')::numeric, 0)) AS hours,
           least(1, greatest(0, coalesce((x->>'coef')::numeric, 0))) AS coef,
           coalesce((x->>'eligible')::boolean, false) AS eligible
    FROM jsonb_array_elements(coalesce(_rows, '[]'::jsonb)) x),
  t AS (SELECT sum(hours) AS total FROM r),
  e AS (SELECT r.id, CASE WHEN t.total > 0 AND r.eligible AND r.hours > 0 AND _fund > 0
                     THEN _fund * r.hours * r.coef / t.total ELSE 0 END AS exact FROM r, t),
  a AS (SELECT id, exact, round(exact) AS amt FROM e),
  s AS (SELECT sum(exact) AS ex, sum(amt) AS rd FROM a),
  c AS (SELECT CASE WHEN abs(ex - _fund) < 0.000001 THEN _fund ELSE least(_fund, rd) END AS cap, rd FROM s),
  d AS (SELECT (rd - cap)::int AS diff FROM c),
  o AS (SELECT a.*, row_number() OVER (ORDER BY CASE WHEN d.diff > 0 THEN a.amt - a.exact ELSE a.exact - a.amt END DESC, a.id) AS rk, d.diff
        FROM a, d WHERE a.exact > 0)
  SELECT coalesce(jsonb_object_agg(a.id, a.amt - CASE WHEN o.rk IS NOT NULL AND o.rk <= abs(o.diff) THEN sign(o.diff) ELSE 0 END), '{}'::jsonb)
  FROM a LEFT JOIN o ON o.id = a.id
$$;
CREATE FUNCTION private.v1_status_guard() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF NEW.status IS NOT DISTINCT FROM OLD.status OR auth.uid() IS NULL THEN RETURN NEW; END IF;
  IF OLD.status='resigned' AND coalesce(current_setting('brewsip.rehire', true), '') <> NEW.id::text THEN
    RAISE EXCEPTION 'Nhân viên đã nghỉ việc. Muốn cho quay lại làm, bấm "Cho quay lại làm" trong hồ sơ (chỉ Owner hoặc Partner).';
  END IF;
  IF NOT private.is_owner() AND NEW.user_id IS DISTINCT FROM auth.uid() AND private.v1_user_top_rank(NEW.user_id) >= private.v1_my_rank(NEW.store_id) THEN RAISE EXCEPTION 'Chỉ đổi trạng thái được người có cấp thấp hơn bạn' USING ERRCODE='42501'; END IF;
  IF NEW.status='resigned' THEN
    IF NEW.user_id = auth.uid() THEN RAISE EXCEPTION 'Không thể tự chuyển mình sang nghỉ việc'; END IF;
    IF NEW.user_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.user_roles WHERE user_id=NEW.user_id AND role='owner') THEN
      RAISE EXCEPTION 'Không thể chuyển tài khoản Owner sang nghỉ việc';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.v1_status_sync() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF NEW.status='resigned' AND OLD.status<>'resigned' THEN
    INSERT INTO public.employee_status_events(employee_id, action, effective_date, login_locked, created_by)
    VALUES (NEW.id, 'resigned', private.v1_now_vn()::date, private.v1_set_login_locked(NEW.user_id, true), auth.uid());
  ELSIF OLD.status='resigned' AND NEW.status<>'resigned' THEN
    PERFORM private.v1_set_login_locked(NEW.user_id, false);
  END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.v1_store_active(_store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
 SELECT private.is_active_user() AND EXISTS(SELECT 1 FROM public.stores WHERE id=_store AND is_active)
$$;
CREATE FUNCTION private.v1_store_pay(_employee uuid, _store uuid) RETURNS TABLE(hourly_rate numeric, base_salary numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT c.hourly_rate, c.base_salary FROM public.employee_compensation c JOIN public.employees e ON e.id=c.employee_id
  WHERE c.employee_id=_employee AND e.store_id=_store
  UNION ALL
  SELECT l.hourly_rate, l.base_salary FROM public.employee_store_links l JOIN public.employees e ON e.id=l.employee_id
  WHERE l.employee_id=_employee AND l.store_id=_store AND e.store_id<>_store $$;
CREATE FUNCTION private.v1_store_readable(_store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
 SELECT private.is_active_user() AND EXISTS(SELECT 1 FROM public.stores WHERE id=_store)
$$;
CREATE FUNCTION private.v1_temp_password() RETURNS text
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
DECLARE a text := 'abcdefghjkmnpqrstuvwxyz23456789'; b bytea := extensions.gen_random_bytes(8); r text := ''; i int;
BEGIN
  FOR i IN 0..7 LOOP r := r || substr(a, 1 + (get_byte(b, i) % length(a)), 1); END LOOP;
  RETURN r;
END $$;
CREATE FUNCTION private.v1_training_review() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE changed boolean; author boolean;
BEGIN
  IF auth.uid() IS NULL THEN RETURN NEW; END IF;
  changed := TG_OP='INSERT' OR (to_jsonb(NEW)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at'-'review_note'-'reviewed_by'-'reviewed_at')
    IS DISTINCT FROM (to_jsonb(OLD)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at'-'review_note'-'reviewed_by'-'reviewed_at');
  author := TG_OP='INSERT' OR auth.uid() = OLD.submitted_by OR auth.uid() = OLD.created_by;
  IF NEW.status IN ('rejected','changes_requested') AND (TG_OP='INSERT' OR OLD.status IS DISTINCT FROM NEW.status) THEN
    IF TG_OP='INSERT' OR OLD.status<>'review' THEN RAISE EXCEPTION 'Chỉ tài liệu đang chờ duyệt mới được từ chối hoặc yêu cầu chỉnh sửa'; END IF;
    IF NOT private.v1_can_approve(NEW.store_id) THEN RAISE EXCEPTION 'Cần Owner hoặc người được ủy quyền'; END IF;
    IF author AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt tài liệu do chính mình soạn.'; END IF;
    IF changed THEN RAISE EXCEPTION 'Người duyệt không sửa nội dung khi trả lại'; END IF;
    IF length(btrim(coalesce(NEW.review_note,''))) = 0 THEN RAISE EXCEPTION 'Cần lý do khi từ chối hoặc yêu cầu chỉnh sửa'; END IF;
    NEW.reviewed_by := auth.uid(); NEW.reviewed_at := now();
    NEW.submitted_by := OLD.submitted_by; NEW.approved_by := NULL; NEW.approved_at := NULL;
    RETURN NEW;
  END IF;
  IF TG_OP='UPDATE' THEN
    NEW.review_note := OLD.review_note; NEW.reviewed_by := OLD.reviewed_by; NEW.reviewed_at := OLD.reviewed_at;
  ELSE
    NEW.review_note := NULL; NEW.reviewed_by := NULL; NEW.reviewed_at := NULL;
  END IF;
  IF NEW.status='published' AND (changed OR OLD.status<>'published') THEN
    IF NOT private.v1_can_approve(NEW.store_id) THEN
      RAISE EXCEPTION 'Tài liệu cần Owner hoặc người được ủy quyền duyệt. Hãy chọn "Gửi duyệt".';
    END IF;
    IF NOT private.is_owner() AND (author OR changed) THEN
      RAISE EXCEPTION 'Không được tự duyệt tài liệu do chính mình soạn.';
    END IF;
    NEW.approved_by := auth.uid(); NEW.approved_at := now(); NEW.reviewed_by := auth.uid(); NEW.reviewed_at := now();
  ELSIF NEW.status='review' AND (changed OR TG_OP='INSERT' OR OLD.status<>'review') THEN
    NEW.submitted_by := auth.uid(); NEW.approved_by := NULL; NEW.approved_at := NULL;
  ELSIF TG_OP='UPDATE' THEN
    NEW.submitted_by := OLD.submitted_by; NEW.approved_by := OLD.approved_by; NEW.approved_at := OLD.approved_at;
  ELSE
    NEW.submitted_by := NULL; NEW.approved_by := NULL; NEW.approved_at := NULL;
  END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.v1_user_role_at(_user uuid, _store uuid) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT CASE WHEN _user IS NULL THEN NULL
    WHEN EXISTS (SELECT 1 FROM public.user_roles WHERE user_id=_user AND role='owner') THEN 'owner'
    ELSE (SELECT a.role::text FROM public.user_store_access a WHERE a.user_id=_user AND a.store_id=_store
          ORDER BY private.v1_role_rank(a.role::text) DESC LIMIT 1) END $$;
CREATE FUNCTION private.v1_user_top_rank(_user uuid) RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT CASE WHEN _user IS NULL THEN 10
    WHEN EXISTS (SELECT 1 FROM public.user_roles WHERE user_id=_user AND role='owner') THEN 60
    ELSE greatest(10, coalesce((SELECT max(private.v1_role_rank(a.role::text))
                                FROM public.user_store_access a WHERE a.user_id=_user), 10)) END
$$;
CREATE FUNCTION private.v1_viol_can_decide(_store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT private.v1_store_active(_store) AND (private.is_owner()
    OR private.v1_role_exact(_store, ARRAY['manager']::public.app_role[])
    OR private.v1_can_approve(_store))
$$;
CREATE FUNCTION private.v1_violation_file(_path text, _write boolean) RETURNS boolean
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE s uuid; rid uuid; v public.violation_records%ROWTYPE;
BEGIN
 IF _path !~ '^[a-f0-9-]{36}/violations/[a-f0-9-]{36}/[a-f0-9-]{36}\.(jpg|png|webp)$' THEN RETURN false; END IF;
 BEGIN s:=split_part(_path,'/',1)::uuid;rid:=split_part(_path,'/',3)::uuid; EXCEPTION WHEN invalid_text_representation THEN RETURN false; END;
 SELECT * INTO v FROM public.violation_records WHERE id=rid AND store_id=s;
 IF NOT FOUND OR NOT private.v1_violation_visible(rid) THEN RETURN false; END IF;
 IF _write THEN RETURN v.status='pending' AND (private.is_own_employee(v.employee_id) OR v.reported_by=auth.uid() OR private.has_store_role(s,ARRAY['manager']::public.app_role[])); END IF;
 RETURN EXISTS(SELECT 1 FROM public.violation_evidence e WHERE e.violation_record_id=rid AND e.path=_path);
END $_$;
CREATE FUNCTION private.v1_violation_visible(_id uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
 SELECT EXISTS(SELECT 1 FROM public.violation_records v WHERE v.id=_id AND private.v1_store_active(v.store_id) AND (private.has_store_role(v.store_id,ARRAY['partner','manager','shift_leader']::public.app_role[]) OR private.is_own_employee(v.employee_id)))
$$;
CREATE FUNCTION private.v1_vn_ts(_d date, _t time without time zone) RETURNS timestamp with time zone
    LANGUAGE plpgsql IMMUTABLE
    SET search_path TO ''
    AS $$
BEGIN
  RETURN (_d + _t) AT TIME ZONE 'Asia/Ho_Chi_Minh';
END $$;
CREATE FUNCTION private.v1_works_at(_employee uuid, _store uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee AND e.status='active' AND (e.store_id=_store
    OR EXISTS (SELECT 1 FROM public.employee_store_links l WHERE l.employee_id=e.id AND l.store_id=_store AND l.is_active))) $$;
CREATE FUNCTION public.brewsip_admin_accounts(_q text) RETURNS TABLE(user_id uuid, employee_id uuid, full_name text, email text, employee_store_id uuid, is_active boolean, owner boolean, roles jsonb, invitation jsonb)
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
    coalesce((SELECT jsonb_agg(jsonb_build_object('store_id',a.store_id,'role',a.role,'can_view_compensation',a.can_view_compensation,'can_approve',a.can_approve)) FROM public.user_store_access a WHERE a.user_id=x.uid), '[]'),
    (SELECT jsonb_build_object('id',i.id,'status',i.status,'sent_at',i.sent_at) FROM public.account_invitations i WHERE i.employee_id=x.eid ORDER BY i.created_at DESC LIMIT 1)
  FROM people x LEFT JOIN auth.users u ON u.id=x.uid LEFT JOIN public.profiles p ON p.id=x.uid
  WHERE _q='' OR x.name ILIKE '%'||_q||'%' OR u.email ILIKE '%'||_q||'%'
  ORDER BY x.name LIMIT 500;
END $$;
CREATE FUNCTION public.brewsip_admin_audit(_q text, _table text, _offset integer, _limit integer) RETURNS TABLE(id uuid, action text, table_name text, record_id uuid, actor_name text, created_at timestamp with time zone, reason text)
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN QUERY SELECT l.id, l.action, l.table_name, l.record_id,
    coalesce(e.full_name, p.full_name), l.created_at, l.reason
  FROM public.audit_logs l LEFT JOIN public.employees e ON e.user_id=l.actor_id LEFT JOIN public.profiles p ON p.id=l.actor_id
  WHERE (_table='' OR l.table_name=_table) AND (_q='' OR l.action ILIKE '%'||_q||'%' OR coalesce(e.full_name,p.full_name,'') ILIKE '%'||_q||'%')
  ORDER BY l.created_at DESC OFFSET greatest(_offset,0) LIMIT least(greatest(_limit,1),101);
END $$;
CREATE FUNCTION public.brewsip_admin_audit_changes(_id uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('field', k.key, 'old', left(l.old_data->>k.key, 300), 'new', left(l.new_data->>k.key, 300)) ORDER BY k.key), '[]'::jsonb)
    FROM public.audit_logs l CROSS JOIN LATERAL jsonb_object_keys(coalesce(l.old_data, '{}'::jsonb) || coalesce(l.new_data, '{}'::jsonb)) AS k(key)
    WHERE l.id=_id AND l.old_data->k.key IS DISTINCT FROM l.new_data->k.key
      AND k.key NOT IN ('id', 'created_at', 'updated_at', 'token_hash', 'bound_hash', 'code_key'));
END $$;
CREATE FUNCTION public.brewsip_admin_begin_invitation(_employee uuid, _email text, _role public.app_role) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
CREATE FUNCTION public.brewsip_admin_cancel_invitation(_id uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
CREATE FUNCTION public.brewsip_admin_contract() RETURNS integer
    LANGUAGE sql IMMUTABLE
    AS $$ SELECT 4 $$;
CREATE FUNCTION public.brewsip_admin_link_account(_employee uuid, _user uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id=_user) THEN RAISE EXCEPTION 'Tài khoản không tồn tại.' USING ERRCODE='P0001'; END IF;
  IF EXISTS (SELECT 1 FROM public.employees WHERE user_id=_user) THEN RAISE EXCEPTION 'Tài khoản đã liên kết với hồ sơ khác.' USING ERRCODE='P0001'; END IF;
  UPDATE public.employees SET user_id=_user WHERE id=_employee AND user_id IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Hồ sơ đã có tài khoản.' USING ERRCODE='P0001'; END IF;
  PERFORM private.v1_admin_audit('account_linked','employees',_employee,jsonb_build_object('user',_user),NULL);
END $$;
CREATE FUNCTION public.brewsip_admin_link_invitation(_id uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
CREATE FUNCTION public.brewsip_admin_mark_link_failed(_id uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.account_invitations SET status='link_failed' WHERE id=_id AND status IN ('pending','sent');
END $$;
CREATE FUNCTION public.brewsip_admin_open_invitation(_id uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE i public.account_invitations;
BEGIN
  PERFORM private.v1_require_owner();
  SELECT * INTO i FROM public.account_invitations WHERE id=_id AND status IN ('pending','sent','link_failed') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Lời mời đã đóng.' USING ERRCODE='P0001'; END IF;
  RETURN jsonb_build_object('id',i.id,'auth_user_id',i.auth_user_id,'email',i.email);
END $$;
CREATE FUNCTION public.brewsip_admin_record_invited_user(_id uuid, _user uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.account_invitations SET auth_user_id=_user, status='sent', sent_at=now()
   WHERE id=_id AND status IN ('pending','sent','link_failed') AND (auth_user_id IS NULL OR auth_user_id=_user);
  IF NOT FOUND THEN RAISE EXCEPTION 'Lời mời không khớp tài khoản đã ghi.' USING ERRCODE='P0001'; END IF;
END $$;
CREATE FUNCTION public.brewsip_admin_save_store(_id uuid, _code text, _name text, _address text, _active boolean, _expected_updated_at timestamp with time zone) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
CREATE FUNCTION public.brewsip_admin_set_active(_user uuid, _active boolean, _reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF _user=auth.uid() THEN RAISE EXCEPTION 'Không thể tự khóa tài khoản.' USING ERRCODE='P0001'; END IF;
  UPDATE public.profiles SET is_active=_active WHERE id=_user;
  IF NOT FOUND THEN RAISE EXCEPTION 'Tài khoản không tồn tại.' USING ERRCODE='P0001'; END IF;
  PERFORM private.v1_admin_audit(CASE WHEN _active THEN 'account_reactivated' ELSE 'account_locked' END,'profiles',_user,NULL,_reason);
END $$;
CREATE FUNCTION public.brewsip_admin_set_material_store(_material uuid, _store uuid, _applies boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF EXISTS (SELECT 1 FROM public.training_materials WHERE id=_material AND store_id=_store) THEN
    RAISE EXCEPTION 'Cửa hàng sở hữu tài liệu luôn được áp dụng.' USING ERRCODE='P0001';
  END IF;
  IF _applies THEN INSERT INTO public.training_material_stores(material_id, store_id) VALUES (_material,_store) ON CONFLICT DO NOTHING;
  ELSE DELETE FROM public.training_material_stores WHERE material_id=_material AND store_id=_store; END IF;
END $$;
CREATE FUNCTION public.brewsip_admin_set_owner(_user uuid, _grant boolean, _reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
CREATE FUNCTION public.brewsip_admin_set_store_access(_user uuid, _store uuid, _role public.app_role, _can_view_compensation boolean, _can_approve boolean, _reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF _user=auth.uid() THEN RAISE EXCEPTION 'Không thể tự thay đổi quyền.' USING ERRCODE='P0001'; END IF;
  IF _role='owner' THEN RAISE EXCEPTION 'Owner là vai trò toàn chuỗi.' USING ERRCODE='P0001'; END IF;
  IF _can_view_compensation AND _role NOT IN ('manager','operating_partner') THEN
    RAISE EXCEPTION 'Chỉ Quản lý hoặc Operating Partner được cấp quyền xem lương.' USING ERRCODE='P0001';
  END IF;
  IF _can_approve AND _role IS DISTINCT FROM 'operating_partner' THEN
    RAISE EXCEPTION 'Chỉ Operating Partner được ủy quyền phê duyệt.' USING ERRCODE='P0001';
  END IF;
  IF _role IS NULL THEN
    DELETE FROM public.user_store_access WHERE user_id=_user AND store_id=_store;
  ELSE
    INSERT INTO public.user_store_access(user_id, store_id, role, can_view_compensation, can_approve)
    VALUES (_user,_store,_role,coalesce(_can_view_compensation,false),coalesce(_can_approve,false))
    ON CONFLICT (user_id, store_id) DO UPDATE SET role=EXCLUDED.role,
      can_view_compensation=EXCLUDED.can_view_compensation, can_approve=EXCLUDED.can_approve;
  END IF;
  PERFORM private.v1_admin_audit('store_role_changed','user_store_access',_user,
    jsonb_build_object('store',_store,'role',_role,'can_view_compensation',_can_view_compensation,'can_approve',_can_approve),_reason);
END $$;
CREATE FUNCTION public.brewsip_admin_set_store_role(_user uuid, _store uuid, _role public.app_role, _can_view_compensation boolean, _reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM public.brewsip_admin_set_store_access(_user, _store, _role, _can_view_compensation,
    coalesce((SELECT can_approve FROM public.user_store_access WHERE user_id=_user AND store_id=_store), false)
      AND _role='operating_partner', _reason);
END $$;
CREATE FUNCTION public.brewsip_admin_store_scope(_store uuid) RETURNS TABLE(kind text, id uuid, title text, owner_store uuid, applies boolean)
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN QUERY
  SELECT 'material', m.id, m.title, m.store_id, (m.store_id=_store OR EXISTS(SELECT 1 FROM public.training_material_stores l WHERE l.material_id=m.id AND l.store_id=_store))
    FROM public.training_materials m WHERE m.status <> 'archived'
  UNION ALL
  SELECT 'template', t.id, t.name, t.store_id, t.store_id=_store FROM public.checklist_templates t WHERE t.store_id=_store
  ORDER BY 1, 3 LIMIT 500;
END $$;
CREATE FUNCTION public.brewsip_admin_stores() RETURNS TABLE(id uuid, store_code text, store_name text, address text, is_active boolean, updated_at timestamp with time zone, employee_count bigint, managers text[], partners text[])
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN QUERY
  SELECT s.id, s.store_code, s.store_name, s.address, s.is_active, s.updated_at,
    (SELECT count(*) FROM public.employees e WHERE e.store_id=s.id AND e.status='active'),
    coalesce((SELECT array_agg(coalesce(e.full_name, p.full_name, 'Chưa đặt tên') ORDER BY 1) FROM public.user_store_access a JOIN public.profiles p ON p.id=a.user_id LEFT JOIN public.employees e ON e.user_id=a.user_id WHERE a.store_id=s.id AND a.role='manager'), '{}'),
    coalesce((SELECT array_agg(coalesce(e.full_name, p.full_name, 'Chưa đặt tên') ORDER BY 1) FROM public.user_store_access a JOIN public.profiles p ON p.id=a.user_id LEFT JOIN public.employees e ON e.user_id=a.user_id WHERE a.store_id=s.id AND a.role='partner'), '{}')
  FROM public.stores s ORDER BY s.is_active DESC, s.store_code;
END $$;
CREATE FUNCTION public.brewsip_advance_cancel(_id uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản đã bị khóa' USING ERRCODE='42501'; END IF;
  UPDATE public.salary_advances a SET status='cancelled', decided_at=now()
  WHERE a.id=_id AND a.status='pending'
    AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id=a.employee_id AND e.user_id=auth.uid());
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ hủy được yêu cầu đang chờ duyệt của chính bạn'; END IF;
END $$;
CREATE FUNCTION public.brewsip_advance_decide(_id uuid, _approve boolean, _note text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE a public.salary_advances; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  SELECT * INTO a FROM public.salary_advances WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_pay_approver(a.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc Partner được duyệt ứng lương' USING ERRCODE='42501'; END IF;
  IF a.status <> 'pending' THEN RAISE EXCEPTION 'Yêu cầu này không còn chờ duyệt'; END IF;
  IF NOT private.is_owner() AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id=a.employee_id AND e.user_id=auth.uid()) THEN
    RAISE EXCEPTION 'Không được tự duyệt yêu cầu ứng lương của chính mình';
  END IF;
  IF NOT _approve AND note IS NULL THEN RAISE EXCEPTION 'Cần ghi lý do khi từ chối'; END IF;
  IF _approve AND EXISTS (SELECT 1 FROM public.payroll_sheets p WHERE p.store_id=a.store_id AND p.month=a.month AND p.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng lương tháng này đã gửi duyệt hoặc đã chốt; trả bảng lương về nháp trước';
  END IF;
  UPDATE public.salary_advances SET status=CASE WHEN _approve THEN 'approved' ELSE 'rejected' END,
    decided_by=auth.uid(), decided_at=now(), decision_note=note WHERE id=_id;
END $$;
CREATE FUNCTION public.brewsip_advance_list(_store uuid, _month text) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF NOT (private.v1_pay_approver(_store) OR private.v1_pay_admin(_store)) THEN
    RAISE EXCEPTION 'Không có quyền xem yêu cầu ứng lương' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object('can_decide', private.v1_pay_approver(_store),
    'requests', coalesce((SELECT jsonb_agg(private.v1_advance_json(a) ORDER BY (a.status='pending') DESC, a.requested_at DESC)
      FROM public.salary_advances a WHERE a.store_id=_store AND a.month=_month AND private.v1_pay_visible_at(a.employee_id, _store)), '[]'::jsonb));
END $$;
CREATE FUNCTION public.brewsip_advance_mine(_store uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE me uuid := private.v1_my_employee(_store);
BEGIN
  IF me IS NULL THEN RETURN jsonb_build_object('employee', false); END IF;
  RETURN jsonb_build_object('employee', true, 'quote', private.v1_advance_quote(me, _store),
    'requests', coalesce((SELECT jsonb_agg(private.v1_advance_json(a) ORDER BY a.requested_at DESC)
      FROM public.salary_advances a WHERE a.employee_id=me AND a.requested_at > now() - interval '180 days'), '[]'::jsonb));
END $$;
CREATE FUNCTION public.brewsip_advance_request(_store uuid, _amount numeric, _reason text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE me uuid := private.v1_my_employee(_store); q jsonb; id_ uuid;
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Tài khoản của bạn không thuộc cửa hàng này' USING ERRCODE='42501'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('advance:' || me::text));
  q := private.v1_advance_quote(me, _store);
  IF NOT (q->>'can_request')::boolean THEN RAISE EXCEPTION '%', q->>'blocked_reason'; END IF;
  IF _amount IS NULL OR _amount < 1000 OR _amount <> round(_amount) THEN RAISE EXCEPTION 'Số tiền ứng không hợp lệ'; END IF;
  IF _amount > (q->>'limit')::numeric THEN
    RAISE EXCEPTION 'Bạn chỉ được ứng tối đa % đ (% %% lương đã làm)', to_char((q->>'limit')::numeric, 'FM999G999G999G999'), q->>'percent';
  END IF;
  INSERT INTO public.salary_advances(store_id, employee_id, month, amount, reason, earned_snapshot, limit_snapshot, requested_by)
  VALUES (_store, me, q->>'month', _amount, nullif(btrim(coalesce(_reason,'')),''), (q->>'earned')::numeric, (q->>'limit')::numeric, auth.uid())
  RETURNING id INTO id_;
  RETURN id_;
END $$;
CREATE FUNCTION public.brewsip_advance_settings_save(_percent numeric, _from_day integer, _per_month integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.payroll_settings SET advance_percent=_percent, advance_from_day=_from_day, advance_per_month=_per_month,
    updated_by=auth.uid(), updated_at=now()
  WHERE id IS NOT NULL;
END $$;
CREATE FUNCTION public.brewsip_approval_inbox() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  uid uuid := auth.uid();
  own boolean := private.is_owner();
  s record;
  out jsonb := '[]'::jsonb;
  n int;
  add_row jsonb;
BEGIN
  IF uid IS NULL OR NOT private.is_active_user() THEN RETURN jsonb_build_object('items', '[]'::jsonb); END IF;
  FOR s IN SELECT st.id, st.store_name FROM public.stores st
           WHERE private.v1_store_active(st.id) AND private.has_store_access(st.id) ORDER BY st.store_name LOOP
    -- biên bản vi phạm
    IF own OR private.v1_role_exact(s.id, ARRAY['manager']::public.app_role[]) OR private.v1_can_approve(s.id) THEN
      SELECT count(*) INTO n FROM public.violation_records v
       WHERE v.store_id = s.id AND v.status = 'pending' AND (own OR (v.reported_by IS DISTINCT FROM uid AND NOT private.is_own_employee(v.employee_id)));
      IF n > 0 THEN out := out || jsonb_build_object('kind','violation','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
    END IF;
    IF private.v1_sched_admin(s.id) THEN
      -- xin nghỉ / đổi ca
      SELECT count(*) INTO n FROM public.shift_requests q
       WHERE q.store_id = s.id AND q.status = 'pending'
         AND (own OR NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id IN (q.requester_id, q.cover_id) AND e.user_id = uid));
      IF n > 0 THEN out := out || jsonb_build_object('kind','shift_request','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      -- chấm công cần xử lý (31 ngày qua)
      SELECT count(*) INTO n FROM (
        SELECT 1 FROM public.attendance_records r
         WHERE r.store_id = s.id AND r.work_date BETWEEN (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date - 30
                                                     AND (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date
           AND r.check_in_at IS NOT NULL AND NOT private.v1_is_self(r.employee_id)
           AND (
             (r.assignment_id IS NOT NULL AND r.late_status IS NULL AND private.v1_att_late(r) > 10)
             OR (r.assignment_id IS NOT NULL AND r.early_status IS NULL AND private.v1_att_early(r) > private.v1_ot_auto_max())
             OR private.v1_att_pending(r)
             OR (r.assignment_id IS NULL AND r.check_out_at IS NULL AND r.work_date < (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date)
             OR (r.assignment_id IS NOT NULL AND r.check_out_at IS NOT NULL AND r.ot_reason IS NULL
                 AND round(extract(epoch FROM (r.check_out_at - r.check_in_at)) / 60)
                     - private.v1_att_minutes(r) - private.v1_att_ot(r) > 10)
           )
        UNION ALL
        SELECT 1 FROM public.schedule_assignments a
         JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published'
         WHERE a.store_id = s.id AND a.leave_reason IS NULL AND NOT private.v1_is_self(a.employee_id)
           AND a.work_date BETWEEN (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date - 30 AND (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date
           AND ((a.work_date + a.end_time) AT TIME ZONE 'Asia/Ho_Chi_Minh') < now()
           AND NOT EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id = a.id AND r.check_in_at IS NOT NULL)
      ) z;
      IF n > 0 THEN out := out || jsonb_build_object('kind','attendance','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
    END IF;
    IF private.v1_pay_approver(s.id) THEN
      SELECT count(*) INTO n FROM public.salary_advances a
       WHERE a.store_id = s.id AND a.status = 'pending'
         AND (own OR NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id = a.employee_id AND e.user_id = uid));
      IF n > 0 THEN out := out || jsonb_build_object('kind','advance','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      SELECT count(*) INTO n FROM public.payroll_sheets p
       WHERE p.store_id = s.id AND p.status = 'submitted' AND (own OR p.prepared_by IS DISTINCT FROM uid);
      IF n > 0 THEN out := out || jsonb_build_object('kind','payroll','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
    END IF;
    IF private.v1_can_approve(s.id) THEN
      SELECT count(*) INTO n FROM public.monthly_bonus_sheets b
       WHERE b.store_id = s.id AND b.status = 'submitted' AND (own OR b.prepared_by IS DISTINCT FROM uid);
      IF n > 0 THEN out := out || jsonb_build_object('kind','bonus_sheet','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      SELECT count(*) INTO n FROM public.revenue_kpis k
       WHERE k.store_id = s.id AND k.target_status = 'pending' AND (own OR k.set_by IS DISTINCT FROM uid);
      IF n > 0 THEN out := out || jsonb_build_object('kind','kpi_target','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      SELECT count(*) INTO n FROM public.revenue_kpis k
       WHERE k.store_id = s.id AND k.split_status = 'submitted' AND (own OR k.split_by IS DISTINCT FROM uid);
      IF n > 0 THEN out := out || jsonb_build_object('kind','kpi_split','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      SELECT count(*) INTO n FROM public.training_materials m
       WHERE m.store_id = s.id AND m.status = 'review' AND (own OR m.submitted_by IS DISTINCT FROM uid);
      IF n > 0 THEN out := out || jsonb_build_object('kind','training','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
    END IF;
    SELECT count(*) INTO n FROM public.raise_proposals p
     WHERE p.store_id = s.id AND p.status = 'pending' AND private.v1_can_decide_raise(p.store_id, p.employee_id)
       AND (own OR p.proposed_by IS DISTINCT FROM uid);
    IF n > 0 THEN out := out || jsonb_build_object('kind','raise','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
  END LOOP;
  IF own THEN
    SELECT count(*) INTO n FROM public.training_materials m WHERE m.store_id IS NULL AND m.status = 'review';
    IF n > 0 THEN out := out || jsonb_build_object('kind','training','store_id',NULL,'store_name','Mọi cửa hàng','count',n); END IF;
  END IF;
  RETURN jsonb_build_object('items', out);
END $$;
CREATE FUNCTION public.brewsip_attach_violation_evidence(_record uuid, _path text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v public.violation_records%ROWTYPE; result uuid;
BEGIN
 SELECT * INTO v FROM public.violation_records WHERE id=_record FOR UPDATE;
 IF NOT FOUND OR NOT private.v1_violation_file(_path,true) OR split_part(_path,'/',3)<>_record::text OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='brewsip-violations' AND name=_path AND owner_id=auth.uid()::text) THEN RAISE EXCEPTION 'Own uploaded image and pending authorized record required'; END IF;
 IF (SELECT count(*) FROM public.violation_evidence WHERE violation_record_id=_record)>=50 THEN RAISE EXCEPTION 'Maximum 50 evidence images'; END IF;
 INSERT INTO public.violation_evidence(violation_record_id,store_id,path,created_by) VALUES(v.id,v.store_id,_path,auth.uid()) RETURNING id INTO result;
 UPDATE public.violation_records SET updated_at=clock_timestamp() WHERE id=_record;
 RETURN result;
END $$;
CREATE FUNCTION public.brewsip_attendance_approve(_record uuid, _minutes integer, _note text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE r public.attendance_records; m int; why text := nullif(btrim(coalesce(_note, '')), '');
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id=_record FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_sched_admin(r.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được duyệt giờ' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_not_self(r.employee_id);
  IF r.assignment_id IS NOT NULL THEN RAISE EXCEPTION 'Lượt này đã gắn vào ca, không cần duyệt giờ'; END IF;
  IF r.check_in_at IS NULL OR r.check_out_at IS NULL THEN RAISE EXCEPTION 'Chưa có giờ ra, bấm Sửa để nhập trước'; END IF;
  m := floor(extract(epoch FROM r.check_out_at - r.check_in_at) / 60)::int;
  IF _minutes IS NULL OR _minutes < 0 OR _minutes > m THEN RAISE EXCEPTION 'Số phút duyệt phải từ 0 đến % (thời gian đã chấm)', m; END IF;
  IF length(coalesce(why, '')) > 400 THEN RAISE EXCEPTION 'Ghi chú tối đa 400 ký tự'; END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=r.store_id AND b.month=to_char(r.work_date,'YYYY-MM') AND b.status IN ('submitted','approved'))
    OR EXISTS (SELECT 1 FROM public.payroll_sheets p WHERE p.store_id=r.store_id AND p.month=to_char(r.work_date,'YYYY-MM') AND p.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng hoặc bảng lương tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
  END IF;
  UPDATE public.attendance_records SET pay_minutes=_minutes, pay_by=auth.uid(), pay_at=now(), pay_note=why,
    updated_by=auth.uid(), updated_at=now() WHERE id=r.id RETURNING * INTO r;
  INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
  VALUES (r.id, r.check_in_at, r.check_out_at, r.check_in_at, r.check_out_at,
    CASE WHEN _minutes = 0 THEN 'Không tính giờ ngoài lịch' ELSE 'Duyệt ' || _minutes || ' phút ngoài lịch' END || coalesce(': ' || why, ''), auth.uid());
  RETURN private.v1_att_json(r);
END $$;
CREATE FUNCTION public.brewsip_attendance_day(_store uuid, _date date) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên xem được chấm công' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_att_roll(s.employee_id)
  FROM (SELECT DISTINCT r.employee_id FROM public.attendance_records r
        WHERE r.store_id=_store AND r.check_in_at IS NOT NULL AND r.check_out_at IS NULL
          AND r.work_date >= private.v1_now_vn()::date - 1) s;
  RETURN jsonb_build_object(
    'date', _date,
    'shifts', coalesce((SELECT jsonb_agg(jsonb_build_object('assignment_id',a.id,'employee_id',a.employee_id,'name',e.full_name,
        'shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI'),
        'started', now() >= private.v1_vn_ts(a.work_date, a.start_time),
        'ended', now() >= private.v1_vn_ts(a.work_date, a.end_time),
        'leave_reason', a.leave_reason,
        'record', (SELECT private.v1_att_json(r) FROM public.attendance_records r WHERE r.assignment_id=a.id))
        ORDER BY a.start_time, e.full_name)
      FROM public.schedule_assignments a JOIN public.employees e ON e.id=a.employee_id
      WHERE a.store_id=_store AND a.work_date=_date), '[]'::jsonb),
    'unscheduled', coalesce((SELECT jsonb_agg(private.v1_att_json(r) || jsonb_build_object('name', e.full_name) ORDER BY r.check_in_at)
      FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id
      WHERE r.store_id=_store AND r.work_date=_date AND r.assignment_id IS NULL), '[]'::jsonb),
    'employees', coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name) ORDER BY e.full_name)
      FROM public.employees e WHERE private.v1_works_at(e.id, _store)), '[]'::jsonb));
END $$;
CREATE FUNCTION public.brewsip_attendance_early(_record uuid, _status text, _reason text DEFAULT ''::text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE r public.attendance_records; e public.employees; rule public.violation_rules; vid uuid; early int; why text;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id = _record FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy lần chấm công này'; END IF;
  IF NOT private.v1_sched_admin(r.store_id) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được cho phép / không cho phép về sớm' USING ERRCODE = '42501';
  END IF;
  PERFORM private.v1_not_self(r.employee_id);
  PERFORM private.v1_require_open(r.store_id, r.work_date);
  IF _status NOT IN ('excused', 'unexcused', 'clear') THEN RAISE EXCEPTION 'Lựa chọn không hợp lệ'; END IF;
  why := nullif(btrim(coalesce(_reason, '')), '');
  IF length(coalesce(why, '')) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
  early := private.v1_att_early(r);
  IF _status <> 'clear' AND early <= private.v1_ot_auto_max() THEN
    RAISE EXCEPTION 'Lần chấm công này không về sớm quá % phút', private.v1_ot_auto_max();
  END IF;
  IF _status = r.early_status THEN RETURN private.v1_att_json(r); END IF;
  -- Changing or clearing the mark cancels the violation created by an earlier "Không cho phép".
  IF r.early_violation_id IS NOT NULL THEN
    PERFORM set_config('brewsip.late_violation', r.early_violation_id::text, true);
    UPDATE public.violation_records SET status = 'rejected',
      decision_reason = 'Hủy: quản lý đổi đánh giá về sớm' || coalesce(' (' || why || ')', '')
    WHERE id = r.early_violation_id AND status = 'approved';
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  IF _status = 'unexcused' THEN
    SELECT * INTO e FROM public.employees WHERE id = r.employee_id;
    -- Home store's "Về sớm" tier rule covering the minutes, else a plain "Về sớm" rule without numbers.
    SELECT * INTO rule FROM public.violation_rules v
     WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND private.v1_early_tier_match(v.violation_name, early)
     ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
    IF NOT FOUND THEN
      SELECT * INTO rule FROM public.violation_rules v
       WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND lower(v.violation_name) LIKE '%về sớm%'
         AND v.violation_name !~ '[0-9]'
       ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
    END IF;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Cửa hàng chính của nhân viên này chưa có lỗi "Về sớm". Vào Vi phạm → Quy định để thêm.';
    END IF;
    vid := gen_random_uuid();
    PERFORM set_config('brewsip.late_violation', vid::text, true);
    INSERT INTO public.violation_records(id, employee_id, store_id, violation_rule_id, incident_date, description, evidence_urls, decision_reason)
    VALUES (vid, e.id, e.store_id, rule.id, r.work_date,
      format('Về sớm %s phút, không cho phép: %s, ra lúc %s (ca hết %s).', early, coalesce(r.shift_name, 'ca làm'),
        to_char(r.check_out_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI'), to_char(r.sched_end, 'HH24:MI'))
        || coalesce(' Lý do nhân viên: ' || r.early_note || '.', '') || coalesce(' Ghi chú: ' || why, ''),
      ARRAY[]::text[], 'Tự duyệt khi quản lý không cho phép về sớm');
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  UPDATE public.attendance_records SET
    early_status = CASE WHEN _status = 'clear' THEN NULL ELSE _status END,
    early_reason = CASE WHEN _status = 'clear' THEN NULL ELSE why END,
    early_by = CASE WHEN _status = 'clear' THEN NULL ELSE auth.uid() END,
    early_at = CASE WHEN _status = 'clear' THEN NULL ELSE now() END,
    early_violation_id = vid,
    updated_at = now()
  WHERE id = r.id RETURNING * INTO r;
  RETURN private.v1_att_json(r);
END
$$;
CREATE FUNCTION public.brewsip_attendance_fix(_record uuid, _assignment uuid, _store uuid, _employee uuid, _date date, _in timestamp with time zone, _out timestamp with time zone, _reason text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE r public.attendance_records; a public.schedule_assignments; id_ uuid;
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được sửa chấm công' USING ERRCODE='42501'; END IF;
  IF length(btrim(coalesce(_reason,''))) = 0 THEN RAISE EXCEPTION 'Cần ghi lý do sửa'; END IF;
  IF _in IS NULL THEN RAISE EXCEPTION 'Cần giờ vào ca'; END IF;
  IF _out IS NOT NULL AND _out <= _in THEN RAISE EXCEPTION 'Giờ ra phải sau giờ vào'; END IF;
  IF _in > now() + interval '5 minutes' OR _out > now() + interval '5 minutes' THEN RAISE EXCEPTION 'Không nhập giờ trong tương lai'; END IF;
  IF _record IS NOT NULL THEN
    SELECT * INTO r FROM public.attendance_records WHERE id=_record AND store_id=_store FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy bản chấm công'; END IF;
    PERFORM private.v1_not_self(r.employee_id);
    PERFORM private.v1_require_open(r.store_id, r.work_date);
    INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
    VALUES (r.id, r.check_in_at, r.check_out_at, _in, _out, btrim(_reason), auth.uid());
    UPDATE public.attendance_records SET
      check_in_at=_in, check_out_at=_out,
      in_source = CASE WHEN _in IS DISTINCT FROM r.check_in_at THEN 'manual' ELSE in_source END,
      out_source = CASE WHEN _out IS DISTINCT FROM r.check_out_at THEN (CASE WHEN _out IS NULL THEN NULL ELSE 'manual' END) ELSE out_source END,
      updated_by=auth.uid(), updated_at=now()
    WHERE id=r.id;
    PERFORM private.v1_att_pay_by_fix(r.id);
    PERFORM private.v1_att_remark(r.id, r.check_in_at, r.check_out_at);
    RETURN r.id;
  END IF;
  IF _assignment IS NOT NULL THEN
    SELECT * INTO a FROM public.schedule_assignments WHERE id=_assignment AND store_id=_store;
    IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy ca'; END IF;
    IF EXISTS (SELECT 1 FROM public.attendance_records WHERE assignment_id=a.id) THEN RAISE EXCEPTION 'Ca này đã có chấm công, hãy sửa bản đó'; END IF;
  ELSIF NOT coalesce(private.v1_works_at(_employee, _store), false) OR _date IS NULL THEN
    RAISE EXCEPTION 'Chọn nhân viên và ngày';
  END IF;
  PERFORM private.v1_not_self(coalesce(a.employee_id, _employee));
  PERFORM private.v1_require_open(_store, coalesce(a.work_date, _date));
  INSERT INTO public.attendance_records(store_id, employee_id, work_date, assignment_id, shift_name, sched_start, sched_end,
    check_in_at, check_out_at, in_source, out_source, updated_by)
  VALUES (_store, coalesce(a.employee_id, _employee), coalesce(a.work_date, _date), a.id, a.shift_name, a.start_time, a.end_time,
    _in, _out, 'manual', CASE WHEN _out IS NULL THEN NULL ELSE 'manual' END, auth.uid())
  RETURNING id INTO id_;
  INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
  VALUES (id_, NULL, NULL, _in, _out, btrim(_reason), auth.uid());
  PERFORM private.v1_att_pay_by_fix(id_);
  RETURN id_;
END $$;
CREATE FUNCTION public.brewsip_attendance_late(_record uuid, _status text, _reason text DEFAULT ''::text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE r public.attendance_records; e public.employees; rule public.violation_rules; vid uuid; late int; why text;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id = _record FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy lần chấm công này'; END IF;
  IF NOT private.v1_sched_admin(r.store_id) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được đánh dấu đi muộn' USING ERRCODE = '42501';
  END IF;
  PERFORM private.v1_not_self(r.employee_id);
  PERFORM private.v1_require_open(r.store_id, r.work_date);
  IF _status NOT IN ('excused', 'unexcused', 'clear') THEN RAISE EXCEPTION 'Lựa chọn không hợp lệ'; END IF;
  why := nullif(btrim(coalesce(_reason, '')), '');
  IF length(coalesce(why, '')) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
  late := private.v1_att_late(r);
  IF _status <> 'clear' AND late <= 10 THEN RAISE EXCEPTION 'Lần chấm công này không đi muộn quá 10 phút'; END IF;
  IF _status = r.late_status THEN RETURN private.v1_att_json(r); END IF;
  -- Changing or clearing the mark cancels the violation created by an earlier "Không phép".
  IF r.late_violation_id IS NOT NULL THEN
    PERFORM set_config('brewsip.late_violation', r.late_violation_id::text, true);
    UPDATE public.violation_records SET status = 'rejected',
      decision_reason = 'Hủy: quản lý đổi đánh giá đi muộn' || coalesce(' (' || why || ')', '')
    WHERE id = r.late_violation_id AND status = 'approved';
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  IF _status = 'unexcused' THEN
    SELECT * INTO e FROM public.employees WHERE id = r.employee_id;
    -- The violation belongs to the person's home store and uses that store's "Đi làm muộn" rule.
    -- SQL 38: first the tier rule whose name covers the minutes ("Đi muộn 11–15 phút", "Đi muộn trên 60 phút"),
    -- else a plain "Đi làm muộn" rule without numbers.
    SELECT * INTO rule FROM public.violation_rules v
     WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND private.v1_late_tier_match(v.violation_name, late)
     ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
    IF NOT FOUND THEN
      SELECT * INTO rule FROM public.violation_rules v
       WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND lower(v.violation_name) LIKE '%muộn%'
         AND v.violation_name !~ '[0-9]'
       ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
    END IF;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Cửa hàng chính của nhân viên này chưa có lỗi "Đi làm muộn". Vào Vi phạm → Quy định để thêm.';
    END IF;
    vid := gen_random_uuid();
    PERFORM set_config('brewsip.late_violation', vid::text, true);
    INSERT INTO public.violation_records(id, employee_id, store_id, violation_rule_id, incident_date, description, evidence_urls, decision_reason)
    VALUES (vid, e.id, e.store_id, rule.id, r.work_date,
      format('Đi muộn %s phút, không phép: %s, vào lúc %s (ca bắt đầu %s).', late, coalesce(r.shift_name, 'ca làm'),
        to_char(r.check_in_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI'), to_char(r.sched_start, 'HH24:MI'))
        || coalesce(' Ghi chú: ' || why, ''),
      ARRAY[]::text[], 'Tự duyệt khi quản lý đánh dấu đi muộn không phép');
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  UPDATE public.attendance_records SET
    late_status = CASE WHEN _status = 'clear' THEN NULL ELSE _status END,
    late_reason = CASE WHEN _status = 'clear' THEN NULL ELSE why END,
    late_by = CASE WHEN _status = 'clear' THEN NULL ELSE auth.uid() END,
    late_at = CASE WHEN _status = 'clear' THEN NULL ELSE now() END,
    late_violation_id = vid,
    updated_at = now()
  WHERE id = r.id RETURNING * INTO r;
  RETURN private.v1_att_json(r);
END
$$;
CREATE FUNCTION public.brewsip_attendance_leave(_assignment uuid, _reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE a public.schedule_assignments;
BEGIN
  SELECT * INTO a FROM public.schedule_assignments WHERE id=_assignment FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_sched_admin(a.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được ghi nghỉ có phép' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_not_self(a.employee_id);
  PERFORM private.v1_require_open(a.store_id, a.work_date);
  IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL) THEN
    RAISE EXCEPTION 'Ca này đã có giờ vào ca, không ghi nghỉ được';
  END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=a.store_id AND b.month=to_char(a.work_date,'YYYY-MM') AND b.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
  END IF;
  UPDATE public.schedule_assignments SET leave_reason=nullif(btrim(coalesce(_reason,'')),''),
    leave_by=CASE WHEN nullif(btrim(coalesce(_reason,'')),'') IS NULL THEN NULL ELSE auth.uid() END,
    leave_at=CASE WHEN nullif(btrim(coalesce(_reason,'')),'') IS NULL THEN NULL ELSE now() END
  WHERE id=a.id;
END $$;
CREATE FUNCTION public.brewsip_attendance_open(_code text) RETURNS text
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE k public.kiosk_devices := private.v1_qr_check(_code);
BEGIN
  IF cardinality(string_to_array(_code, '.')) = 4 THEN RETURN _code; END IF;
  RETURN _code || '.' || private.v1_qr_sig(k.code_key, k.id, -split_part(_code, '.', 2)::bigint);
END $$;
CREATE FUNCTION public.brewsip_attendance_ot(_record uuid, _minutes integer, _reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE r public.attendance_records;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id=_record FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_sched_admin(r.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được duyệt tăng ca' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_not_self(r.employee_id);
  PERFORM private.v1_require_open(r.store_id, r.work_date);
  IF r.assignment_id IS NULL THEN RAISE EXCEPTION 'Chấm công ngoài lịch: hãy dùng "Duyệt giờ"'; END IF;
  IF _minutes IS NULL OR _minutes < 0 OR _minutes > 720 THEN RAISE EXCEPTION 'Số phút tăng ca không hợp lệ (0–720)'; END IF;
  IF length(btrim(coalesce(_reason,''))) = 0 THEN RAISE EXCEPTION 'Cần ghi lý do tăng ca'; END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=r.store_id AND b.month=to_char(r.work_date,'YYYY-MM') AND b.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
  END IF;
  UPDATE public.attendance_records SET ot_minutes=_minutes, ot_reason=btrim(_reason), ot_by=auth.uid(), ot_at=now(),
    updated_by=auth.uid(), updated_at=now() WHERE id=r.id;
  INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
  VALUES (r.id, r.check_in_at, r.check_out_at, r.check_in_at, r.check_out_at,
          left('Tăng ca ' || _minutes || ' phút: ' || btrim(_reason), 500), auth.uid());
END $$;
CREATE FUNCTION public.brewsip_attendance_ot_note(_record uuid, _note text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE r public.attendance_records; n text := btrim(coalesce(_note, ''));
BEGIN
  IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản không hoạt động' USING ERRCODE = '42501'; END IF;
  SELECT a.* INTO r FROM public.attendance_records a JOIN public.employees e ON e.id = a.employee_id
   WHERE a.id = _record AND e.user_id = auth.uid() FOR UPDATE OF a;
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ người chấm công mới ghi được lý do' USING ERRCODE = '42501'; END IF;
  IF r.check_in_at IS NULL OR r.check_out_at IS NULL THEN RAISE EXCEPTION 'Ra ca xong mới ghi được lý do'; END IF;
  IF r.ot_reason IS NOT NULL THEN RAISE EXCEPTION 'Quản lý đã duyệt tăng ca ca này, không sửa lý do được nữa'; END IF;
  IF r.work_date < (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date - 31 THEN RAISE EXCEPTION 'Chỉ ghi lý do cho ca trong 31 ngày gần đây'; END IF;
  IF length(n) = 0 THEN RAISE EXCEPTION 'Cần ghi lý do'; END IF;
  IF length(n) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
  UPDATE public.attendance_records SET ot_note = n, ot_note_at = now() WHERE id = r.id;
END $$;
CREATE FUNCTION public.brewsip_attendance_punch(_code text, _action text) RETURNS jsonb
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$ SELECT private.v1_att_punch(_code, _action, NULL, true) $$;
CREATE FUNCTION public.brewsip_attendance_punch(_code text, _action text, _note text) RETURNS jsonb
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$ SELECT private.v1_att_punch(_code, _action, _note, true) $$;
CREATE FUNCTION public.brewsip_attendance_range(_store uuid, _from date, _to date) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF _from IS NULL OR _to IS NULL OR _to < _from OR _to - _from > 40 THEN RAISE EXCEPTION 'Khoảng ngày không hợp lệ (tối đa 41 ngày)'; END IF;
  RETURN (SELECT jsonb_agg(public.brewsip_attendance_day(_store, g::date) ORDER BY g) FROM generate_series(_from, _to, interval '1 day') g);
END $$;
CREATE FUNCTION public.brewsip_attendance_scan(_code text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE k public.kiosk_devices; me uuid; today date := private.v1_now_vn()::date; o public.attendance_records;
BEGIN
  k := private.v1_qr_check(_code);
  me := private.v1_my_employee(k.store_id);
  IF me IS NULL THEN RAISE EXCEPTION 'Tài khoản của bạn không thuộc cửa hàng này'; END IF;
  PERFORM private.v1_att_roll(me);
  SELECT * INTO o FROM public.attendance_records WHERE employee_id=me AND check_in_at IS NOT NULL AND check_out_at IS NULL
    AND work_date >= today - 1 ORDER BY check_in_at DESC LIMIT 1;
  RETURN jsonb_build_object(
    'store_name', (SELECT store_name FROM public.stores WHERE id=k.store_id),
    'code_at', private.v1_qr_time(_code), 'ticket', public.brewsip_attendance_open(_code),
    'open', CASE WHEN o.id IS NULL THEN NULL ELSE private.v1_att_json(o) END,
    'out_outside', CASE WHEN o.id IS NULL THEN 0 ELSE private.v1_att_outside_at(o, private.v1_qr_time(_code)) END,
    'out_early', CASE WHEN o.id IS NULL THEN 0 ELSE private.v1_att_early_at(o, private.v1_qr_time(_code)) END,
    'note_after', private.v1_ot_auto_max(),
    'today', coalesce((SELECT jsonb_agg(jsonb_build_object('shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),
        'end',to_char(a.end_time,'HH24:MI'),'done', EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id))
        ORDER BY a.start_time)
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE a.employee_id=me AND a.work_date=today AND a.store_id=k.store_id), '[]'::jsonb));
END $$;
CREATE FUNCTION public.brewsip_bonus_contract() RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT 15 $$;
CREATE FUNCTION public.brewsip_bonus_month(_month text, _store uuid DEFAULT NULL::uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE res jsonb := '[]'::jsonb; s record; sh public.monthly_bonus_sheets%ROWTYPE; full_view boolean; me uuid[];
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' OR NOT private.is_active_user() THEN RETURN res; END IF;
  SELECT coalesce(array_agg(e.id), '{}') INTO me FROM public.employees e WHERE e.user_id=auth.uid();
  FOR s IN SELECT st.id, st.store_name FROM public.stores st
           WHERE st.is_active AND (_store IS NULL OR st.id=_store) AND (private.is_owner() OR private.has_store_access(st.id)) ORDER BY st.store_name LOOP
    full_view := private.v1_kpi_can(s.id, ARRAY['partner','manager']::public.app_role[]);
    SELECT * INTO sh FROM public.monthly_bonus_sheets WHERE store_id=s.id AND month=_month;
    IF full_view THEN
      res := res || jsonb_build_array(jsonb_build_object('store_id', s.id, 'store_name', s.store_name, 'view', 'full',
        'can_prepare', true, 'can_approve', private.v1_can_approve(s.id), 'is_owner', private.is_owner(),
        'sheet', CASE WHEN sh.id IS NULL THEN NULL ELSE (to_jsonb(sh) - 'settings_snapshot') || jsonb_build_object(
          'prepared_by_name', private.v1_person_label(sh.prepared_by), 'decided_by_name', private.v1_person_label(sh.decided_by),
          'reopened_by_name', private.v1_person_label(sh.reopened_by), 'self_prepared', sh.prepared_by = auth.uid(),
          'lines', (SELECT coalesce(jsonb_agg(l.detail ORDER BY l.employee_name), '[]') FROM public.monthly_bonus_lines l WHERE l.sheet_id=sh.id),
          'settings', sh.settings_snapshot) END,
        'live', CASE WHEN sh.id IS NULL OR sh.status IN ('draft','changes_requested') THEN private.v1_bonus_compute(s.id, _month) END));
    ELSE
      res := res || jsonb_build_array(jsonb_build_object('store_id', s.id, 'store_name', s.store_name, 'view', 'self',
        'can_prepare', false, 'can_approve', false,
        'sheet', CASE WHEN sh.id IS NOT NULL AND sh.status='approved' THEN jsonb_build_object('id', sh.id, 'status', sh.status,
          'decided_at', sh.decided_at, 'settings', sh.settings_snapshot,
          'lines', (SELECT coalesce(jsonb_agg(l.detail), '[]') FROM public.monthly_bonus_lines l WHERE l.sheet_id=sh.id AND l.employee_id = ANY(me))) END,
        'live', NULL));
    END IF;
  END LOOP;
  RETURN res;
END $_$;
CREATE FUNCTION public.brewsip_bonus_settings(_store uuid DEFAULT NULL::uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT CASE WHEN private.is_active_user() AND (_store IS NULL OR private.has_store_access(_store) OR private.is_owner())
    THEN private.v1_bonus_settings(_store) END
$$;
CREATE FUNCTION public.brewsip_bonus_settings_save(_s jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF jsonb_typeof(_s->'coef_bands') <> 'array' OR jsonb_array_length(_s->'coef_bands') NOT BETWEEN 1 AND 10
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(_s->'coef_bands') b WHERE (b->>'coef')::numeric NOT BETWEEN 0 AND 1 OR (b->>'min')::numeric NOT BETWEEN 0 AND 100) THEN
    RAISE EXCEPTION 'Thang hệ số không hợp lệ: hệ số từ 0 đến 1, điểm từ 0 đến 100';
  END IF;
  UPDATE public.bonus_settings SET
    performance_fund=round((_s->>'performance_fund')::numeric), revenue_fund=round((_s->>'revenue_fund')::numeric),
    revenue_target=round((_s->>'revenue_target')::numeric), shift_bonus=round((_s->>'shift_bonus')::numeric),
    shift_target=round((_s->>'shift_target')::numeric), shift_target_evening=round((_s->>'shift_target_evening')::numeric),
    coef_bands=_s->'coef_bands', full_time_hours=(_s->>'full_time_hours')::numeric, part_time_min_hours=(_s->>'part_time_min_hours')::numeric,
    attendance_fund=round((_s->>'attendance_fund')::numeric), attendance_late_step=(_s->>'attendance_late_step')::numeric,
    attendance_zero_on_absence=(_s->>'attendance_zero_on_absence')::boolean, updated_by=auth.uid(), updated_at=now()
  WHERE store_id IS NULL;
END $$;
CREATE FUNCTION public.brewsip_bonus_sheet_decide(_id uuid, _action text, _note text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE sh public.monthly_bonus_sheets%ROWTYPE; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  SELECT * INTO sh FROM public.monthly_bonus_sheets WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_approve(sh.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc người được ủy quyền được duyệt bảng thưởng' USING ERRCODE='42501'; END IF;
  IF sh.status<>'submitted' THEN RAISE EXCEPTION 'Bảng thưởng không còn chờ duyệt'; END IF;
  IF sh.prepared_by=auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt bảng thưởng do chính mình lập'; END IF;
  IF _action NOT IN ('approve','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  IF _action<>'approve' AND note IS NULL THEN RAISE EXCEPTION 'Cần lý do khi yêu cầu chỉnh sửa'; END IF;
  UPDATE public.monthly_bonus_sheets SET status=CASE WHEN _action='approve' THEN 'approved' ELSE 'changes_requested' END,
    decided_by=auth.uid(), decided_at=now(), decided_role=CASE WHEN private.is_owner() THEN 'owner' ELSE 'operating_partner' END,
    decision_note=note, updated_at=now()
  WHERE id=_id;
END $$;
CREATE FUNCTION public.brewsip_bonus_sheet_reopen(_id uuid, _reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE reason text := nullif(btrim(coalesce(_reason,'')),'');
BEGIN
  PERFORM private.v1_require_owner();
  IF reason IS NULL THEN RAISE EXCEPTION 'Cần lý do mở lại bảng thưởng đã chốt'; END IF;
  IF EXISTS (SELECT 1 FROM public.payroll_sheets p JOIN public.monthly_bonus_sheets b ON b.store_id=p.store_id AND b.month=p.month
             WHERE b.id=_id AND p.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng lương tháng này đã gửi duyệt hoặc đã chốt với số thưởng cũ. Mở lại bảng lương trước.';
  END IF;
  UPDATE public.monthly_bonus_sheets SET status='changes_requested', reopened_by=auth.uid(), reopened_at=now(),
    reopen_reason=reason, updated_at=now() WHERE id=_id AND status='approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Bảng thưởng chưa chốt'; END IF;
END $$;
CREATE FUNCTION public.brewsip_bonus_sheet_save(_store uuid, _month text, _submit boolean) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE c jsonb; sh public.monthly_bonus_sheets%ROWTYPE; p jsonb; own boolean := private.is_owner();
BEGIN
  IF NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý, Partner hoặc Owner được lập bảng thưởng' USING ERRCODE='42501';
  END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  SELECT * INTO sh FROM public.monthly_bonus_sheets WHERE store_id=_store AND month=_month FOR UPDATE;
  IF FOUND AND sh.status IN ('submitted','approved') THEN RAISE EXCEPTION 'Bảng thưởng đã gửi duyệt hoặc đã chốt'; END IF;
  IF _submit THEN PERFORM private.v1_require_no_pending(_store, _month); END IF;
  c := private.v1_bonus_compute(_store, _month);
  IF _submit AND jsonb_array_length(c->'people') = 0 THEN RAISE EXCEPTION 'Chưa có nhân viên nào trong bảng thưởng'; END IF;
  IF sh.id IS NULL THEN
    INSERT INTO public.monthly_bonus_sheets(store_id, month, settings_snapshot) VALUES (_store, _month, c->'settings') RETURNING * INTO sh;
  END IF;
  DELETE FROM public.monthly_bonus_lines WHERE sheet_id=sh.id;
  UPDATE public.monthly_bonus_sheets SET status=CASE WHEN _submit THEN 'submitted' ELSE 'draft' END,
    settings_snapshot=c->'settings', total_hours=(c->>'total_hours')::numeric, revenue_actual=(c->>'revenue_actual')::numeric,
    revenue_reached=(c->>'revenue_reached')::boolean, performance_paid=(c->>'performance_paid')::numeric,
    revenue_paid=(c->>'revenue_paid')::numeric, shift_paid=(c->>'shift_paid')::numeric, attendance_paid=(c->>'attendance_paid')::numeric,
    prepared_by=auth.uid(), prepared_at=now(), decided_by=NULL, decided_at=NULL, decided_role=NULL, decision_note=NULL, updated_at=now()
  WHERE id=sh.id;
  FOR p IN SELECT * FROM jsonb_array_elements(c->'people') LOOP
    INSERT INTO public.monthly_bonus_lines(sheet_id, employee_id, employee_name, kind, hours, ot_hours, tasks_assigned, tasks_done,
      checklist_score, violation_count, violation_points, kpi_score, coef, eligible, ineligible_reason, attendance_ok,
      performance_bonus, revenue_bonus, shift_bonus, attendance_bonus, birthday_bonus, total, detail)
    VALUES (sh.id, (p->>'employee_id')::uuid, p->>'full_name', p->>'kind', (p->>'hours')::numeric, (p->>'ot_hours')::numeric,
      (p->>'tasks_assigned')::numeric, (p->>'tasks_done')::numeric, (p->>'checklist_score')::numeric, (p->>'violation_count')::int,
      (p->>'violation_points')::int, (p->>'kpi_score')::numeric, (p->>'coef')::numeric, (p->>'eligible')::boolean, p->>'ineligible_reason',
      (p->>'attendance_ok')::boolean, (p->>'performance_bonus')::numeric, (p->>'revenue_bonus')::numeric, (p->>'shift_bonus')::numeric,
      (p->>'attendance_bonus')::numeric, (p->>'birthday_bonus')::numeric, (p->>'total')::numeric, p);
  END LOOP;
  DELETE FROM public.shift_bonus_awards a USING public.checklist_shift_runs r
    WHERE a.run_id=r.id AND r.store_id=_store AND to_char(r.run_date,'YYYY-MM')=_month;
  INSERT INTO public.shift_bonus_awards(run_id, store_id, employee_id, run_date, shift, amount, eligible, reason)
  SELECT (s->>'run_id')::uuid, _store, (s->>'employee_id')::uuid, (s->>'date')::date, s->>'shift', (s->>'amount')::numeric,
    (s->>'reason') IS NULL, s->>'reason'
  FROM jsonb_array_elements(c->'people') pp, jsonb_array_elements(pp->'shift_awards') s;
  RETURN sh.id;
END $_$;
CREATE FUNCTION public.brewsip_cancel_raise(_id uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  UPDATE public.raise_proposals SET status='cancelled', decided_by=auth.uid(), decided_at=now(),
    decided_role=CASE WHEN private.is_owner() THEN 'owner' ELSE private.v1_user_role_at(auth.uid(), store_id) END
  WHERE id=_id AND status IN ('pending','changes_requested') AND (proposed_by=auth.uid() OR private.is_owner());
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ người đề xuất hoặc Owner hủy được đề xuất đang mở'; END IF;
END $$;
CREATE FUNCTION public.brewsip_checklist_contract() RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT 13 $$;
CREATE FUNCTION public.brewsip_compensation(_employee uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT CASE WHEN NOT private.can_view_compensation(_employee) THEN NULL ELSE jsonb_build_object(
    'can_edit', private.can_edit_compensation(_employee),
    'current', (SELECT jsonb_build_object('base_salary', c.base_salary, 'hourly_rate', c.hourly_rate, 'updated_at', c.updated_at)
                FROM public.employee_compensation c WHERE c.employee_id=_employee),
    'history', coalesce((SELECT jsonb_agg(jsonb_build_object('id', h.id, 'old_base_salary', h.old_base_salary,
        'old_hourly_rate', h.old_hourly_rate, 'base_salary', h.base_salary, 'hourly_rate', h.hourly_rate,
        'effective_date', h.effective_date, 'source', h.source, 'note', h.note, 'created_at', h.created_at,
        'changed_by_name', private.v1_person_label(h.changed_by), 'changed_by_role', h.changed_by_role)
        ORDER BY h.created_at DESC, h.id)
      FROM (SELECT * FROM public.employee_compensation_history WHERE employee_id=_employee ORDER BY created_at DESC LIMIT 50) h), '[]'::jsonb)) END $$;
CREATE FUNCTION public.brewsip_create_phone_login(_employee uuid, _role public.app_role) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
  PERFORM private.v1_mark_temp_password(uid);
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
CREATE FUNCTION public.brewsip_decide_raise(_id uuid, _action text, _note text, _effective date) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE p public.raise_proposals%ROWTYPE; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO p FROM public.raise_proposals WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_decide_raise(p.store_id, p.employee_id) THEN
    RAISE EXCEPTION 'Chỉ Owner hoặc Partner của cửa hàng được duyệt tăng lương' USING ERRCODE='42501';
  END IF;
  IF p.status<>'pending' THEN RAISE EXCEPTION 'Đề xuất không còn chờ duyệt'; END IF;
  IF p.proposed_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt đề xuất của chính mình'; END IF;
  IF _action NOT IN ('approve','reject','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  IF _action<>'approve' AND note IS NULL THEN RAISE EXCEPTION 'Cần lý do khi từ chối hoặc yêu cầu chỉnh sửa'; END IF;
  IF _action='approve' THEN
    PERFORM 1 FROM public.employees WHERE id=p.employee_id AND status='active' FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Nhân viên không còn làm việc'; END IF;
    -- 55: the amounts were proposed against an older salary.
    IF EXISTS (SELECT 1 FROM public.employee_compensation c WHERE c.employee_id=p.employee_id
               AND (coalesce(c.base_salary,0), coalesce(c.hourly_rate,0)) IS DISTINCT FROM (coalesce(p.current_base_salary,0), coalesce(p.current_hourly_rate,0))) THEN
      RAISE EXCEPTION 'Lương của người này đã đổi sau khi đề xuất được gửi. Yêu cầu chỉnh sửa hoặc từ chối, rồi đề xuất lại theo mức lương mới.';
    END IF;
    PERFORM set_config('brewsip.comp_source', 'raise', true);
    PERFORM set_config('brewsip.comp_effective', coalesce(_effective, private.v1_now_vn()::date)::text, true);
    PERFORM set_config('brewsip.comp_note', coalesce(note, 'Duyệt đề xuất tăng lương'), true);
    PERFORM set_config('brewsip.comp_raise', p.id::text, true);
    INSERT INTO public.employee_compensation(employee_id, base_salary, hourly_rate)
    VALUES (p.employee_id, p.proposed_base_salary, p.proposed_hourly_rate)
    ON CONFLICT (employee_id) DO UPDATE SET
      base_salary=coalesce(EXCLUDED.base_salary, public.employee_compensation.base_salary),
      hourly_rate=coalesce(EXCLUDED.hourly_rate, public.employee_compensation.hourly_rate);
    PERFORM set_config('brewsip.comp_source', '', true);
    PERFORM set_config('brewsip.comp_effective', '', true);
    PERFORM set_config('brewsip.comp_note', '', true);
    PERFORM set_config('brewsip.comp_raise', '', true);
  END IF;
  UPDATE public.raise_proposals SET
    status=CASE _action WHEN 'approve' THEN 'approved' WHEN 'reject' THEN 'rejected' ELSE 'changes_requested' END,
    decided_by=auth.uid(), decided_at=now(), decision_note=note,
    decided_role=CASE WHEN private.is_owner() THEN 'owner' ELSE 'partner' END,
    effective_date=CASE WHEN _action='approve' THEN coalesce(_effective, private.v1_now_vn()::date) END
  WHERE id=_id;
END $$;
CREATE FUNCTION public.brewsip_employee_rehire(_employee uuid, _return_date date, _reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE e public.employees; today date := private.v1_now_vn()::date;
BEGIN
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy nhân viên'; END IF;
  IF NOT private.is_active_user() OR NOT private.v1_can_rehire(e.store_id) THEN
    RAISE EXCEPTION 'Chỉ Owner hoặc Partner của cửa hàng được cho nhân viên quay lại làm' USING ERRCODE='42501';
  END IF;
  IF e.status <> 'resigned' THEN RAISE EXCEPTION 'Nhân viên này không ở trạng thái nghỉ việc'; END IF;
  IF length(btrim(coalesce(_reason,''))) = 0 THEN RAISE EXCEPTION 'Cần ghi lý do quay lại làm'; END IF;
  IF _return_date IS NULL OR _return_date NOT BETWEEN today - 60 AND today + 60 THEN
    RAISE EXCEPTION 'Ngày quay lại làm phải trong khoảng 60 ngày trước hoặc sau hôm nay';
  END IF;
  PERFORM set_config('brewsip.rehire', e.id::text, true);
  UPDATE public.employees SET status='active' WHERE id=e.id;
  PERFORM set_config('brewsip.rehire', '', true);
  INSERT INTO public.employee_status_events(employee_id, action, effective_date, reason, login_locked, created_by)
  VALUES (e.id, 'rehired', _return_date, btrim(_reason), CASE WHEN e.user_id IS NULL THEN NULL ELSE false END, auth.uid());
END $$;
CREATE FUNCTION public.brewsip_employee_status_events(_employee uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE e public.employees;
BEGIN
  SELECT * INTO e FROM public.employees WHERE id=_employee;
  IF NOT FOUND OR NOT private.is_active_user() OR NOT (private.is_owner() OR private.is_own_employee(e.id)
      OR private.has_store_role(e.store_id, ARRAY['manager','partner']::public.app_role[])) THEN
    RAISE EXCEPTION 'Không có quyền xem hồ sơ này' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object('can_rehire', e.status='resigned' AND private.v1_can_rehire(e.store_id),
    'events', coalesce((SELECT jsonb_agg(jsonb_build_object('id', x.id, 'action', x.action, 'date', x.effective_date,
        'reason', x.reason, 'login_locked', x.login_locked, 'by', private.v1_person_label(x.created_by), 'at', x.created_at)
      ORDER BY x.created_at DESC, (x.action='rehired') DESC) FROM public.employee_status_events x WHERE x.employee_id=e.id), '[]'::jsonb));
END $$;
CREATE FUNCTION public.brewsip_explain_violation(_record uuid, _text text, _expected_updated_at timestamp with time zone) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v public.violation_records;
BEGIN
 IF length(btrim(coalesce(_text,''))) NOT BETWEEN 1 AND 4000 THEN RAISE EXCEPTION 'Explanation required'; END IF;
 SELECT * INTO v FROM public.violation_records WHERE id=_record FOR UPDATE;
 IF NOT FOUND OR NOT private.is_own_employee(v.employee_id) OR NOT private.v1_store_active(v.store_id) THEN
  RAISE EXCEPTION 'Own pending record required';
 END IF;
 IF v.updated_at <> _expected_updated_at THEN RAISE EXCEPTION 'Biên bản vừa thay đổi, tải lại trang rồi thử lại'; END IF;
 IF v.status = 'approved' THEN
  IF v.approved_at IS NULL OR now() > v.approved_at + make_interval(days => private.v1_explain_days()) THEN
   RAISE EXCEPTION 'Đã quá % ngày kể từ khi biên bản được duyệt, không gửi giải trình được nữa', private.v1_explain_days();
  END IF;
 ELSIF v.status <> 'pending' THEN
  RAISE EXCEPTION 'Biên bản này đã bị từ chối hoặc hủy, không cần giải trình';
 END IF;
 PERFORM set_config('brewsip.violation_explain', v.id::text, true);
 UPDATE public.violation_records SET employee_explanation=btrim(_text) WHERE id=v.id;
 PERFORM set_config('brewsip.violation_explain', '', true);
END $$;
CREATE FUNCTION public.brewsip_kiosk_code(_token text, _device text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE k public.kiosk_devices; w bigint := private.v1_qr_window(now()); sname text; dh text;
BEGIN
  IF _token IS NULL OR length(_token) NOT BETWEEN 20 AND 100 THEN RAISE EXCEPTION 'Link máy quầy không đúng'; END IF;
  IF _device IS NULL OR _device !~ '^[A-Za-z0-9_-]{32,100}$' THEN RAISE EXCEPTION 'Trình duyệt này không lưu được khóa máy. Tắt chế độ ẩn danh rồi mở lại link.'; END IF;
  SELECT * INTO k FROM public.kiosk_devices WHERE token_hash = encode(extensions.digest(_token, 'sha256'), 'hex') FOR UPDATE;
  IF NOT FOUND OR k.revoked_at IS NOT NULL THEN RAISE EXCEPTION 'Link máy quầy đã bị thu hồi hoặc không đúng'; END IF;
  SELECT store_name INTO sname FROM public.stores WHERE id=k.store_id AND is_active;
  IF sname IS NULL THEN RAISE EXCEPTION 'Cửa hàng đã ngừng hoạt động'; END IF;
  dh := encode(extensions.digest(_device, 'sha256'), 'hex');
  IF k.bound_hash IS NULL THEN
    UPDATE public.kiosk_devices SET bound_hash=dh, bound_at=now(), last_seen_at=now() WHERE id=k.id;
  ELSIF k.bound_hash <> dh THEN
    RAISE EXCEPTION 'Link này đã gắn với một máy quầy khác nên không hiện mã ở máy này. Nếu đã đổi máy quầy, Owner vào Cài đặt → Máy chấm công → bấm "Mở khóa máy" rồi mở lại link trên máy mới.';
  ELSIF k.last_seen_at IS NULL OR k.last_seen_at < now() - interval '5 minutes' THEN
    UPDATE public.kiosk_devices SET last_seen_at=now() WHERE id=k.id;
  END IF;
  RETURN jsonb_build_object('store_name', sname, 'device_name', k.name,
    'code', k.id::text || '.' || w::text || '.' || private.v1_qr_sig(k.code_key, k.id, w),
    'seconds_left', 30 - (floor(extract(epoch FROM now()))::bigint % 30));
END $_$;
CREATE FUNCTION public.brewsip_kiosk_create(_store uuid, _name text) RETURNS text
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE tok text;
BEGIN
  PERFORM private.v1_require_owner();
  IF NOT EXISTS (SELECT 1 FROM public.stores WHERE id=_store AND is_active) THEN RAISE EXCEPTION 'Cửa hàng không hợp lệ'; END IF;
  IF length(btrim(coalesce(_name,''))) = 0 THEN RAISE EXCEPTION 'Cần tên máy quầy'; END IF;
  tok := translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/=', '-_');
  INSERT INTO public.kiosk_devices(store_id, name, token_hash, code_key, created_by)
  VALUES (_store, btrim(_name), encode(extensions.digest(tok, 'sha256'), 'hex'), extensions.gen_random_bytes(32), auth.uid());
  RETURN tok;
END $$;
CREATE FUNCTION public.brewsip_kiosk_list() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',k.id,'store_id',k.store_id,'store_name',s.store_name,'name',k.name,
    'created_at',k.created_at,'revoked_at',k.revoked_at,'last_seen_at',k.last_seen_at,'bound_at',k.bound_at)
    ORDER BY k.revoked_at NULLS FIRST, s.store_name, k.created_at)
    FROM public.kiosk_devices k JOIN public.stores s ON s.id=k.store_id), '[]'::jsonb);
END $$;
CREATE FUNCTION public.brewsip_kiosk_revoke(_id uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.kiosk_devices SET revoked_at=now(), revoked_by=auth.uid() WHERE id=_id AND revoked_at IS NULL;
END $$;
CREATE FUNCTION public.brewsip_kiosk_unbind(_id uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.kiosk_devices SET bound_hash=NULL, bound_at=NULL WHERE id=_id AND revoked_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy máy quầy đang dùng'; END IF;
END $$;
CREATE FUNCTION public.brewsip_kpi_contract() RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT 8 $$;
CREATE FUNCTION public.brewsip_kpi_decide_split(_id uuid, _action text, _note text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE k public.revenue_kpis%ROWTYPE; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_approve(k.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc người được ủy quyền được duyệt chia thưởng' USING ERRCODE='42501'; END IF;
  IF k.split_status<>'submitted' THEN RAISE EXCEPTION 'Bảng chia thưởng không còn chờ duyệt'; END IF;
  IF k.split_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt bảng chia thưởng do chính mình lập'; END IF;
  IF _action NOT IN ('approve','reject','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  IF _action<>'approve' AND note IS NULL THEN RAISE EXCEPTION 'Cần lý do khi từ chối hoặc yêu cầu chỉnh sửa'; END IF;
  UPDATE public.revenue_kpis SET
    split_status=CASE _action WHEN 'approve' THEN 'approved' WHEN 'reject' THEN 'rejected' ELSE 'changes_requested' END,
    split_decided_by=auth.uid(), split_decided_at=now(), split_note=note,
    split_decided_role=CASE WHEN private.is_owner() THEN 'owner' ELSE 'operating_partner' END, updated_at=now()
  WHERE id=_id;
END $$;
CREATE FUNCTION public.brewsip_kpi_decide_target(_id uuid, _action text, _note text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE k public.revenue_kpis%ROWTYPE; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_approve(k.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc người được ủy quyền được duyệt chỉ tiêu' USING ERRCODE='42501'; END IF;
  IF k.target_status<>'pending' THEN RAISE EXCEPTION 'Chỉ tiêu không còn chờ duyệt'; END IF;
  IF k.set_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt chỉ tiêu do chính mình đề xuất'; END IF;
  IF _action NOT IN ('approve','reject','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  IF _action<>'approve' AND note IS NULL THEN RAISE EXCEPTION 'Cần lý do khi từ chối hoặc yêu cầu chỉnh sửa'; END IF;
  UPDATE public.revenue_kpis SET
    target_status=CASE _action WHEN 'approve' THEN 'approved' WHEN 'reject' THEN 'rejected' ELSE 'changes_requested' END,
    target_decided_by=auth.uid(), target_decided_at=now(), target_note=note,
    target_decided_role=CASE WHEN private.is_owner() THEN 'owner' ELSE 'operating_partner' END, updated_at=now()
  WHERE id=_id;
END $$;
CREATE FUNCTION public.brewsip_kpi_month(_month text, _store uuid DEFAULT NULL::uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
  WITH v AS (
    SELECT s.id, s.store_name,
      CASE WHEN private.v1_kpi_can(s.id, ARRAY['partner','manager']::public.app_role[]) THEN 'full'
           WHEN private.v1_role_exact(s.id, ARRAY['shift_leader']::public.app_role[]) THEN 'leader'
           ELSE 'self' END AS view
    FROM public.stores s
    WHERE _month ~ '^\d{4}-(0[1-9]|1[0-2])$' AND (_store IS NULL OR s.id=_store)
      AND private.v1_store_active(s.id) AND private.has_store_access(s.id)
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'store_id', v.id, 'store_name', v.store_name, 'view', v.view,
    'can_set', private.v1_kpi_can(v.id, ARRAY['partner','manager']::public.app_role[]),
    'can_split', private.v1_kpi_can(v.id, ARRAY['manager']::public.app_role[]),
    'can_approve', private.v1_can_approve(v.id),
    'kpi', CASE WHEN k.id IS NULL THEN NULL
      WHEN v.view IN ('full','leader') THEN to_jsonb(k) || jsonb_build_object(
        'reached', private.v1_kpi_reached(k.target_revenue, k.actual_revenue, k.tiers),
        'set_by_name', private.v1_person_label(k.set_by),
        'target_decided_by_name', private.v1_person_label(k.target_decided_by),
        'split_by_name', private.v1_person_label(k.split_by),
        'split_decided_by_name', private.v1_person_label(k.split_decided_by))
      WHEN k.target_status='approved' THEN jsonb_build_object(
        'id', k.id, 'store_id', k.store_id, 'month', k.month, 'target_revenue', k.target_revenue, 'tiers', k.tiers,
        'target_status', k.target_status, 'split_status', k.split_status,
        'target_decided_by_name', private.v1_person_label(k.target_decided_by), 'target_decided_role', k.target_decided_role,
        'target_decided_at', k.target_decided_at,
        'reached', private.v1_kpi_reached(k.target_revenue, k.actual_revenue, k.tiers))
      ELSE NULL END,
    'shares', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id', b.employee_id, 'employee_name', b.employee_name, 'amount', b.amount, 'deduction', b.deduction, 'note', b.note) ORDER BY b.employee_name)
      FROM public.revenue_bonus_shares b JOIN public.employees e ON e.id=b.employee_id
      WHERE b.kpi_id=k.id AND (v.view='full' OR (e.user_id=auth.uid() AND k.split_status='approved'))), '[]'::jsonb),
    'staff', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id', e.id, 'full_name', e.full_name, 'position', e.position,
        'birthday', coalesce(extract(month FROM e.date_of_birth)::int = split_part(_month,'-',2)::int, false),
        'birth_day', extract(day FROM e.date_of_birth)::int,
        'eligible', private.v1_employee_rank(e.id) < 30,
        'self', e.user_id = auth.uid()) ORDER BY e.full_name)
      FROM public.employees e WHERE e.store_id=v.id AND e.status='active' AND (v.view='full' OR e.user_id=auth.uid())), '[]'::jsonb)
  ) ORDER BY v.store_name), '[]'::jsonb)
  FROM v LEFT JOIN public.revenue_kpis k ON k.store_id=v.id AND k.month=_month
$_$;
CREATE FUNCTION public.brewsip_kpi_save_split(_id uuid, _shares jsonb, _submit boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE k public.revenue_kpis%ROWTYPE; pool numeric; total numeric; own boolean := private.is_owner();
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_kpi_can(k.store_id, ARRAY['manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý, Operating Partner hoặc Owner được chia thưởng' USING ERRCODE='42501';
  END IF;
  IF k.target_status<>'approved' OR k.actual_revenue IS NULL THEN RAISE EXCEPTION 'Cần chỉ tiêu đã duyệt và doanh thu thực tế trước khi chia thưởng'; END IF;
  IF k.split_status IN ('submitted','approved') THEN RAISE EXCEPTION 'Bảng chia thưởng đã gửi duyệt'; END IF;
  IF jsonb_typeof(_shares) <> 'array' OR jsonb_array_length(_shares) > 200 THEN RAISE EXCEPTION 'Danh sách chia thưởng không hợp lệ'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(_shares) x
             WHERE jsonb_typeof(x->'amount') <> 'number' OR (x->>'amount')::numeric < 0
                OR NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id::text = x->>'employee_id' AND e.store_id=k.store_id AND e.status='active')) THEN
    RAISE EXCEPTION 'Chỉ chia cho nhân viên đang làm tại cửa hàng, số tiền từ 0';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(_shares) x JOIN public.employees e ON e.id::text = x->>'employee_id'
             WHERE private.v1_employee_rank(e.id) >= 30) THEN
    RAISE EXCEPTION 'Quản lý, Operating Partner, Partner và Owner không được chia quỹ thưởng cửa hàng';
  END IF;
  IF (SELECT count(DISTINCT x->>'employee_id') FROM jsonb_array_elements(_shares) x) <> jsonb_array_length(_shares) THEN
    RAISE EXCEPTION 'Mỗi nhân viên chỉ một dòng';
  END IF;
  pool := (private.v1_kpi_reached(k.target_revenue, k.actual_revenue, k.tiers)->>'pool')::numeric;
  SELECT coalesce(sum(round((x->>'amount')::numeric)),0) INTO total FROM jsonb_array_elements(_shares) x;
  IF total > pool THEN RAISE EXCEPTION 'Tổng chia (%) vượt quỹ thưởng (%)', total, pool; END IF;
  IF _submit AND total = 0 AND pool > 0 THEN RAISE EXCEPTION 'Chưa chia tiền cho ai'; END IF;
  DELETE FROM public.revenue_bonus_shares WHERE kpi_id=_id;
  INSERT INTO public.revenue_bonus_shares(kpi_id, employee_id, employee_name, amount, note)
  SELECT _id, e.id, e.full_name, round((x->>'amount')::numeric), nullif(left(btrim(coalesce(x->>'note','')),500),'')
  FROM jsonb_array_elements(_shares) x JOIN public.employees e ON e.id::text = x->>'employee_id';
  UPDATE public.revenue_kpis SET split_status=CASE WHEN _submit AND own THEN 'approved' WHEN _submit THEN 'submitted' ELSE 'draft' END,
    split_by=auth.uid(), split_at=now(),
    split_decided_by=CASE WHEN _submit AND own THEN auth.uid() END,
    split_decided_at=CASE WHEN _submit AND own THEN now() END,
    split_decided_role=CASE WHEN _submit AND own THEN 'owner' END,
    split_note=CASE WHEN _submit THEN NULL ELSE k.split_note END, updated_at=now()
  WHERE id=_id;
END $$;
CREATE FUNCTION public.brewsip_kpi_set_actual(_id uuid, _actual numeric) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE k public.revenue_kpis%ROWTYPE;
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_kpi_can(k.store_id, ARRAY['manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Không có quyền nhập doanh thu cửa hàng này' USING ERRCODE='42501';
  END IF;
  IF k.target_status<>'approved' THEN RAISE EXCEPTION 'Chỉ tiêu chưa được Owner duyệt'; END IF;
  IF k.split_status IN ('submitted','approved') THEN RAISE EXCEPTION 'Đã gửi chia thưởng, không sửa doanh thu được'; END IF;
  IF _actual IS NULL OR _actual < 0 THEN RAISE EXCEPTION 'Nhập doanh thu thực tế'; END IF;
  UPDATE public.revenue_kpis SET actual_revenue=round(_actual), actual_by=auth.uid(), actual_at=now(), updated_at=now() WHERE id=_id;
END $$;
CREATE FUNCTION public.brewsip_kpi_set_target(_store uuid, _month text, _target numeric, _tiers jsonb, _submit boolean DEFAULT true) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE k public.revenue_kpis%ROWTYPE; clean jsonb; own boolean := private.is_owner(); r uuid; st text;
BEGIN
  IF NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Owner, Partner, Operating Partner hoặc Quản lý được đặt chỉ tiêu' USING ERRCODE='42501';
  END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF _target IS NULL OR _target < 1 THEN RAISE EXCEPTION 'Nhập chỉ tiêu doanh thu'; END IF;
  clean := private.v1_kpi_clean_tiers(_tiers);
  st := CASE WHEN NOT coalesce(_submit, true) THEN 'draft' WHEN own THEN 'approved' ELSE 'pending' END;
  SELECT * INTO k FROM public.revenue_kpis WHERE store_id=_store AND month=_month FOR UPDATE;
  IF FOUND THEN
    IF k.split_status IN ('submitted','approved') THEN RAISE EXCEPTION 'Đã chia thưởng tháng này, không sửa chỉ tiêu được'; END IF;
    IF k.target_status='approved' AND NOT own THEN RAISE EXCEPTION 'Chỉ tiêu đã được duyệt; chỉ Owner sửa được'; END IF;
    UPDATE public.revenue_kpis SET target_revenue=round(_target), tiers=clean,
      target_status=st, set_by=auth.uid(), set_at=now(),
      target_decided_by=CASE WHEN st='approved' THEN auth.uid() END, target_decided_at=CASE WHEN st='approved' THEN now() END,
      target_decided_role=CASE WHEN st='approved' THEN 'owner' END,
      target_note=CASE WHEN st='draft' THEN k.target_note END, updated_at=now()
    WHERE id=k.id RETURNING id INTO r;
  ELSE
    INSERT INTO public.revenue_kpis(store_id, month, target_revenue, tiers, target_status, set_by, target_decided_by, target_decided_at, target_decided_role)
    VALUES (_store, _month, round(_target), clean, st, auth.uid(),
      CASE WHEN st='approved' THEN auth.uid() END, CASE WHEN st='approved' THEN now() END, CASE WHEN st='approved' THEN 'owner' END)
    RETURNING id INTO r;
  END IF;
  RETURN r;
END $_$;
CREATE FUNCTION public.brewsip_login_contract() RETURNS integer
    LANGUAGE sql IMMUTABLE
    AS $$ SELECT 28 $$;
CREATE FUNCTION public.brewsip_login_status(_employees uuid[]) RETURNS TABLE(employee_id uuid, has_login boolean, login text, login_kind text, must_change boolean, can_manage boolean, phone_ok boolean)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
CREATE FUNCTION public.brewsip_multistore_contract() RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT 23 $$;
CREATE FUNCTION public.brewsip_my_attendance(_from date, _to date) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF NOT private.is_active_user() THEN RETURN '[]'::jsonb; END IF;
  PERFORM private.v1_att_roll(e.id) FROM public.employees e WHERE e.user_id=auth.uid();
  RETURN (SELECT coalesce(jsonb_agg(private.v1_att_json(r) ORDER BY r.work_date DESC, r.check_in_at DESC), '[]'::jsonb)
    FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id AND e.user_id=auth.uid()
    WHERE r.work_date BETWEEN _from AND least(_to, _from + 62));
END $$;
CREATE FUNCTION public.brewsip_my_bonus_history() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT coalesce(jsonb_agg(x ORDER BY x->>'month' DESC), '[]'::jsonb) FROM (
    SELECT jsonb_build_object('month', k.month, 'store_name', s.store_name, 'amount', b.amount,
      'deduction', b.deduction, 'note', b.note, 'approved_at', k.split_decided_at) x
    FROM public.revenue_bonus_shares b
    JOIN public.employees e ON e.id=b.employee_id AND e.user_id=auth.uid()
    JOIN public.revenue_kpis k ON k.id=b.kpi_id AND k.split_status='approved'
    JOIN public.stores s ON s.id=k.store_id
    WHERE private.is_active_user()
    ORDER BY k.month DESC LIMIT 36) q $$;
CREATE FUNCTION public.brewsip_my_kpi_month(_month text) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE me public.employees; s record; p jsonb; out jsonb := '[]'::jsonb;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' OR NOT private.is_active_user() THEN RETURN out; END IF;
  SELECT * INTO me FROM public.employees WHERE user_id = auth.uid() LIMIT 1;
  IF me.id IS NULL THEN RETURN out; END IF;
  FOR s IN SELECT st.id, st.store_name FROM public.stores st
           WHERE private.v1_store_active(st.id) AND (st.id = me.store_id OR private.v1_works_at(me.id, st.id))
           ORDER BY (st.id = me.store_id) DESC, st.store_name LOOP
    p := private.v1_kpi_people(s.id, _month, me.id)->0; -- 56: only the caller
    IF p IS NULL THEN CONTINUE; END IF;
    out := out || jsonb_build_object(
      'store_id', s.id, 'store_name', s.store_name, 'month', _month,
      'kpi_score', p->'kpi_score', 'checklist_score', p->'checklist_score',
      'tasks_done', p->'tasks_done', 'tasks_assigned', p->'tasks_assigned',
      'violation_points', p->'violation_points', 'violations', coalesce(p->'violations', '[]'::jsonb),
      'coef', p->'coef', 'coef_bands', private.v1_bonus_settings(s.id)->'coef_bands',
      'late_count', p->'late_count', 'eligible', p->'eligible', 'ineligible_reason', p->'ineligible_reason');
  END LOOP;
  RETURN out;
END $_$;
CREATE FUNCTION public.brewsip_my_pay_month(_month text) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE me public.employees; st public.payroll_settings; today date := private.v1_now_vn()::date;
  d0 date; d1 date; upto date; dim int;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF NOT private.is_active_user() THEN RETURN '[]'::jsonb; END IF;
  SELECT * INTO me FROM public.employees WHERE user_id = auth.uid() LIMIT 1;
  IF me.id IS NULL THEN RETURN '[]'::jsonb; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD'); d1 := (d0 + interval '1 month')::date - 1;
  IF d0 > today THEN RETURN '[]'::jsonb; END IF;
  upto := least(d1, today); dim := d1 - d0 + 1;
  SELECT * INTO st FROM public.payroll_settings LIMIT 1;
  -- 55: same calculation as Bảng lương, up to today.
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
        'store_id', s.id, 'store_name', s.store_name, 'home', s.id = me.store_id,
        'position', private.v1_position_at(me.id, s.id),
        'base_salary', p.salary, 'hourly_rate', p.rate, 'up_to', upto, 'days', p.base_days, 'days_in_month', dim,
        'base_earned', p.base_earned, 'hours', p.hours, 'hour_pay', p.hour_pay,
        'ot_hours', p.ot_hours, 'ot_pay', round(p.ot_base * st.ot_multiplier),
        'earned', p.base_earned + p.hour_pay + round(p.ot_base * st.ot_multiplier), 'pay_note', p.pay_note,
        'advance', (SELECT coalesce(sum(v.amount), 0) FROM public.salary_advances v
                    WHERE v.employee_id = me.id AND v.store_id = s.id AND v.month = _month AND v.status = 'approved'))
      ORDER BY (s.id = me.store_id) DESC, s.store_name)
    FROM public.stores s CROSS JOIN LATERAL private.v1_pay_calc(me.id, s.id, d0, upto) p
    WHERE (s.id = me.store_id OR private.v1_works_at(me.id, s.id)
        OR EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.employee_id = me.id AND r.store_id = s.id AND r.work_date BETWEEN d0 AND upto)
        OR EXISTS (SELECT 1 FROM private.employee_home_history h WHERE h.employee_id = me.id AND h.old_store_id = s.id AND h.from_date > d0))
      AND (p.salary > 0 OR p.rate > 0 OR p.base_earned > 0 OR p.hours > 0)
      AND (s.id = me.store_id OR private.v1_works_at(me.id, s.id) OR p.base_earned > 0 OR p.hours > 0)
  ), '[]'::jsonb);
END
$_$;
CREATE FUNCTION public.brewsip_my_payslips() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT coalesce(jsonb_agg(private.v1_pay_line_json(l) || jsonb_build_object('month', s.month, 'store_name', st.store_name)
    ORDER BY s.month DESC), '[]'::jsonb)
  FROM public.payroll_lines l JOIN public.payroll_sheets s ON s.id=l.sheet_id AND s.status='approved'
  JOIN public.stores st ON st.id=s.store_id
  JOIN public.employees e ON e.id=l.employee_id AND e.user_id=auth.uid()
  WHERE private.is_active_user()
$$;
CREATE FUNCTION public.brewsip_my_shifts(_from date, _to date) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',a.id,'date',a.work_date,'store_id',a.store_id,'store_name',s.store_name,
    'shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI'),
    'extra',a.extra,'seen',a.seen_at IS NOT NULL,'leave_reason',a.leave_reason)
    ORDER BY a.work_date, a.start_time), '[]'::jsonb)
  FROM public.schedule_assignments a
  JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
  JOIN public.employees e ON e.id=a.employee_id AND e.user_id=auth.uid()
  JOIN public.stores s ON s.id=a.store_id
  WHERE private.is_active_user() AND a.work_date BETWEEN _from AND least(_to, _from + 62)
$$;
CREATE FUNCTION public.brewsip_on_shift(_store uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT jsonb_build_object('on_shift', private.v1_on_shift(_store),
    'required', NOT private.v1_sched_admin(_store) AND EXISTS (SELECT 1 FROM public.kiosk_devices k WHERE k.store_id=_store AND k.revoked_at IS NULL))
  WHERE private.is_active_user()
$$;
CREATE FUNCTION public.brewsip_operational_progress(_store uuid DEFAULT NULL::uuid) RETURNS jsonb
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$
 SELECT jsonb_build_object(
 'assigned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND (_store IS NULL OR m.store_id=_store)),
 'learned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND (_store IS NULL OR m.store_id=_store) AND EXISTS(SELECT 1 FROM public.training_completions c WHERE c.material_id=m.id AND c.material_revision=m.revision AND c.user_id=auth.uid())),
 'today_runs',(SELECT count(*) FROM public.checklist_shift_runs r WHERE r.run_date=(now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AND (_store IS NULL OR r.store_id=_store)),
 'today_done',(SELECT count(*) FROM public.checklist_shift_runs r WHERE r.run_date=(now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AND r.status='completed' AND (_store IS NULL OR r.store_id=_store)))
$$;
CREATE FUNCTION public.brewsip_operations_contract() RETURNS integer
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$ SELECT 2 $$;
CREATE FUNCTION public.brewsip_password_changed() RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  UPDATE auth.users SET raw_app_meta_data = raw_app_meta_data - 'must_change_password', updated_at=now()
   WHERE id=auth.uid() AND raw_app_meta_data ? 'must_change_password'
     -- 56: only when the stored password is no longer the temporary one.
     AND NOT EXISTS (SELECT 1 FROM private.login_temp_marks t WHERE t.user_id=auth.uid() AND t.mark=md5(auth.users.encrypted_password));
$$;
CREATE FUNCTION public.brewsip_payroll_contract() RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT 20 $$;
CREATE FUNCTION public.brewsip_payroll_decide(_id uuid, _action text, _note text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE sh public.payroll_sheets; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  SELECT * INTO sh FROM public.payroll_sheets WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_pay_approver(sh.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc Partner được duyệt bảng lương' USING ERRCODE='42501'; END IF;
  IF sh.status<>'submitted' THEN RAISE EXCEPTION 'Bảng lương không còn chờ duyệt'; END IF;
  IF sh.prepared_by=auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt bảng lương do chính mình lập'; END IF;
  IF _action NOT IN ('approve','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  IF _action<>'approve' AND note IS NULL THEN RAISE EXCEPTION 'Cần lý do khi yêu cầu chỉnh sửa'; END IF;
  UPDATE public.payroll_sheets SET status=CASE WHEN _action='approve' THEN 'approved' ELSE 'changes_requested' END,
    decided_by=auth.uid(), decided_at=now(), decision_note=note, updated_at=now() WHERE id=_id;
END $$;
CREATE FUNCTION public.brewsip_payroll_month(_store uuid, _month text) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE sh public.payroll_sheets; adm boolean := private.v1_pay_admin(_store); lines jsonb;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF NOT private.has_store_access(_store) AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không có quyền xem cửa hàng này' USING ERRCODE='42501'; END IF;
  SELECT * INTO sh FROM public.payroll_sheets WHERE store_id=_store AND month=_month;
  IF sh.id IS NOT NULL AND (adm OR sh.status='approved') THEN
    SELECT coalesce(jsonb_agg(private.v1_pay_line_json(l) ORDER BY l.employee_name), '[]') INTO lines
    FROM public.payroll_lines l WHERE l.sheet_id=sh.id AND private.v1_pay_visible_at(l.employee_id, _store)
      AND (adm OR EXISTS (SELECT 1 FROM public.employees e WHERE e.id=l.employee_id AND e.user_id=auth.uid()));
  ELSIF adm THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('employee_id', c.employee_id, 'full_name', c.employee_name, 'pay_type', c.pay_type,
      'hourly_rate', c.hourly_rate, 'base_salary', c.base_salary, 'hours', c.hours, 'ot_hours', c.ot_hours,
      'base_pay', c.base_pay, 'ot_pay', c.ot_pay, 'meal_count', c.meal_count, 'meal_pay', c.meal_pay, 'bonus', c.bonus,
      'advance', c.advance, 'adjust', 0, 'adjust_reason', NULL, 'pay_note', c.pay_note,
      'total', c.base_pay + c.ot_pay + c.meal_pay + c.bonus - c.advance) ORDER BY c.employee_name), '[]')
    INTO lines FROM private.v1_payroll_rows(_store, _month) c WHERE private.v1_pay_visible_at(c.employee_id, _store);
  ELSE
    lines := '[]';
  END IF;
  RETURN jsonb_build_object(
    'store_id', _store, 'month', _month, 'can_prepare', adm, 'can_approve', private.v1_pay_approver(_store),
    'settings', (SELECT jsonb_build_object('meal_allowance', meal_allowance, 'meal_min_hours', meal_min_hours, 'ot_multiplier', ot_multiplier) FROM public.payroll_settings),
    'bonus_status', (SELECT status FROM public.monthly_bonus_sheets WHERE store_id=_store AND month=_month),
    'sheet', CASE WHEN sh.id IS NULL OR NOT (adm OR sh.status='approved') THEN NULL ELSE jsonb_build_object(
      'id', sh.id, 'status', sh.status, 'settings', sh.settings_snapshot, 'bonus_status', sh.bonus_status,
      'prepared_by_name', private.v1_person_label(sh.prepared_by), 'prepared_at', sh.prepared_at,
      'decided_by_name', private.v1_person_label(sh.decided_by), 'decided_at', sh.decided_at, 'decision_note', sh.decision_note,
      'reopened_by_name', private.v1_person_label(sh.reopened_by), 'reopened_at', sh.reopened_at, 'reopen_reason', sh.reopen_reason) END,
    'lines', lines);
END $_$;
CREATE FUNCTION public.brewsip_payroll_reopen(_id uuid, _reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.payroll_sheets WHERE id=_id AND private.v1_pay_approver(store_id)) THEN
    RAISE EXCEPTION 'Chỉ Owner hoặc Partner được mở lại bảng lương' USING ERRCODE='42501';
  END IF;
  IF length(btrim(coalesce(_reason,''))) = 0 THEN RAISE EXCEPTION 'Cần ghi lý do mở lại'; END IF;
  UPDATE public.payroll_sheets SET status='draft', reopened_by=auth.uid(), reopened_at=now(), reopen_reason=btrim(_reason), updated_at=now()
  WHERE id=_id AND status='approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ mở lại được bảng lương đã chốt'; END IF;
END $$;
CREATE FUNCTION public.brewsip_payroll_save(_store uuid, _month text, _adjust jsonb, _submit boolean) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE sh public.payroll_sheets; c record; a jsonb; adj numeric; why text;
BEGIN
  IF NOT private.v1_pay_admin(_store) THEN RAISE EXCEPTION 'Chỉ người được xem lương của cửa hàng mới lập được bảng lương' USING ERRCODE='42501'; END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  SELECT * INTO sh FROM public.payroll_sheets WHERE store_id=_store AND month=_month FOR UPDATE;
  IF sh.id IS NOT NULL AND sh.status IN ('submitted','approved') THEN
    RAISE EXCEPTION 'Bảng lương đang chờ duyệt hoặc đã chốt, không sửa được';
  END IF;
  IF _submit AND EXISTS (SELECT 1 FROM public.salary_advances v WHERE v.store_id=_store AND v.month=_month AND v.status='pending') THEN
    RAISE EXCEPTION 'Còn yêu cầu ứng lương đang chờ duyệt trong tháng này; duyệt hoặc từ chối trước khi gửi bảng lương';
  END IF;
  IF _submit THEN PERFORM private.v1_require_no_pending(_store, _month); END IF;
  IF sh.id IS NULL THEN
    INSERT INTO public.payroll_sheets(store_id, month, settings_snapshot, prepared_by)
    VALUES (_store, _month, '{}'::jsonb, auth.uid()) RETURNING * INTO sh;
  END IF;
  -- 55: people who no longer have anything to be paid here leave the sheet.
  DELETE FROM public.payroll_lines l WHERE l.sheet_id=sh.id
    AND NOT EXISTS (SELECT 1 FROM private.v1_payroll_people(_store, _month) p WHERE p.employee_id=l.employee_id);
  FOR c IN SELECT * FROM private.v1_payroll_rows(_store, _month) LOOP
    a := (SELECT x FROM jsonb_array_elements(coalesce(_adjust,'[]'::jsonb)) x WHERE x->>'employee_id' = c.employee_id::text LIMIT 1);
    IF a IS NOT NULL THEN
      adj := round(coalesce((a->>'adjust')::numeric, 0)); why := nullif(btrim(coalesce(a->>'reason','')),'');
      IF adj <> 0 AND why IS NULL THEN RAISE EXCEPTION 'Cần ghi lý do cho khoản cộng/trừ của %', c.employee_name; END IF;
    ELSE
      SELECT l.adjust, l.adjust_reason INTO adj, why FROM public.payroll_lines l WHERE l.sheet_id=sh.id AND l.employee_id=c.employee_id;
      adj := coalesce(adj, 0);
    END IF;
    INSERT INTO public.payroll_lines AS l (sheet_id, employee_id, employee_name, pay_type, hourly_rate, base_salary, hours, ot_hours,
      base_pay, ot_pay, meal_count, meal_pay, bonus, advance, adjust, adjust_reason, pay_note, total)
    VALUES (sh.id, c.employee_id, c.employee_name, c.pay_type, c.hourly_rate, c.base_salary, c.hours, c.ot_hours,
      c.base_pay, c.ot_pay, c.meal_count, c.meal_pay, c.bonus, c.advance, adj, CASE WHEN adj = 0 THEN NULL ELSE why END, c.pay_note,
      c.base_pay + c.ot_pay + c.meal_pay + c.bonus - c.advance + adj)
    ON CONFLICT (sheet_id, employee_id) DO UPDATE SET employee_name=EXCLUDED.employee_name, pay_type=EXCLUDED.pay_type,
      hourly_rate=EXCLUDED.hourly_rate, base_salary=EXCLUDED.base_salary, hours=EXCLUDED.hours, ot_hours=EXCLUDED.ot_hours,
      base_pay=EXCLUDED.base_pay, ot_pay=EXCLUDED.ot_pay, meal_count=EXCLUDED.meal_count, meal_pay=EXCLUDED.meal_pay,
      bonus=EXCLUDED.bonus, advance=EXCLUDED.advance, adjust=EXCLUDED.adjust, adjust_reason=EXCLUDED.adjust_reason, pay_note=EXCLUDED.pay_note, total=EXCLUDED.total;
  END LOOP;
  IF _submit THEN
    SELECT string_agg(l.employee_name, ', ' ORDER BY l.employee_name) INTO why FROM public.payroll_lines l
    WHERE l.sheet_id=sh.id AND l.pay_type='none' AND l.hours + l.ot_hours > 0;
    IF why IS NOT NULL THEN RAISE EXCEPTION 'Có giờ làm nhưng chưa nhập lương: %. Nhập lương ở Nhân sự rồi gửi lại.', left(why, 400); END IF;
    SELECT string_agg(l.employee_name, ', ' ORDER BY l.employee_name) INTO why FROM public.payroll_lines l WHERE l.sheet_id=sh.id AND l.total < 0;
    IF why IS NOT NULL THEN RAISE EXCEPTION 'Thực nhận đang âm: %. Kiểm tra tiền đã ứng và khoản cộng/trừ.', left(why, 400); END IF;
  END IF;
  UPDATE public.payroll_sheets SET
    settings_snapshot=(SELECT to_jsonb(s) - 'id' - 'updated_by' - 'updated_at' FROM public.payroll_settings s),
    bonus_status=(SELECT status FROM public.monthly_bonus_sheets WHERE store_id=_store AND month=_month),
    status=CASE WHEN _submit THEN 'submitted' ELSE 'draft' END,
    prepared_by=auth.uid(), prepared_at=now(), updated_at=now()
  WHERE id=sh.id;
  RETURN sh.id;
END $_$;
CREATE FUNCTION public.brewsip_payroll_settings() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT jsonb_build_object('meal_allowance', meal_allowance, 'meal_min_hours', meal_min_hours, 'ot_multiplier', ot_multiplier,
    'advance_percent', advance_percent, 'advance_from_day', advance_from_day, 'advance_per_month', advance_per_month,
    'can_edit', private.is_owner())
  FROM public.payroll_settings WHERE private.is_active_user()
$$;
CREATE FUNCTION public.brewsip_payroll_settings_save(_meal numeric, _min_hours numeric, _ot numeric) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.payroll_settings SET meal_allowance=round(_meal), meal_min_hours=_min_hours, ot_multiplier=_ot,
    updated_by=auth.uid(), updated_at=now()
  WHERE id IS NOT NULL;
END $$;
CREATE FUNCTION public.brewsip_performance(_store uuid, _employee uuid, _from date, _to date, _page integer DEFAULT 1) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE result jsonb;
BEGIN
 IF NOT private.is_active_user() OR _from IS NULL OR _to IS NULL OR _from>_to OR _to-_from>366 OR _page NOT BETWEEN 1 AND 10000 THEN RAISE EXCEPTION 'Invalid KPI range or account'; END IF;
 IF _store IS NOT NULL AND NOT (private.v1_store_active(_store) AND private.has_store_access(_store)) THEN RAISE EXCEPTION 'Store access denied'; END IF;
 IF _employee IS NOT NULL AND NOT private.v1_performance_visible(_employee) THEN RAISE EXCEPTION 'Employee access denied'; END IF;
 WITH visible AS MATERIALIZED (SELECT e.id,e.full_name,e.store_id,e.status FROM public.employees e WHERE private.v1_performance_visible(e.id) AND (_store IS NULL OR e.store_id=_store) AND (_employee IS NULL OR e.id=_employee)),
 page_rows AS (SELECT e.id FROM visible e ORDER BY e.full_name,e.id LIMIT 25 OFFSET (_page-1)*25),
 store_scope AS (SELECT s.id FROM public.stores s WHERE private.v1_store_active(s.id) AND private.has_store_access(s.id) AND (_store IS NULL OR s.id=_store) AND (_employee IS NULL OR EXISTS(SELECT 1 FROM visible e WHERE e.store_id=s.id))),
 per_person AS MATERIALIZED (SELECT e.id,e.store_id,private.v1_employee_metrics(e.id,_from,_to) m FROM visible e)
 SELECT jsonb_build_object('count',(SELECT count(*) FROM visible),'rows',coalesce((SELECT jsonb_agg(private.v1_employee_metrics(p.id,_from,_to)) FROM page_rows p),'[]'::jsonb),
 'watchlist',coalesce((SELECT jsonb_agg(t.m) FROM (SELECT p.m FROM per_person p WHERE (p.m->>'pending')::int>0 OR (p.m->>'approved')::int>0 ORDER BY (p.m->>'pending')::int DESC,p.id LIMIT 20) t),'[]'::jsonb),
 'stores',coalesce((SELECT jsonb_agg(jsonb_build_object('store_id',s.id,
 'active_employees',(SELECT count(*) FROM visible e WHERE e.store_id=s.id AND e.status='active'),
 'runs',(SELECT count(*) FROM public.checklist_shift_runs r WHERE r.store_id=s.id AND r.run_date BETWEEN _from AND _to),
 'completed_runs',(SELECT count(*) FROM public.checklist_shift_runs r WHERE r.store_id=s.id AND r.run_date BETWEEN _from AND _to AND r.status='completed'),
 'today_runs',(SELECT count(*) FROM public.checklist_shift_runs r WHERE r.store_id=s.id AND r.run_date=(now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date),
 'today_done',(SELECT count(*) FROM public.checklist_shift_runs r WHERE r.store_id=s.id AND r.run_date=(now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AND r.status='completed'),
 'training_assigned',(SELECT coalesce(sum((p.m->>'training_assigned')::int),0) FROM per_person p WHERE p.store_id=s.id),
 'training_completed',(SELECT coalesce(sum((p.m->>'training_completed')::int),0) FROM per_person p WHERE p.store_id=s.id),
 'training_historical_completed',(SELECT count(*) FROM public.training_completions c WHERE c.store_id=s.id AND (c.completed_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date BETWEEN _from AND _to AND (_employee IS NULL OR EXISTS(SELECT 1 FROM public.employees e WHERE e.id=_employee AND e.user_id=c.user_id)) AND (private.has_store_role(s.id,ARRAY['partner','manager']::public.app_role[]) OR c.user_id=auth.uid())),
 'pending',(SELECT count(*) FROM public.violation_records v WHERE v.store_id=s.id AND v.incident_date BETWEEN _from AND _to AND (_employee IS NULL OR v.employee_id=_employee) AND (private.has_store_role(s.id,ARRAY['partner','manager']::public.app_role[]) OR private.is_own_employee(v.employee_id)) AND v.status='pending'),
 'approved',(SELECT count(*) FROM public.violation_records v WHERE v.store_id=s.id AND v.incident_date BETWEEN _from AND _to AND (_employee IS NULL OR v.employee_id=_employee) AND (private.has_store_role(s.id,ARRAY['partner','manager']::public.app_role[]) OR private.is_own_employee(v.employee_id)) AND v.status='approved'),
 'points',(SELECT coalesce(sum((v.rule_snapshot->>'point_deduction')::int),0) FROM public.violation_records v WHERE v.store_id=s.id AND v.incident_date BETWEEN _from AND _to AND (_employee IS NULL OR v.employee_id=_employee) AND (private.has_store_role(s.id,ARRAY['partner','manager']::public.app_role[]) OR private.is_own_employee(v.employee_id)) AND v.status='approved'))) FROM store_scope s),'[]'::jsonb)) INTO result;
 RETURN result;
END $$;
CREATE FUNCTION public.brewsip_performance_colleagues(_store uuid DEFAULT NULL::uuid) RETURNS TABLE(id uuid, full_name text, store_id uuid, own boolean)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  WITH s AS MATERIALIZED (
    SELECT st.id, private.has_store_role(st.id, ARRAY['partner','manager','shift_leader']::public.app_role[]) AS sees
    FROM public.stores st WHERE (_store IS NULL OR st.id=_store) AND private.v1_store_active(st.id)),
  w AS (
    SELECT e.id, e.store_id, 0 AS ord FROM public.employees e
    UNION ALL SELECT l.employee_id, l.store_id, 1 FROM public.employee_store_links l),
  x AS (
    SELECT DISTINCT ON (e.id) e.id, e.full_name, w.store_id, coalesce(e.user_id=auth.uid(), false) AS own
    FROM w JOIN s ON s.id=w.store_id JOIN public.employees e ON e.id=w.id
    WHERE s.sees OR e.user_id=auth.uid() ORDER BY e.id, w.ord, w.store_id)
  SELECT x.id, x.full_name, x.store_id, x.own FROM x ORDER BY x.full_name, x.id LIMIT 501
$$;
CREATE FUNCTION public.brewsip_performance_contract() RETURNS integer
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$ SELECT 3 $$;
CREATE FUNCTION public.brewsip_person_names(_ids uuid[]) RETURNS TABLE(user_id uuid, full_name text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT e.user_id, e.full_name FROM public.employees e
  WHERE private.is_active_user() AND e.user_id = ANY(_ids[1:200])
    AND (e.user_id=auth.uid() OR private.has_store_access(e.store_id))
  UNION ALL
  SELECT r.user_id, 'Chủ thương hiệu' FROM public.user_roles r
  WHERE private.is_active_user() AND r.role='owner' AND r.user_id = ANY(_ids[1:200])
    AND NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.user_id=r.user_id)
$$;
CREATE FUNCTION public.brewsip_propose_raise(_employee uuid, _base numeric, _hourly numeric, _reason text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE e public.employees%ROWTYPE; c public.employee_compensation%ROWTYPE; r uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF NOT FOUND OR e.status<>'active' OR NOT private.v1_raise_can_propose(e.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý, Partner, Operating Partner hoặc Owner được đề xuất tăng lương cho nhân viên đang làm' USING ERRCODE='42501'; END IF;
  IF e.user_id=auth.uid() THEN RAISE EXCEPTION 'Không tự đề xuất tăng lương cho chính mình' USING ERRCODE='42501'; END IF;
  IF _base IS NULL AND _hourly IS NULL THEN RAISE EXCEPTION 'Nhập mức lương đề xuất'; END IF;
  IF length(btrim(coalesce(_reason,''))) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'Cần lý do đề xuất'; END IF;
  IF EXISTS (SELECT 1 FROM public.raise_proposals WHERE employee_id=_employee AND status IN ('pending','changes_requested')) THEN RAISE EXCEPTION 'Nhân viên này đã có đề xuất đang mở'; END IF;
  SELECT * INTO c FROM public.employee_compensation WHERE employee_id=_employee;
  INSERT INTO public.raise_proposals(employee_id, store_id, employee_name, proposed_by, current_base_salary, current_hourly_rate, proposed_base_salary, proposed_hourly_rate, reason, facts)
  VALUES (e.id, e.store_id, e.full_name, auth.uid(), c.base_salary, c.hourly_rate, _base, _hourly, btrim(_reason), private.v1_raise_snapshot(e.id))
  RETURNING id INTO r;
  RETURN r;
END $$;
CREATE FUNCTION public.brewsip_propose_raise_add(_employee uuid, _id uuid, _hourly_add numeric, _base_pct numeric, _reason text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE e public.employees%ROWTYPE; c public.employee_compensation%ROWTYPE; p public.raise_proposals%ROWTYPE;
  nh numeric; nb numeric; f jsonb; r uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF NOT FOUND OR e.status<>'active' OR NOT private.v1_raise_can_propose_for(e.id) THEN
    RAISE EXCEPTION 'Bạn không được đề xuất tăng lương cho người này' USING ERRCODE='42501'; END IF;
  IF e.user_id=auth.uid() THEN RAISE EXCEPTION 'Không tự đề xuất tăng lương cho chính mình' USING ERRCODE='42501'; END IF;
  IF length(btrim(coalesce(_reason,''))) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'Cần lý do đề xuất'; END IF;
  IF (_hourly_add IS NULL) = (_base_pct IS NULL) THEN RAISE EXCEPTION 'Nhập mức tăng đề xuất'; END IF;
  IF _hourly_add NOT BETWEEN 1 AND 100000 OR _base_pct <= 0 OR _base_pct > 50 THEN
    RAISE EXCEPTION 'Mức tăng không hợp lệ: tối đa 100.000đ/giờ hoặc 50%%'; END IF;
  SELECT * INTO c FROM public.employee_compensation WHERE employee_id=e.id;
  IF _hourly_add IS NOT NULL THEN
    IF coalesce(c.hourly_rate, 0) <= 0 THEN RAISE EXCEPTION 'Nhân viên này chưa có lương theo giờ, nhờ Owner hoặc Partner nhập lương trước'; END IF;
    nh := c.hourly_rate + round(_hourly_add);
  ELSE
    IF coalesce(c.base_salary, 0) <= 0 THEN RAISE EXCEPTION 'Nhân viên này chưa có lương tháng, nhờ Owner hoặc Partner nhập lương trước'; END IF;
    nb := round(c.base_salary * (1 + _base_pct / 100), -3);
  END IF;
  f := private.v1_raise_snapshot(e.id) || jsonb_build_object('add', jsonb_build_object('hourly', round(_hourly_add), 'base_pct', _base_pct));
  IF _id IS NULL THEN
    IF EXISTS (SELECT 1 FROM public.raise_proposals WHERE employee_id=e.id AND status IN ('pending','changes_requested')) THEN
      RAISE EXCEPTION 'Nhân viên này đã có đề xuất đang mở'; END IF;
    INSERT INTO public.raise_proposals(employee_id, store_id, employee_name, proposed_by, current_base_salary, current_hourly_rate, proposed_base_salary, proposed_hourly_rate, reason, facts)
    VALUES (e.id, e.store_id, e.full_name, auth.uid(), c.base_salary, c.hourly_rate, nb, nh, btrim(_reason), f)
    RETURNING id INTO r;
    RETURN r;
  END IF;
  SELECT * INTO p FROM public.raise_proposals WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR p.proposed_by<>auth.uid() OR p.employee_id<>e.id THEN
    RAISE EXCEPTION 'Chỉ người đề xuất được sửa và gửi lại' USING ERRCODE='42501'; END IF;
  IF p.status<>'changes_requested' THEN RAISE EXCEPTION 'Đề xuất không ở trạng thái yêu cầu chỉnh sửa'; END IF;
  UPDATE public.raise_proposals SET status='pending', proposed_base_salary=nb, proposed_hourly_rate=nh,
    reason=btrim(_reason), facts=f, current_base_salary=c.base_salary, current_hourly_rate=c.hourly_rate,
    decided_by=NULL, decided_at=NULL, decided_role=NULL, effective_date=NULL
  WHERE id=_id;
  RETURN _id;
END $$;
CREATE FUNCTION public.brewsip_raise_candidates(_store uuid DEFAULT NULL::uuid) RETURNS TABLE(employee_id uuid, full_name text, employee_code text, store_id uuid, employment_type text, base_salary numeric, hourly_rate numeric, pay_visible boolean, facts jsonb, pending_id uuid)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT e.id, e.full_name, e.employee_code, e.store_id, e.employment_type::text,
    CASE WHEN private.can_view_compensation(e.id) THEN c.base_salary END,
    CASE WHEN private.can_view_compensation(e.id) THEN c.hourly_rate END,
    private.can_view_compensation(e.id),
    private.v1_raise_facts(e.id),
    (SELECT r.id FROM public.raise_proposals r WHERE r.employee_id=e.id AND r.status IN ('pending','changes_requested') LIMIT 1)
  FROM public.employees e LEFT JOIN public.employee_compensation c ON c.employee_id=e.id
  WHERE e.status='active' AND (_store IS NULL OR e.store_id=_store) AND private.v1_raise_can_propose(e.store_id)
    AND (e.user_id IS DISTINCT FROM auth.uid() OR private.is_owner())
  ORDER BY e.full_name, e.id LIMIT 500
$$;
CREATE FUNCTION public.brewsip_raise_contract() RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT 6 $$;
CREATE FUNCTION public.brewsip_raise_proposals(_store uuid DEFAULT NULL::uuid, _status text DEFAULT NULL::text, _page integer DEFAULT 1) RETURNS TABLE(id uuid, employee_id uuid, employee_name text, store_id uuid, proposed_by uuid, proposed_by_name text, current_base_salary numeric, current_hourly_rate numeric, proposed_base_salary numeric, proposed_hourly_rate numeric, pay_visible boolean, reason text, facts jsonb, status text, decided_by uuid, decided_by_name text, decided_role text, decided_at timestamp with time zone, decision_note text, effective_date date, created_at timestamp with time zone, can_decide boolean, total bigint)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT r.id, r.employee_id, r.employee_name, r.store_id, r.proposed_by, private.v1_person_label(r.proposed_by),
    CASE WHEN private.can_view_compensation(r.employee_id) THEN r.current_base_salary END,
    CASE WHEN private.can_view_compensation(r.employee_id) THEN r.current_hourly_rate END,
    CASE WHEN private.can_view_compensation(r.employee_id) OR (r.proposed_by=auth.uid() AND NOT r.facts ? 'add') THEN r.proposed_base_salary END,
    CASE WHEN private.can_view_compensation(r.employee_id) OR (r.proposed_by=auth.uid() AND NOT r.facts ? 'add') THEN r.proposed_hourly_rate END,
    private.can_view_compensation(r.employee_id) OR (r.proposed_by=auth.uid() AND NOT r.facts ? 'add'),
    r.reason, CASE WHEN private.can_view_compensation(r.employee_id) OR (r.proposed_by=auth.uid()) THEN r.facts ELSE r.facts - 'add' END, r.status, r.decided_by, private.v1_person_label(r.decided_by), r.decided_role,
    r.decided_at, r.decision_note, r.effective_date, r.created_at,
    r.status='pending' AND private.v1_can_decide_raise(r.store_id, r.employee_id)
      AND (r.proposed_by IS DISTINCT FROM auth.uid() OR private.is_owner()),
    count(*) OVER ()
  FROM public.raise_proposals r
  WHERE private.is_active_user() AND (private.is_owner() OR private.v1_raise_can_propose(r.store_id))
    AND (_store IS NULL OR r.store_id=_store) AND (_status IS NULL OR r.status=_status)
    AND (r.employee_id NOT IN (SELECT e.id FROM public.employees e WHERE e.user_id=auth.uid()) OR private.is_owner())
  ORDER BY (r.status IN ('pending','changes_requested')) DESC, r.created_at DESC, r.id
  OFFSET (greatest(least(_page,10000),1)-1)*20 LIMIT 20
$$;
CREATE FUNCTION public.brewsip_raise_settings_save(_s jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE l jsonb; clean jsonb := '[]'; k text;
BEGIN
  PERFORM private.v1_require_owner();
  FOREACH k IN ARRAY ARRAY['excellent','very_good','good'] LOOP
    SELECT x INTO l FROM jsonb_array_elements(_s->'levels') x WHERE x->>'key'=k;
    IF l IS NULL OR ((l->>'months')::int BETWEEN 1 AND 6 AND (l->>'avg_min')::numeric BETWEEN 0 AND 100
      AND (l->>'month_min')::numeric BETWEEN 0 AND 100 AND (l->>'hourly_add')::numeric BETWEEN 0 AND 100000
      AND (l->>'base_pct')::numeric BETWEEN 0 AND 50 AND coalesce((l->>'max_violations')::int, 0) BETWEEN 0 AND 100) IS NOT TRUE THEN
      RAISE EXCEPTION 'Cài đặt không hợp lệ: tháng 1–6, điểm 0–100, tăng tối đa 100.000đ/giờ hoặc 50%%';
    END IF;
    clean := clean || jsonb_build_object('key', k, 'months', (l->>'months')::int, 'avg_min', (l->>'avg_min')::numeric,
      'month_min', (l->>'month_min')::numeric, 'max_violations', (l->>'max_violations')::int,
      'hourly_add', round((l->>'hourly_add')::numeric), 'base_pct', (l->>'base_pct')::numeric);
  END LOOP;
  UPDATE public.raise_settings SET levels=clean, full_time_hours=(_s->>'full_time_hours')::numeric,
    part_time_hours=(_s->>'part_time_hours')::numeric, updated_by=auth.uid(), updated_at=now()
  WHERE id IS NOT NULL;
END $$;
CREATE FUNCTION public.brewsip_raise_suggestions(_store uuid DEFAULT NULL::uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT CASE WHEN private.is_active_user() THEN jsonb_build_object(
    'settings', (SELECT to_jsonb(s) - 'id' - 'updated_by' - 'updated_at' FROM public.raise_settings s),
    'people', coalesce((SELECT jsonb_object_agg(x.employee_id, private.v1_raise_suggest(x.employee_id, x.months))
      FROM public.stores st CROSS JOIN LATERAL private.v1_raise_months(st.id, NULL) x
      WHERE (_store IS NULL OR st.id=_store)
        AND (private.is_owner() OR private.v1_role_exact(st.id, ARRAY['operating_partner','partner','manager']::public.app_role[]))
        AND private.v1_raise_can_propose_for(x.employee_id)), '{}'::jsonb)) END
$$;
CREATE FUNCTION public.brewsip_registration_save(_store uuid, _week date, _employee uuid, _items jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE adm boolean; me uuid; emp uuid; x jsonb; d date; st uuid;
BEGIN
  PERFORM private.v1_check_week(_week);
  adm := private.v1_sched_admin(_store);
  me := private.v1_my_employee(_store);
  emp := coalesce(_employee, me);
  IF emp IS NULL THEN RAISE EXCEPTION 'Tài khoản chưa gắn với hồ sơ nhân viên ở cửa hàng này'; END IF;
  IF NOT adm THEN
    IF emp IS DISTINCT FROM me OR NOT private.v1_store_active(_store) THEN
      RAISE EXCEPTION 'Chỉ được đăng ký ca cho chính mình' USING ERRCODE='42501';
    END IF;
    IF _week > private.v1_next_week() THEN
      RAISE EXCEPTION 'Chỉ đăng ký được ca cho tuần sau (tuần bắt đầu %). Tuần này chưa mở đăng ký.', to_char(private.v1_next_week(),'DD/MM');
    END IF;
    IF _week < private.v1_next_week() OR now() > private.v1_reg_deadline(_week) THEN
      RAISE EXCEPTION 'Đã hết hạn đăng ký ca tuần này (23:59 thứ Sáu). Nhờ Quản lý sửa giúp.';
    END IF;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=emp AND private.v1_works_at(e.id, _store)) THEN
    RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này';
  END IF;
  IF jsonb_typeof(coalesce(_items,'[]'::jsonb)) <> 'array' OR jsonb_array_length(coalesce(_items,'[]'::jsonb)) > 100 THEN
    RAISE EXCEPTION 'Danh sách ca không hợp lệ';
  END IF;
  CREATE TEMP TABLE IF NOT EXISTS _reg_new(work_date date, shift_type_id uuid) ON COMMIT DROP;
  TRUNCATE _reg_new;
  FOR x IN SELECT * FROM jsonb_array_elements(coalesce(_items,'[]'::jsonb)) LOOP
    d := (x->>'date')::date; st := (x->>'shift_type_id')::uuid;
    IF d NOT BETWEEN _week AND _week + 6 THEN RAISE EXCEPTION 'Ngày không thuộc tuần này'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.shift_types t WHERE t.id=st AND t.store_id=_store AND t.is_active) THEN
      RAISE EXCEPTION 'Ca không có ở cửa hàng này';
    END IF;
    INSERT INTO _reg_new VALUES (d, st);
  END LOOP;
  DELETE FROM public.shift_registrations r WHERE r.employee_id=emp AND r.store_id=_store AND r.work_date BETWEEN _week AND _week+6
    AND NOT EXISTS (SELECT 1 FROM _reg_new n WHERE n.work_date=r.work_date AND n.shift_type_id=r.shift_type_id);
  INSERT INTO public.shift_registrations(store_id, employee_id, work_date, shift_type_id, created_by)
  SELECT DISTINCT _store, emp, n.work_date, n.shift_type_id, auth.uid() FROM _reg_new n
  ON CONFLICT (employee_id, work_date, shift_type_id) DO NOTHING;
END $$;
CREATE FUNCTION public.brewsip_rehire_contract() RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT 25 $$;
CREATE FUNCTION public.brewsip_reportable_employees(_store uuid) RETURNS SETOF uuid
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT e.id FROM public.employees e
  WHERE private.v1_works_at(e.id, _store)
    AND private.has_store_role(_store, ARRAY['manager','shift_leader']::public.app_role[])
    AND greatest(private.v1_employee_rank(e.id), private.v1_role_rank(private.v1_user_role_at(e.user_id, _store))) <= private.v1_my_rank(_store) $$;
CREATE FUNCTION public.brewsip_reset_login_password(_employee uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
  PERFORM private.v1_mark_temp_password(u.id);
  DELETE FROM auth.refresh_tokens WHERE user_id=u.id::text;
  DELETE FROM auth.sessions WHERE user_id=u.id;
  PERFORM private.v1_admin_audit('login_password_reset','employees',e.id,jsonb_build_object('user',u.id),NULL);
  RETURN jsonb_build_object(
    'login', CASE WHEN u.email LIKE '%@sdt.brewsip.invalid' THEN split_part(u.email,'@',1) ELSE u.email::text END,
    'temp_password', pw);
END $$;
CREATE FUNCTION public.brewsip_resubmit_raise(_id uuid, _base numeric, _hourly numeric, _reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE p public.raise_proposals%ROWTYPE; c public.employee_compensation%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO p FROM public.raise_proposals WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR p.proposed_by<>auth.uid() OR NOT private.v1_raise_can_propose(p.store_id) THEN
    RAISE EXCEPTION 'Chỉ người đề xuất được sửa và gửi lại' USING ERRCODE='42501'; END IF;
  IF p.status<>'changes_requested' THEN RAISE EXCEPTION 'Đề xuất không ở trạng thái yêu cầu chỉnh sửa'; END IF;
  IF _base IS NULL AND _hourly IS NULL THEN RAISE EXCEPTION 'Nhập mức lương đề xuất'; END IF;
  IF length(btrim(coalesce(_reason,''))) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'Cần lý do đề xuất'; END IF;
  SELECT * INTO c FROM public.employee_compensation WHERE employee_id=p.employee_id;
  UPDATE public.raise_proposals SET status='pending', proposed_base_salary=_base, proposed_hourly_rate=_hourly,
    reason=btrim(_reason), facts=private.v1_raise_snapshot(p.employee_id),
    current_base_salary=c.base_salary, current_hourly_rate=c.hourly_rate,
    decided_by=NULL, decided_at=NULL, decided_role=NULL, effective_date=NULL
  WHERE id=_id;
END $$;
CREATE FUNCTION public.brewsip_roles_contract() RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT 11 $$;
CREATE FUNCTION public.brewsip_rule_set_disqualifies(_rule uuid, _on boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.violation_rules SET disqualifies_bonus=_on, updated_at=now() WHERE id=_rule;
END $$;
CREATE FUNCTION public.brewsip_run_kpi(_run uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT jsonb_build_object(
    'run_id', r.id, 'shift', r.shift, 'run_date', r.run_date,
    'can_edit', private.has_store_role(r.store_id, ARRAY['manager','shift_leader']::public.app_role[]) AND NOT EXISTS (
       SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=r.store_id AND b.month=to_char(r.run_date,'YYYY-MM') AND b.status IN ('submitted','approved')),
    'staff_ids', coalesce(sd.staff_ids, '{}'), 'shift_revenue', sd.shift_revenue,
    'target', CASE WHEN r.shift ILIKE '%tối%' THEN (private.v1_bonus_settings(r.store_id)->>'shift_target_evening')::numeric
                   ELSE (private.v1_bonus_settings(r.store_id)->>'shift_target')::numeric END,
    'staff', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id', e.id, 'full_name', e.full_name) ORDER BY e.full_name)
                       FROM public.employees e WHERE private.v1_works_at(e.id, r.store_id)
                         AND private.v1_role_rank(private.v1_user_role_at(e.user_id, r.store_id)) < 30), '[]'),
    'results', coalesce((SELECT jsonb_agg(jsonb_build_object('item_id', t.item_id, 'assigned_to', t.assigned_to, 'result', t.result,
                         'reason', t.result_reason, 'verified_by_name', private.v1_person_label(t.verified_by), 'verified_at', t.verified_at))
                        FROM public.checklist_task_results t WHERE t.run_id=r.id), '[]'))
  FROM public.checklist_shift_runs r LEFT JOIN public.shift_run_details sd ON sd.run_id=r.id
  WHERE r.id=_run AND private.v1_store_active(r.store_id)
    AND private.has_store_role(r.store_id, ARRAY['manager','shift_leader','staff']::public.app_role[])
$$;
CREATE FUNCTION public.brewsip_save_review(_employee uuid, _month text, _note text, _supersedes uuid, _reason text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE e public.employees%ROWTYPE; prior public.performance_reviews%ROWTYPE; id uuid; first_day date;
BEGIN
 IF _month IS NULL OR _month !~ '^\d{4}-(0[1-9]|1[0-2])$' OR length(btrim(coalesce(_note,''))) NOT BETWEEN 1 AND 4000 THEN RAISE EXCEPTION 'Month and note required'; END IF;
 SELECT * INTO e FROM public.employees WHERE employees.id=_employee FOR UPDATE;
 IF NOT FOUND OR NOT private.v1_store_active(e.store_id) OR NOT private.has_store_role(e.store_id,ARRAY['manager']::public.app_role[]) THEN RAISE EXCEPTION 'Employee management denied'; END IF;
 SELECT * INTO prior FROM public.performance_reviews WHERE employee_id=_employee AND month=_month ORDER BY revision DESC LIMIT 1;
 IF prior.id IS DISTINCT FROM _supersedes THEN RAISE EXCEPTION 'Latest review revision required'; END IF;
 IF prior.id IS NOT NULL AND length(btrim(coalesce(_reason,''))) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'Correction reason required'; END IF;
 first_day:=(_month||'-01')::date;
 INSERT INTO public.performance_reviews(employee_id,store_id,employee_name,month,revision,supersedes,correction_reason,note,metrics,reviewer_id)
 VALUES(e.id,e.store_id,e.full_name,_month,coalesce(prior.revision,0)+1,prior.id,coalesce(_reason,''),_note,private.v1_employee_metrics(e.id,first_day,(first_day+interval '1 month'-interval '1 day')::date),auth.uid()) RETURNING performance_reviews.id INTO id;
 RETURN id;
END $_$;
CREATE FUNCTION public.brewsip_schedule_contract() RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$ SELECT 19 $$;
CREATE FUNCTION public.brewsip_schedule_order_save(_store uuid, _ids uuid[]) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF NOT (private.is_active_user() AND private.v1_sched_admin(_store)) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên mới sắp xếp được thứ tự nhân viên' USING ERRCODE='42501';
  END IF;
  IF coalesce(array_length(_ids, 1), 0) > 500 THEN RAISE EXCEPTION 'Danh sách quá dài'; END IF;
  DELETE FROM public.schedule_row_order WHERE store_id=_store;
  INSERT INTO public.schedule_row_order (store_id, employee_id, pos, updated_by)
  SELECT _store, x.id, row_number() OVER (ORDER BY min(x.n)), auth.uid()
  FROM unnest(_ids) WITH ORDINALITY AS x(id, n)
  WHERE private.v1_works_at(x.id, _store)
  GROUP BY x.id;
END $$;
CREATE FUNCTION public.brewsip_schedule_publish(_store uuid, _week date, _publish boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.v1_check_week(_week);
  IF NOT private.v1_sched_admin(_store) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được công bố lịch' USING ERRCODE='42501';
  END IF;
  IF NOT _publish THEN
    PERFORM private.v1_require_open(_store, a.work_date) FROM (SELECT DISTINCT work_date FROM public.schedule_assignments
      WHERE store_id=_store AND work_date BETWEEN _week AND _week + 6) a;
  END IF;
  INSERT INTO public.schedule_weeks(store_id, week_start, updated_by) VALUES (_store, _week, auth.uid())
  ON CONFLICT (store_id, week_start) DO NOTHING;
  UPDATE public.schedule_weeks SET
    status = CASE WHEN _publish THEN 'published' ELSE 'draft' END,
    published_by = CASE WHEN _publish THEN auth.uid() ELSE published_by END,
    published_at = CASE WHEN _publish THEN now() ELSE published_at END,
    updated_by = auth.uid(), updated_at = now()
  WHERE store_id=_store AND week_start=_week;
END $$;
CREATE FUNCTION public.brewsip_schedule_save(_store uuid, _week date, _items jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE wid uuid; x jsonb; bad record;
BEGIN
  PERFORM private.v1_check_week(_week);
  IF NOT private.v1_sched_admin(_store) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được xếp lịch' USING ERRCODE='42501';
  END IF;
  IF jsonb_typeof(coalesce(_items,'[]'::jsonb)) <> 'array' OR jsonb_array_length(coalesce(_items,'[]'::jsonb)) > 1000 THEN
    RAISE EXCEPTION 'Lịch không hợp lệ';
  END IF;
  INSERT INTO public.schedule_weeks(store_id, week_start, updated_by) VALUES (_store, _week, auth.uid())
  ON CONFLICT (store_id, week_start) DO UPDATE SET updated_by=auth.uid(), updated_at=now()
  RETURNING id INTO wid;
  CREATE TEMP TABLE IF NOT EXISTS _sch_new(employee_id uuid, work_date date, shift_type_id uuid) ON COMMIT DROP;
  TRUNCATE _sch_new;
  FOR x IN SELECT * FROM jsonb_array_elements(coalesce(_items,'[]'::jsonb)) LOOP
    INSERT INTO _sch_new VALUES ((x->>'employee_id')::uuid, (x->>'date')::date, (x->>'shift_type_id')::uuid);
  END LOOP;
  IF EXISTS (SELECT 1 FROM _sch_new WHERE work_date NOT BETWEEN _week AND _week+6) THEN
    RAISE EXCEPTION 'Ngày không thuộc tuần này';
  END IF;
  IF EXISTS (SELECT 1 FROM _sch_new n WHERE NOT EXISTS (SELECT 1 FROM public.employees e
       WHERE e.id=n.employee_id AND private.v1_works_at(e.id, _store))
       -- 55: shifts already on the schedule of someone who has since left or moved may stay.
       AND NOT EXISTS (SELECT 1 FROM public.schedule_assignments k WHERE k.week_id=wid AND k.employee_id=n.employee_id AND k.work_date=n.work_date AND k.shift_type_id=n.shift_type_id)) THEN
    RAISE EXCEPTION 'Có người không thuộc cửa hàng này hoặc đã nghỉ việc';
  END IF;
  IF EXISTS (SELECT 1 FROM _sch_new n LEFT JOIN public.shift_types t ON t.id=n.shift_type_id AND t.store_id=_store
       WHERE t.id IS NULL OR (NOT t.is_active AND NOT EXISTS (SELECT 1 FROM public.schedule_assignments a
         WHERE a.week_id=wid AND a.employee_id=n.employee_id AND a.work_date=n.work_date AND a.shift_type_id=n.shift_type_id))) THEN
    RAISE EXCEPTION 'Có ca không còn dùng ở cửa hàng này';
  END IF;
  -- 55: days of a month that is already submitted or closed stay as they are.
  PERFORM private.v1_require_open(_store, z.work_date) FROM (
    SELECT a.work_date FROM public.schedule_assignments a WHERE a.week_id=wid
      AND NOT EXISTS (SELECT 1 FROM _sch_new n WHERE n.employee_id=a.employee_id AND n.work_date=a.work_date AND n.shift_type_id=a.shift_type_id)
    UNION
    SELECT n.work_date FROM _sch_new n WHERE NOT EXISTS (SELECT 1 FROM public.schedule_assignments a
      WHERE a.week_id=wid AND n.employee_id=a.employee_id AND n.work_date=a.work_date AND n.shift_type_id=a.shift_type_id)) z;
  -- 55: a shift with a check-in cannot be removed; say which one instead of a technical error.
  SELECT e.full_name AS who, a.work_date AS d, a.shift_name AS s1, NULL::text AS s2 INTO bad
  FROM public.schedule_assignments a JOIN public.employees e ON e.id=a.employee_id
  WHERE a.week_id=wid AND EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id)
    AND NOT EXISTS (SELECT 1 FROM _sch_new n WHERE n.employee_id=a.employee_id AND n.work_date=a.work_date AND n.shift_type_id=a.shift_type_id)
  LIMIT 1;
  IF FOUND THEN RAISE EXCEPTION '% đã chấm công ca % ngày % nên không bỏ ca này được', bad.who, bad.s1, to_char(bad.d,'DD/MM'); END IF;
  DELETE FROM public.schedule_assignments a WHERE a.week_id=wid
    AND NOT EXISTS (SELECT 1 FROM _sch_new n WHERE n.employee_id=a.employee_id AND n.work_date=a.work_date AND n.shift_type_id=a.shift_type_id);
  INSERT INTO public.schedule_assignments(week_id, store_id, employee_id, work_date, shift_type_id, shift_name, start_time, end_time, assigned_by)
  SELECT DISTINCT wid, _store, n.employee_id, n.work_date, t.id, t.name, t.start_time, t.end_time, auth.uid()
  FROM _sch_new n JOIN public.shift_types t ON t.id=n.shift_type_id
  ON CONFLICT (employee_id, work_date, shift_type_id) DO NOTHING;
  SELECT e.full_name AS who, a.work_date AS d, a.shift_name AS s1, b.shift_name AS s2 INTO bad
  FROM public.schedule_assignments a
  JOIN public.schedule_assignments b ON b.employee_id=a.employee_id AND b.work_date=a.work_date AND b.id<>a.id
    AND a.start_time < b.end_time AND b.start_time < a.end_time AND a.id < b.id
  JOIN public.employees e ON e.id=a.employee_id
  WHERE a.work_date BETWEEN _week AND _week+6 AND (a.week_id=wid OR b.week_id=wid)
  LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION '% bị xếp 2 ca trùng giờ ngày %: % và %', bad.who, to_char(bad.d,'DD/MM'), bad.s1, bad.s2;
  END IF;
  -- SQL 28 (Owner 2026-12-19): a check-in made with no shift ("ngoài lịch") is attached to a shift the manager
  -- now schedules for that person on that day, when their times overlap, so the hours count. One record per
  -- shift and one shift per record (earliest check-in / earliest shift). Records already on a shift never move.
  UPDATE public.attendance_records r
     SET assignment_id = m.aid, shift_name = m.sname, sched_start = m.st, sched_end = m.en,
         updated_by = auth.uid(), updated_at = now()
  FROM (
    SELECT DISTINCT ON (c.aid) c.*
    FROM (
      SELECT DISTINCT ON (r2.id) r2.id AS rid, a.id AS aid, a.shift_name AS sname, a.start_time AS st, a.end_time AS en,
             r2.check_in_at AS cin
      FROM public.schedule_assignments a
      JOIN public.attendance_records r2
        ON r2.employee_id = a.employee_id AND r2.work_date = a.work_date AND r2.store_id = a.store_id
       AND r2.assignment_id IS NULL AND r2.check_in_at IS NOT NULL
       AND r2.check_in_at < private.v1_vn_ts(a.work_date, a.end_time)
       AND coalesce(r2.check_out_at, now()) > private.v1_vn_ts(a.work_date, a.start_time)
      WHERE a.week_id = wid AND NOT private.v1_month_locked(_store, a.work_date)
        AND NOT EXISTS (SELECT 1 FROM public.attendance_records x WHERE x.assignment_id = a.id)
      ORDER BY r2.id, a.start_time
    ) c
    ORDER BY c.aid, c.cin
  ) m
  WHERE r.id = m.rid;
  PERFORM private.v1_mark_extra(wid);
END $$;
CREATE FUNCTION public.brewsip_schedule_save_checked(_store uuid, _week date, _items jsonb, _expected timestamp with time zone) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE w public.schedule_weeks;
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được xếp lịch' USING ERRCODE='42501'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('schedule:' || _store || _week, 0));
  SELECT * INTO w FROM public.schedule_weeks WHERE store_id=_store AND week_start=_week FOR UPDATE;
  IF w.id IS NOT NULL AND w.updated_at IS DISTINCT FROM _expected THEN
    RAISE EXCEPTION 'Lịch tuần này vừa được % sửa lúc %. Tải lại lịch mới rồi xếp tiếp để không ghi đè.',
      coalesce(private.v1_person_label(w.updated_by), 'người khác'), to_char(w.updated_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM');
  END IF;
  PERFORM public.brewsip_schedule_save(_store, _week, _items);
END $$;
CREATE FUNCTION public.brewsip_schedule_week(_store uuid, _week date) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE adm boolean; me uuid; w public.schedule_weeks; show boolean;
BEGIN
  PERFORM private.v1_check_week(_week);
  IF NOT (private.is_active_user() AND (private.is_owner() OR private.has_store_access(_store))) THEN
    RAISE EXCEPTION 'Không có quyền xem lịch cửa hàng này' USING ERRCODE='42501';
  END IF;
  adm := private.v1_sched_admin(_store);
  me := private.v1_my_employee(_store);
  SELECT * INTO w FROM public.schedule_weeks WHERE store_id=_store AND week_start=_week;
  show := adm OR w.status = 'published';
  RETURN jsonb_build_object(
    'week_start', _week,
    'deadline', private.v1_reg_deadline(_week),
    'registration_open', _week = private.v1_next_week() AND now() <= private.v1_reg_deadline(_week),
    'next_week', private.v1_next_week(),
    'can_manage', adm,
    'my_employee_id', me,
    'status', coalesce(w.status, 'draft'),
    'published_at', w.published_at,
    'updated_at', w.updated_at,
    'shift_types', public.brewsip_shift_types(_store),
    'employees', CASE WHEN adm THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name,'code',e.employee_code,
        'position',private.v1_position_at(e.id, _store)) ORDER BY o.pos NULLS LAST, e.full_name)
        FROM public.employees e
        LEFT JOIN public.schedule_row_order o ON o.store_id=_store AND o.employee_id=e.id   -- SQL 27: order set by hand
        WHERE private.v1_works_at(e.id, _store)
          -- Owner 2026-12-18: Owner / Partner / Operating Partner do not work shifts, so they get no row
          -- (account role rank >= 40, or position "Partner"/"Operating Partner" on a record without such a
          -- role). Quản lý stays. Anyone already scheduled this week stays listed so their shifts still show.
          AND ((private.v1_employee_rank(e.id) < 40 AND coalesce(e.position,'') NOT IN ('Partner','Operating Partner'))
               OR EXISTS (SELECT 1 FROM public.schedule_assignments a WHERE a.week_id=w.id AND a.employee_id=e.id))), '[]'::jsonb)
      WHEN show THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name,'code',e.employee_code,'position',private.v1_position_at(e.id, _store))
          ORDER BY o.pos NULLS LAST, e.full_name)
        FROM public.employees e
        LEFT JOIN public.schedule_row_order o ON o.store_id=_store AND o.employee_id=e.id
        WHERE EXISTS (SELECT 1 FROM public.schedule_assignments a WHERE a.week_id=w.id AND a.employee_id=e.id)), '[]'::jsonb)
      ELSE '[]'::jsonb END,
    'registrations', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id',r.employee_id,'date',r.work_date,'shift_type_id',r.shift_type_id))
        FROM public.shift_registrations r WHERE r.store_id=_store AND r.work_date BETWEEN _week AND _week+6
          AND (adm OR r.employee_id = me)), '[]'::jsonb),
    -- SQL 43: leave_reason so an approved "Xin nghỉ" (or manager "Nghỉ có phép") shows on Lịch làm / Xếp lịch.
    'assignments', CASE WHEN show THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'employee_id',a.employee_id,'date',a.work_date,
        'shift_type_id',a.shift_type_id,'shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI'),
        'extra',a.extra,'seen',a.seen_at IS NOT NULL,'leave_reason',a.leave_reason))
        FROM public.schedule_assignments a WHERE a.week_id=w.id), '[]'::jsonb) ELSE '[]'::jsonb END
  );
END $$;
CREATE FUNCTION public.brewsip_set_compensation(_employee uuid, _base numeric, _hourly numeric, _effective date, _note text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE e public.employees%ROWTYPE; c public.employee_compensation%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF NOT FOUND OR NOT private.can_edit_compensation(_employee) THEN
    RAISE EXCEPTION 'Chỉ Owner, Operating Partner hoặc Partner của cửa hàng được nhập/sửa lương (không sửa lương của chính mình hoặc cấp trên)' USING ERRCODE='42501';
  END IF;
  IF e.status='resigned' THEN RAISE EXCEPTION 'Nhân viên đã nghỉ việc'; END IF;
  IF _base IS NULL AND _hourly IS NULL THEN RAISE EXCEPTION 'Nhập lương theo giờ hoặc lương tháng'; END IF;
  IF coalesce(_base,0) < 0 OR coalesce(_base,0) > 1000000000 OR coalesce(_hourly,0) < 0 OR coalesce(_hourly,0) > 10000000 THEN
    RAISE EXCEPTION 'Mức lương không hợp lệ'; END IF;
  IF _effective IS NOT NULL AND _effective > private.v1_now_vn()::date + 366 THEN RAISE EXCEPTION 'Ngày áp dụng quá xa'; END IF;
  -- 32: same amounts + a chosen date = only the start date changes. The history trigger skips
  -- rows whose amounts did not change, so write that history row here (amounts old = new).
  SELECT * INTO c FROM public.employee_compensation WHERE employee_id=_employee;
  IF FOUND AND c.base_salary IS NOT DISTINCT FROM round(_base) AND c.hourly_rate IS NOT DISTINCT FROM round(_hourly) THEN
    IF _effective IS NULL THEN RAISE EXCEPTION 'Lương không thay đổi. Muốn đổi ngày áp dụng thì chọn ngày ở ô "Áp dụng từ ngày".'; END IF;
    INSERT INTO public.employee_compensation_history(employee_id, store_id, old_base_salary, old_hourly_rate,
      base_salary, hourly_rate, effective_date, source, note, changed_by, changed_by_role)
    VALUES (_employee, e.store_id, c.base_salary, c.hourly_rate, c.base_salary, c.hourly_rate, _effective, 'manual',
      coalesce(nullif(left(btrim(coalesce(_note,'')), 2000), ''), 'Đổi ngày áp dụng'),
      auth.uid(), private.v1_user_role_at(auth.uid(), e.store_id));
    RETURN;
  END IF;
  PERFORM set_config('brewsip.comp_source', CASE WHEN EXISTS (SELECT 1 FROM public.employee_compensation WHERE employee_id=_employee) THEN 'manual' ELSE 'initial' END, true);
  PERFORM set_config('brewsip.comp_effective', coalesce(_effective, private.v1_now_vn()::date)::text, true);
  PERFORM set_config('brewsip.comp_note', left(btrim(coalesce(_note,'')), 2000), true);
  PERFORM set_config('brewsip.comp_raise', '', true);
  INSERT INTO public.employee_compensation(employee_id, base_salary, hourly_rate)
  VALUES (_employee, round(_base), round(_hourly))
  ON CONFLICT (employee_id) DO UPDATE SET base_salary=EXCLUDED.base_salary, hourly_rate=EXCLUDED.hourly_rate;
  PERFORM set_config('brewsip.comp_source', '', true);
  PERFORM set_config('brewsip.comp_effective', '', true);
  PERFORM set_config('brewsip.comp_note', '', true);
END $$;
CREATE FUNCTION public.brewsip_set_probation(_employee uuid, _on boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE s uuid;
BEGIN
  SELECT store_id INTO s FROM public.employees WHERE id=_employee;
  IF s IS NULL OR NOT private.v1_kpi_can(s, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Không có quyền sửa nhân viên này' USING ERRCODE='42501';
  END IF;
  PERFORM private.v1_not_self(_employee);
  UPDATE public.employees SET is_probation=_on, updated_at=now() WHERE id=_employee AND is_probation IS DISTINCT FROM _on;
END $$;
CREATE FUNCTION public.brewsip_shift_detail_save(_run uuid, _staff uuid[], _revenue numeric) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE s uuid := private.v1_run_editable(_run);
BEGIN
  IF _revenue IS NOT NULL AND _revenue < 0 THEN RAISE EXCEPTION 'Doanh thu ca không hợp lệ'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(coalesce(_staff,'{}')) x WHERE NOT private.v1_at_store(x, s)) THEN
    RAISE EXCEPTION 'Người làm ca phải thuộc cửa hàng này';
  END IF;
  INSERT INTO public.shift_run_details(run_id, store_id, staff_ids, shift_revenue, entered_by)
  VALUES (_run, s, (SELECT coalesce(array_agg(DISTINCT x), '{}') FROM unnest(coalesce(_staff,'{}')) x), round(_revenue), auth.uid())
  ON CONFLICT (run_id) DO UPDATE SET staff_ids=EXCLUDED.staff_ids, shift_revenue=EXCLUDED.shift_revenue, entered_by=auth.uid(), updated_at=now();
END $$;
CREATE FUNCTION public.brewsip_shift_request_answer(_id uuid, _accept boolean) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE q public.shift_requests;
BEGIN
  SELECT * INTO q FROM public.shift_requests WHERE id=_id FOR UPDATE;
  IF q.id IS NULL OR NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=q.cover_id AND e.user_id=auth.uid())
     OR NOT private.is_active_user() THEN
    RAISE EXCEPTION 'Chỉ người được nhờ làm hộ mới trả lời được' USING ERRCODE='42501';
  END IF;
  IF q.status <> 'waiting_cover' THEN RAISE EXCEPTION 'Yêu cầu này không còn chờ bạn trả lời'; END IF;
  IF _accept AND NOT private.v1_req_free(q.cover_id, q.work_date, q.start_time, q.end_time, q.cover_assignment_id) THEN
    RAISE EXCEPTION 'Bạn đã có ca trùng giờ hôm đó';
  END IF;
  UPDATE public.shift_requests SET status = CASE WHEN _accept THEN 'pending' ELSE 'declined' END,
    cover_answered_at=now(), updated_at=now()
  WHERE id=q.id RETURNING * INTO q;
  RETURN private.v1_req_json(q);
END $$;
CREATE FUNCTION public.brewsip_shift_request_cancel(_id uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE q public.shift_requests;
BEGIN
  IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản đã bị khóa' USING ERRCODE='42501'; END IF;
  SELECT * INTO q FROM public.shift_requests WHERE id=_id FOR UPDATE;
  IF q.id IS NULL OR NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=q.requester_id AND e.user_id=auth.uid()) THEN
    RAISE EXCEPTION 'Chỉ người gửi mới hủy được' USING ERRCODE='42501';
  END IF;
  IF q.status NOT IN ('waiting_cover','pending') THEN RAISE EXCEPTION 'Yêu cầu đã xong, không hủy được'; END IF;
  UPDATE public.shift_requests SET status='cancelled', updated_at=now() WHERE id=q.id RETURNING * INTO q;
  RETURN private.v1_req_json(q);
END $$;
CREATE FUNCTION public.brewsip_shift_request_create(_assignment uuid, _kind text, _cover uuid, _reason text, _cover_assignment uuid DEFAULT NULL::uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE a public.schedule_assignments; b public.schedule_assignments; me public.employees; c public.employees; q public.shift_requests;
BEGIN
  IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản không hoạt động' USING ERRCODE='42501'; END IF;
  IF _kind NOT IN ('leave','cover','swap') THEN RAISE EXCEPTION 'Loại yêu cầu không hợp lệ'; END IF;
  IF length(btrim(coalesce(_reason,''))) = 0 THEN RAISE EXCEPTION 'Cần ghi lý do'; END IF;
  IF length(_reason) > 500 THEN RAISE EXCEPTION 'Lý do dài quá 500 ký tự'; END IF;
  SELECT * INTO a FROM public.schedule_assignments WHERE id=_assignment FOR UPDATE;
  SELECT * INTO me FROM public.employees WHERE id=a.employee_id AND user_id=auth.uid();
  IF a.id IS NULL OR me.id IS NULL THEN RAISE EXCEPTION 'Chỉ gửi được yêu cầu cho ca của chính bạn' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_req_check(a, 'Ca của bạn');
  IF _kind IN ('cover','swap') THEN
    SELECT * INTO c FROM public.employees WHERE id=_cover;
    IF c.id IS NULL OR c.id = me.id OR NOT private.v1_works_at(c.id, a.store_id) THEN
      RAISE EXCEPTION 'Người làm hộ / đổi ca phải là nhân viên đang làm ở cửa hàng này';
    END IF;
    IF c.user_id IS NULL THEN RAISE EXCEPTION '% chưa có tài khoản để xác nhận', c.full_name; END IF;
  ELSE
    _cover := NULL;
  END IF;
  IF _kind = 'swap' THEN
    SELECT * INTO b FROM public.schedule_assignments WHERE id=_cover_assignment FOR UPDATE;
    IF b.id IS NULL OR b.employee_id <> c.id OR b.store_id <> a.store_id THEN
      RAISE EXCEPTION 'Chọn một ca của % ở cửa hàng này để đổi', c.full_name;
    END IF;
    PERFORM private.v1_req_check(b, 'Ca của ' || c.full_name);
    IF b.work_date = a.work_date AND b.shift_type_id = a.shift_type_id THEN RAISE EXCEPTION 'Hai ca giống nhau, không cần đổi'; END IF;
    IF NOT private.v1_req_free(c.id, a.work_date, a.start_time, a.end_time, b.id) THEN
      RAISE EXCEPTION '% đã có ca trùng giờ với ca của bạn', c.full_name;
    END IF;
    IF NOT private.v1_req_free(me.id, b.work_date, b.start_time, b.end_time, a.id) THEN
      RAISE EXCEPTION 'Bạn đã có ca trùng giờ với ca của %', c.full_name;
    END IF;
  ELSIF _kind = 'cover' THEN
    IF NOT private.v1_req_free(c.id, a.work_date, a.start_time, a.end_time, NULL) THEN
      RAISE EXCEPTION '% đã có ca trùng giờ hôm đó', c.full_name;
    END IF;
  END IF;
  INSERT INTO public.shift_requests(store_id, assignment_id, work_date, shift_name, start_time, end_time, kind, requester_id,
    cover_id, cover_assignment_id, cover_date, cover_shift_name, cover_start, cover_end, reason, status, created_by)
  VALUES (a.store_id, a.id, a.work_date, a.shift_name, a.start_time, a.end_time, _kind, me.id, _cover,
    b.id, b.work_date, b.shift_name, b.start_time, b.end_time, btrim(_reason),
    CASE WHEN _kind='leave' THEN 'pending' ELSE 'waiting_cover' END, auth.uid())
  RETURNING * INTO q;
  RETURN private.v1_req_json(q);
END $$;
CREATE FUNCTION public.brewsip_shift_request_decide(_id uuid, _approve boolean, _note text DEFAULT ''::text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE q public.shift_requests; a public.schedule_assignments; b public.schedule_assignments; c public.employees;
BEGIN
  SELECT * INTO q FROM public.shift_requests WHERE id=_id FOR UPDATE;
  IF q.id IS NULL OR NOT private.v1_sched_admin(q.store_id) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được duyệt' USING ERRCODE='42501';
  END IF;
  IF q.status <> 'pending' THEN RAISE EXCEPTION 'Yêu cầu này không còn chờ duyệt'; END IF;
  IF NOT private.is_owner() AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id IN (q.requester_id, q.cover_id) AND e.user_id=auth.uid()) THEN
    RAISE EXCEPTION 'Không tự duyệt yêu cầu có tên mình; nhờ quản lý khác duyệt';
  END IF;
  IF length(coalesce(_note,'')) > 500 THEN RAISE EXCEPTION 'Ghi chú dài quá 500 ký tự'; END IF;
  IF _approve THEN
    SELECT * INTO a FROM public.schedule_assignments WHERE id=q.assignment_id FOR UPDATE;
    IF a.id IS NULL OR a.employee_id <> q.requester_id THEN RAISE EXCEPTION 'Ca này đã bị đổi hoặc xóa khỏi lịch'; END IF;
    IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id) THEN RAISE EXCEPTION 'Ca này đã có chấm công'; END IF;
    IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets bs WHERE bs.store_id=a.store_id AND bs.month=to_char(a.work_date,'YYYY-MM') AND bs.status IN ('submitted','approved')) THEN
      RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
    END IF;
    PERFORM private.v1_require_open(a.store_id, a.work_date);
    IF q.kind = 'leave' THEN
      UPDATE public.schedule_assignments SET leave_reason=left('Xin nghỉ: ' || q.reason, 500), leave_by=auth.uid(), leave_at=now()
      WHERE id=a.id;
    ELSE
      SELECT * INTO c FROM public.employees WHERE id=q.cover_id;
      IF NOT private.v1_works_at(c.id, a.store_id) THEN RAISE EXCEPTION '% không còn làm ở cửa hàng này', c.full_name; END IF;
      IF q.kind = 'swap' THEN
        SELECT * INTO b FROM public.schedule_assignments WHERE id=q.cover_assignment_id FOR UPDATE;
        IF b.id IS NULL OR b.employee_id <> c.id THEN RAISE EXCEPTION 'Ca của % đã bị đổi hoặc xóa khỏi lịch', c.full_name; END IF;
        IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=b.id) THEN RAISE EXCEPTION 'Ca của % đã có chấm công', c.full_name; END IF;
        IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets s2 WHERE s2.store_id=b.store_id AND s2.month=to_char(b.work_date,'YYYY-MM') AND s2.status IN ('submitted','approved')) THEN
          RAISE EXCEPTION 'Bảng thưởng tháng của ca đổi đã gửi duyệt hoặc đã chốt, không sửa được';
        END IF;
      END IF;
      IF b.id IS NOT NULL THEN PERFORM private.v1_require_open(b.store_id, b.work_date); END IF;
      IF NOT private.v1_req_free(c.id, a.work_date, a.start_time, a.end_time, b.id)
         OR EXISTS (SELECT 1 FROM public.schedule_assignments x WHERE x.employee_id=c.id AND x.work_date=a.work_date
                      AND x.shift_type_id=a.shift_type_id AND x.id IS DISTINCT FROM b.id) THEN
        RAISE EXCEPTION '% đã có ca trùng giờ hôm đó', c.full_name;
      END IF;
      IF b.id IS NOT NULL AND (NOT private.v1_req_free(q.requester_id, b.work_date, b.start_time, b.end_time, a.id)
         OR EXISTS (SELECT 1 FROM public.schedule_assignments x WHERE x.employee_id=q.requester_id AND x.work_date=b.work_date
                      AND x.shift_type_id=b.shift_type_id AND x.id <> a.id)) THEN
        RAISE EXCEPTION 'Người gửi đã có ca trùng giờ với ca đổi';
      END IF;
      UPDATE public.schedule_assignments SET employee_id=c.id, extra=false, seen_at=now(), leave_reason=NULL, leave_by=NULL, leave_at=NULL
      WHERE id=a.id;
      IF b.id IS NOT NULL THEN
        UPDATE public.schedule_assignments SET employee_id=q.requester_id, extra=false, seen_at=now(), leave_reason=NULL, leave_by=NULL, leave_at=NULL
        WHERE id=b.id;
      END IF;
    END IF;
  END IF;
  UPDATE public.shift_requests SET status = CASE WHEN _approve THEN 'approved' ELSE 'rejected' END,
    decided_by=auth.uid(), decided_at=now(), decision_note=nullif(btrim(coalesce(_note,'')),''), updated_at=now()
  WHERE id=q.id RETURNING * INTO q;
  RETURN private.v1_req_json(q);
END $$;
CREATE FUNCTION public.brewsip_shift_requests(_store uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE me uuid := private.v1_my_employee(_store); adm boolean := private.v1_sched_admin(_store);
BEGIN
  IF me IS NULL AND NOT adm THEN RAISE EXCEPTION 'Bạn không thuộc cửa hàng này' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object(
    'can_decide', adm,
    'my_employee_id', me,
    'lead_hours', extract(epoch FROM private.v1_req_lead()) / 3600,
    'my_shifts', coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'date',a.work_date,'shift_name',a.shift_name,
        'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI')) ORDER BY a.work_date, a.start_time)
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE me IS NOT NULL AND a.employee_id=me AND a.store_id=_store AND a.leave_reason IS NULL
        AND a.work_date BETWEEN private.v1_now_vn()::date AND private.v1_now_vn()::date + 21
        AND now() < private.v1_vn_ts(a.work_date, a.start_time) - private.v1_req_lead()
        AND NOT EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id)
        AND NOT private.v1_req_busy(a.id)), '[]'::jsonb),
    'swap_shifts', coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'employee_id',a.employee_id,'date',a.work_date,'shift_name',a.shift_name,
        'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI')) ORDER BY a.work_date, a.start_time)
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE me IS NOT NULL AND a.employee_id<>me AND a.store_id=_store AND a.leave_reason IS NULL
        AND a.work_date BETWEEN private.v1_now_vn()::date AND private.v1_now_vn()::date + 21
        AND now() < private.v1_vn_ts(a.work_date, a.start_time) - private.v1_req_lead()
        AND NOT EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id)
        AND NOT private.v1_req_busy(a.id)), '[]'::jsonb),
    'colleagues', coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name) ORDER BY e.full_name)
      FROM public.employees e WHERE me IS NOT NULL AND e.id<>me AND e.user_id IS NOT NULL AND private.v1_works_at(e.id, _store)), '[]'::jsonb),
    'mine', coalesce((SELECT jsonb_agg(private.v1_req_json(q) ORDER BY q.created_at DESC)
      FROM public.shift_requests q WHERE q.store_id=_store AND q.requester_id=me
        AND (q.status IN ('waiting_cover','pending') OR q.updated_at > now() - interval '30 days')), '[]'::jsonb),
    'to_cover', coalesce((SELECT jsonb_agg(private.v1_req_json(q) ORDER BY q.work_date, q.start_time)
      FROM public.shift_requests q WHERE q.store_id=_store AND q.cover_id=me AND q.status='waiting_cover'), '[]'::jsonb),
    'to_decide', coalesce((SELECT jsonb_agg(private.v1_req_json(q) ORDER BY q.work_date, q.start_time)
      FROM public.shift_requests q WHERE adm AND q.store_id=_store AND q.status IN ('waiting_cover','pending')), '[]'::jsonb),
    'recent', coalesce((SELECT jsonb_agg(private.v1_req_json(q) ORDER BY q.updated_at DESC)
      FROM (SELECT * FROM public.shift_requests q WHERE adm AND q.store_id=_store AND q.status NOT IN ('waiting_cover','pending')
            ORDER BY q.updated_at DESC LIMIT 30) q), '[]'::jsonb));
END $$;
CREATE FUNCTION public.brewsip_shift_seen(_ids uuid[]) RETURNS integer
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  WITH u AS (
    UPDATE public.schedule_assignments a SET seen_at = now()
    FROM public.employees e, public.schedule_weeks w
    WHERE a.id = ANY(_ids) AND a.extra AND a.seen_at IS NULL AND e.id = a.employee_id AND e.user_id = auth.uid()
      AND w.id = a.week_id AND w.status = 'published' AND private.is_active_user()
    RETURNING 1)
  SELECT count(*)::int FROM u
$$;
CREATE FUNCTION public.brewsip_shift_type_save(_id uuid, _store uuid, _name text, _start time without time zone, _end time without time zone, _sort integer, _active boolean) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE r uuid;
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được sửa khung ca' USING ERRCODE='42501';
  END IF;
  IF length(btrim(coalesce(_name,''))) = 0 THEN RAISE EXCEPTION 'Cần tên ca'; END IF;
  IF _start IS NULL OR _end IS NULL OR _end <= _start THEN RAISE EXCEPTION 'Giờ kết thúc phải sau giờ bắt đầu'; END IF;
  IF coalesce(_active,true) AND EXISTS (SELECT 1 FROM public.shift_types WHERE store_id=_store AND is_active
       AND lower(btrim(name))=lower(btrim(_name)) AND id IS DISTINCT FROM _id) THEN
    RAISE EXCEPTION 'Cửa hàng đã có ca tên "%"', btrim(_name);
  END IF;
  IF _id IS NULL THEN
    INSERT INTO public.shift_types(store_id, name, start_time, end_time, sort_order, is_active, updated_by)
    VALUES (_store, btrim(_name), _start, _end, coalesce(_sort,0), coalesce(_active,true), auth.uid()) RETURNING id INTO r;
  ELSE
    UPDATE public.shift_types SET name=btrim(_name), start_time=_start, end_time=_end, sort_order=coalesce(_sort,sort_order),
      is_active=coalesce(_active,is_active), updated_by=auth.uid(), updated_at=now()
    WHERE id=_id AND store_id=_store RETURNING id INTO r;
    IF r IS NULL THEN RAISE EXCEPTION 'Không tìm thấy ca'; END IF;
  END IF;
  RETURN r;
END $$;
CREATE FUNCTION public.brewsip_shift_types(_store uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT CASE WHEN private.is_active_user() AND (private.is_owner() OR private.has_store_access(_store)) THEN
    coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'name',t.name,'start',to_char(t.start_time,'HH24:MI'),
      'end',to_char(t.end_time,'HH24:MI'),'sort',t.sort_order,'active',t.is_active) ORDER BY t.is_active DESC, t.sort_order, t.start_time, t.name)
      FROM public.shift_types t WHERE t.store_id=_store), '[]'::jsonb) END
$$;
CREATE FUNCTION public.brewsip_store_link_save(_employee uuid, _store uuid, _position text, _base numeric, _hourly numeric, _active boolean, _note text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE e public.employees;
BEGIN
  SELECT * INTO e FROM public.employees WHERE id=_employee;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy nhân viên'; END IF;
  IF NOT private.is_active_user() OR NOT private.v1_link_can_edit(_employee, _store) THEN
    RAISE EXCEPTION 'Chỉ Owner (hoặc Partner của cả hai cửa hàng) được thêm cửa hàng làm thêm' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.stores WHERE id=_store AND is_active) THEN RAISE EXCEPTION 'Cửa hàng không hoạt động'; END IF;
  IF length(btrim(coalesce(_position,''))) = 0 THEN RAISE EXCEPTION 'Chọn vị trí ở cửa hàng này'; END IF;
  IF coalesce(_base,0) < 0 OR coalesce(_hourly,0) < 0 OR coalesce(_base,0) <> round(coalesce(_base,0))
     OR coalesce(_hourly,0) <> round(coalesce(_hourly,0)) THEN RAISE EXCEPTION 'Số tiền lương không hợp lệ'; END IF;
  INSERT INTO public.employee_store_links(employee_id, store_id, position, base_salary, hourly_rate, is_active, note, updated_by)
  VALUES (_employee, _store, btrim(_position), coalesce(_base,0), coalesce(_hourly,0), coalesce(_active,true),
    nullif(btrim(coalesce(_note,'')),''), auth.uid())
  ON CONFLICT (employee_id, store_id) DO UPDATE SET position=EXCLUDED.position, base_salary=EXCLUDED.base_salary,
    hourly_rate=EXCLUDED.hourly_rate, is_active=EXCLUDED.is_active, note=EXCLUDED.note,
    updated_by=auth.uid(), updated_at=now();
END $$;
CREATE FUNCTION public.brewsip_store_link_save_from(_employee uuid, _store uuid, _position text, _base numeric, _hourly numeric, _active boolean, _note text, _effective date) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF _effective IS NOT NULL AND _effective NOT BETWEEN private.v1_now_vn()::date - 366 AND private.v1_now_vn()::date + 366 THEN
    RAISE EXCEPTION 'Ngày áp dụng quá xa'; END IF;
  PERFORM set_config('brewsip.link_effective', coalesce(_effective::text, ''), true);
  PERFORM public.brewsip_store_link_save(_employee, _store, _position, _base, _hourly, _active, _note);
  PERFORM set_config('brewsip.link_effective', '', true);
END $$;
CREATE FUNCTION public.brewsip_store_links(_employee uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE e public.employees;
BEGIN
  SELECT * INTO e FROM public.employees WHERE id=_employee;
  IF NOT FOUND OR NOT private.is_active_user() OR NOT (private.is_owner() OR e.user_id=auth.uid()
      OR private.has_store_access(e.store_id)
      OR EXISTS (SELECT 1 FROM public.employee_store_links l WHERE l.employee_id=e.id AND private.has_store_access(l.store_id))) THEN
    RAISE EXCEPTION 'Không có quyền xem hồ sơ này' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object(
    'can_add', private.is_owner() OR (e.user_id IS DISTINCT FROM auth.uid() AND private.v1_pay_approver(e.store_id)),
    'links', coalesce((SELECT jsonb_agg(jsonb_build_object('store_id', l.store_id, 'store_name', s.store_name,
        'position', l.position, 'is_active', l.is_active, 'note', l.note,
        'pay_visible', private.v1_pay_visible_at(e.id, l.store_id),
        'base_salary', CASE WHEN private.v1_pay_visible_at(e.id, l.store_id) THEN l.base_salary END,
        'hourly_rate', CASE WHEN private.v1_pay_visible_at(e.id, l.store_id) THEN l.hourly_rate END,
        'can_edit', private.v1_link_can_edit(e.id, l.store_id),
        'updated_by_name', private.v1_person_label(l.updated_by), 'updated_at', l.updated_at)
      ORDER BY l.is_active DESC, s.store_name)
      FROM public.employee_store_links l JOIN public.stores s ON s.id=l.store_id WHERE l.employee_id=e.id), '[]'::jsonb));
END $$;
CREATE FUNCTION public.brewsip_store_overview(_month text) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE d0 date; upto date; mul numeric;
BEGIN
  IF NOT private.is_active_user() OR NOT private.is_owner() THEN
    RAISE EXCEPTION 'Chỉ Owner xem được bảng so sánh cửa hàng' USING ERRCODE='42501'; END IF;
  IF _month IS NULL OR _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD');
  IF d0 > private.v1_now_vn()::date THEN RAISE EXCEPTION 'Tháng này chưa bắt đầu'; END IF;
  upto := least((d0 + interval '1 month')::date - 1, private.v1_now_vn()::date);
  SELECT s.ot_multiplier INTO mul FROM public.payroll_settings s LIMIT 1;
  RETURN jsonb_build_object('month', _month, 'up_to', upto, 'stores', coalesce((
    SELECT jsonb_agg(jsonb_build_object('store_id', s.id, 'store_name', s.store_name,
        'staff', w.staff, 'no_pay', w.no_pay, 'hours', p.hours, 'pay', p.pay,
        'late', a.late, 'violations', v.n, 'points', v.pts, 'checklists', c.n, 'checklists_done', c.done) ORDER BY s.store_name)
    FROM public.stores s
    CROSS JOIN LATERAL (
      -- Partner and above are not paid from this page, so a missing salary there is not a gap.
      SELECT count(*) AS staff, count(*) FILTER (WHERE coalesce(k.base_salary, 0) = 0 AND coalesce(k.hourly_rate, 0) = 0
          AND private.v1_employee_rank(e.id) < 40) AS no_pay
      FROM public.employees e LEFT JOIN public.employee_compensation k ON k.employee_id = e.id
      WHERE e.store_id = s.id AND e.status = 'active') w
    CROSS JOIN LATERAL (
      SELECT coalesce(sum(x.hours + x.ot_hours), 0) AS hours,
        coalesce(sum(x.base_earned + coalesce(x.hour_pay, 0) + coalesce(round(x.ot_base * mul), 0)), 0) AS pay
      FROM private.v1_payroll_people(s.id, _month) q CROSS JOIN LATERAL private.v1_pay_calc(q.employee_id, s.id, d0, upto) x) p
    CROSS JOIN LATERAL (
      SELECT count(*) FILTER (WHERE r.late_status IS DISTINCT FROM 'excused' AND private.v1_att_late(r) > 10) AS late
      FROM public.attendance_records r
      WHERE r.store_id = s.id AND r.work_date BETWEEN d0 AND upto AND r.assignment_id IS NOT NULL AND r.check_in_at IS NOT NULL) a
    CROSS JOIN LATERAL (
      SELECT count(*) AS n, coalesce(sum((r.rule_snapshot->>'point_deduction')::int), 0) AS pts
      FROM public.violation_records r WHERE r.store_id = s.id AND r.status = 'approved' AND r.incident_date BETWEEN d0 AND upto) v
    CROSS JOIN LATERAL (
      SELECT count(*) AS n, count(*) FILTER (WHERE r.status = 'completed') AS done
      FROM public.checklist_shift_runs r WHERE r.store_id = s.id AND r.run_date BETWEEN d0 AND upto) c
    WHERE private.v1_store_active(s.id)), '[]'::jsonb));
END $_$;
CREATE FUNCTION public.brewsip_task_result_save(_run uuid, _item uuid, _assigned uuid, _result text, _reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE s uuid := private.v1_run_editable(_run); reason text := nullif(btrim(coalesce(_reason,'')),'');
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.checklist_shift_runs r, jsonb_array_elements(r.template_snapshot->'items') x WHERE r.id=_run AND x->>'id'=_item::text) THEN
    RAISE EXCEPTION 'Công việc không có trong ca này';
  END IF;
  IF _assigned IS NOT NULL AND NOT private.v1_at_store(_assigned, s) THEN
    RAISE EXCEPTION 'Người được giao phải thuộc cửa hàng này';
  END IF;
  IF _result IS NOT NULL AND _result NOT IN ('done','failed','missed','exempt') THEN RAISE EXCEPTION 'Kết quả không hợp lệ'; END IF;
  IF _result = 'exempt' AND reason IS NULL THEN RAISE EXCEPTION 'Cần lý do miễn thực hiện'; END IF;
  IF _result IS NOT NULL AND NOT private.is_owner() AND (
       EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_assigned AND e.user_id=auth.uid())
    OR (_assigned IS NULL AND EXISTS (SELECT 1 FROM public.shift_run_details d JOIN public.employees e ON e.id = ANY(d.staff_ids)
                                      WHERE d.run_id=_run AND e.user_id=auth.uid()))) THEN
    RAISE EXCEPTION 'Không tự xác nhận việc mà chính mình chịu trách nhiệm' USING ERRCODE='42501';
  END IF;
  INSERT INTO public.checklist_task_results(run_id, store_id, item_id, assigned_to, result, result_reason, verified_by, verified_at)
  VALUES (_run, s, _item, _assigned, _result, reason, CASE WHEN _result IS NOT NULL THEN auth.uid() END, CASE WHEN _result IS NOT NULL THEN now() END)
  ON CONFLICT (run_id, item_id) DO UPDATE SET assigned_to=EXCLUDED.assigned_to, result=EXCLUDED.result, result_reason=EXCLUDED.result_reason,
    verified_by=EXCLUDED.verified_by, verified_at=EXCLUDED.verified_at, updated_at=now();
END $$;
CREATE FUNCTION public.brewsip_timesheet_from_attendance(_store uuid, _month text) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE d0 date; d1 date;
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên xem được bảng công' USING ERRCODE='42501'; END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD'); d1 := (d0 + interval '1 month')::date - 1;
  RETURN coalesce((
    WITH ppl AS (
      SELECT e.id FROM public.employees e WHERE private.v1_works_at(e.id, _store)
      UNION SELECT r.employee_id FROM public.attendance_records r WHERE r.store_id=_store AND r.work_date BETWEEN d0 AND d1
    ), rec AS (
      SELECT r.employee_id, sum(private.v1_att_minutes(r)) AS mins, sum(private.v1_att_ot(r)) AS ot,
        count(*) FILTER (WHERE private.v1_att_late(r) > 10 AND r.late_status IS DISTINCT FROM 'excused') AS late_n,
        coalesce(sum(private.v1_att_late(r)) FILTER (WHERE private.v1_att_late(r) > 10 AND r.late_status IS DISTINCT FROM 'excused'), 0) AS late_m,
        count(*) FILTER (WHERE r.check_out_at IS NULL AND r.sched_end IS NOT NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end)) AS forgot,
        count(*) FILTER (WHERE private.v1_att_pending(r)) AS wait, count(*) AS n
      FROM public.attendance_records r WHERE r.store_id=_store AND r.work_date BETWEEN d0 AND d1 AND r.check_in_at IS NOT NULL
      GROUP BY r.employee_id
    ), sch AS (
      SELECT a.employee_id,
        count(*) AS shifts,
        count(*) FILTER (WHERE a.leave_reason IS NULL AND now() >= private.v1_vn_ts(a.work_date, a.end_time)
          AND NOT EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL)) AS absent,
        count(DISTINCT a.work_date) FILTER (WHERE a.leave_reason IS NOT NULL) AS leave_days
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE a.store_id=_store AND a.work_date BETWEEN d0 AND d1
      GROUP BY a.employee_id
    )
    SELECT jsonb_agg(jsonb_build_object('employee_id', p.id, 'full_name', e.full_name,
        'hours', round(coalesce(rec.mins,0) / 60.0, 2), 'ot_hours', round(coalesce(rec.ot,0) / 60.0, 2),
        'late_count', coalesce(rec.late_n,0), 'late_minutes', coalesce(rec.late_m,0),
        'unexcused_absences', coalesce(sch.absent,0), 'approved_leave_days', coalesce(sch.leave_days,0),
        'forgot_out', coalesce(rec.forgot,0), 'pending', coalesce(rec.wait,0), 'self', private.v1_is_self(p.id), 'records', coalesce(rec.n,0), 'shifts', coalesce(sch.shifts,0))
      ORDER BY e.full_name)
    FROM ppl p JOIN public.employees e ON e.id=p.id
    LEFT JOIN rec ON rec.employee_id=p.id LEFT JOIN sch ON sch.employee_id=p.id
  ), '[]'::jsonb);
END $_$;
CREATE FUNCTION public.brewsip_timesheet_save(_store uuid, _month text, _rows jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE x jsonb;
BEGIN
  IF NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý, Partner hoặc Owner được nhập giờ làm' USING ERRCODE='42501';
  END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets WHERE store_id=_store AND month=_month AND status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi duyệt hoặc đã chốt, không sửa giờ làm được';
  END IF;
  PERFORM private.v1_require_open(_store, to_date(_month || '-01', 'YYYY-MM-DD'));
  FOR x IN SELECT * FROM jsonb_array_elements(_rows) LOOP
    IF NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id::text=x->>'employee_id' AND private.v1_at_store(e.id, _store)) THEN
      RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này';
    END IF;
    PERFORM private.v1_not_self((x->>'employee_id')::uuid);
    IF x->>'hours' IS NULL THEN RAISE EXCEPTION 'Chưa nhập giờ làm của %', (SELECT e.full_name FROM public.employees e WHERE e.id::text=x->>'employee_id'); END IF;
    INSERT INTO public.monthly_timesheets(store_id, employee_id, month, hours, ot_hours, late_count, late_minutes,
      unexcused_absences, abandoned_shifts, approved_leave_days, note, entered_by)
    VALUES (_store, (x->>'employee_id')::uuid, _month, coalesce((x->>'hours')::numeric,0), coalesce((x->>'ot_hours')::numeric,0),
      coalesce((x->>'late_count')::int,0), coalesce((x->>'late_minutes')::int,0), coalesce((x->>'unexcused_absences')::int,0),
      coalesce((x->>'abandoned_shifts')::int,0), coalesce((x->>'approved_leave_days')::numeric,0), nullif(btrim(coalesce(x->>'note','')),''), auth.uid())
    ON CONFLICT (store_id, employee_id, month) DO UPDATE SET hours=EXCLUDED.hours, ot_hours=EXCLUDED.ot_hours,
      late_count=EXCLUDED.late_count, late_minutes=EXCLUDED.late_minutes, unexcused_absences=EXCLUDED.unexcused_absences,
      abandoned_shifts=EXCLUDED.abandoned_shifts, approved_leave_days=EXCLUDED.approved_leave_days, note=EXCLUDED.note,
      entered_by=auth.uid(), updated_at=now()
    WHERE (public.monthly_timesheets.hours, public.monthly_timesheets.ot_hours, public.monthly_timesheets.late_count,
           public.monthly_timesheets.late_minutes, public.monthly_timesheets.unexcused_absences, public.monthly_timesheets.abandoned_shifts,
           public.monthly_timesheets.approved_leave_days, public.monthly_timesheets.note)
      IS DISTINCT FROM (EXCLUDED.hours, EXCLUDED.ot_hours, EXCLUDED.late_count, EXCLUDED.late_minutes, EXCLUDED.unexcused_absences,
           EXCLUDED.abandoned_shifts, EXCLUDED.approved_leave_days, EXCLUDED.note);
  END LOOP;
END $_$;
CREATE FUNCTION public.brewsip_training_decide(_id uuid, _action text, _note text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE m public.training_materials%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO m FROM public.training_materials WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_approve(m.store_id) THEN RAISE EXCEPTION 'Cần Owner hoặc người được ủy quyền' USING ERRCODE='42501'; END IF;
  IF _action NOT IN ('reject','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  UPDATE public.training_materials SET status=CASE _action WHEN 'reject' THEN 'rejected' ELSE 'changes_requested' END,
    review_note=nullif(btrim(coalesce(_note,'')),'') WHERE id=_id;
END $$;
CREATE FUNCTION public.brewsip_v1_contract() RETURNS integer
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$ SELECT 1 $$;
CREATE FUNCTION public.brewsip_violation_cancel(_record uuid, _reason text, _expected_updated_at timestamp with time zone) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v public.violation_records; why text;
BEGIN
 why := nullif(btrim(coalesce(_reason,'')),'');
 IF why IS NULL THEN RAISE EXCEPTION 'Cần ghi lý do hủy trừ điểm'; END IF;
 IF length(why) > 1000 THEN RAISE EXCEPTION 'Lý do tối đa 1000 ký tự'; END IF;
 SELECT * INTO v FROM public.violation_records WHERE id=_record FOR UPDATE;
 IF NOT FOUND OR NOT private.v1_violation_visible(v.id) THEN RAISE EXCEPTION 'Không tìm thấy biên bản'; END IF;
 IF NOT private.v1_viol_can_decide(v.store_id) THEN
  RAISE EXCEPTION 'Chỉ Quản lý, Owner hoặc người được ủy quyền được hủy trừ điểm' USING ERRCODE='42501';
 END IF;
 IF NOT private.is_owner() AND (v.reported_by = auth.uid() OR private.is_own_employee(v.employee_id)) THEN
  RAISE EXCEPTION 'Không được tự hủy biên bản do mình lập hoặc của chính mình';
 END IF;
 IF v.updated_at <> _expected_updated_at THEN RAISE EXCEPTION 'Biên bản vừa thay đổi, tải lại trang rồi thử lại'; END IF;
 IF v.status <> 'approved' THEN RAISE EXCEPTION 'Chỉ hủy được biên bản đã duyệt'; END IF;
 IF v.employee_explanation IS NULL THEN RAISE EXCEPTION 'Nhân viên chưa gửi giải trình'; END IF;
 IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets bs WHERE bs.store_id=v.store_id
            AND bs.month=to_char(v.incident_date,'YYYY-MM') AND bs.status IN ('submitted','approved')) THEN
  RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi hoặc đã duyệt, không hủy trừ điểm được nữa';
 END IF;
 PERFORM set_config('brewsip.violation_cancel', v.id::text, true);
 UPDATE public.violation_records SET status='rejected', decision_reason='Hủy trừ điểm: ' || why WHERE id=v.id;
 PERFORM set_config('brewsip.violation_cancel', '', true);
 UPDATE public.attendance_records SET late_status='excused',
   late_reason=left('Chấp nhận giải trình: ' || why, 500), late_by=auth.uid(), late_at=now(), updated_at=now()
 WHERE late_violation_id=v.id AND late_status='unexcused';
 UPDATE public.attendance_records SET early_status='excused',
   early_reason=left('Chấp nhận giải trình: ' || why, 500), early_by=auth.uid(), early_at=now(), updated_at=now()
 WHERE early_violation_id=v.id AND early_status='unexcused';
END $$;
CREATE FUNCTION public.brewsip_violation_notice() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
 SELECT jsonb_build_object(
  'explain_days', private.v1_explain_days(),
  'mine', coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'name',v.rule_snapshot->>'violation_name',
       'incident_date',v.incident_date,'status',v.status,'points',v.rule_snapshot->'point_deduction',
       'until', CASE WHEN v.status='approved' THEN v.approved_at + make_interval(days => private.v1_explain_days()) END)
       ORDER BY v.created_at DESC)
     FROM public.violation_records v
     WHERE private.is_own_employee(v.employee_id) AND private.v1_store_active(v.store_id)
       AND v.employee_explanation IS NULL
       AND (v.status='pending' OR (v.status='approved' AND v.approved_at > now() - make_interval(days => private.v1_explain_days())))), '[]'::jsonb),
  'to_review', coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'name',v.rule_snapshot->>'violation_name',
       'incident_date',v.incident_date,'employee',e.full_name,'store_id',v.store_id) ORDER BY v.updated_at DESC)
     FROM public.violation_records v JOIN public.employees e ON e.id=v.employee_id
     WHERE v.status='approved' AND v.employee_explanation IS NOT NULL
       AND v.approved_at > now() - interval '14 days'
       AND private.v1_viol_can_decide(v.store_id)
       AND (private.is_owner() OR (v.reported_by IS DISTINCT FROM auth.uid() AND NOT private.is_own_employee(v.employee_id)))
       AND EXISTS (SELECT 1 FROM public.violation_record_events ev WHERE ev.violation_record_id=v.id
                   AND ev.event_type='explanation' AND ev.created_at > v.approved_at)), '[]'::jsonb)
 )
$$;
CREATE FUNCTION public.employee_history(_employee uuid) RETURNS TABLE(id uuid, action text, created_at timestamp with time zone, old_status text, new_status text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
 SELECT a.id,a.action,a.created_at,a.old_data->>'status',a.new_data->>'status'
 FROM public.audit_logs a JOIN public.employees e ON e.id=a.record_id
 WHERE e.id=_employee AND a.table_name='employees' AND private.v1_store_active(e.store_id)
 AND (private.is_own_employee(e.id) OR private.has_store_role(e.store_id,ARRAY['manager','partner']::public.app_role[]))
 ORDER BY a.created_at DESC LIMIT 100
$$;
CREATE FUNCTION public.guard_profile() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  IF auth.uid() IS NOT NULL
     AND NOT private.is_owner()
     AND NEW.is_active IS DISTINCT FROM OLD.is_active THEN
    RAISE EXCEPTION 'Không có quyền đổi trạng thái tài khoản';
  END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION public.guard_violation_record() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  uid uuid := auth.uid();
  is_mgr boolean;
  flag_explain boolean;
  flag_cancel boolean;
BEGIN
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  IF uid IS NULL THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    IF NOT private.v1_at_store(NEW.employee_id, NEW.store_id) THEN -- 56: second store too (also "Không phép" there)
      RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này';
    END IF;
    -- SQL 37: "Đi muộn không phép" files an already-approved record (Owner decision 2026-12-20).
    IF coalesce(current_setting('brewsip.late_violation', true), '') = NEW.id::text THEN
      NEW.status := 'approved';
      NEW.approved_by := uid;
      NEW.approved_at := now();
      NEW.reported_by := uid;
      NEW.employee_explanation := NULL;
      RETURN NEW;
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
  -- SQL 42: one-shot flags set only by brewsip_explain_violation / brewsip_violation_cancel.
  flag_explain := coalesce(current_setting('brewsip.violation_explain', true), '') = OLD.id::text;
  flag_cancel := coalesce(current_setting('brewsip.violation_cancel', true), '') = OLD.id::text;
  is_mgr := private.has_store_role(OLD.store_id, ARRAY['manager']::public.app_role[]
  );
  IF NOT is_mgr THEN
    IF NOT (OLD.status = 'pending' OR flag_explain OR flag_cancel)
       OR (NOT flag_cancel AND NOT private.is_own_employee(OLD.employee_id)) THEN
      RAISE EXCEPTION 'Không có quyền sửa biên bản này';
    END IF;
    IF NOT flag_cancel AND (to_jsonb(NEW) - 'employee_explanation' - 'updated_at')
       <> (to_jsonb(OLD) - 'employee_explanation' - 'updated_at') THEN
      RAISE EXCEPTION 'Nhân viên chỉ được gửi giải trình';
    END IF;
    IF flag_cancel THEN
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    END IF;
    NEW.updated_at := now();
    RETURN NEW;
  END IF;
  IF OLD.status = 'approved' AND NOT private.is_owner()
     AND coalesce(current_setting('brewsip.late_violation', true), '') <> OLD.id::text
     AND NOT flag_explain AND NOT flag_cancel THEN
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
CREATE FUNCTION public.handle_new_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  INSERT INTO public.profiles(id, full_name) VALUES (NEW.id, NEW.raw_user_meta_data->>'full_name')
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW; -- không tạo role/Owner; auth lifecycle duy nhất
END $$;
CREATE FUNCTION public.list_store_employees(_store_id uuid) RETURNS TABLE(id uuid, employee_code text, full_name text, "position" text, status public.employee_status, store_id uuid)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT e.id, e.employee_code, e.full_name, e.position, e.status, e.store_id
  FROM public.employees e WHERE e.store_id=_store_id
    AND auth.uid() IS NOT NULL
    AND private.has_store_role(_store_id, ARRAY['manager','shift_leader']::public.app_role[]);
$$;
CREATE FUNCTION public.set_updated_at() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
BEGIN NEW.updated_at = now(); RETURN NEW; END $$;
CREATE FUNCTION public.write_audit_log() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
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
CREATE TABLE auth.identities (
    id uuid,
    user_id uuid,
    provider text,
    provider_id text,
    identity_data jsonb
);
CREATE TABLE auth.refresh_tokens (
    id bigint NOT NULL,
    user_id text,
    session_id uuid
);
CREATE SEQUENCE auth.refresh_tokens_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;
ALTER SEQUENCE auth.refresh_tokens_id_seq OWNED BY auth.refresh_tokens.id;
CREATE TABLE auth.sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid
);
CREATE TABLE auth.users (
    id uuid NOT NULL,
    email text,
    phone text,
    encrypted_password text,
    banned_until timestamp with time zone,
    raw_user_meta_data jsonb,
    raw_app_meta_data jsonb,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone,
    last_sign_in_at timestamp with time zone,
    email_confirmed_at timestamp with time zone,
    phone_confirmed_at timestamp with time zone
);
CREATE TABLE private.employee_home_history (
    id bigint NOT NULL,
    employee_id uuid NOT NULL,
    old_store_id uuid,
    store_id uuid NOT NULL,
    from_date date NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE private.employee_home_history ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME private.employee_home_history_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);
CREATE TABLE private.login_temp_marks (
    user_id uuid NOT NULL,
    mark text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);
COMMENT ON TABLE private.login_temp_marks IS 'Fingerprint of the stored temporary-password hash, to tell whether it was really changed.';
CREATE TABLE private.store_link_pay_history (
    id bigint NOT NULL,
    employee_id uuid NOT NULL,
    store_id uuid NOT NULL,
    old_base_salary numeric,
    old_hourly_rate numeric,
    base_salary numeric NOT NULL,
    hourly_rate numeric NOT NULL,
    effective_date date NOT NULL,
    changed_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE private.store_link_pay_history ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME private.store_link_pay_history_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);
CREATE TABLE private.v1_acl_backup (
    oid oid,
    nspname name,
    relname name,
    relowner oid,
    relacl aclitem[],
    effective_acl aclitem[]
);
CREATE TABLE public.account_invitations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    employee_id uuid NOT NULL,
    email text NOT NULL,
    store_id uuid NOT NULL,
    role public.app_role NOT NULL,
    auth_user_id uuid,
    status text DEFAULT 'pending'::text NOT NULL,
    invited_by uuid NOT NULL,
    sent_at timestamp with time zone,
    closed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT account_invitations_email_check CHECK (((email = lower(email)) AND (POSITION(('@'::text) IN (email)) > 1))),
    CONSTRAINT account_invitations_role_check CHECK ((role <> 'owner'::public.app_role)),
    CONSTRAINT account_invitations_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'sent'::text, 'link_failed'::text, 'accepted'::text, 'cancelled'::text])))
);
CREATE TABLE public.attendance_corrections (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    record_id uuid NOT NULL,
    old_in timestamp with time zone,
    old_out timestamp with time zone,
    new_in timestamp with time zone,
    new_out timestamp with time zone,
    reason text NOT NULL,
    corrected_by uuid NOT NULL,
    corrected_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT attendance_corrections_reason_check CHECK (((length(btrim(reason)) >= 1) AND (length(btrim(reason)) <= 500)))
);
CREATE TABLE public.audit_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    actor_id uuid,
    action text NOT NULL,
    table_name text NOT NULL,
    record_id uuid,
    old_data jsonb,
    new_data jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    reason text
);
CREATE TABLE public.bonus_settings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid,
    performance_fund numeric(12,0) DEFAULT 1000000 NOT NULL,
    revenue_fund numeric(12,0) DEFAULT 2000000 NOT NULL,
    revenue_target numeric(14,0) DEFAULT 300000000 NOT NULL,
    shift_bonus numeric(12,0) DEFAULT 50000 NOT NULL,
    shift_target numeric(14,0) DEFAULT 4000000 NOT NULL,
    shift_target_evening numeric(14,0) DEFAULT 2000000 NOT NULL,
    coef_bands jsonb DEFAULT '[{"min": 95, "coef": 1}, {"min": 90, "coef": 0.95}, {"min": 80, "coef": 0.85}, {"min": 70, "coef": 0.7}, {"min": 60, "coef": 0.5}]'::jsonb NOT NULL,
    full_time_hours numeric(6,2) DEFAULT 200 NOT NULL,
    part_time_min_hours numeric(6,2) DEFAULT 100 NOT NULL,
    attendance_fund numeric(12,0) DEFAULT 1000000 NOT NULL,
    attendance_late_step numeric(4,2) DEFAULT 0.10 NOT NULL,
    attendance_zero_on_absence boolean DEFAULT true NOT NULL,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT bonus_settings_attendance_fund_check CHECK (((attendance_fund >= (0)::numeric) AND (attendance_fund <= (1000000000)::numeric))),
    CONSTRAINT bonus_settings_attendance_late_step_check CHECK (((attendance_late_step >= (0)::numeric) AND (attendance_late_step <= (1)::numeric))),
    CONSTRAINT bonus_settings_performance_fund_check CHECK (((performance_fund >= (0)::numeric) AND (performance_fund <= (1000000000)::numeric))),
    CONSTRAINT bonus_settings_revenue_fund_check CHECK (((revenue_fund >= (0)::numeric) AND (revenue_fund <= (1000000000)::numeric))),
    CONSTRAINT bonus_settings_revenue_target_check CHECK (((revenue_target >= (1)::numeric) AND (revenue_target <= ('100000000000'::bigint)::numeric))),
    CONSTRAINT bonus_settings_shift_bonus_check CHECK (((shift_bonus >= (0)::numeric) AND (shift_bonus <= (100000000)::numeric))),
    CONSTRAINT bonus_settings_shift_target_check CHECK ((shift_target >= (0)::numeric)),
    CONSTRAINT bonus_settings_shift_target_evening_check CHECK ((shift_target_evening >= (0)::numeric))
);
CREATE TABLE public.checklist_item_responses (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    run_id uuid NOT NULL,
    item_id uuid NOT NULL,
    completed boolean DEFAULT false NOT NULL,
    performed_by uuid NOT NULL,
    performed_at timestamp with time zone DEFAULT now() NOT NULL,
    note text DEFAULT ''::text NOT NULL,
    evidence_paths text[] DEFAULT '{}'::text[] NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid DEFAULT auth.uid() NOT NULL
);
CREATE TABLE public.checklist_shift_runs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    template_id uuid NOT NULL,
    run_date date NOT NULL,
    shift text NOT NULL,
    kind text NOT NULL,
    template_snapshot jsonb NOT NULL,
    status text DEFAULT 'open'::text NOT NULL,
    created_by uuid NOT NULL,
    completed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    template_version_id uuid NOT NULL,
    busy boolean DEFAULT false NOT NULL,
    note text,
    CONSTRAINT checklist_shift_runs_kind_check CHECK ((kind = ANY (ARRAY['shift'::text, 'opening'::text, 'handover'::text, 'closing'::text]))),
    CONSTRAINT checklist_shift_runs_note_check CHECK (((note IS NULL) OR (length(note) <= 2000))),
    CONSTRAINT checklist_shift_runs_shift_check CHECK ((length(btrim(shift)) > 0)),
    CONSTRAINT checklist_shift_runs_status_check CHECK ((status = ANY (ARRAY['open'::text, 'completed'::text])))
);
CREATE TABLE public.checklist_task_results (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    run_id uuid NOT NULL,
    store_id uuid NOT NULL,
    item_id uuid NOT NULL,
    assigned_to uuid,
    result text,
    result_reason text,
    verified_by uuid,
    verified_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT checklist_task_results_check CHECK (((result <> 'exempt'::text) OR (length(btrim(COALESCE(result_reason, ''::text))) > 0))),
    CONSTRAINT checklist_task_results_result_check CHECK (((result IS NULL) OR (result = ANY (ARRAY['done'::text, 'failed'::text, 'missed'::text, 'exempt'::text])))),
    CONSTRAINT checklist_task_results_result_reason_check CHECK (((result_reason IS NULL) OR (length(result_reason) <= 1000)))
);
CREATE TABLE public.checklist_template_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    template_id uuid NOT NULL,
    store_id uuid NOT NULL,
    version integer NOT NULL,
    snapshot jsonb NOT NULL,
    created_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT checklist_template_versions_version_check CHECK ((version > 0))
);
CREATE TABLE public.checklist_templates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    name text NOT NULL,
    kind text NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    items jsonb DEFAULT '[]'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid DEFAULT auth.uid() NOT NULL,
    CONSTRAINT checklist_templates_items_check CHECK ((jsonb_typeof(items) = 'array'::text)),
    CONSTRAINT checklist_templates_kind_check CHECK ((kind = ANY (ARRAY['shift'::text, 'opening'::text, 'handover'::text, 'closing'::text]))),
    CONSTRAINT checklist_templates_name_check CHECK ((length(btrim(name)) > 0)),
    CONSTRAINT checklist_templates_version_check CHECK ((version > 0))
);
CREATE TABLE public.employee_compensation (
    employee_id uuid NOT NULL,
    base_salary numeric(12,0),
    hourly_rate numeric(12,0),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT employee_compensation_base_salary_check CHECK ((base_salary >= (0)::numeric)),
    CONSTRAINT employee_compensation_hourly_rate_check CHECK ((hourly_rate >= (0)::numeric))
);
CREATE TABLE public.employee_compensation_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    employee_id uuid NOT NULL,
    store_id uuid NOT NULL,
    old_base_salary numeric,
    old_hourly_rate numeric,
    base_salary numeric,
    hourly_rate numeric,
    effective_date date DEFAULT ((now() AT TIME ZONE 'Asia/Ho_Chi_Minh'::text))::date NOT NULL,
    source text NOT NULL,
    raise_id uuid,
    note text,
    changed_by uuid,
    changed_by_role text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT employee_compensation_history_note_check CHECK (((note IS NULL) OR (length(note) <= 2000))),
    CONSTRAINT employee_compensation_history_source_check CHECK ((source = ANY (ARRAY['initial'::text, 'manual'::text, 'raise'::text, 'legacy'::text])))
);
CREATE TABLE public.employee_status_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    employee_id uuid NOT NULL,
    action text NOT NULL,
    effective_date date NOT NULL,
    reason text,
    login_locked boolean,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT employee_status_events_action_check CHECK ((action = ANY (ARRAY['resigned'::text, 'rehired'::text]))),
    CONSTRAINT employee_status_events_reason_check CHECK (((reason IS NULL) OR (length(reason) <= 1000)))
);
CREATE TABLE public.employee_store_links (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    employee_id uuid NOT NULL,
    store_id uuid NOT NULL,
    "position" text NOT NULL,
    base_salary numeric(14,0) DEFAULT 0 NOT NULL,
    hourly_rate numeric(12,0) DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    note text,
    updated_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT employee_store_links_base_salary_check CHECK ((base_salary >= (0)::numeric)),
    CONSTRAINT employee_store_links_hourly_rate_check CHECK ((hourly_rate >= (0)::numeric)),
    CONSTRAINT employee_store_links_note_check CHECK (((note IS NULL) OR (length(note) <= 500))),
    CONSTRAINT employee_store_links_position_check CHECK (((length(btrim("position")) >= 1) AND (length(btrim("position")) <= 100)))
);
CREATE TABLE public.employees (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    employee_code text NOT NULL,
    full_name text NOT NULL,
    phone text,
    "position" text,
    employment_type public.employment_type DEFAULT 'part_time'::public.employment_type NOT NULL,
    store_id uuid NOT NULL,
    user_id uuid,
    start_date date,
    status public.employee_status DEFAULT 'active'::public.employee_status NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    date_of_birth date,
    is_probation boolean DEFAULT false NOT NULL,
    CONSTRAINT employees_date_of_birth_check CHECK (((date_of_birth IS NULL) OR ((date_of_birth >= '1940-01-01'::date) AND (date_of_birth <= '2015-12-31'::date))))
);
CREATE TABLE public.monthly_bonus_lines (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    sheet_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    employee_name text NOT NULL,
    kind text NOT NULL,
    hours numeric(6,2) NOT NULL,
    ot_hours numeric(6,2) DEFAULT 0 NOT NULL,
    tasks_assigned numeric(8,0) DEFAULT 0 NOT NULL,
    tasks_done numeric(8,0) DEFAULT 0 NOT NULL,
    checklist_score numeric(5,2),
    violation_count integer DEFAULT 0 NOT NULL,
    violation_points integer DEFAULT 0 NOT NULL,
    kpi_score numeric(5,2),
    coef numeric(3,2) DEFAULT 0 NOT NULL,
    eligible boolean NOT NULL,
    ineligible_reason text,
    attendance_ok boolean DEFAULT false NOT NULL,
    performance_bonus numeric(12,0) DEFAULT 0 NOT NULL,
    revenue_bonus numeric(12,0) DEFAULT 0 NOT NULL,
    shift_bonus numeric(12,0) DEFAULT 0 NOT NULL,
    attendance_bonus numeric(12,0) DEFAULT 0 NOT NULL,
    birthday_bonus numeric(12,0) DEFAULT 0 NOT NULL,
    total numeric(12,0) DEFAULT 0 NOT NULL,
    detail jsonb DEFAULT '{}'::jsonb NOT NULL,
    CONSTRAINT monthly_bonus_lines_attendance_bonus_check CHECK ((attendance_bonus >= (0)::numeric)),
    CONSTRAINT monthly_bonus_lines_birthday_bonus_check CHECK ((birthday_bonus >= (0)::numeric)),
    CONSTRAINT monthly_bonus_lines_coef_check CHECK (((coef >= (0)::numeric) AND (coef <= (1)::numeric))),
    CONSTRAINT monthly_bonus_lines_kind_check CHECK ((kind = ANY (ARRAY['full_time'::text, 'part_time'::text, 'probation'::text]))),
    CONSTRAINT monthly_bonus_lines_performance_bonus_check CHECK ((performance_bonus >= (0)::numeric)),
    CONSTRAINT monthly_bonus_lines_revenue_bonus_check CHECK ((revenue_bonus >= (0)::numeric)),
    CONSTRAINT monthly_bonus_lines_shift_bonus_check CHECK ((shift_bonus >= (0)::numeric))
);
CREATE TABLE public.monthly_bonus_sheets (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    month text NOT NULL,
    status text DEFAULT 'draft'::text NOT NULL,
    settings_snapshot jsonb NOT NULL,
    total_hours numeric(8,2) DEFAULT 0 NOT NULL,
    revenue_actual numeric(14,0),
    revenue_reached boolean DEFAULT false NOT NULL,
    performance_paid numeric(12,0) DEFAULT 0 NOT NULL,
    revenue_paid numeric(12,0) DEFAULT 0 NOT NULL,
    shift_paid numeric(12,0) DEFAULT 0 NOT NULL,
    attendance_paid numeric(12,0) DEFAULT 0 NOT NULL,
    prepared_by uuid,
    prepared_at timestamp with time zone,
    decided_by uuid,
    decided_at timestamp with time zone,
    decided_role text,
    decision_note text,
    reopened_by uuid,
    reopened_at timestamp with time zone,
    reopen_reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT monthly_bonus_sheets_check CHECK ((performance_paid <= ((settings_snapshot ->> 'performance_fund'::text))::numeric)),
    CONSTRAINT monthly_bonus_sheets_check1 CHECK ((revenue_paid <= ((settings_snapshot ->> 'revenue_fund'::text))::numeric)),
    CONSTRAINT monthly_bonus_sheets_check2 CHECK ((attendance_paid <= ((settings_snapshot ->> 'attendance_fund'::text))::numeric)),
    CONSTRAINT monthly_bonus_sheets_month_check CHECK ((month ~ '^\d{4}-(0[1-9]|1[0-2])$'::text)),
    CONSTRAINT monthly_bonus_sheets_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'submitted'::text, 'approved'::text, 'changes_requested'::text])))
);
CREATE TABLE public.monthly_timesheets (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    month text NOT NULL,
    hours numeric(6,2) DEFAULT 0 NOT NULL,
    ot_hours numeric(6,2) DEFAULT 0 NOT NULL,
    late_count integer DEFAULT 0 NOT NULL,
    late_minutes integer DEFAULT 0 NOT NULL,
    unexcused_absences integer DEFAULT 0 NOT NULL,
    abandoned_shifts integer DEFAULT 0 NOT NULL,
    approved_leave_days numeric(4,1) DEFAULT 0 NOT NULL,
    note text,
    entered_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT monthly_timesheets_abandoned_shifts_check CHECK (((abandoned_shifts >= 0) AND (abandoned_shifts <= 100))),
    CONSTRAINT monthly_timesheets_approved_leave_days_check CHECK (((approved_leave_days >= (0)::numeric) AND (approved_leave_days <= (31)::numeric))),
    CONSTRAINT monthly_timesheets_hours_check CHECK (((hours >= (0)::numeric) AND (hours <= (744)::numeric))),
    CONSTRAINT monthly_timesheets_late_count_check CHECK (((late_count >= 0) AND (late_count <= 100))),
    CONSTRAINT monthly_timesheets_late_minutes_check CHECK (((late_minutes >= 0) AND (late_minutes <= 100000))),
    CONSTRAINT monthly_timesheets_month_check CHECK ((month ~ '^\d{4}-(0[1-9]|1[0-2])$'::text)),
    CONSTRAINT monthly_timesheets_note_check CHECK (((note IS NULL) OR (length(note) <= 1000))),
    CONSTRAINT monthly_timesheets_ot_hours_check CHECK (((ot_hours >= (0)::numeric) AND (ot_hours <= (744)::numeric))),
    CONSTRAINT monthly_timesheets_unexcused_absences_check CHECK (((unexcused_absences >= 0) AND (unexcused_absences <= 31)))
);
CREATE TABLE public.payroll_settings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    meal_allowance numeric(12,0) DEFAULT 25000 NOT NULL,
    meal_min_hours numeric(4,2) DEFAULT 7 NOT NULL,
    ot_multiplier numeric(4,2) DEFAULT 1 NOT NULL,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    advance_percent numeric(5,2) DEFAULT 50 NOT NULL,
    advance_from_day integer DEFAULT 15 NOT NULL,
    advance_per_month integer DEFAULT 1 NOT NULL,
    CONSTRAINT payroll_settings_advance_from_day_check CHECK (((advance_from_day >= 1) AND (advance_from_day <= 28))),
    CONSTRAINT payroll_settings_advance_per_month_check CHECK (((advance_per_month >= 0) AND (advance_per_month <= 5))),
    CONSTRAINT payroll_settings_advance_percent_check CHECK (((advance_percent >= (0)::numeric) AND (advance_percent <= (100)::numeric))),
    CONSTRAINT payroll_settings_meal_allowance_check CHECK (((meal_allowance >= (0)::numeric) AND (meal_allowance <= (1000000)::numeric))),
    CONSTRAINT payroll_settings_meal_min_hours_check CHECK (((meal_min_hours >= (0)::numeric) AND (meal_min_hours <= (24)::numeric))),
    CONSTRAINT payroll_settings_ot_multiplier_check CHECK (((ot_multiplier >= (1)::numeric) AND (ot_multiplier <= (5)::numeric)))
);
CREATE TABLE public.payroll_sheets (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    month text NOT NULL,
    status text DEFAULT 'draft'::text NOT NULL,
    settings_snapshot jsonb NOT NULL,
    bonus_status text,
    prepared_by uuid NOT NULL,
    prepared_at timestamp with time zone DEFAULT now() NOT NULL,
    decided_by uuid,
    decided_at timestamp with time zone,
    decision_note text,
    reopened_by uuid,
    reopened_at timestamp with time zone,
    reopen_reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT payroll_sheets_decision_note_check CHECK (((decision_note IS NULL) OR (length(decision_note) <= 1000))),
    CONSTRAINT payroll_sheets_month_check CHECK ((month ~ '^\d{4}-(0[1-9]|1[0-2])$'::text)),
    CONSTRAINT payroll_sheets_reopen_reason_check CHECK (((reopen_reason IS NULL) OR (length(reopen_reason) <= 1000))),
    CONSTRAINT payroll_sheets_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'submitted'::text, 'approved'::text, 'changes_requested'::text])))
);
CREATE TABLE public.performance_reviews (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    employee_id uuid NOT NULL,
    store_id uuid NOT NULL,
    employee_name text NOT NULL,
    month text NOT NULL,
    revision integer NOT NULL,
    supersedes uuid,
    correction_reason text DEFAULT ''::text NOT NULL,
    note text NOT NULL,
    metrics jsonb NOT NULL,
    reviewer_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT performance_reviews_month_check CHECK ((month ~ '^\d{4}-(0[1-9]|1[0-2])$'::text)),
    CONSTRAINT performance_reviews_note_check CHECK (((length(btrim(note)) >= 1) AND (length(btrim(note)) <= 4000))),
    CONSTRAINT performance_reviews_revision_check CHECK ((revision > 0))
);
CREATE TABLE public.profiles (
    id uuid NOT NULL,
    full_name text,
    phone text,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.raise_proposals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    employee_id uuid NOT NULL,
    store_id uuid NOT NULL,
    employee_name text NOT NULL,
    proposed_by uuid NOT NULL,
    current_base_salary numeric(12,0),
    current_hourly_rate numeric(12,0),
    proposed_base_salary numeric(12,0),
    proposed_hourly_rate numeric(12,0),
    reason text NOT NULL,
    facts jsonb NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL,
    decided_by uuid,
    decided_at timestamp with time zone,
    decision_note text,
    effective_date date,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    decided_role text,
    CONSTRAINT raise_proposals_check CHECK (((proposed_base_salary IS NOT NULL) OR (proposed_hourly_rate IS NOT NULL))),
    CONSTRAINT raise_proposals_proposed_base_salary_check CHECK (((proposed_base_salary IS NULL) OR ((proposed_base_salary >= (0)::numeric) AND (proposed_base_salary <= (1000000000)::numeric)))),
    CONSTRAINT raise_proposals_proposed_hourly_rate_check CHECK (((proposed_hourly_rate IS NULL) OR ((proposed_hourly_rate >= (0)::numeric) AND (proposed_hourly_rate <= (10000000)::numeric)))),
    CONSTRAINT raise_proposals_reason_check CHECK (((length(btrim(reason)) >= 1) AND (length(btrim(reason)) <= 2000))),
    CONSTRAINT raise_proposals_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text, 'cancelled'::text, 'changes_requested'::text])))
);
CREATE TABLE public.raise_settings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    levels jsonb NOT NULL,
    full_time_hours numeric NOT NULL,
    part_time_hours numeric NOT NULL,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT raise_settings_full_time_hours_check CHECK (((full_time_hours >= (0)::numeric) AND (full_time_hours <= (400)::numeric))),
    CONSTRAINT raise_settings_part_time_hours_check CHECK (((part_time_hours >= (0)::numeric) AND (part_time_hours <= (400)::numeric)))
);
CREATE TABLE public.revenue_bonus_shares (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    kpi_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    employee_name text NOT NULL,
    amount numeric(12,0) NOT NULL,
    deduction numeric(12,0) DEFAULT 0 NOT NULL,
    note text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT revenue_bonus_shares_amount_check CHECK (((amount >= (0)::numeric) AND (amount <= ('10000000000'::bigint)::numeric))),
    CONSTRAINT revenue_bonus_shares_deduction_check CHECK ((deduction >= (0)::numeric)),
    CONSTRAINT revenue_bonus_shares_note_check CHECK (((note IS NULL) OR (length(note) <= 500)))
);
CREATE TABLE public.revenue_kpis (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    month text NOT NULL,
    target_revenue numeric(14,0) NOT NULL,
    tiers jsonb NOT NULL,
    target_status text NOT NULL,
    set_by uuid NOT NULL,
    set_at timestamp with time zone DEFAULT now() NOT NULL,
    target_decided_by uuid,
    target_decided_at timestamp with time zone,
    target_note text,
    actual_revenue numeric(14,0),
    actual_by uuid,
    actual_at timestamp with time zone,
    split_status text DEFAULT 'none'::text NOT NULL,
    split_by uuid,
    split_at timestamp with time zone,
    split_decided_by uuid,
    split_decided_at timestamp with time zone,
    split_note text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    target_decided_role text,
    split_decided_role text,
    CONSTRAINT revenue_kpis_actual_revenue_check CHECK (((actual_revenue IS NULL) OR ((actual_revenue >= (0)::numeric) AND (actual_revenue <= ('100000000000'::bigint)::numeric)))),
    CONSTRAINT revenue_kpis_month_check CHECK ((month ~ '^\d{4}-(0[1-9]|1[0-2])$'::text)),
    CONSTRAINT revenue_kpis_split_status_check CHECK ((split_status = ANY (ARRAY['none'::text, 'draft'::text, 'submitted'::text, 'approved'::text, 'rejected'::text, 'changes_requested'::text]))),
    CONSTRAINT revenue_kpis_target_revenue_check CHECK (((target_revenue >= (1)::numeric) AND (target_revenue <= ('100000000000'::bigint)::numeric))),
    CONSTRAINT revenue_kpis_target_status_check CHECK ((target_status = ANY (ARRAY['draft'::text, 'pending'::text, 'approved'::text, 'rejected'::text, 'changes_requested'::text])))
);
CREATE TABLE public.schedule_row_order (
    store_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    pos integer NOT NULL,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT schedule_row_order_pos_check CHECK ((pos >= 1))
);
CREATE TABLE public.schedule_weeks (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    week_start date NOT NULL,
    status text DEFAULT 'draft'::text NOT NULL,
    published_by uuid,
    published_at timestamp with time zone,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT schedule_weeks_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'published'::text]))),
    CONSTRAINT schedule_weeks_week_start_check CHECK ((EXTRACT(isodow FROM week_start) = (1)::numeric))
);
CREATE TABLE public.shift_bonus_awards (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    run_id uuid NOT NULL,
    store_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    run_date date NOT NULL,
    shift text NOT NULL,
    amount numeric(12,0) NOT NULL,
    eligible boolean NOT NULL,
    reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT shift_bonus_awards_amount_check CHECK ((amount >= (0)::numeric))
);
CREATE TABLE public.shift_registrations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    work_date date NOT NULL,
    shift_type_id uuid NOT NULL,
    created_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.shift_run_details (
    run_id uuid NOT NULL,
    store_id uuid NOT NULL,
    staff_ids uuid[] DEFAULT '{}'::uuid[] NOT NULL,
    shift_revenue numeric(14,0),
    entered_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT shift_run_details_shift_revenue_check CHECK (((shift_revenue IS NULL) OR (shift_revenue >= (0)::numeric)))
);
CREATE TABLE public.shift_types (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    name text NOT NULL,
    start_time time without time zone NOT NULL,
    end_time time without time zone NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT shift_types_check CHECK ((end_time > start_time)),
    CONSTRAINT shift_types_name_check CHECK (((length(btrim(name)) >= 1) AND (length(btrim(name)) <= 60)))
);
CREATE TABLE public.stores (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_code text NOT NULL,
    store_name text NOT NULL,
    address text,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.training_assignments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    material_id uuid NOT NULL,
    store_id uuid NOT NULL,
    role public.app_role NOT NULL,
    is_active boolean NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT training_assignments_role_check CHECK ((role <> 'owner'::public.app_role))
);
CREATE TABLE public.training_categories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    name text NOT NULL,
    is_archived boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid DEFAULT auth.uid() NOT NULL,
    CONSTRAINT training_categories_name_check CHECK ((length(btrim(name)) > 0))
);
CREATE TABLE public.training_completions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    material_id uuid NOT NULL,
    user_id uuid NOT NULL,
    material_revision integer NOT NULL,
    material_snapshot jsonb NOT NULL,
    completed_at timestamp with time zone DEFAULT now() NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    material_version_id uuid NOT NULL,
    created_by uuid DEFAULT auth.uid() NOT NULL
);
CREATE TABLE public.training_material_stores (
    material_id uuid NOT NULL,
    store_id uuid NOT NULL,
    added_by uuid DEFAULT auth.uid() NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.training_material_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    material_id uuid NOT NULL,
    store_id uuid NOT NULL,
    revision integer NOT NULL,
    snapshot jsonb NOT NULL,
    created_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT training_material_versions_revision_check CHECK ((revision > 0))
);
CREATE TABLE public.training_materials (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    store_id uuid NOT NULL,
    category_id uuid,
    title text NOT NULL,
    body text DEFAULT ''::text NOT NULL,
    status text DEFAULT 'draft'::text NOT NULL,
    target_roles public.app_role[] DEFAULT ARRAY['staff'::public.app_role, 'shift_leader'::public.app_role, 'manager'::public.app_role, 'partner'::public.app_role] NOT NULL,
    attachment_paths text[] DEFAULT '{}'::text[] NOT NULL,
    revision integer DEFAULT 1 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    description text DEFAULT ''::text NOT NULL,
    video_url text DEFAULT ''::text NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_by uuid DEFAULT auth.uid() NOT NULL,
    submitted_by uuid,
    approved_by uuid,
    approved_at timestamp with time zone,
    review_note text,
    reviewed_by uuid,
    reviewed_at timestamp with time zone,
    CONSTRAINT tm_video_https CHECK (((video_url = ''::text) OR (video_url ~ '^https://'::text))),
    CONSTRAINT training_materials_review_note_check CHECK (((review_note IS NULL) OR (length(review_note) <= 2000))),
    CONSTRAINT training_materials_revision_check CHECK ((revision > 0)),
    CONSTRAINT training_materials_sort_order_check CHECK ((sort_order >= 0)),
    CONSTRAINT training_materials_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'review'::text, 'published'::text, 'archived'::text, 'rejected'::text, 'changes_requested'::text]))),
    CONSTRAINT training_materials_title_check CHECK ((length(btrim(title)) > 0))
);
CREATE TABLE public.user_roles (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    role public.app_role NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_roles_owner_only CHECK ((role = 'owner'::public.app_role))
);
CREATE TABLE public.user_store_access (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    store_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    role public.app_role NOT NULL,
    can_view_compensation boolean DEFAULT false NOT NULL,
    can_approve boolean DEFAULT false NOT NULL,
    CONSTRAINT usa_approve_op_only CHECK (((NOT can_approve) OR (role = 'operating_partner'::public.app_role))),
    CONSTRAINT usa_compensation_manager_only CHECK (((NOT can_view_compensation) OR (role = ANY (ARRAY['manager'::public.app_role, 'operating_partner'::public.app_role])))),
    CONSTRAINT user_store_access_role_check CHECK ((role = ANY (ARRAY['operating_partner'::public.app_role, 'partner'::public.app_role, 'manager'::public.app_role, 'shift_leader'::public.app_role, 'staff'::public.app_role])))
);
CREATE TABLE public.violation_evidence (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    violation_record_id uuid NOT NULL,
    store_id uuid NOT NULL,
    path text NOT NULL,
    created_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.violation_record_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    violation_record_id uuid NOT NULL,
    store_id uuid NOT NULL,
    actor_id uuid NOT NULL,
    event_type text NOT NULL,
    from_status text,
    to_status text NOT NULL,
    explanation text,
    reason text,
    old_snapshot jsonb,
    new_snapshot jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT violation_record_events_event_type_check CHECK ((event_type = ANY (ARRAY['reported'::text, 'status'::text, 'explanation'::text])))
);
CREATE TABLE public.violation_records (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    employee_id uuid NOT NULL,
    store_id uuid NOT NULL,
    violation_rule_id uuid NOT NULL,
    incident_date date DEFAULT ((now() AT TIME ZONE 'Asia/Ho_Chi_Minh'::text))::date NOT NULL,
    description text,
    evidence_urls text[] DEFAULT '{}'::text[] NOT NULL,
    reported_by uuid,
    employee_explanation text,
    status public.violation_status DEFAULT 'pending'::public.violation_status NOT NULL,
    approved_by uuid,
    approved_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    rule_snapshot jsonb NOT NULL,
    decision_reason text
);
CREATE TABLE public.violation_rule_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    rule_id uuid NOT NULL,
    store_id uuid,
    actor_id uuid NOT NULL,
    snapshot jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.violation_rules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    violation_code text NOT NULL,
    violation_name text NOT NULL,
    category text,
    severity public.violation_severity NOT NULL,
    point_deduction integer DEFAULT 0 NOT NULL,
    description text,
    active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    store_id uuid,
    disqualifies_bonus boolean DEFAULT false NOT NULL,
    CONSTRAINT v1_nonnegative_points CHECK (((point_deduction >= 0) AND (point_deduction <= 10000)))
);
CREATE TABLE storage.buckets (
    id text
);
CREATE TABLE storage.objects (
    id uuid,
    bucket_id text,
    name text,
    owner uuid
);
ALTER TABLE ONLY auth.refresh_tokens ALTER COLUMN id SET DEFAULT nextval('auth.refresh_tokens_id_seq'::regclass);
ALTER TABLE ONLY auth.sessions
    ADD CONSTRAINT sessions_pkey PRIMARY KEY (id);
ALTER TABLE ONLY auth.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (id);
ALTER TABLE ONLY private.employee_home_history
    ADD CONSTRAINT employee_home_history_pkey PRIMARY KEY (id);
ALTER TABLE ONLY private.login_temp_marks
    ADD CONSTRAINT login_temp_marks_pkey PRIMARY KEY (user_id);
ALTER TABLE ONLY private.store_link_pay_history
    ADD CONSTRAINT store_link_pay_history_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.account_invitations
    ADD CONSTRAINT account_invitations_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.attendance_corrections
    ADD CONSTRAINT attendance_corrections_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.attendance_records
    ADD CONSTRAINT attendance_records_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.audit_logs
    ADD CONSTRAINT audit_logs_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.bonus_settings
    ADD CONSTRAINT bonus_settings_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.bonus_settings
    ADD CONSTRAINT bonus_settings_store_id_key UNIQUE (store_id);
ALTER TABLE ONLY public.checklist_item_responses
    ADD CONSTRAINT checklist_item_responses_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.checklist_item_responses
    ADD CONSTRAINT checklist_item_responses_run_id_item_id_key UNIQUE (run_id, item_id);
ALTER TABLE ONLY public.checklist_shift_runs
    ADD CONSTRAINT checklist_shift_runs_id_store_id_key UNIQUE (id, store_id);
ALTER TABLE ONLY public.checklist_shift_runs
    ADD CONSTRAINT checklist_shift_runs_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.checklist_shift_runs
    ADD CONSTRAINT checklist_shift_runs_store_id_run_date_shift_kind_key UNIQUE (store_id, run_date, shift, kind);
ALTER TABLE ONLY public.checklist_task_results
    ADD CONSTRAINT checklist_task_results_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.checklist_task_results
    ADD CONSTRAINT checklist_task_results_run_id_item_id_key UNIQUE (run_id, item_id);
ALTER TABLE ONLY public.checklist_template_versions
    ADD CONSTRAINT checklist_template_versions_id_template_id_store_id_key UNIQUE (id, template_id, store_id);
ALTER TABLE ONLY public.checklist_template_versions
    ADD CONSTRAINT checklist_template_versions_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.checklist_template_versions
    ADD CONSTRAINT checklist_template_versions_template_id_version_key UNIQUE (template_id, version);
ALTER TABLE ONLY public.checklist_templates
    ADD CONSTRAINT checklist_templates_id_store_id_key UNIQUE (id, store_id);
ALTER TABLE ONLY public.checklist_templates
    ADD CONSTRAINT checklist_templates_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.employee_compensation_history
    ADD CONSTRAINT employee_compensation_history_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.employee_compensation
    ADD CONSTRAINT employee_compensation_pkey PRIMARY KEY (employee_id);
ALTER TABLE ONLY public.employee_status_events
    ADD CONSTRAINT employee_status_events_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.employee_store_links
    ADD CONSTRAINT employee_store_links_employee_id_store_id_key UNIQUE (employee_id, store_id);
ALTER TABLE ONLY public.employee_store_links
    ADD CONSTRAINT employee_store_links_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.employees
    ADD CONSTRAINT employees_employee_code_key UNIQUE (employee_code);
ALTER TABLE ONLY public.employees
    ADD CONSTRAINT employees_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.employees
    ADD CONSTRAINT employees_user_id_key UNIQUE (user_id);
ALTER TABLE ONLY public.kiosk_devices
    ADD CONSTRAINT kiosk_devices_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.kiosk_devices
    ADD CONSTRAINT kiosk_devices_token_hash_key UNIQUE (token_hash);
ALTER TABLE ONLY public.monthly_bonus_lines
    ADD CONSTRAINT monthly_bonus_lines_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.monthly_bonus_lines
    ADD CONSTRAINT monthly_bonus_lines_sheet_id_employee_id_key UNIQUE (sheet_id, employee_id);
ALTER TABLE ONLY public.monthly_bonus_sheets
    ADD CONSTRAINT monthly_bonus_sheets_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.monthly_bonus_sheets
    ADD CONSTRAINT monthly_bonus_sheets_store_id_month_key UNIQUE (store_id, month);
ALTER TABLE ONLY public.monthly_timesheets
    ADD CONSTRAINT monthly_timesheets_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.monthly_timesheets
    ADD CONSTRAINT monthly_timesheets_store_id_employee_id_month_key UNIQUE (store_id, employee_id, month);
ALTER TABLE ONLY public.payroll_lines
    ADD CONSTRAINT payroll_lines_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.payroll_lines
    ADD CONSTRAINT payroll_lines_sheet_id_employee_id_key UNIQUE (sheet_id, employee_id);
ALTER TABLE ONLY public.payroll_settings
    ADD CONSTRAINT payroll_settings_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.payroll_sheets
    ADD CONSTRAINT payroll_sheets_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.payroll_sheets
    ADD CONSTRAINT payroll_sheets_store_id_month_key UNIQUE (store_id, month);
ALTER TABLE ONLY public.performance_reviews
    ADD CONSTRAINT performance_reviews_employee_id_month_revision_key UNIQUE (employee_id, month, revision);
ALTER TABLE ONLY public.performance_reviews
    ADD CONSTRAINT performance_reviews_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.performance_reviews
    ADD CONSTRAINT performance_reviews_supersedes_key UNIQUE (supersedes);
ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.raise_proposals
    ADD CONSTRAINT raise_proposals_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.raise_settings
    ADD CONSTRAINT raise_settings_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.revenue_bonus_shares
    ADD CONSTRAINT revenue_bonus_shares_kpi_id_employee_id_key UNIQUE (kpi_id, employee_id);
ALTER TABLE ONLY public.revenue_bonus_shares
    ADD CONSTRAINT revenue_bonus_shares_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.revenue_kpis
    ADD CONSTRAINT revenue_kpis_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.revenue_kpis
    ADD CONSTRAINT revenue_kpis_store_id_month_key UNIQUE (store_id, month);
ALTER TABLE ONLY public.salary_advances
    ADD CONSTRAINT salary_advances_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.schedule_assignments
    ADD CONSTRAINT schedule_assignments_employee_id_work_date_shift_type_id_key UNIQUE (employee_id, work_date, shift_type_id);
ALTER TABLE ONLY public.schedule_assignments
    ADD CONSTRAINT schedule_assignments_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.schedule_row_order
    ADD CONSTRAINT schedule_row_order_pkey PRIMARY KEY (store_id, employee_id);
ALTER TABLE ONLY public.schedule_weeks
    ADD CONSTRAINT schedule_weeks_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.schedule_weeks
    ADD CONSTRAINT schedule_weeks_store_id_week_start_key UNIQUE (store_id, week_start);
ALTER TABLE ONLY public.shift_bonus_awards
    ADD CONSTRAINT shift_bonus_awards_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.shift_bonus_awards
    ADD CONSTRAINT shift_bonus_awards_run_id_employee_id_key UNIQUE (run_id, employee_id);
ALTER TABLE ONLY public.shift_registrations
    ADD CONSTRAINT shift_registrations_employee_id_work_date_shift_type_id_key UNIQUE (employee_id, work_date, shift_type_id);
ALTER TABLE ONLY public.shift_registrations
    ADD CONSTRAINT shift_registrations_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.shift_requests
    ADD CONSTRAINT shift_requests_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.shift_run_details
    ADD CONSTRAINT shift_run_details_pkey PRIMARY KEY (run_id);
ALTER TABLE ONLY public.shift_types
    ADD CONSTRAINT shift_types_pkey PRIMARY KEY (id);
ALTER TABLE public.stores
    ADD CONSTRAINT stores_code_format CHECK ((store_code ~ '^[A-Z0-9-]{2,20}$'::text)) NOT VALID;
ALTER TABLE ONLY public.stores
    ADD CONSTRAINT stores_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.stores
    ADD CONSTRAINT stores_store_code_key UNIQUE (store_code);
ALTER TABLE ONLY public.training_assignments
    ADD CONSTRAINT training_assignments_material_id_role_key UNIQUE (material_id, role);
ALTER TABLE ONLY public.training_assignments
    ADD CONSTRAINT training_assignments_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.training_categories
    ADD CONSTRAINT training_categories_id_store_id_key UNIQUE (id, store_id);
ALTER TABLE ONLY public.training_categories
    ADD CONSTRAINT training_categories_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.training_categories
    ADD CONSTRAINT training_categories_store_id_name_key UNIQUE (store_id, name);
ALTER TABLE ONLY public.training_completions
    ADD CONSTRAINT training_completions_material_id_material_revision_user_id_key UNIQUE (material_id, material_revision, user_id);
ALTER TABLE ONLY public.training_completions
    ADD CONSTRAINT training_completions_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.training_material_stores
    ADD CONSTRAINT training_material_stores_pkey PRIMARY KEY (material_id, store_id);
ALTER TABLE ONLY public.training_material_versions
    ADD CONSTRAINT training_material_versions_id_material_id_store_id_key UNIQUE (id, material_id, store_id);
ALTER TABLE ONLY public.training_material_versions
    ADD CONSTRAINT training_material_versions_material_id_revision_key UNIQUE (material_id, revision);
ALTER TABLE ONLY public.training_material_versions
    ADD CONSTRAINT training_material_versions_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.training_materials
    ADD CONSTRAINT training_materials_id_store_id_key UNIQUE (id, store_id);
ALTER TABLE ONLY public.training_materials
    ADD CONSTRAINT training_materials_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.user_roles
    ADD CONSTRAINT user_roles_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.user_roles
    ADD CONSTRAINT user_roles_user_id_role_key UNIQUE (user_id, role);
ALTER TABLE ONLY public.user_store_access
    ADD CONSTRAINT user_store_access_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.user_store_access
    ADD CONSTRAINT user_store_access_user_id_store_id_key UNIQUE (user_id, store_id);
ALTER TABLE ONLY public.violation_evidence
    ADD CONSTRAINT violation_evidence_path_key UNIQUE (path);
ALTER TABLE ONLY public.violation_evidence
    ADD CONSTRAINT violation_evidence_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.violation_record_events
    ADD CONSTRAINT violation_record_events_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.violation_records
    ADD CONSTRAINT violation_records_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.violation_rule_versions
    ADD CONSTRAINT violation_rule_versions_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.violation_rules
    ADD CONSTRAINT violation_rules_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.violation_rules
    ADD CONSTRAINT violation_rules_violation_code_key UNIQUE (violation_code);
CREATE INDEX employee_home_history_emp ON private.employee_home_history USING btree (employee_id);
CREATE INDEX store_link_pay_history_emp ON private.store_link_pay_history USING btree (employee_id, store_id);
CREATE INDEX attendance_corrections_record ON public.attendance_corrections USING btree (record_id);
CREATE INDEX attendance_employee_open ON public.attendance_records USING btree (employee_id) WHERE (check_out_at IS NULL);
CREATE UNIQUE INDEX attendance_one_per_assignment ON public.attendance_records USING btree (assignment_id) WHERE (assignment_id IS NOT NULL);
CREATE INDEX attendance_records_employee_date ON public.attendance_records USING btree (employee_id, work_date);
CREATE INDEX attendance_store_date ON public.attendance_records USING btree (store_id, work_date);
CREATE INDEX checklist_item_responses_creator_idx ON public.checklist_item_responses USING btree (created_by);
CREATE INDEX checklist_item_responses_store_idx ON public.checklist_item_responses USING btree (store_id);
CREATE INDEX checklist_shift_runs_store_idx ON public.checklist_shift_runs USING btree (store_id);
CREATE INDEX checklist_task_results_assignee ON public.checklist_task_results USING btree (assigned_to) WHERE (assigned_to IS NOT NULL);
CREATE INDEX checklist_template_versions_creator_idx ON public.checklist_template_versions USING btree (created_by);
CREATE INDEX checklist_template_versions_store_idx ON public.checklist_template_versions USING btree (store_id);
CREATE INDEX checklist_templates_creator_idx ON public.checklist_templates USING btree (created_by);
CREATE INDEX checklist_templates_store_idx ON public.checklist_templates USING btree (store_id);
CREATE INDEX ci_actor_idx ON public.checklist_item_responses USING btree (performed_by);
CREATE INDEX cr_creator_idx ON public.checklist_shift_runs USING btree (created_by);
CREATE INDEX cr_date_idx ON public.checklist_shift_runs USING btree (run_date, store_id, kind);
CREATE INDEX cr_template_idx ON public.checklist_shift_runs USING btree (template_id, store_id);
CREATE INDEX cr_version_idx ON public.checklist_shift_runs USING btree (template_version_id, template_id, store_id);
CREATE INDEX employee_compensation_history_emp ON public.employee_compensation_history USING btree (employee_id, created_at DESC);
CREATE INDEX employee_status_events_emp ON public.employee_status_events USING btree (employee_id, created_at DESC);
CREATE INDEX employee_store_links_store ON public.employee_store_links USING btree (store_id) WHERE is_active;
CREATE UNIQUE INDEX employees_user_unique ON public.employees USING btree (user_id) WHERE (user_id IS NOT NULL);
CREATE INDEX idx_audit_created ON public.audit_logs USING btree (created_at DESC);
CREATE INDEX idx_audit_table_record ON public.audit_logs USING btree (table_name, record_id);
CREATE INDEX idx_employees_store ON public.employees USING btree (store_id);
CREATE INDEX idx_usa_store ON public.user_store_access USING btree (store_id);
CREATE INDEX idx_usa_store_role ON public.user_store_access USING btree (store_id, role);
CREATE INDEX idx_vrec_approved_by ON public.violation_records USING btree (approved_by);
CREATE INDEX idx_vrec_employee ON public.violation_records USING btree (employee_id);
CREATE INDEX idx_vrec_reported_by ON public.violation_records USING btree (reported_by);
CREATE INDEX idx_vrec_rule ON public.violation_records USING btree (violation_rule_id);
CREATE INDEX idx_vrec_store_status ON public.violation_records USING btree (store_id, status);
CREATE UNIQUE INDEX invitations_open_email ON public.account_invitations USING btree (email) WHERE (status = ANY (ARRAY['pending'::text, 'sent'::text, 'link_failed'::text]));
CREATE UNIQUE INDEX invitations_open_employee ON public.account_invitations USING btree (employee_id) WHERE (status = ANY (ARRAY['pending'::text, 'sent'::text, 'link_failed'::text]));
CREATE INDEX monthly_bonus_lines_employee ON public.monthly_bonus_lines USING btree (employee_id);
CREATE INDEX monthly_timesheets_month ON public.monthly_timesheets USING btree (store_id, month);
CREATE UNIQUE INDEX payroll_settings_one_row ON public.payroll_settings USING btree ((true));
CREATE INDEX raise_decider ON public.raise_proposals USING btree (decided_by);
CREATE UNIQUE INDEX raise_one_pending ON public.raise_proposals USING btree (employee_id) WHERE (status = 'pending'::text);
CREATE INDEX raise_proposer ON public.raise_proposals USING btree (proposed_by);
CREATE UNIQUE INDEX raise_settings_one_row ON public.raise_settings USING btree ((true));
CREATE INDEX raise_store ON public.raise_proposals USING btree (store_id, created_at DESC);
CREATE INDEX revenue_kpis_month ON public.revenue_kpis USING btree (month, store_id);
CREATE INDEX revenue_shares_employee ON public.revenue_bonus_shares USING btree (employee_id);
CREATE INDEX salary_advances_emp_month ON public.salary_advances USING btree (employee_id, month);
CREATE INDEX salary_advances_store_month ON public.salary_advances USING btree (store_id, month);
CREATE INDEX schedule_assignments_store_date ON public.schedule_assignments USING btree (store_id, work_date);
CREATE INDEX schedule_assignments_week ON public.schedule_assignments USING btree (week_id);
CREATE INDEX shift_bonus_awards_emp ON public.shift_bonus_awards USING btree (employee_id, run_date);
CREATE INDEX shift_registrations_store_date ON public.shift_registrations USING btree (store_id, work_date);
CREATE INDEX shift_requests_cover_open ON public.shift_requests USING btree (cover_assignment_id) WHERE (status = ANY (ARRAY['waiting_cover'::text, 'pending'::text]));
CREATE UNIQUE INDEX shift_requests_one_open ON public.shift_requests USING btree (assignment_id) WHERE (status = ANY (ARRAY['waiting_cover'::text, 'pending'::text]));
CREATE INDEX shift_requests_store_status ON public.shift_requests USING btree (store_id, status, work_date);
CREATE UNIQUE INDEX shift_types_store_name ON public.shift_types USING btree (store_id, lower(btrim(name))) WHERE is_active;
CREATE UNIQUE INDEX stores_code_ci ON public.stores USING btree (upper(store_code));
CREATE INDEX tm_category_idx ON public.training_materials USING btree (category_id, store_id);
CREATE INDEX tm_order_idx ON public.training_materials USING btree (store_id, sort_order, id);
CREATE INDEX tp_material_idx ON public.training_completions USING btree (material_id, store_id);
CREATE INDEX tp_user_date_idx ON public.training_completions USING btree (user_id, completed_at DESC);
CREATE INDEX tp_user_idx ON public.training_completions USING btree (user_id);
CREATE INDEX tp_version_idx ON public.training_completions USING btree (material_version_id, material_id, store_id);
CREATE INDEX training_assignments_creator_idx ON public.training_assignments USING btree (created_by);
CREATE INDEX training_assignments_store_idx ON public.training_assignments USING btree (store_id);
CREATE INDEX training_categories_creator_idx ON public.training_categories USING btree (created_by);
CREATE INDEX training_categories_store_idx ON public.training_categories USING btree (store_id);
CREATE INDEX training_completions_creator_idx ON public.training_completions USING btree (created_by);
CREATE INDEX training_completions_store_idx ON public.training_completions USING btree (store_id);
CREATE INDEX training_material_versions_creator_idx ON public.training_material_versions USING btree (created_by);
CREATE INDEX training_material_versions_store_idx ON public.training_material_versions USING btree (store_id);
CREATE INDEX training_materials_creator_idx ON public.training_materials USING btree (created_by);
CREATE INDEX training_materials_store_idx ON public.training_materials USING btree (store_id);
CREATE INDEX v1_event_actor ON public.violation_record_events USING btree (actor_id);
CREATE INDEX v1_event_record ON public.violation_record_events USING btree (violation_record_id, created_at);
CREATE INDEX v1_event_store ON public.violation_record_events USING btree (store_id);
CREATE INDEX v1_evidence_actor ON public.violation_evidence USING btree (created_by);
CREATE INDEX v1_evidence_record ON public.violation_evidence USING btree (violation_record_id);
CREATE INDEX v1_evidence_store ON public.violation_evidence USING btree (store_id);
CREATE INDEX v1_review_employee ON public.performance_reviews USING btree (employee_id);
CREATE INDEX v1_review_reviewer ON public.performance_reviews USING btree (reviewer_id);
CREATE INDEX v1_review_store ON public.performance_reviews USING btree (store_id, month);
CREATE INDEX v1_rule_store ON public.violation_rules USING btree (store_id);
CREATE INDEX v1_rule_version_actor ON public.violation_rule_versions USING btree (actor_id);
CREATE INDEX v1_rule_version_rule ON public.violation_rule_versions USING btree (rule_id, created_at);
CREATE INDEX v1_rule_version_store ON public.violation_rule_versions USING btree (store_id);
CREATE INDEX v1_violation_period ON public.violation_records USING btree (store_id, incident_date, status);
CREATE TRIGGER trg_aa_employee_code BEFORE INSERT ON public.employees FOR EACH ROW EXECUTE FUNCTION private.assign_employee_code();
CREATE TRIGGER trg_aa_rule_code BEFORE INSERT ON public.violation_rules FOR EACH ROW EXECUTE FUNCTION private.assign_rule_code();
CREATE TRIGGER trg_ab_training_review BEFORE INSERT OR UPDATE ON public.training_materials FOR EACH ROW EXECUTE FUNCTION private.v1_training_review();
CREATE TRIGGER trg_active_store_checklist_shift_runs BEFORE INSERT OR UPDATE OF store_id ON public.checklist_shift_runs FOR EACH ROW EXECUTE FUNCTION private.v1_require_active_store();
CREATE TRIGGER trg_active_store_employees BEFORE INSERT OR UPDATE OF store_id ON public.employees FOR EACH ROW EXECUTE FUNCTION private.v1_require_active_store();
CREATE TRIGGER trg_active_store_training_assignments BEFORE INSERT OR UPDATE OF store_id ON public.training_assignments FOR EACH ROW EXECUTE FUNCTION private.v1_require_active_store();
CREATE TRIGGER trg_active_store_training_material_stores BEFORE INSERT ON public.training_material_stores FOR EACH ROW EXECUTE FUNCTION private.v1_require_active_store();
CREATE TRIGGER trg_active_store_user_store_access BEFORE INSERT OR UPDATE OF store_id ON public.user_store_access FOR EACH ROW EXECUTE FUNCTION private.v1_require_active_store();
CREATE TRIGGER trg_attendance_corrections_lock BEFORE DELETE OR UPDATE ON public.attendance_corrections FOR EACH ROW EXECUTE FUNCTION private.v1_no_change();
CREATE TRIGGER trg_audit_account_invitations AFTER INSERT OR DELETE OR UPDATE ON public.account_invitations FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_attendance_corrections AFTER INSERT OR DELETE OR UPDATE ON public.attendance_corrections FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_attendance_records AFTER INSERT OR DELETE OR UPDATE ON public.attendance_records FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_bonus_settings AFTER INSERT OR DELETE OR UPDATE ON public.bonus_settings FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_checklist_task_results AFTER INSERT OR DELETE OR UPDATE ON public.checklist_task_results FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_employee_compensation AFTER INSERT OR DELETE OR UPDATE ON public.employee_compensation FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_employee_status_events AFTER INSERT OR DELETE OR UPDATE ON public.employee_status_events FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_employee_store_links AFTER INSERT OR DELETE OR UPDATE ON public.employee_store_links FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_employees AFTER INSERT OR DELETE OR UPDATE ON public.employees FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_kiosk_devices AFTER INSERT OR DELETE OR UPDATE ON public.kiosk_devices FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_monthly_bonus_lines AFTER INSERT OR DELETE OR UPDATE ON public.monthly_bonus_lines FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_monthly_bonus_sheets AFTER INSERT OR DELETE OR UPDATE ON public.monthly_bonus_sheets FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_monthly_timesheets AFTER INSERT OR DELETE OR UPDATE ON public.monthly_timesheets FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_payroll_lines AFTER INSERT OR DELETE OR UPDATE ON public.payroll_lines FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_payroll_settings AFTER INSERT OR DELETE OR UPDATE ON public.payroll_settings FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_payroll_sheets AFTER INSERT OR DELETE OR UPDATE ON public.payroll_sheets FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_profiles AFTER INSERT OR DELETE OR UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_raise_proposals AFTER INSERT OR UPDATE ON public.raise_proposals FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_raise_settings AFTER UPDATE ON public.raise_settings FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_raise_settings_first AFTER INSERT ON public.raise_settings FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_revenue_kpis AFTER INSERT OR DELETE OR UPDATE ON public.revenue_kpis FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_revenue_shares AFTER INSERT OR DELETE OR UPDATE ON public.revenue_bonus_shares FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_salary_advances AFTER INSERT OR DELETE OR UPDATE ON public.salary_advances FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_schedule_assignments AFTER INSERT OR DELETE OR UPDATE ON public.schedule_assignments FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_schedule_row_order AFTER INSERT OR DELETE OR UPDATE ON public.schedule_row_order FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_schedule_weeks AFTER INSERT OR DELETE OR UPDATE ON public.schedule_weeks FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_shift_bonus_awards AFTER INSERT OR DELETE OR UPDATE ON public.shift_bonus_awards FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_shift_registrations AFTER INSERT OR DELETE OR UPDATE ON public.shift_registrations FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_shift_run_details AFTER INSERT OR DELETE OR UPDATE ON public.shift_run_details FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_shift_types AFTER INSERT OR DELETE OR UPDATE ON public.shift_types FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_stores AFTER INSERT OR DELETE OR UPDATE ON public.stores FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_training_material_stores AFTER INSERT OR DELETE OR UPDATE ON public.training_material_stores FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_user_roles AFTER INSERT OR DELETE OR UPDATE ON public.user_roles FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_user_store_access AFTER INSERT OR DELETE OR UPDATE ON public.user_store_access FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_violation_records AFTER INSERT OR DELETE OR UPDATE ON public.violation_records FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_violation_rules AFTER INSERT OR DELETE OR UPDATE ON public.violation_rules FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_bonus_lines_lock BEFORE INSERT OR DELETE OR UPDATE ON public.monthly_bonus_lines FOR EACH ROW EXECUTE FUNCTION private.v1_bonus_lock_guard();
CREATE TRIGGER trg_comp_history AFTER INSERT OR UPDATE ON public.employee_compensation FOR EACH ROW EXECUTE FUNCTION private.v1_comp_history();
CREATE TRIGGER trg_comp_history_guard BEFORE DELETE OR UPDATE ON public.employee_compensation_history FOR EACH ROW EXECUTE FUNCTION private.v1_comp_history_guard();
CREATE TRIGGER trg_comp_updated BEFORE UPDATE ON public.employee_compensation FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_employee_home_history AFTER UPDATE OF store_id ON public.employees FOR EACH ROW EXECUTE FUNCTION private.v1_home_history();
CREATE TRIGGER trg_employee_status_guard BEFORE UPDATE OF status ON public.employees FOR EACH ROW EXECUTE FUNCTION private.v1_status_guard();
CREATE TRIGGER trg_employee_status_sync AFTER UPDATE OF status ON public.employees FOR EACH ROW EXECUTE FUNCTION private.v1_status_sync();
CREATE TRIGGER trg_employee_store_links_guard BEFORE INSERT OR UPDATE ON public.employee_store_links FOR EACH ROW EXECUTE FUNCTION private.v1_link_guard();
CREATE TRIGGER trg_employees_updated BEFORE UPDATE ON public.employees FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_guard_profile BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.guard_profile();
CREATE TRIGGER trg_guard_violation BEFORE INSERT OR DELETE OR UPDATE ON public.violation_records FOR EACH ROW EXECUTE FUNCTION public.guard_violation_record();
CREATE TRIGGER trg_inv_updated BEFORE UPDATE ON public.account_invitations FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_last_owner_profiles BEFORE DELETE OR UPDATE OF is_active ON public.profiles FOR EACH ROW EXECUTE FUNCTION private.guard_last_owner();
CREATE TRIGGER trg_last_owner_roles BEFORE INSERT OR DELETE OR UPDATE ON public.user_roles FOR EACH ROW EXECUTE FUNCTION private.guard_last_owner();
CREATE TRIGGER trg_lock_employee_code BEFORE UPDATE ON public.employees FOR EACH ROW EXECUTE FUNCTION private.lock_employee_code();
CREATE TRIGGER trg_lock_rule_code BEFORE UPDATE ON public.violation_rules FOR EACH ROW EXECUTE FUNCTION private.lock_rule_code();
CREATE TRIGGER trg_payroll_lines_lock BEFORE INSERT OR DELETE OR UPDATE ON public.payroll_lines FOR EACH ROW EXECUTE FUNCTION private.v1_payroll_lock_guard();
CREATE TRIGGER trg_phase1_active_writer BEFORE INSERT OR DELETE OR UPDATE ON public.employee_compensation FOR EACH ROW EXECUTE FUNCTION private.guard_business_write();
CREATE TRIGGER trg_phase1_active_writer BEFORE INSERT OR DELETE OR UPDATE ON public.employees FOR EACH ROW EXECUTE FUNCTION private.guard_business_write();
CREATE TRIGGER trg_phase1_active_writer BEFORE INSERT OR DELETE OR UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION private.guard_business_write();
CREATE TRIGGER trg_phase1_active_writer BEFORE INSERT OR DELETE OR UPDATE ON public.stores FOR EACH ROW EXECUTE FUNCTION private.guard_business_write();
CREATE TRIGGER trg_phase1_active_writer BEFORE INSERT OR DELETE OR UPDATE ON public.user_roles FOR EACH ROW EXECUTE FUNCTION private.guard_business_write();
CREATE TRIGGER trg_phase1_active_writer BEFORE INSERT OR DELETE OR UPDATE ON public.user_store_access FOR EACH ROW EXECUTE FUNCTION private.guard_business_write();
CREATE TRIGGER trg_phase1_active_writer BEFORE INSERT OR DELETE OR UPDATE ON public.violation_records FOR EACH ROW EXECUTE FUNCTION private.guard_business_write();
CREATE TRIGGER trg_phase1_active_writer BEFORE INSERT OR DELETE OR UPDATE ON public.violation_rules FOR EACH ROW EXECUTE FUNCTION private.guard_business_write();
CREATE TRIGGER trg_phase1_employee_identity BEFORE INSERT OR DELETE OR UPDATE ON public.employees FOR EACH ROW EXECUTE FUNCTION private.guard_employee_identity();
CREATE TRIGGER trg_phase1_store_permission BEFORE INSERT OR DELETE OR UPDATE ON public.user_store_access FOR EACH ROW EXECUTE FUNCTION private.guard_store_permission();
CREATE TRIGGER trg_raise_guard BEFORE DELETE OR UPDATE ON public.raise_proposals FOR EACH ROW EXECUTE FUNCTION private.v1_raise_guard();
CREATE TRIGGER trg_store_link_pay_history AFTER INSERT OR UPDATE ON public.employee_store_links FOR EACH ROW EXECUTE FUNCTION private.v1_link_pay_history();
CREATE TRIGGER trg_store_no_delete BEFORE DELETE ON public.stores FOR EACH ROW EXECUTE FUNCTION private.v1_no_store_delete();
CREATE TRIGGER trg_store_updated BEFORE UPDATE ON public.stores FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_vrules_updated BEFORE UPDATE ON public.violation_rules FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER v1_audit AFTER INSERT OR DELETE OR UPDATE ON public.checklist_item_responses FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER v1_audit AFTER INSERT OR DELETE OR UPDATE ON public.checklist_shift_runs FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER v1_audit AFTER INSERT OR DELETE OR UPDATE ON public.checklist_template_versions FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER v1_audit AFTER INSERT OR DELETE OR UPDATE ON public.checklist_templates FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER v1_audit AFTER INSERT OR DELETE OR UPDATE ON public.training_assignments FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER v1_audit AFTER INSERT OR DELETE OR UPDATE ON public.training_categories FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER v1_audit AFTER INSERT OR DELETE OR UPDATE ON public.training_completions FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER v1_audit AFTER INSERT OR DELETE OR UPDATE ON public.training_material_versions FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER v1_audit AFTER INSERT OR DELETE OR UPDATE ON public.training_materials FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER v1_content BEFORE INSERT OR UPDATE ON public.checklist_templates FOR EACH ROW EXECUTE FUNCTION private.v1_guard_content();
CREATE TRIGGER v1_content BEFORE INSERT OR UPDATE ON public.training_categories FOR EACH ROW EXECUTE FUNCTION private.v1_guard_content();
CREATE TRIGGER v1_content BEFORE INSERT OR UPDATE ON public.training_materials FOR EACH ROW EXECUTE FUNCTION private.v1_guard_content();
CREATE TRIGGER v1_event_immutable BEFORE DELETE OR UPDATE ON public.violation_record_events FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE TRIGGER v1_evidence_audit AFTER INSERT ON public.violation_evidence FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER v1_evidence_immutable BEFORE DELETE OR UPDATE ON public.violation_evidence FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE TRIGGER v1_history BEFORE INSERT OR UPDATE ON public.checklist_item_responses FOR EACH ROW EXECUTE FUNCTION private.v1_guard_history();
CREATE TRIGGER v1_history BEFORE INSERT OR UPDATE ON public.checklist_shift_runs FOR EACH ROW EXECUTE FUNCTION private.v1_guard_history();
CREATE TRIGGER v1_history BEFORE INSERT OR UPDATE ON public.training_completions FOR EACH ROW EXECUTE FUNCTION private.v1_guard_history();
CREATE TRIGGER v1_immutable BEFORE DELETE OR UPDATE ON public.checklist_template_versions FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE TRIGGER v1_immutable BEFORE DELETE OR UPDATE ON public.training_completions FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE TRIGGER v1_immutable BEFORE DELETE OR UPDATE ON public.training_material_versions FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE TRIGGER v1_on_shift BEFORE INSERT OR UPDATE ON public.checklist_item_responses FOR EACH ROW EXECUTE FUNCTION private.v1_checklist_on_shift_guard();
CREATE TRIGGER v1_review_audit AFTER INSERT ON public.performance_reviews FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER v1_review_immutable BEFORE DELETE OR UPDATE ON public.performance_reviews FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE TRIGGER v1_rule_event AFTER INSERT OR UPDATE ON public.violation_rules FOR EACH ROW EXECUTE FUNCTION private.v1_rule_event();
CREATE TRIGGER v1_rule_history_immutable BEFORE DELETE OR UPDATE ON public.violation_rule_versions FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE TRIGGER v1_snapshot AFTER INSERT OR UPDATE ON public.checklist_templates FOR EACH ROW EXECUTE FUNCTION private.v1_snapshot_content();
CREATE TRIGGER v1_snapshot AFTER INSERT OR UPDATE ON public.training_materials FOR EACH ROW EXECUTE FUNCTION private.v1_snapshot_content();
CREATE TRIGGER v1_updated BEFORE UPDATE ON public.checklist_item_responses FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER v1_updated BEFORE UPDATE ON public.checklist_shift_runs FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER v1_updated BEFORE UPDATE ON public.checklist_templates FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER v1_updated BEFORE UPDATE ON public.training_categories FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER v1_updated BEFORE UPDATE ON public.training_completions FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER v1_updated BEFORE UPDATE ON public.training_materials FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER v1_violation_event AFTER INSERT OR UPDATE ON public.violation_records FOR EACH ROW EXECUTE FUNCTION private.v1_record_event();
CREATE TRIGGER v1_violation_guard BEFORE INSERT OR DELETE OR UPDATE ON public.violation_records FOR EACH ROW EXECUTE FUNCTION private.v1_guard_violation();
ALTER TABLE ONLY private.employee_home_history
    ADD CONSTRAINT employee_home_history_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id);
ALTER TABLE ONLY private.employee_home_history
    ADD CONSTRAINT employee_home_history_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id);
ALTER TABLE ONLY private.login_temp_marks
    ADD CONSTRAINT login_temp_marks_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY private.store_link_pay_history
    ADD CONSTRAINT store_link_pay_history_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id);
ALTER TABLE ONLY private.store_link_pay_history
    ADD CONSTRAINT store_link_pay_history_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id);
ALTER TABLE ONLY public.account_invitations
    ADD CONSTRAINT account_invitations_auth_user_id_fkey FOREIGN KEY (auth_user_id) REFERENCES auth.users(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.account_invitations
    ADD CONSTRAINT account_invitations_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id);
ALTER TABLE ONLY public.account_invitations
    ADD CONSTRAINT account_invitations_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id);
ALTER TABLE ONLY public.attendance_corrections
    ADD CONSTRAINT attendance_corrections_corrected_by_fkey FOREIGN KEY (corrected_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.attendance_corrections
    ADD CONSTRAINT attendance_corrections_record_id_fkey FOREIGN KEY (record_id) REFERENCES public.attendance_records(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.attendance_records
    ADD CONSTRAINT attendance_records_assignment_id_fkey FOREIGN KEY (assignment_id) REFERENCES public.schedule_assignments(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.attendance_records
    ADD CONSTRAINT attendance_records_early_violation_id_fkey FOREIGN KEY (early_violation_id) REFERENCES public.violation_records(id);
ALTER TABLE ONLY public.attendance_records
    ADD CONSTRAINT attendance_records_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.attendance_records
    ADD CONSTRAINT attendance_records_in_device_fkey FOREIGN KEY (in_device) REFERENCES public.kiosk_devices(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.attendance_records
    ADD CONSTRAINT attendance_records_late_violation_id_fkey FOREIGN KEY (late_violation_id) REFERENCES public.violation_records(id);
ALTER TABLE ONLY public.attendance_records
    ADD CONSTRAINT attendance_records_ot_by_fkey FOREIGN KEY (ot_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.attendance_records
    ADD CONSTRAINT attendance_records_out_device_fkey FOREIGN KEY (out_device) REFERENCES public.kiosk_devices(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.attendance_records
    ADD CONSTRAINT attendance_records_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.attendance_records
    ADD CONSTRAINT attendance_records_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.bonus_settings
    ADD CONSTRAINT bonus_settings_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.bonus_settings
    ADD CONSTRAINT bonus_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.checklist_item_responses
    ADD CONSTRAINT checklist_item_responses_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);
ALTER TABLE ONLY public.checklist_item_responses
    ADD CONSTRAINT checklist_item_responses_performed_by_fkey FOREIGN KEY (performed_by) REFERENCES public.profiles(id);
ALTER TABLE ONLY public.checklist_item_responses
    ADD CONSTRAINT checklist_item_responses_run_id_store_id_fkey FOREIGN KEY (run_id, store_id) REFERENCES public.checklist_shift_runs(id, store_id);
ALTER TABLE ONLY public.checklist_item_responses
    ADD CONSTRAINT checklist_item_responses_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id);
ALTER TABLE ONLY public.checklist_shift_runs
    ADD CONSTRAINT checklist_shift_runs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);
ALTER TABLE ONLY public.checklist_shift_runs
    ADD CONSTRAINT checklist_shift_runs_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id);
ALTER TABLE ONLY public.checklist_shift_runs
    ADD CONSTRAINT checklist_shift_runs_template_id_store_id_fkey FOREIGN KEY (template_id, store_id) REFERENCES public.checklist_templates(id, store_id);
ALTER TABLE ONLY public.checklist_task_results
    ADD CONSTRAINT checklist_task_results_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.checklist_task_results
    ADD CONSTRAINT checklist_task_results_run_id_fkey FOREIGN KEY (run_id) REFERENCES public.checklist_shift_runs(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.checklist_task_results
    ADD CONSTRAINT checklist_task_results_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.checklist_task_results
    ADD CONSTRAINT checklist_task_results_verified_by_fkey FOREIGN KEY (verified_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.checklist_template_versions
    ADD CONSTRAINT checklist_template_versions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);
ALTER TABLE ONLY public.checklist_template_versions
    ADD CONSTRAINT checklist_template_versions_template_id_store_id_fkey FOREIGN KEY (template_id, store_id) REFERENCES public.checklist_templates(id, store_id);
ALTER TABLE ONLY public.checklist_templates
    ADD CONSTRAINT checklist_templates_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);
ALTER TABLE ONLY public.checklist_templates
    ADD CONSTRAINT checklist_templates_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id);
ALTER TABLE ONLY public.checklist_shift_runs
    ADD CONSTRAINT cr_version_fk FOREIGN KEY (template_version_id, template_id, store_id) REFERENCES public.checklist_template_versions(id, template_id, store_id);
ALTER TABLE ONLY public.employee_compensation
    ADD CONSTRAINT employee_compensation_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.employee_compensation_history
    ADD CONSTRAINT employee_compensation_history_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id);
ALTER TABLE ONLY public.employee_compensation_history
    ADD CONSTRAINT employee_compensation_history_raise_id_fkey FOREIGN KEY (raise_id) REFERENCES public.raise_proposals(id);
ALTER TABLE ONLY public.employee_compensation_history
    ADD CONSTRAINT employee_compensation_history_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id);
ALTER TABLE ONLY public.employee_status_events
    ADD CONSTRAINT employee_status_events_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.employee_status_events
    ADD CONSTRAINT employee_status_events_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.employee_store_links
    ADD CONSTRAINT employee_store_links_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.employee_store_links
    ADD CONSTRAINT employee_store_links_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.employee_store_links
    ADD CONSTRAINT employee_store_links_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.employees
    ADD CONSTRAINT employees_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.employees
    ADD CONSTRAINT employees_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;
ALTER TABLE ONLY public.kiosk_devices
    ADD CONSTRAINT kiosk_devices_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.kiosk_devices
    ADD CONSTRAINT kiosk_devices_revoked_by_fkey FOREIGN KEY (revoked_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.kiosk_devices
    ADD CONSTRAINT kiosk_devices_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.monthly_bonus_lines
    ADD CONSTRAINT monthly_bonus_lines_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.monthly_bonus_lines
    ADD CONSTRAINT monthly_bonus_lines_sheet_id_fkey FOREIGN KEY (sheet_id) REFERENCES public.monthly_bonus_sheets(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.monthly_bonus_sheets
    ADD CONSTRAINT monthly_bonus_sheets_decided_by_fkey FOREIGN KEY (decided_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.monthly_bonus_sheets
    ADD CONSTRAINT monthly_bonus_sheets_prepared_by_fkey FOREIGN KEY (prepared_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.monthly_bonus_sheets
    ADD CONSTRAINT monthly_bonus_sheets_reopened_by_fkey FOREIGN KEY (reopened_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.monthly_bonus_sheets
    ADD CONSTRAINT monthly_bonus_sheets_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.monthly_timesheets
    ADD CONSTRAINT monthly_timesheets_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.monthly_timesheets
    ADD CONSTRAINT monthly_timesheets_entered_by_fkey FOREIGN KEY (entered_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.monthly_timesheets
    ADD CONSTRAINT monthly_timesheets_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.payroll_lines
    ADD CONSTRAINT payroll_lines_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.payroll_lines
    ADD CONSTRAINT payroll_lines_sheet_id_fkey FOREIGN KEY (sheet_id) REFERENCES public.payroll_sheets(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.payroll_settings
    ADD CONSTRAINT payroll_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.payroll_sheets
    ADD CONSTRAINT payroll_sheets_decided_by_fkey FOREIGN KEY (decided_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.payroll_sheets
    ADD CONSTRAINT payroll_sheets_prepared_by_fkey FOREIGN KEY (prepared_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.payroll_sheets
    ADD CONSTRAINT payroll_sheets_reopened_by_fkey FOREIGN KEY (reopened_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.payroll_sheets
    ADD CONSTRAINT payroll_sheets_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.performance_reviews
    ADD CONSTRAINT performance_reviews_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.performance_reviews
    ADD CONSTRAINT performance_reviews_reviewer_id_fkey FOREIGN KEY (reviewer_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.performance_reviews
    ADD CONSTRAINT performance_reviews_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.performance_reviews
    ADD CONSTRAINT performance_reviews_supersedes_fkey FOREIGN KEY (supersedes) REFERENCES public.performance_reviews(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.raise_proposals
    ADD CONSTRAINT raise_proposals_decided_by_fkey FOREIGN KEY (decided_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.raise_proposals
    ADD CONSTRAINT raise_proposals_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.raise_proposals
    ADD CONSTRAINT raise_proposals_proposed_by_fkey FOREIGN KEY (proposed_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.raise_proposals
    ADD CONSTRAINT raise_proposals_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.raise_settings
    ADD CONSTRAINT raise_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES auth.users(id);
ALTER TABLE ONLY public.revenue_bonus_shares
    ADD CONSTRAINT revenue_bonus_shares_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.revenue_bonus_shares
    ADD CONSTRAINT revenue_bonus_shares_kpi_id_fkey FOREIGN KEY (kpi_id) REFERENCES public.revenue_kpis(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.revenue_kpis
    ADD CONSTRAINT revenue_kpis_actual_by_fkey FOREIGN KEY (actual_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.revenue_kpis
    ADD CONSTRAINT revenue_kpis_set_by_fkey FOREIGN KEY (set_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.revenue_kpis
    ADD CONSTRAINT revenue_kpis_split_by_fkey FOREIGN KEY (split_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.revenue_kpis
    ADD CONSTRAINT revenue_kpis_split_decided_by_fkey FOREIGN KEY (split_decided_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.revenue_kpis
    ADD CONSTRAINT revenue_kpis_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.revenue_kpis
    ADD CONSTRAINT revenue_kpis_target_decided_by_fkey FOREIGN KEY (target_decided_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.salary_advances
    ADD CONSTRAINT salary_advances_decided_by_fkey FOREIGN KEY (decided_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.salary_advances
    ADD CONSTRAINT salary_advances_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.salary_advances
    ADD CONSTRAINT salary_advances_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.salary_advances
    ADD CONSTRAINT salary_advances_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.schedule_assignments
    ADD CONSTRAINT schedule_assignments_assigned_by_fkey FOREIGN KEY (assigned_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.schedule_assignments
    ADD CONSTRAINT schedule_assignments_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.schedule_assignments
    ADD CONSTRAINT schedule_assignments_leave_by_fkey FOREIGN KEY (leave_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.schedule_assignments
    ADD CONSTRAINT schedule_assignments_shift_type_id_fkey FOREIGN KEY (shift_type_id) REFERENCES public.shift_types(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.schedule_assignments
    ADD CONSTRAINT schedule_assignments_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.schedule_assignments
    ADD CONSTRAINT schedule_assignments_week_id_fkey FOREIGN KEY (week_id) REFERENCES public.schedule_weeks(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.schedule_row_order
    ADD CONSTRAINT schedule_row_order_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.schedule_row_order
    ADD CONSTRAINT schedule_row_order_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.schedule_row_order
    ADD CONSTRAINT schedule_row_order_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;
ALTER TABLE ONLY public.schedule_weeks
    ADD CONSTRAINT schedule_weeks_published_by_fkey FOREIGN KEY (published_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.schedule_weeks
    ADD CONSTRAINT schedule_weeks_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.schedule_weeks
    ADD CONSTRAINT schedule_weeks_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_bonus_awards
    ADD CONSTRAINT shift_bonus_awards_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_bonus_awards
    ADD CONSTRAINT shift_bonus_awards_run_id_fkey FOREIGN KEY (run_id) REFERENCES public.checklist_shift_runs(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_bonus_awards
    ADD CONSTRAINT shift_bonus_awards_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_registrations
    ADD CONSTRAINT shift_registrations_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_registrations
    ADD CONSTRAINT shift_registrations_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_registrations
    ADD CONSTRAINT shift_registrations_shift_type_id_fkey FOREIGN KEY (shift_type_id) REFERENCES public.shift_types(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_registrations
    ADD CONSTRAINT shift_registrations_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_requests
    ADD CONSTRAINT shift_requests_assignment_id_fkey FOREIGN KEY (assignment_id) REFERENCES public.schedule_assignments(id) ON DELETE SET NULL;
ALTER TABLE ONLY public.shift_requests
    ADD CONSTRAINT shift_requests_cover_assignment_id_fkey FOREIGN KEY (cover_assignment_id) REFERENCES public.schedule_assignments(id) ON DELETE SET NULL;
ALTER TABLE ONLY public.shift_requests
    ADD CONSTRAINT shift_requests_cover_id_fkey FOREIGN KEY (cover_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_requests
    ADD CONSTRAINT shift_requests_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_requests
    ADD CONSTRAINT shift_requests_decided_by_fkey FOREIGN KEY (decided_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_requests
    ADD CONSTRAINT shift_requests_requester_id_fkey FOREIGN KEY (requester_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_requests
    ADD CONSTRAINT shift_requests_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_run_details
    ADD CONSTRAINT shift_run_details_entered_by_fkey FOREIGN KEY (entered_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_run_details
    ADD CONSTRAINT shift_run_details_run_id_fkey FOREIGN KEY (run_id) REFERENCES public.checklist_shift_runs(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_run_details
    ADD CONSTRAINT shift_run_details_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_types
    ADD CONSTRAINT shift_types_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.shift_types
    ADD CONSTRAINT shift_types_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.training_completions
    ADD CONSTRAINT tc_version_fk FOREIGN KEY (material_version_id, material_id, store_id) REFERENCES public.training_material_versions(id, material_id, store_id);
ALTER TABLE ONLY public.training_assignments
    ADD CONSTRAINT training_assignments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);
ALTER TABLE ONLY public.training_assignments
    ADD CONSTRAINT training_assignments_material_id_store_id_fkey FOREIGN KEY (material_id, store_id) REFERENCES public.training_materials(id, store_id);
ALTER TABLE ONLY public.training_categories
    ADD CONSTRAINT training_categories_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);
ALTER TABLE ONLY public.training_categories
    ADD CONSTRAINT training_categories_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id);
ALTER TABLE ONLY public.training_completions
    ADD CONSTRAINT training_completions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);
ALTER TABLE ONLY public.training_completions
    ADD CONSTRAINT training_completions_material_id_store_id_fkey FOREIGN KEY (material_id, store_id) REFERENCES public.training_materials(id, store_id);
ALTER TABLE ONLY public.training_completions
    ADD CONSTRAINT training_completions_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id);
ALTER TABLE ONLY public.training_completions
    ADD CONSTRAINT training_completions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id);
ALTER TABLE ONLY public.training_material_stores
    ADD CONSTRAINT training_material_stores_material_id_fkey FOREIGN KEY (material_id) REFERENCES public.training_materials(id);
ALTER TABLE ONLY public.training_material_stores
    ADD CONSTRAINT training_material_stores_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id);
ALTER TABLE ONLY public.training_material_versions
    ADD CONSTRAINT training_material_versions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);
ALTER TABLE ONLY public.training_material_versions
    ADD CONSTRAINT training_material_versions_material_id_store_id_fkey FOREIGN KEY (material_id, store_id) REFERENCES public.training_materials(id, store_id);
ALTER TABLE ONLY public.training_materials
    ADD CONSTRAINT training_materials_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;
ALTER TABLE ONLY public.training_materials
    ADD CONSTRAINT training_materials_category_id_store_id_fkey FOREIGN KEY (category_id, store_id) REFERENCES public.training_categories(id, store_id);
ALTER TABLE ONLY public.training_materials
    ADD CONSTRAINT training_materials_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);
ALTER TABLE ONLY public.training_materials
    ADD CONSTRAINT training_materials_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id);
ALTER TABLE ONLY public.training_materials
    ADD CONSTRAINT training_materials_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;
ALTER TABLE ONLY public.user_roles
    ADD CONSTRAINT user_roles_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.user_store_access
    ADD CONSTRAINT user_store_access_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.user_store_access
    ADD CONSTRAINT user_store_access_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.violation_evidence
    ADD CONSTRAINT violation_evidence_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.violation_evidence
    ADD CONSTRAINT violation_evidence_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.violation_evidence
    ADD CONSTRAINT violation_evidence_violation_record_id_fkey FOREIGN KEY (violation_record_id) REFERENCES public.violation_records(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.violation_record_events
    ADD CONSTRAINT violation_record_events_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.violation_record_events
    ADD CONSTRAINT violation_record_events_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.violation_record_events
    ADD CONSTRAINT violation_record_events_violation_record_id_fkey FOREIGN KEY (violation_record_id) REFERENCES public.violation_records(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.violation_records
    ADD CONSTRAINT violation_records_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;
ALTER TABLE ONLY public.violation_records
    ADD CONSTRAINT violation_records_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.violation_records
    ADD CONSTRAINT violation_records_reported_by_fkey FOREIGN KEY (reported_by) REFERENCES public.profiles(id) ON DELETE SET NULL;
ALTER TABLE ONLY public.violation_records
    ADD CONSTRAINT violation_records_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.violation_records
    ADD CONSTRAINT violation_records_violation_rule_id_fkey FOREIGN KEY (violation_rule_id) REFERENCES public.violation_rules(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.violation_rule_versions
    ADD CONSTRAINT violation_rule_versions_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.violation_rule_versions
    ADD CONSTRAINT violation_rule_versions_rule_id_fkey FOREIGN KEY (rule_id) REFERENCES public.violation_rules(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.violation_rule_versions
    ADD CONSTRAINT violation_rule_versions_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.violation_rules
    ADD CONSTRAINT violation_rules_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE private.employee_home_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.login_temp_marks ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.store_link_pay_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.account_invitations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_corrections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;
CREATE POLICY audit_owner_select ON public.audit_logs FOR SELECT TO authenticated USING (private.is_owner());
ALTER TABLE public.bonus_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY ch_select ON public.employee_compensation_history FOR SELECT TO authenticated USING (private.can_view_compensation(employee_id));
ALTER TABLE public.checklist_item_responses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_shift_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_task_results ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_template_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_templates ENABLE ROW LEVEL SECURITY;
CREATE POLICY ci_create ON public.checklist_item_responses FOR INSERT TO authenticated WITH CHECK ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role, 'shift_leader'::public.app_role, 'staff'::public.app_role])));
CREATE POLICY ci_edit ON public.checklist_item_responses FOR UPDATE TO authenticated USING ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role, 'shift_leader'::public.app_role, 'staff'::public.app_role]))) WITH CHECK ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role, 'shift_leader'::public.app_role, 'staff'::public.app_role])));
CREATE POLICY ci_read ON public.checklist_item_responses FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND private.has_store_access(store_id)));
CREATE POLICY comp_insert ON public.employee_compensation FOR INSERT TO authenticated WITH CHECK (private.can_edit_compensation(employee_id));
CREATE POLICY comp_select ON public.employee_compensation FOR SELECT TO authenticated USING (private.can_view_compensation(employee_id));
CREATE POLICY comp_update ON public.employee_compensation FOR UPDATE TO authenticated USING (private.can_edit_compensation(employee_id)) WITH CHECK (private.can_edit_compensation(employee_id));
CREATE POLICY cr_create ON public.checklist_shift_runs FOR INSERT TO authenticated WITH CHECK ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role, 'shift_leader'::public.app_role, 'staff'::public.app_role])));
CREATE POLICY cr_edit ON public.checklist_shift_runs FOR UPDATE TO authenticated USING ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role, 'shift_leader'::public.app_role, 'staff'::public.app_role]))) WITH CHECK ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role, 'shift_leader'::public.app_role, 'staff'::public.app_role])));
CREATE POLICY cr_read ON public.checklist_shift_runs FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND private.has_store_access(store_id)));
CREATE POLICY ct_create ON public.checklist_templates FOR INSERT TO authenticated WITH CHECK ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role])));
CREATE POLICY ct_edit ON public.checklist_templates FOR UPDATE TO authenticated USING ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role]))) WITH CHECK ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role])));
CREATE POLICY ct_read ON public.checklist_templates FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND private.has_store_access(store_id)));
CREATE POLICY ctv_read ON public.checklist_template_versions FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND private.has_store_access(store_id)));
CREATE POLICY emp_insert ON public.employees FOR INSERT TO authenticated WITH CHECK (private.has_store_role(store_id, ARRAY['manager'::public.app_role]));
CREATE POLICY emp_select ON public.employees FOR SELECT TO authenticated USING ((private.is_own_employee(id) OR private.has_store_role(store_id, ARRAY['partner'::public.app_role, 'manager'::public.app_role])));
CREATE POLICY emp_update ON public.employees FOR UPDATE TO authenticated USING (private.has_store_role(store_id, ARRAY['manager'::public.app_role])) WITH CHECK (private.has_store_role(store_id, ARRAY['manager'::public.app_role]));
ALTER TABLE public.employee_compensation ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employee_compensation_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employee_status_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employee_store_links ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employees ENABLE ROW LEVEL SECURITY;
CREATE POLICY inv_owner_read ON public.account_invitations FOR SELECT TO authenticated USING (private.is_owner());
ALTER TABLE public.kiosk_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.monthly_bonus_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.monthly_bonus_sheets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.monthly_timesheets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payroll_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payroll_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payroll_sheets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.performance_reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY profiles_select ON public.profiles FOR SELECT TO authenticated USING ((((id = auth.uid()) AND private.is_active_user()) OR private.is_owner()));
CREATE POLICY profiles_update ON public.profiles FOR UPDATE TO authenticated USING ((((id = auth.uid()) AND private.is_active_user()) OR private.is_owner())) WITH CHECK ((((id = auth.uid()) AND private.is_active_user()) OR private.is_owner()));
ALTER TABLE public.raise_proposals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.raise_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.revenue_bonus_shares ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.revenue_kpis ENABLE ROW LEVEL SECURITY;
CREATE POLICY roles_owner_all ON public.user_roles TO authenticated USING (private.is_owner()) WITH CHECK (private.is_owner());
CREATE POLICY roles_select ON public.user_roles FOR SELECT TO authenticated USING ((((user_id = auth.uid()) AND private.is_active_user()) OR private.is_owner()));
ALTER TABLE public.salary_advances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.schedule_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.schedule_row_order ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.schedule_weeks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shift_bonus_awards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shift_registrations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shift_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shift_run_details ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shift_types ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stores ENABLE ROW LEVEL SECURITY;
CREATE POLICY stores_owner_all ON public.stores TO authenticated USING (private.is_owner()) WITH CHECK (private.is_owner());
CREATE POLICY stores_select ON public.stores FOR SELECT TO authenticated USING (private.has_store_access(id));
CREATE POLICY ta_read ON public.training_assignments FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND (private.has_store_role(store_id, ARRAY['manager'::public.app_role]) OR (is_active AND private.has_store_role(store_id, ARRAY[role])))));
CREATE POLICY tc_edit ON public.training_categories FOR UPDATE TO authenticated USING ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role]))) WITH CHECK ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role])));
CREATE POLICY tc_read ON public.training_categories FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND private.has_store_access(store_id)));
CREATE POLICY tc_write ON public.training_categories FOR INSERT TO authenticated WITH CHECK ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role])));
CREATE POLICY tm_create ON public.training_materials FOR INSERT TO authenticated WITH CHECK ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role])));
CREATE POLICY tm_edit ON public.training_materials FOR UPDATE TO authenticated USING ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role]))) WITH CHECK ((private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role])));
CREATE POLICY tm_read ON public.training_materials FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND (private.has_store_role(store_id, ARRAY['manager'::public.app_role]) OR ((status = 'published'::text) AND (EXISTS ( SELECT 1
   FROM public.training_assignments a
  WHERE ((a.material_id = training_materials.id) AND a.is_active AND private.has_store_role(a.store_id, ARRAY[a.role]))))))));
CREATE POLICY tm_read_linked ON public.training_materials FOR SELECT TO authenticated USING (((status = 'published'::text) AND (EXISTS ( SELECT 1
   FROM public.training_material_stores l
  WHERE ((l.material_id = training_materials.id) AND private.v1_store_readable(l.store_id) AND private.has_store_role(l.store_id, training_materials.target_roles))))));
CREATE POLICY tm_read_partner ON public.training_materials FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND private.v1_role_exact(store_id, ARRAY['partner'::public.app_role])));
CREATE POLICY tms_read ON public.training_material_stores FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND private.has_store_access(store_id)));
CREATE POLICY tmv_read ON public.training_material_versions FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND (private.has_store_role(store_id, ARRAY['manager'::public.app_role]) OR (EXISTS ( SELECT 1
   FROM public.training_completions c
  WHERE ((c.material_id = training_material_versions.material_id) AND (c.material_revision = training_material_versions.revision) AND (c.user_id = auth.uid())))))));
CREATE POLICY tp_create ON public.training_completions FOR INSERT TO authenticated WITH CHECK ((private.v1_store_active(store_id) AND (user_id = auth.uid()) AND private.has_store_access(store_id)));
CREATE POLICY tp_read ON public.training_completions FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND (((user_id = auth.uid()) AND private.has_store_access(store_id)) OR private.has_store_role(store_id, ARRAY['manager'::public.app_role, 'partner'::public.app_role]))));
ALTER TABLE public.training_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_completions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_material_stores ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_material_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_materials ENABLE ROW LEVEL SECURITY;
CREATE POLICY usa_owner_all ON public.user_store_access TO authenticated USING (private.is_owner()) WITH CHECK (private.is_owner());
CREATE POLICY usa_select ON public.user_store_access FOR SELECT TO authenticated USING ((((user_id = auth.uid()) AND private.is_active_user()) OR private.is_owner()));
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_store_access ENABLE ROW LEVEL SECURITY;
CREATE POLICY v1_events_read ON public.violation_record_events FOR SELECT TO authenticated USING (private.v1_violation_visible(violation_record_id));
CREATE POLICY v1_evidence_read ON public.violation_evidence FOR SELECT TO authenticated USING (private.v1_violation_visible(violation_record_id));
CREATE POLICY v1_records_active ON public.violation_records AS RESTRICTIVE TO authenticated USING (private.v1_store_active(store_id)) WITH CHECK (private.v1_store_active(store_id));
CREATE POLICY v1_reviews_read ON public.performance_reviews FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND (private.has_store_role(store_id, ARRAY['partner'::public.app_role, 'manager'::public.app_role]) OR private.is_own_employee(employee_id))));
CREATE POLICY v1_rule_history_read ON public.violation_rule_versions FOR SELECT TO authenticated USING ((private.is_active_user() AND (private.is_owner() OR ((store_id IS NOT NULL) AND private.v1_store_readable(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role])))));
CREATE POLICY v1_rules_insert ON public.violation_rules FOR INSERT TO authenticated WITH CHECK ((private.is_active_user() AND (private.is_owner() OR ((store_id IS NOT NULL) AND private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role])))));
CREATE POLICY v1_rules_update ON public.violation_rules FOR UPDATE TO authenticated USING ((private.is_active_user() AND (private.is_owner() OR ((store_id IS NOT NULL) AND private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role]))))) WITH CHECK ((private.is_active_user() AND (private.is_owner() OR ((store_id IS NOT NULL) AND private.v1_store_active(store_id) AND private.has_store_role(store_id, ARRAY['manager'::public.app_role])))));
ALTER TABLE public.violation_evidence ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.violation_record_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.violation_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.violation_rule_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.violation_rules ENABLE ROW LEVEL SECURITY;
CREATE POLICY vrec_delete ON public.violation_records FOR DELETE TO authenticated USING (private.has_store_role(store_id, ARRAY['manager'::public.app_role]));
CREATE POLICY vrec_insert ON public.violation_records FOR INSERT TO authenticated WITH CHECK (private.has_store_role(store_id, ARRAY['manager'::public.app_role, 'shift_leader'::public.app_role]));
CREATE POLICY vrec_select ON public.violation_records FOR SELECT TO authenticated USING ((private.has_store_role(store_id, ARRAY['partner'::public.app_role, 'manager'::public.app_role, 'shift_leader'::public.app_role]) OR private.is_own_employee(employee_id)));
CREATE POLICY vrec_update ON public.violation_records FOR UPDATE TO authenticated USING ((private.has_store_role(store_id, ARRAY['manager'::public.app_role]) OR private.is_own_employee(employee_id))) WITH CHECK ((private.has_store_role(store_id, ARRAY['manager'::public.app_role]) OR private.is_own_employee(employee_id)));
CREATE POLICY vrules_select ON public.violation_rules FOR SELECT TO authenticated USING ((private.has_any_access() AND ((store_id IS NULL) OR (private.v1_store_readable(store_id) AND private.has_store_access(store_id)))));
GRANT USAGE ON SCHEMA auth TO authenticated;
GRANT USAGE ON SCHEMA auth TO anon;
GRANT USAGE ON SCHEMA extensions TO authenticated;
GRANT USAGE ON SCHEMA private TO authenticated;
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT USAGE ON SCHEMA public TO anon;
GRANT ALL ON FUNCTION auth.uid() TO anon;
GRANT ALL ON FUNCTION auth.uid() TO authenticated;
REVOKE ALL ON FUNCTION private.active_owner_count_excluding(_user uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.assert_active_writer(_table text, _op text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.assign_employee_code() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.assign_rule_code() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.can_edit_compensation(_employee_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.can_edit_compensation(_employee_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.can_view_compensation(_employee_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.can_view_compensation(_employee_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.guard_business_write() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.guard_employee_identity() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.guard_last_owner() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.guard_store_permission() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.has_any_access() FROM PUBLIC;
GRANT ALL ON FUNCTION private.has_any_access() TO authenticated;
REVOKE ALL ON FUNCTION private.has_store_access(_store_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.has_store_access(_store_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.has_store_role(_store_id uuid, _roles public.app_role[]) FROM PUBLIC;
GRANT ALL ON FUNCTION private.has_store_role(_store_id uuid, _roles public.app_role[]) TO authenticated;
REVOKE ALL ON FUNCTION private.is_active_user() FROM PUBLIC;
GRANT ALL ON FUNCTION private.is_active_user() TO authenticated;
REVOKE ALL ON FUNCTION private.is_auth_lifecycle(_table text, _op text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.is_own_employee(_employee_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.is_own_employee(_employee_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.is_owner() FROM PUBLIC;
GRANT ALL ON FUNCTION private.is_owner() TO authenticated;
REVOKE ALL ON FUNCTION private.lock_employee_code() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.lock_rule_code() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_admin_audit(_action text, _table text, _record uuid, _new jsonb, _reason text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_advance_json(a public.salary_advances) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_advance_quote(_employee uuid, _store uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_asset_access(_bucket text, _path text, _write boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_asset_access(_bucket text, _path text, _write boolean) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_at_store(_employee uuid, _store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_at_store(_employee uuid, _store uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_att_early(r public.attendance_records) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_early_at(o public.attendance_records, t timestamp with time zone) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_json(r public.attendance_records) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_late(r public.attendance_records) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_minutes(r public.attendance_records) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_ot(r public.attendance_records) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_outside_at(o public.attendance_records, t timestamp with time zone) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_pay_by_fix(_record uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_pay_status(r public.attendance_records) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_pending(r public.attendance_records) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_punch(_code text, _action text, _note text, _require_note boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_remark(_record uuid, _old_in timestamp with time zone, _old_out timestamp with time zone) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_roll(_employee uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_bonus_compute(_store uuid, _month text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_bonus_lock_guard() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_bonus_settings(_store uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_can_approve(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_can_approve(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_can_decide_raise(_store uuid, _employee uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_can_decide_raise(_store uuid, _employee uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_can_manage_login(_employee uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_can_manage_login(_employee uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_can_rehire(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_can_rehire(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_check_week(_week date) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_checklist_on_shift_guard() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_comp_history() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_comp_history_guard() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_early_tier_match(_name text, _minutes integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_employee_metrics(_employee uuid, _from date, _to date) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_employee_rank(_employee uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_employee_rank(_employee uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_explain_days() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_guard_content() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_guard_history() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_guard_violation() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_home_history() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_is_self(_employee uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_kpi_can(_store uuid, _roles public.app_role[]) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_kpi_clean_tiers(_tiers jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_kpi_coef(_score numeric, _bands jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_kpi_people(_store uuid, _month text, _only uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_kpi_reached(_target numeric, _actual numeric, _tiers jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_last_raise(_employee uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_late_tier_match(_name text, _minutes integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_link_can_edit(_employee uuid, _store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_link_can_edit(_employee uuid, _store uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_link_guard() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_link_pay_history() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_login_grant_ok(_table text, _op text, _old jsonb, _new jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_login_phone(_raw text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_mark_extra(_week_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_mark_temp_password(_user uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_money(_n numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_month_locked(_store uuid, _date date) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_my_employee(_store uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_my_rank(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_my_rank(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_next_week() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_no_change() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_no_history_change() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_no_store_delete() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_not_self(_employee uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_now_vn() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_on_shift(_store uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_ot_auto_max() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_pay_admin(_store uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_pay_approver(_store uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_pay_calc(_employee uuid, _store uuid, _d0 date, _upto date) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_pay_days(_employee uuid, _store uuid, _from date, _to date) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_pay_line_json(l public.payroll_lines) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_pay_segments(_employee uuid, _store uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_pay_visible(_employee uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_pay_visible_at(_employee uuid, _store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_pay_visible_at(_employee uuid, _store uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_payroll_compute(_store uuid, _month text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_payroll_lock_guard() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_payroll_people(_store uuid, _month text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_payroll_rows(_store uuid, _month text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_performance_visible(_employee uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_performance_visible(_employee uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_person_label(_user uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_person_label(_user uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_phone_email(_phone text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_position_at(_employee uuid, _store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_position_at(_employee uuid, _store uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_qr_check(_code text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_qr_max_age_windows() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_qr_sig(_key bytea, _device uuid, _w bigint) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_qr_time(_code text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_qr_window(_at timestamp with time zone) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_raise_can_propose(_store uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_raise_can_propose_for(_employee uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_raise_facts(_employee uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_raise_guard() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_raise_level(_months jsonb, _since date, _full_time boolean, _cfg jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_raise_months(_store uuid, _employee uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_raise_snapshot(_employee uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_raise_suggest(_employee uuid, _months jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_record_event() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_reg_covers(_emp uuid, _date date, _start time without time zone, _end time without time zone) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_reg_deadline(_week date) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_req_busy(_assignment uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_req_check(a public.schedule_assignments, _who text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_req_free(_employee uuid, _date date, _start time without time zone, _end time without time zone, _skip uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_req_json(q public.shift_requests) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_req_lead() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_require_active_store() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_require_no_pending(_store uuid, _month text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_require_open(_store uuid, _date date) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_require_owner() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_role_exact(_store uuid, _roles public.app_role[]) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_role_exact(_store uuid, _roles public.app_role[]) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_role_rank(_r text) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_role_rank(_r text) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_rule_event() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_run_editable(_run uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_sched_admin(_store uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_set_login_locked(_user uuid, _locked boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_snapshot_content() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_split_fund(_fund numeric, _rows jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_status_guard() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_status_sync() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_store_active(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_store_active(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_store_pay(_employee uuid, _store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_store_pay(_employee uuid, _store uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_store_readable(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_store_readable(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_temp_password() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_training_review() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_user_role_at(_user uuid, _store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_user_role_at(_user uuid, _store uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_user_top_rank(_user uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_viol_can_decide(_store uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_violation_file(_path text, _write boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_violation_file(_path text, _write boolean) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_violation_visible(_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_violation_visible(_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION private.v1_vn_ts(_d date, _t time without time zone) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_works_at(_employee uuid, _store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION private.v1_works_at(_employee uuid, _store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_accounts(_q text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_accounts(_q text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_audit(_q text, _table text, _offset integer, _limit integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_audit(_q text, _table text, _offset integer, _limit integer) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_audit_changes(_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_audit_changes(_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_begin_invitation(_employee uuid, _email text, _role public.app_role) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_begin_invitation(_employee uuid, _email text, _role public.app_role) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_cancel_invitation(_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_cancel_invitation(_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_link_account(_employee uuid, _user uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_link_account(_employee uuid, _user uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_link_invitation(_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_link_invitation(_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_mark_link_failed(_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_mark_link_failed(_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_open_invitation(_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_open_invitation(_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_record_invited_user(_id uuid, _user uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_record_invited_user(_id uuid, _user uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_save_store(_id uuid, _code text, _name text, _address text, _active boolean, _expected_updated_at timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_save_store(_id uuid, _code text, _name text, _address text, _active boolean, _expected_updated_at timestamp with time zone) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_set_active(_user uuid, _active boolean, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_set_active(_user uuid, _active boolean, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_set_material_store(_material uuid, _store uuid, _applies boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_set_material_store(_material uuid, _store uuid, _applies boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_set_owner(_user uuid, _grant boolean, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_set_owner(_user uuid, _grant boolean, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_set_store_access(_user uuid, _store uuid, _role public.app_role, _can_view_compensation boolean, _can_approve boolean, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_set_store_access(_user uuid, _store uuid, _role public.app_role, _can_view_compensation boolean, _can_approve boolean, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_set_store_role(_user uuid, _store uuid, _role public.app_role, _can_view_compensation boolean, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_set_store_role(_user uuid, _store uuid, _role public.app_role, _can_view_compensation boolean, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_store_scope(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_store_scope(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_admin_stores() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_admin_stores() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_advance_cancel(_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_advance_cancel(_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_advance_decide(_id uuid, _approve boolean, _note text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_advance_decide(_id uuid, _approve boolean, _note text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_advance_list(_store uuid, _month text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_advance_list(_store uuid, _month text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_advance_mine(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_advance_mine(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_advance_request(_store uuid, _amount numeric, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_advance_request(_store uuid, _amount numeric, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_advance_settings_save(_percent numeric, _from_day integer, _per_month integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_advance_settings_save(_percent numeric, _from_day integer, _per_month integer) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_approval_inbox() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_approval_inbox() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attach_violation_evidence(_record uuid, _path text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attach_violation_evidence(_record uuid, _path text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_approve(_record uuid, _minutes integer, _note text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_approve(_record uuid, _minutes integer, _note text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_day(_store uuid, _date date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_day(_store uuid, _date date) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_early(_record uuid, _status text, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_early(_record uuid, _status text, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_fix(_record uuid, _assignment uuid, _store uuid, _employee uuid, _date date, _in timestamp with time zone, _out timestamp with time zone, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_fix(_record uuid, _assignment uuid, _store uuid, _employee uuid, _date date, _in timestamp with time zone, _out timestamp with time zone, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_late(_record uuid, _status text, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_late(_record uuid, _status text, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_leave(_assignment uuid, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_leave(_assignment uuid, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_open(_code text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_open(_code text) TO anon;
GRANT ALL ON FUNCTION public.brewsip_attendance_open(_code text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_ot(_record uuid, _minutes integer, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_ot(_record uuid, _minutes integer, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_ot_note(_record uuid, _note text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_ot_note(_record uuid, _note text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_punch(_code text, _action text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_punch(_code text, _action text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_punch(_code text, _action text, _note text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_punch(_code text, _action text, _note text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_range(_store uuid, _from date, _to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_range(_store uuid, _from date, _to date) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_attendance_scan(_code text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_attendance_scan(_code text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_bonus_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_bonus_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_bonus_month(_month text, _store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_bonus_month(_month text, _store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_bonus_settings(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_bonus_settings(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_bonus_settings_save(_s jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_bonus_settings_save(_s jsonb) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_bonus_sheet_decide(_id uuid, _action text, _note text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_bonus_sheet_decide(_id uuid, _action text, _note text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_bonus_sheet_reopen(_id uuid, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_bonus_sheet_reopen(_id uuid, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_bonus_sheet_save(_store uuid, _month text, _submit boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_bonus_sheet_save(_store uuid, _month text, _submit boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_cancel_raise(_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_cancel_raise(_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_checklist_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_checklist_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_compensation(_employee uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_compensation(_employee uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_create_phone_login(_employee uuid, _role public.app_role) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_create_phone_login(_employee uuid, _role public.app_role) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_decide_raise(_id uuid, _action text, _note text, _effective date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_decide_raise(_id uuid, _action text, _note text, _effective date) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_employee_rehire(_employee uuid, _return_date date, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_employee_rehire(_employee uuid, _return_date date, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_employee_status_events(_employee uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_employee_status_events(_employee uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_explain_violation(_record uuid, _text text, _expected_updated_at timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_explain_violation(_record uuid, _text text, _expected_updated_at timestamp with time zone) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_kiosk_code(_token text, _device text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_kiosk_code(_token text, _device text) TO authenticated;
GRANT ALL ON FUNCTION public.brewsip_kiosk_code(_token text, _device text) TO anon;
REVOKE ALL ON FUNCTION public.brewsip_kiosk_create(_store uuid, _name text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_kiosk_create(_store uuid, _name text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_kiosk_list() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_kiosk_list() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_kiosk_revoke(_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_kiosk_revoke(_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_kiosk_unbind(_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_kiosk_unbind(_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_kpi_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_kpi_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_kpi_decide_split(_id uuid, _action text, _note text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_kpi_decide_split(_id uuid, _action text, _note text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_kpi_decide_target(_id uuid, _action text, _note text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_kpi_decide_target(_id uuid, _action text, _note text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_kpi_month(_month text, _store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_kpi_month(_month text, _store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_kpi_save_split(_id uuid, _shares jsonb, _submit boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_kpi_save_split(_id uuid, _shares jsonb, _submit boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_kpi_set_actual(_id uuid, _actual numeric) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_kpi_set_actual(_id uuid, _actual numeric) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_kpi_set_target(_store uuid, _month text, _target numeric, _tiers jsonb, _submit boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_kpi_set_target(_store uuid, _month text, _target numeric, _tiers jsonb, _submit boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_login_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_login_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_login_status(_employees uuid[]) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_login_status(_employees uuid[]) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_multistore_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_multistore_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_my_attendance(_from date, _to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_my_attendance(_from date, _to date) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_my_bonus_history() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_my_bonus_history() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_my_kpi_month(_month text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_my_kpi_month(_month text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_my_pay_month(_month text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_my_pay_month(_month text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_my_payslips() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_my_payslips() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_my_shifts(_from date, _to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_my_shifts(_from date, _to date) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_on_shift(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_on_shift(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_operational_progress(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_operational_progress(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_operations_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_operations_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_password_changed() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_password_changed() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_payroll_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_payroll_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_payroll_decide(_id uuid, _action text, _note text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_payroll_decide(_id uuid, _action text, _note text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_payroll_month(_store uuid, _month text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_payroll_month(_store uuid, _month text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_payroll_reopen(_id uuid, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_payroll_reopen(_id uuid, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_payroll_save(_store uuid, _month text, _adjust jsonb, _submit boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_payroll_save(_store uuid, _month text, _adjust jsonb, _submit boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_payroll_settings() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_payroll_settings() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_payroll_settings_save(_meal numeric, _min_hours numeric, _ot numeric) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_payroll_settings_save(_meal numeric, _min_hours numeric, _ot numeric) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_performance(_store uuid, _employee uuid, _from date, _to date, _page integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_performance(_store uuid, _employee uuid, _from date, _to date, _page integer) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_performance_colleagues(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_performance_colleagues(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_performance_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_performance_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_person_names(_ids uuid[]) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_person_names(_ids uuid[]) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_propose_raise(_employee uuid, _base numeric, _hourly numeric, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_propose_raise(_employee uuid, _base numeric, _hourly numeric, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_propose_raise_add(_employee uuid, _id uuid, _hourly_add numeric, _base_pct numeric, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_propose_raise_add(_employee uuid, _id uuid, _hourly_add numeric, _base_pct numeric, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_raise_candidates(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_raise_candidates(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_raise_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_raise_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_raise_proposals(_store uuid, _status text, _page integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_raise_proposals(_store uuid, _status text, _page integer) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_raise_settings_save(_s jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_raise_settings_save(_s jsonb) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_raise_suggestions(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_raise_suggestions(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_registration_save(_store uuid, _week date, _employee uuid, _items jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_registration_save(_store uuid, _week date, _employee uuid, _items jsonb) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_rehire_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_rehire_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_reportable_employees(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_reportable_employees(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_reset_login_password(_employee uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_reset_login_password(_employee uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_resubmit_raise(_id uuid, _base numeric, _hourly numeric, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_resubmit_raise(_id uuid, _base numeric, _hourly numeric, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_roles_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_roles_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_rule_set_disqualifies(_rule uuid, _on boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_rule_set_disqualifies(_rule uuid, _on boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_run_kpi(_run uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_run_kpi(_run uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_save_review(_employee uuid, _month text, _note text, _supersedes uuid, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_save_review(_employee uuid, _month text, _note text, _supersedes uuid, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_schedule_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_schedule_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_schedule_order_save(_store uuid, _ids uuid[]) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_schedule_order_save(_store uuid, _ids uuid[]) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_schedule_publish(_store uuid, _week date, _publish boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_schedule_publish(_store uuid, _week date, _publish boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_schedule_save(_store uuid, _week date, _items jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_schedule_save(_store uuid, _week date, _items jsonb) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_schedule_save_checked(_store uuid, _week date, _items jsonb, _expected timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_schedule_save_checked(_store uuid, _week date, _items jsonb, _expected timestamp with time zone) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_schedule_week(_store uuid, _week date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_schedule_week(_store uuid, _week date) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_set_compensation(_employee uuid, _base numeric, _hourly numeric, _effective date, _note text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_set_compensation(_employee uuid, _base numeric, _hourly numeric, _effective date, _note text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_set_probation(_employee uuid, _on boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_set_probation(_employee uuid, _on boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_shift_detail_save(_run uuid, _staff uuid[], _revenue numeric) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_shift_detail_save(_run uuid, _staff uuid[], _revenue numeric) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_shift_request_answer(_id uuid, _accept boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_shift_request_answer(_id uuid, _accept boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_shift_request_cancel(_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_shift_request_cancel(_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_shift_request_create(_assignment uuid, _kind text, _cover uuid, _reason text, _cover_assignment uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_shift_request_create(_assignment uuid, _kind text, _cover uuid, _reason text, _cover_assignment uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_shift_request_decide(_id uuid, _approve boolean, _note text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_shift_request_decide(_id uuid, _approve boolean, _note text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_shift_requests(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_shift_requests(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_shift_seen(_ids uuid[]) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_shift_seen(_ids uuid[]) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_shift_type_save(_id uuid, _store uuid, _name text, _start time without time zone, _end time without time zone, _sort integer, _active boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_shift_type_save(_id uuid, _store uuid, _name text, _start time without time zone, _end time without time zone, _sort integer, _active boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_shift_types(_store uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_shift_types(_store uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_store_link_save(_employee uuid, _store uuid, _position text, _base numeric, _hourly numeric, _active boolean, _note text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_store_link_save(_employee uuid, _store uuid, _position text, _base numeric, _hourly numeric, _active boolean, _note text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_store_link_save_from(_employee uuid, _store uuid, _position text, _base numeric, _hourly numeric, _active boolean, _note text, _effective date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_store_link_save_from(_employee uuid, _store uuid, _position text, _base numeric, _hourly numeric, _active boolean, _note text, _effective date) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_store_links(_employee uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_store_links(_employee uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_store_overview(_month text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_store_overview(_month text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_task_result_save(_run uuid, _item uuid, _assigned uuid, _result text, _reason text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_task_result_save(_run uuid, _item uuid, _assigned uuid, _result text, _reason text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_timesheet_from_attendance(_store uuid, _month text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_timesheet_from_attendance(_store uuid, _month text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_timesheet_save(_store uuid, _month text, _rows jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_timesheet_save(_store uuid, _month text, _rows jsonb) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_training_decide(_id uuid, _action text, _note text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_training_decide(_id uuid, _action text, _note text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_v1_contract() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_v1_contract() TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_violation_cancel(_record uuid, _reason text, _expected_updated_at timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_violation_cancel(_record uuid, _reason text, _expected_updated_at timestamp with time zone) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_violation_notice() FROM PUBLIC;
GRANT ALL ON FUNCTION public.brewsip_violation_notice() TO authenticated;
REVOKE ALL ON FUNCTION public.employee_history(_employee uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.employee_history(_employee uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.guard_profile() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.guard_violation_record() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.list_store_employees(_store_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.list_store_employees(_store_id uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.set_updated_at() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.write_audit_log() FROM PUBLIC;
GRANT SELECT ON TABLE public.account_invitations TO authenticated;
GRANT SELECT ON TABLE public.audit_logs TO authenticated;
GRANT SELECT,INSERT,UPDATE ON TABLE public.checklist_item_responses TO authenticated;
GRANT SELECT,INSERT,UPDATE ON TABLE public.checklist_shift_runs TO authenticated;
GRANT SELECT ON TABLE public.checklist_template_versions TO authenticated;
GRANT SELECT,INSERT,UPDATE ON TABLE public.checklist_templates TO authenticated;
GRANT SELECT,INSERT,UPDATE ON TABLE public.employee_compensation TO authenticated;
GRANT SELECT ON TABLE public.employee_compensation_history TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.employees TO authenticated;
GRANT SELECT ON TABLE public.performance_reviews TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.profiles TO authenticated;
GRANT SELECT,INSERT,UPDATE ON TABLE public.stores TO authenticated;
GRANT SELECT ON TABLE public.training_assignments TO authenticated;
GRANT SELECT,INSERT,UPDATE ON TABLE public.training_categories TO authenticated;
GRANT SELECT,INSERT ON TABLE public.training_completions TO authenticated;
GRANT SELECT ON TABLE public.training_material_stores TO authenticated;
GRANT SELECT ON TABLE public.training_material_versions TO authenticated;
GRANT SELECT,INSERT,UPDATE ON TABLE public.training_materials TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.user_roles TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.user_store_access TO authenticated;
GRANT SELECT ON TABLE public.violation_evidence TO authenticated;
GRANT SELECT ON TABLE public.violation_record_events TO authenticated;
GRANT SELECT,INSERT,UPDATE ON TABLE public.violation_records TO authenticated;
GRANT SELECT ON TABLE public.violation_rule_versions TO authenticated;
GRANT SELECT,INSERT,UPDATE ON TABLE public.violation_rules TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres REVOKE ALL ON FUNCTIONS FROM PUBLIC;
