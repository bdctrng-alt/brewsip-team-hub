-- V1 DRAFT 17 — CHẤM CÔNG BẰNG MÃ QR Ở QUẦY (Owner spec 2026-12-17). Order: … → 16 → 17.
-- Staging first; Production only after the Owner accepts it and a fresh backup.
-- Only ADDS tables and functions. Existing tables, roles, RLS and salary are not changed.
-- New tables have no client grants: everything goes through the RPCs below, which re-check
-- store access. Every new table carries the existing audit trigger (public.write_audit_log).
--
-- How it works (Owner 2026-12-17):
-- * The Owner creates a "máy quầy" (kiosk) link per store in Cài đặt. Opening the link on the
--   counter phone/tablet shows only the store name and a QR code that changes every 30 seconds:
--   no login, no other data. The link can be revoked at any time (lost device → Thu hồi).
--   Only a hash of the link's secret is stored; the link itself is shown once when created.
-- * Staff scan the QR with their phone camera. It opens the app on "Chấm công", where they press
--   Vào ca / Ra ca. The server checks the code (right store, at most 90 seconds old) and that the
--   person works at that store. A photo of the QR sent to someone at home expires quickly.
-- * Vào ca is matched to the person's shift that day (from the schedule, SQL 16): the shift
--   whose time window (from 60 minutes before start to its end) contains now. No shift → the
--   record is kept as "ngoài lịch" for the manager to review.
-- * Late = check-in more than 10 minutes after the shift start (Owner: "trễ quá 10 phút").
-- * Paid time = only inside the shift's hours (early arrival / staying late are not counted;
--   overtime needs a manager's approval, phase 3). Forgot Ra ca → counted to the shift end and
--   flagged "quên Ra ca" for the manager to confirm.
-- * Quản lý trở lên fix a forgotten or wrong check-in/out; a reason is required and every fix is
--   kept in attendance_corrections (old value, new value, who, when, why).
BEGIN;
DO $$ BEGIN
  IF to_regprocedure('public.brewsip_schedule_contract()') IS NULL THEN RAISE EXCEPTION 'V1 16 is required before 17'; END IF;
  IF to_regclass('public.kiosk_devices') IS NOT NULL THEN RAISE EXCEPTION '17 already applied'; END IF;
END $$;

CREATE TABLE public.kiosk_devices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 60),
  token_hash text NOT NULL UNIQUE,          -- sha256 of the link secret; the secret is never stored
  code_key bytea NOT NULL,                  -- signs the rotating QR codes; never leaves the database
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  revoked_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  revoked_at timestamptz,
  last_seen_at timestamptz
);

CREATE TABLE public.attendance_records (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  work_date date NOT NULL,
  assignment_id uuid REFERENCES public.schedule_assignments(id) ON DELETE RESTRICT,
  shift_name text,
  sched_start time,
  sched_end time,
  check_in_at timestamptz,
  check_out_at timestamptz,
  in_source text CHECK (in_source IN ('qr','manual')),
  out_source text CHECK (out_source IN ('qr','manual')),
  in_device uuid REFERENCES public.kiosk_devices(id) ON DELETE RESTRICT,
  out_device uuid REFERENCES public.kiosk_devices(id) ON DELETE RESTRICT,
  updated_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (check_out_at IS NULL OR check_in_at IS NULL OR check_out_at > check_in_at)
);
CREATE UNIQUE INDEX attendance_one_per_assignment ON public.attendance_records(assignment_id) WHERE assignment_id IS NOT NULL;
CREATE INDEX attendance_store_date ON public.attendance_records(store_id, work_date);
CREATE INDEX attendance_employee_open ON public.attendance_records(employee_id) WHERE check_out_at IS NULL;

