-- 26 — Nhân viên đã nghỉ việc quay lại làm. Runs after 25 (independent of 23).
-- Owner decision (2026-12-18):
--   * The old profile is reused (same staff code, salary and violation history).
--   * Only the Owner or a Partner of the employee's store may change "Đã nghỉ việc" → back to work,
--     and only through brewsip_employee_rehire, which requires a reason and the return date.
--   * Every resign / return is kept in employee_status_events (who, when, date, reason).
--   * The login is locked when the person becomes "Đã nghỉ việc" (signed out everywhere, sign-in
--     refused) and unlocked only when they are brought back.

CREATE TABLE public.employee_status_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  action text NOT NULL CHECK (action IN ('resigned','rehired')),
  effective_date date NOT NULL,
  reason text CHECK (reason IS NULL OR length(reason) <= 1000),
  login_locked boolean,                    -- resigned: a login existed and was locked; rehired: unlocked
  created_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX employee_status_events_emp ON public.employee_status_events(employee_id, created_at DESC);
ALTER TABLE public.employee_status_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.employee_status_events FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER trg_audit_employee_status_events AFTER INSERT OR UPDATE OR DELETE ON public.employee_status_events
  FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

-- Lock / unlock a login. Ban = Supabase refuses sign-in and token refresh; sessions are removed so
-- the person is signed out at once.
CREATE FUNCTION private.v1_set_login_locked(_user uuid, _locked boolean) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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
REVOKE ALL ON FUNCTION private.v1_set_login_locked(uuid, boolean) FROM PUBLIC, anon, authenticated;

-- BEFORE UPDATE: leaving "Đã nghỉ việc" only through brewsip_employee_rehire; an Owner account is
-- never set to "Đã nghỉ việc" (it would lock the Owner out).
CREATE FUNCTION private.v1_status_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NEW.status IS NOT DISTINCT FROM OLD.status OR auth.uid() IS NULL THEN RETURN NEW; END IF;
  IF OLD.status='resigned' AND coalesce(current_setting('brewsip.rehire', true), '') <> NEW.id::text THEN
    RAISE EXCEPTION 'Nhân viên đã nghỉ việc. Muốn cho quay lại làm, bấm "Cho quay lại làm" trong hồ sơ (chỉ Owner hoặc Partner).';
  END IF;
  IF NEW.status='resigned' THEN
    IF NEW.user_id = auth.uid() THEN RAISE EXCEPTION 'Không thể tự chuyển mình sang nghỉ việc'; END IF;
    IF NEW.user_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.user_roles WHERE user_id=NEW.user_id AND role='owner') THEN
      RAISE EXCEPTION 'Không thể chuyển tài khoản Owner sang nghỉ việc';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_employee_status_guard BEFORE UPDATE OF status ON public.employees
  FOR EACH ROW EXECUTE FUNCTION private.v1_status_guard();

-- AFTER UPDATE: becoming "Đã nghỉ việc" locks the login and is logged; coming back unlocks it
-- (the event with reason/date is written by brewsip_employee_rehire).
CREATE FUNCTION private.v1_status_sync() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NEW.status='resigned' AND OLD.status<>'resigned' THEN
    INSERT INTO public.employee_status_events(employee_id, action, effective_date, login_locked, created_by)
    VALUES (NEW.id, 'resigned', private.v1_now_vn()::date, private.v1_set_login_locked(NEW.user_id, true), auth.uid());
  ELSIF OLD.status='resigned' AND NEW.status<>'resigned' THEN
    PERFORM private.v1_set_login_locked(NEW.user_id, false);
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_employee_status_sync AFTER UPDATE OF status ON public.employees
  FOR EACH ROW EXECUTE FUNCTION private.v1_status_sync();

-- ───────────── RPCs ─────────────
CREATE FUNCTION private.v1_can_rehire(_store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.is_owner() OR (private.v1_store_active(_store) AND private.v1_role_exact(_store, ARRAY['partner']::public.app_role[])) $$;

CREATE FUNCTION public.brewsip_employee_rehire(_employee uuid, _return_date date, _reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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

-- Resign / return history of one employee, for the people who can see the profile.
CREATE FUNCTION public.brewsip_employee_status_events(_employee uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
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

CREATE FUNCTION public.brewsip_rehire_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 26 $$;

REVOKE ALL ON FUNCTION private.v1_can_rehire(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.v1_can_rehire(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_employee_rehire(uuid,date,text), public.brewsip_employee_status_events(uuid),
  public.brewsip_rehire_contract() FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_employee_rehire(uuid,date,text), public.brewsip_employee_status_events(uuid),
  public.brewsip_rehire_contract() TO authenticated;

-- People who are already "Đã nghỉ việc" today: lock their logins too (logged as one event each).
INSERT INTO public.employee_status_events(employee_id, action, effective_date, reason, login_locked)
SELECT e.id, 'resigned', private.v1_now_vn()::date, 'Khóa tài khoản khi áp dụng SQL 26 (đã nghỉ việc từ trước)',
  private.v1_set_login_locked(e.user_id, true)
FROM public.employees e
WHERE e.status='resigned' AND e.user_id IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.user_roles r WHERE r.user_id=e.user_id AND r.role='owner');