CREATE TABLE public.attendance_corrections (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  record_id uuid NOT NULL REFERENCES public.attendance_records(id) ON DELETE RESTRICT,
  old_in timestamptz, old_out timestamptz,
  new_in timestamptz, new_out timestamptz,
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 500),
  corrected_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  corrected_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX attendance_corrections_record ON public.attendance_corrections(record_id);

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['kiosk_devices','attendance_records','attendance_corrections'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated, service_role', t);
    EXECUTE format('CREATE TRIGGER trg_audit_%s AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.write_audit_log()', t, t);
  END LOOP;
END $$;
-- Corrections are append-only.
CREATE FUNCTION private.v1_no_change() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN RAISE EXCEPTION 'Lịch sử sửa chấm công không được sửa hoặc xóa' USING ERRCODE='42501'; END $$;
CREATE TRIGGER trg_attendance_corrections_lock BEFORE UPDATE OR DELETE ON public.attendance_corrections
  FOR EACH ROW EXECUTE FUNCTION private.v1_no_change();

-- ───────────── helpers ─────────────
CREATE FUNCTION private.v1_now_vn() RETURNS timestamp LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT now() AT TIME ZONE 'Asia/Ho_Chi_Minh'
$$;
-- A date + local time in Hà Nội as an absolute timestamp.
CREATE FUNCTION private.v1_vn_ts(_d date, _t time) RETURNS timestamptz LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT (_d + _t) AT TIME ZONE 'Asia/Ho_Chi_Minh'
$$;
-- QR window: 30 seconds.
CREATE FUNCTION private.v1_qr_window(_at timestamptz) RETURNS bigint LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT floor(extract(epoch FROM _at) / 30)::bigint
$$;
CREATE FUNCTION private.v1_qr_sig(_key bytea, _device uuid, _w bigint) RETURNS text LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT left(encode(extensions.hmac(convert_to(_device::text || ':' || _w::text, 'UTF8'), _key, 'sha256'), 'hex'), 16)
$$;
-- Code = "<device id>.<window>.<signature>". Valid for the current and the 2 previous windows
-- (≤ 90 s). Returns the kiosk row or raises.
CREATE FUNCTION private.v1_qr_check(_code text) RETURNS public.kiosk_devices
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE p text[]; k public.kiosk_devices; w bigint; now_w bigint := private.v1_qr_window(now());
BEGIN
  p := string_to_array(coalesce(_code,''), '.');
  IF cardinality(p) <> 3 OR p[1] !~ '^[0-9a-f-]{36}$' OR p[2] !~ '^\d{1,12}$' OR p[3] !~ '^[0-9a-f]{16}$' THEN
    RAISE EXCEPTION 'Mã QR không đúng. Quét lại mã ở quầy.';
  END IF;
  SELECT * INTO k FROM public.kiosk_devices WHERE id = p[1]::uuid;
  IF NOT FOUND OR k.revoked_at IS NOT NULL THEN RAISE EXCEPTION 'Mã QR này không còn dùng được. Báo Quản lý.'; END IF;
  w := p[2]::bigint;
  IF w > now_w OR w < now_w - 2 THEN RAISE EXCEPTION 'Mã QR đã hết hạn. Quét lại mã mới ở quầy.'; END IF;
  IF private.v1_qr_sig(k.code_key, k.id, w) <> p[3] THEN RAISE EXCEPTION 'Mã QR không đúng. Quét lại mã ở quầy.'; END IF;
  RETURN k;
END $$;

-- Paid minutes of a record: only inside the shift's hours. Open record after the shift ended →
-- counted to the shift end (flag "quên Ra ca"). No shift → from check-in to check-out.
CREATE FUNCTION private.v1_att_minutes(r public.attendance_records) RETURNS int
LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT CASE
    WHEN r.check_in_at IS NULL THEN 0
    WHEN r.sched_start IS NULL THEN
      CASE WHEN r.check_out_at IS NULL THEN 0
           ELSE floor(extract(epoch FROM r.check_out_at - r.check_in_at) / 60)::int END
    ELSE greatest(0, floor(extract(epoch FROM
      least(coalesce(r.check_out_at, CASE WHEN now() > private.v1_vn_ts(r.work_date, r.sched_end)
                                          THEN private.v1_vn_ts(r.work_date, r.sched_end) END),
            private.v1_vn_ts(r.work_date, r.sched_end))
      - greatest(r.check_in_at, private.v1_vn_ts(r.work_date, r.sched_start))) / 60)::int)
  END
$$;
CREATE FUNCTION private.v1_att_late(r public.attendance_records) RETURNS int
LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT CASE WHEN r.check_in_at IS NULL OR r.sched_start IS NULL THEN 0
    ELSE greatest(0, floor(extract(epoch FROM r.check_in_at - private.v1_vn_ts(r.work_date, r.sched_start)) / 60)::int) END
$$;
CREATE FUNCTION private.v1_att_json(r public.attendance_records) RETURNS jsonb
LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT jsonb_build_object('id', r.id, 'employee_id', r.employee_id, 'date', r.work_date, 'assignment_id', r.assignment_id,
    'shift_name', r.shift_name, 'start', to_char(r.sched_start,'HH24:MI'), 'end', to_char(r.sched_end,'HH24:MI'),
    'check_in', r.check_in_at, 'check_out', r.check_out_at, 'in_source', r.in_source, 'out_source', r.out_source,
    'late_minutes', private.v1_att_late(r),
    'late', private.v1_att_late(r) > 10,
    'paid_minutes', private.v1_att_minutes(r),
    'forgot_out', r.check_out_at IS NULL AND r.sched_end IS NOT NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end),
    'corrections', coalesce((SELECT jsonb_agg(jsonb_build_object('old_in',c.old_in,'old_out',c.old_out,'new_in',c.new_in,'new_out',c.new_out,
        'reason',c.reason,'by',c.corrected_by,'at',c.corrected_at) ORDER BY c.corrected_at)
        FROM public.attendance_corrections c WHERE c.record_id = r.id), '[]'::jsonb))
$$;

-- ───────────── kiosk links (Owner) ─────────────
CREATE FUNCTION public.brewsip_kiosk_create(_store uuid, _name text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE tok text;
BEGIN
  PERFORM private.v1_require_owner();
  IF NOT EXISTS (SELECT 1 FROM public.stores WHERE id=_store AND is_active) THEN RAISE EXCEPTION 'Cửa hàng không hợp lệ'; END IF;
  IF length(btrim(coalesce(_name,''))) = 0 THEN RAISE EXCEPTION 'Cần tên máy quầy'; END IF;
  tok := translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/=', '-_');
  INSERT INTO public.kiosk_devices(store_id, name, token_hash, code_key, created_by)
  VALUES (_store, btrim(_name), encode(extensions.digest(tok, 'sha256'), 'hex'), extensions.gen_random_bytes(32), auth.uid());
  RETURN tok;   -- shown once; only its hash is kept
END $$;
CREATE FUNCTION public.brewsip_kiosk_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',k.id,'store_id',k.store_id,'store_name',s.store_name,'name',k.name,
    'created_at',k.created_at,'revoked_at',k.revoked_at,'last_seen_at',k.last_seen_at) ORDER BY k.revoked_at NULLS FIRST, s.store_name, k.created_at)
    FROM public.kiosk_devices k JOIN public.stores s ON s.id=k.store_id), '[]'::jsonb);
END $$;
CREATE FUNCTION public.brewsip_kiosk_revoke(_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.kiosk_devices SET revoked_at=now(), revoked_by=auth.uid() WHERE id=_id AND revoked_at IS NULL;
END $$;

-- The counter screen (no login): the link's secret → store name + current QR code.
CREATE FUNCTION public.brewsip_kiosk_code(_token text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE k public.kiosk_devices; w bigint := private.v1_qr_window(now()); sname text;
BEGIN
  IF _token IS NULL OR length(_token) NOT BETWEEN 20 AND 100 THEN RAISE EXCEPTION 'Link máy quầy không đúng'; END IF;
  SELECT * INTO k FROM public.kiosk_devices WHERE token_hash = encode(extensions.digest(_token, 'sha256'), 'hex');
  IF NOT FOUND OR k.revoked_at IS NOT NULL THEN RAISE EXCEPTION 'Link máy quầy đã bị thu hồi hoặc không đúng'; END IF;
  SELECT store_name INTO sname FROM public.stores WHERE id=k.store_id AND is_active;
  IF sname IS NULL THEN RAISE EXCEPTION 'Cửa hàng đã ngừng hoạt động'; END IF;
  IF k.last_seen_at IS NULL OR k.last_seen_at < now() - interval '5 minutes' THEN
    UPDATE public.kiosk_devices SET last_seen_at=now() WHERE id=k.id;
  END IF;
  RETURN jsonb_build_object('store_name', sname, 'device_name', k.name,
    'code', k.id::text || '.' || w::text || '.' || private.v1_qr_sig(k.code_key, k.id, w),
    'seconds_left', 30 - (floor(extract(epoch FROM now()))::bigint % 30));
END $$;

-- ───────────── staff: scan → Vào ca / Ra ca ─────────────
-- Status shown after scanning: store, my open record, my shifts today.
CREATE FUNCTION public.brewsip_attendance_scan(_code text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE k public.kiosk_devices; me uuid; today date := private.v1_now_vn()::date; o public.attendance_records;
BEGIN
  k := private.v1_qr_check(_code);
  me := private.v1_my_employee(k.store_id);
  IF me IS NULL THEN RAISE EXCEPTION 'Tài khoản của bạn không thuộc cửa hàng này'; END IF;
  SELECT * INTO o FROM public.attendance_records WHERE employee_id=me AND check_in_at IS NOT NULL AND check_out_at IS NULL
    AND work_date >= today - 1 ORDER BY check_in_at DESC LIMIT 1;
  RETURN jsonb_build_object(
    'store_name', (SELECT store_name FROM public.stores WHERE id=k.store_id),
    'open', CASE WHEN o.id IS NULL THEN NULL ELSE private.v1_att_json(o) END,
    'today', coalesce((SELECT jsonb_agg(jsonb_build_object('shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),
        'end',to_char(a.end_time,'HH24:MI'),'done', EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id))
        ORDER BY a.start_time)
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE a.employee_id=me AND a.work_date=today AND a.store_id=k.store_id), '[]'::jsonb));
END $$;

CREATE FUNCTION public.brewsip_attendance_punch(_code text, _action text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE k public.kiosk_devices; me uuid; nowvn timestamp := private.v1_now_vn(); today date := private.v1_now_vn()::date;
  o public.attendance_records; a public.schedule_assignments; r public.attendance_records;
BEGIN
  k := private.v1_qr_check(_code);
  me := private.v1_my_employee(k.store_id);
  IF me IS NULL THEN RAISE EXCEPTION 'Tài khoản của bạn không thuộc cửa hàng này'; END IF;
  SELECT * INTO o FROM public.attendance_records WHERE employee_id=me AND check_in_at IS NOT NULL AND check_out_at IS NULL
    AND work_date >= today - 1 ORDER BY check_in_at DESC LIMIT 1 FOR UPDATE;
  IF _action = 'in' THEN
    IF o.id IS NOT NULL THEN
      RAISE EXCEPTION 'Bạn đang trong ca % (vào lúc %). Bấm Ra ca trước.', coalesce(o.shift_name,'ngoài lịch'),
        to_char(o.check_in_at AT TIME ZONE 'Asia/Ho_Chi_Minh','HH24:MI');
    END IF;
    -- The published shift today whose window (60 min before start → end) contains now, not yet used.
    SELECT x.* INTO a FROM public.schedule_assignments x JOIN public.schedule_weeks w ON w.id=x.week_id AND w.status='published'
    WHERE x.employee_id=me AND x.store_id=k.store_id AND x.work_date=today
      AND nowvn::time >= x.start_time - interval '60 minutes' AND nowvn::time < x.end_time
      AND NOT EXISTS (SELECT 1 FROM public.attendance_records y WHERE y.assignment_id=x.id)
    ORDER BY x.start_time LIMIT 1;
    INSERT INTO public.attendance_records(store_id, employee_id, work_date, assignment_id, shift_name, sched_start, sched_end,
      check_in_at, in_source, in_device, updated_by)
    VALUES (k.store_id, me, today, a.id, a.shift_name, a.start_time, a.end_time, now(), 'qr', k.id, auth.uid())
    RETURNING * INTO r;
  ELSIF _action = 'out' THEN
    IF o.id IS NULL THEN RAISE EXCEPTION 'Bạn chưa bấm Vào ca, nên chưa Ra ca được. Báo Quản lý nếu quên.'; END IF;
    IF o.store_id <> k.store_id THEN RAISE EXCEPTION 'Bạn vào ca ở cửa hàng khác. Quét mã ở cửa hàng đó.'; END IF;
    UPDATE public.attendance_records SET check_out_at=now(), out_source='qr', out_device=k.id, updated_by=auth.uid(), updated_at=now()
    WHERE id=o.id RETURNING * INTO r;
  ELSE
    RAISE EXCEPTION 'Thao tác không hợp lệ';
  END IF;
  RETURN private.v1_att_json(r);
END $$;

-- ───────────── manager: day view + corrections ─────────────
-- Every published/draft shift of the day with its record, plus records outside the schedule.
CREATE FUNCTION public.brewsip_attendance_day(_store uuid, _date date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên xem được chấm công' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object(
    'date', _date,
    'shifts', coalesce((SELECT jsonb_agg(jsonb_build_object('assignment_id',a.id,'employee_id',a.employee_id,'name',e.full_name,
        'shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI'),
        'started', now() >= private.v1_vn_ts(a.work_date, a.start_time),
        'ended', now() >= private.v1_vn_ts(a.work_date, a.end_time),
        'record', (SELECT private.v1_att_json(r) FROM public.attendance_records r WHERE r.assignment_id=a.id))
        ORDER BY a.start_time, e.full_name)
      FROM public.schedule_assignments a JOIN public.employees e ON e.id=a.employee_id
      WHERE a.store_id=_store AND a.work_date=_date), '[]'::jsonb),
    'unscheduled', coalesce((SELECT jsonb_agg(private.v1_att_json(r) || jsonb_build_object('name', e.full_name) ORDER BY r.check_in_at)
      FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id
      WHERE r.store_id=_store AND r.work_date=_date AND r.assignment_id IS NULL), '[]'::jsonb),
    'employees', coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name) ORDER BY e.full_name)
      FROM public.employees e WHERE e.store_id=_store AND e.status='active'), '[]'::jsonb));
END $$;

-- Create or fix a record. _record NULL → new (for _assignment, or outside the schedule for
-- _employee/_date). Times are absolute; NULL check-out leaves the person "in". Reason required.
CREATE FUNCTION public.brewsip_attendance_fix(_record uuid, _assignment uuid, _store uuid, _employee uuid, _date date,
  _in timestamptz, _out timestamptz, _reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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
    INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
    VALUES (r.id, r.check_in_at, r.check_out_at, _in, _out, btrim(_reason), auth.uid());
    UPDATE public.attendance_records SET
      check_in_at=_in, check_out_at=_out,
      in_source = CASE WHEN _in IS DISTINCT FROM r.check_in_at THEN 'manual' ELSE in_source END,
      out_source = CASE WHEN _out IS DISTINCT FROM r.check_out_at THEN (CASE WHEN _out IS NULL THEN NULL ELSE 'manual' END) ELSE out_source END,
      updated_by=auth.uid(), updated_at=now()
    WHERE id=r.id;
    RETURN r.id;
  END IF;
  IF _assignment IS NOT NULL THEN
    SELECT * INTO a FROM public.schedule_assignments WHERE id=_assignment AND store_id=_store;
    IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy ca'; END IF;
    IF EXISTS (SELECT 1 FROM public.attendance_records WHERE assignment_id=a.id) THEN RAISE EXCEPTION 'Ca này đã có chấm công, hãy sửa bản đó'; END IF;
  ELSIF NOT EXISTS (SELECT 1 FROM public.employees WHERE id=_employee AND store_id=_store) OR _date IS NULL THEN
    RAISE EXCEPTION 'Chọn nhân viên và ngày';
  END IF;
  INSERT INTO public.attendance_records(store_id, employee_id, work_date, assignment_id, shift_name, sched_start, sched_end,
    check_in_at, check_out_at, in_source, out_source, updated_by)
  VALUES (_store, coalesce(a.employee_id, _employee), coalesce(a.work_date, _date), a.id, a.shift_name, a.start_time, a.end_time,
    _in, _out, 'manual', CASE WHEN _out IS NULL THEN NULL ELSE 'manual' END, auth.uid())
  RETURNING id INTO id_;
  INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
  VALUES (id_, NULL, NULL, _in, _out, btrim(_reason), auth.uid());
  RETURN id_;
END $$;

-- The person's own records in a range (Chấm công page history).
CREATE FUNCTION public.brewsip_my_attendance(_from date, _to date) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT coalesce(jsonb_agg(private.v1_att_json(r) ORDER BY r.work_date DESC, r.check_in_at DESC), '[]'::jsonb)
  FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id AND e.user_id=auth.uid()
  WHERE private.is_active_user() AND r.work_date BETWEEN _from AND least(_to, _from + 62)
$$;

CREATE OR REPLACE FUNCTION public.brewsip_schedule_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 17 $$;

REVOKE ALL ON FUNCTION private.v1_no_change(), private.v1_now_vn(), private.v1_vn_ts(date,time), private.v1_qr_window(timestamptz),
  private.v1_qr_sig(bytea,uuid,bigint), private.v1_qr_check(text), private.v1_att_minutes(public.attendance_records),
  private.v1_att_late(public.attendance_records), private.v1_att_json(public.attendance_records) FROM PUBLIC, anon, authenticated, service_role;
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['brewsip_kiosk_create(uuid,text)','brewsip_kiosk_list()','brewsip_kiosk_revoke(uuid)',
    'brewsip_attendance_scan(text)','brewsip_attendance_punch(text,text)','brewsip_attendance_day(uuid,date)',
    'brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text)','brewsip_my_attendance(date,date)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, service_role', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $$;
-- The counter screen has no login: only this one function is open to anon, and it needs the secret link.
REVOKE ALL ON FUNCTION public.brewsip_kiosk_code(text) FROM PUBLIC, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_kiosk_code(text) TO anon, authenticated;
COMMIT;
