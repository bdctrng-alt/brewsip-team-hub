-- V1 DRAFT 16 — ĐĂNG KÝ CA & XẾP LỊCH LÀM (Owner spec 2026-12-17). Order: … → 15c → 16.
-- Staging first; Production only after the Owner accepts it and a fresh backup.
-- Only ADDS tables and functions. Existing tables, roles, RBAC, RLS policies and salary are not
-- changed. New tables have no client grants: reads/writes go through the RPCs below
-- (SECURITY DEFINER) which re-check store access with the existing helpers. Every new table
-- carries the existing audit trigger (public.write_audit_log), so each change keeps a history.
--
-- Rules (Owner 2026-12-17):
-- * Each store has its own list of shifts ("khung ca") with start/end times. Quản lý trở lên
--   (Manager, OP, Partner, Owner) edit the list. A shift is retired, never deleted.
-- * Staff tick every shift they can work next week. Registration for a week closes at 23:59
--   Friday (Asia/Ho_Chi_Minh) before that week; after that only Quản lý trở lên change it.
-- * Quản lý trở lên assign people to shifts and press "Công bố lịch". Staff see only a
--   published schedule (the whole store's, so they know who they work with), in the app only.
-- * One person cannot be put in two overlapping shifts on the same day.
-- * Registering = "free during those hours": any shift the registered hours cover counts as
--   registered (Sáng + Chiều → Full sáng). A shift outside them may still be assigned; it is
--   marked "extra", the person is told once the week is published, and the manager sees
--   whether they have seen it (Owner 2026-12-17, also shipped to Staging as 16b).
-- * Each assignment keeps a copy of the shift's times, so later edits to the shift list never
--   change a past schedule (needed for check-in, late count and pay in phases 2-4).
BEGIN;
DO $$ BEGIN
  IF to_regprocedure('public.brewsip_bonus_contract()') IS NULL THEN RAISE EXCEPTION 'V1 15c is required before 16'; END IF;
  IF to_regclass('public.shift_types') IS NOT NULL THEN RAISE EXCEPTION '16 already applied'; END IF;
END $$;

-- 1) Shift list per store.
CREATE TABLE public.shift_types (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 60),
  start_time time NOT NULL,
  end_time time NOT NULL,
  sort_order int NOT NULL DEFAULT 0,
  is_active boolean NOT NULL DEFAULT true,
  updated_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (end_time > start_time)          -- no shift crosses midnight (latest ends 23:00)
);
CREATE UNIQUE INDEX shift_types_store_name ON public.shift_types(store_id, lower(btrim(name))) WHERE is_active;

-- 2) Staff availability: "I can work this shift on this day".
CREATE TABLE public.shift_registrations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  work_date date NOT NULL,
  shift_type_id uuid NOT NULL REFERENCES public.shift_types(id) ON DELETE RESTRICT,
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (employee_id, work_date, shift_type_id)
);
CREATE INDEX shift_registrations_store_date ON public.shift_registrations(store_id, work_date);

-- 3) One schedule per store per week (week_start = Monday). Draft until published.
CREATE TABLE public.schedule_weeks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  week_start date NOT NULL CHECK (extract(isodow FROM week_start) = 1),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','published')),
  published_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  published_at timestamptz,
  updated_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, week_start)
);

-- 4) Who works which shift. Times are copied from the shift list at assignment time.
CREATE TABLE public.schedule_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  week_id uuid NOT NULL REFERENCES public.schedule_weeks(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  work_date date NOT NULL,
  shift_type_id uuid NOT NULL REFERENCES public.shift_types(id) ON DELETE RESTRICT,
  shift_name text NOT NULL,
  start_time time NOT NULL,
  end_time time NOT NULL CHECK (end_time > start_time),
  assigned_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  extra boolean NOT NULL DEFAULT false,   -- outside the hours the person registered (16b)
  seen_at timestamptz,                    -- when the person confirmed they saw it (16b)
  UNIQUE (employee_id, work_date, shift_type_id)
);
CREATE INDEX schedule_assignments_store_date ON public.schedule_assignments(store_id, work_date);
CREATE INDEX schedule_assignments_week ON public.schedule_assignments(week_id);

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['shift_types','shift_registrations','schedule_weeks','schedule_assignments'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated, service_role', t);
    EXECUTE format('CREATE TRIGGER trg_audit_%s AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.write_audit_log()', t, t);
  END LOOP;
END $$;

-- 5) Starting shift lists (Owner 2026-12-17). Matched by store code; editable afterwards.
INSERT INTO public.shift_types(store_id, name, start_time, end_time, sort_order)
SELECT s.id, v.name, v.st::time, v.en::time, v.ord
FROM public.stores s
JOIN (VALUES
  ('TP001','Ca Sáng','07:00','12:00',1), ('TP001','Ca Chiều','12:00','18:00',2), ('TP001','Ca Tối','18:00','23:00',3),
  ('TP001','Full sáng','07:00','15:00',4), ('TP001','Full tối','15:00','23:00',5),
  ('TP001','Hành Chính','08:00','16:00',6), ('TP001','Gãy','08:00','15:00',7),
  ('CL001','Ca Sáng','07:00','12:00',1), ('CL001','Ca Chiều','12:00','17:00',2), ('CL001','Ca Tối','17:00','22:00',3),
  ('CL001','Full sáng','07:00','14:30',4), ('CL001','Full tối','14:30','22:00',5),
  ('CL001','Hành Chính','08:00','16:00',6), ('CL001','HT Sáng','08:00','14:30',7),
  ('CL001','HT Chiều','14:30','19:00',8), ('CL001','HT Trưa','12:00','19:00',9)
) AS v(code, name, st, en, ord) ON v.code = s.store_code;

-- ───────────── helpers ─────────────
-- Quản lý trở lên at this store (Manager, OP, Partner, Owner) on an active store.
CREATE FUNCTION private.v1_sched_admin(_store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[])
$$;
-- The caller's own active employee record at this store (NULL if none).
CREATE FUNCTION private.v1_my_employee(_store uuid) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT e.id FROM public.employees e
  WHERE e.user_id = auth.uid() AND e.store_id = _store AND e.status = 'active' AND private.is_active_user()
  LIMIT 1
$$;
-- Registration for the week starting _week closes at 23:59:59 on the Friday before (Hà Nội time).
CREATE FUNCTION private.v1_reg_deadline(_week date) RETURNS timestamptz
LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT ((_week - 2)::timestamp AT TIME ZONE 'Asia/Ho_Chi_Minh') - interval '1 second'
$$;
CREATE FUNCTION private.v1_check_week(_week date) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $$
BEGIN
  IF _week IS NULL OR extract(isodow FROM _week) <> 1 THEN RAISE EXCEPTION 'Tuần phải bắt đầu từ thứ Hai'; END IF;
END $$;

-- Do the shifts this person registered that day cover the whole time from _start to _end?
CREATE FUNCTION private.v1_reg_covers(_emp uuid, _date date, _start time, _end time) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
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

-- Recompute "extra" for a week; a newly extra shift needs to be seen again.
CREATE FUNCTION private.v1_mark_extra(_week_id uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
  UPDATE public.schedule_assignments a SET
    extra = x.ex,
    seen_at = CASE WHEN x.ex AND NOT a.extra THEN NULL ELSE a.seen_at END
  FROM (SELECT id, NOT private.v1_reg_covers(employee_id, work_date, start_time, end_time) AS ex
        FROM public.schedule_assignments WHERE week_id = _week_id) x
  WHERE a.id = x.id AND a.extra IS DISTINCT FROM x.ex
$$;

-- ───────────── shift list ─────────────
CREATE FUNCTION public.brewsip_shift_types(_store uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT CASE WHEN private.is_active_user() AND (private.is_owner() OR private.has_store_access(_store)) THEN
    coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'name',t.name,'start',to_char(t.start_time,'HH24:MI'),
      'end',to_char(t.end_time,'HH24:MI'),'sort',t.sort_order,'active',t.is_active) ORDER BY t.is_active DESC, t.sort_order, t.start_time, t.name)
      FROM public.shift_types t WHERE t.store_id=_store), '[]'::jsonb) END
$$;
-- _id NULL = new shift. Retire with _active=false (history and old schedules keep it).
CREATE FUNCTION public.brewsip_shift_type_save(_id uuid, _store uuid, _name text, _start time, _end time, _sort int, _active boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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

-- ───────────── week view ─────────────
-- Everything the "Lịch làm" page needs for one store and week. Quản lý trở lên get everyone's
-- registrations and the draft; others get their own registrations and the schedule only once
-- it is published.
CREATE FUNCTION public.brewsip_schedule_week(_store uuid, _week date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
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
    'registration_open', now() <= private.v1_reg_deadline(_week),
    'can_manage', adm,
    'my_employee_id', me,
    'status', coalesce(w.status, 'draft'),
    'published_at', w.published_at,
    'updated_at', w.updated_at,
    'shift_types', public.brewsip_shift_types(_store),
    'employees', CASE WHEN adm THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name,'code',e.employee_code,
        'position',e.position) ORDER BY e.full_name) FROM public.employees e WHERE e.store_id=_store AND e.status='active'), '[]'::jsonb)
      WHEN show THEN coalesce((SELECT jsonb_agg(DISTINCT jsonb_build_object('id',e.id,'name',e.full_name,'code',e.employee_code,'position',e.position))
        FROM public.schedule_assignments a JOIN public.employees e ON e.id=a.employee_id WHERE a.week_id=w.id), '[]'::jsonb)
      ELSE '[]'::jsonb END,
    'registrations', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id',r.employee_id,'date',r.work_date,'shift_type_id',r.shift_type_id))
        FROM public.shift_registrations r WHERE r.store_id=_store AND r.work_date BETWEEN _week AND _week+6
          AND (adm OR r.employee_id = me)), '[]'::jsonb),
    'assignments', CASE WHEN show THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'employee_id',a.employee_id,'date',a.work_date,
        'shift_type_id',a.shift_type_id,'shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI'),
        'extra',a.extra,'seen',a.seen_at IS NOT NULL))
        FROM public.schedule_assignments a WHERE a.week_id=w.id), '[]'::jsonb) ELSE '[]'::jsonb END
  );
END $$;

-- ───────────── registration ─────────────
-- Replaces one person's registrations for that week with _items = [{date, shift_type_id}].
-- Staff: own record only, until the Friday 23:59 deadline. Quản lý trở lên: anyone, any time.
CREATE FUNCTION public.brewsip_registration_save(_store uuid, _week date, _employee uuid, _items jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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
    IF now() > private.v1_reg_deadline(_week) THEN
      RAISE EXCEPTION 'Đã hết hạn đăng ký ca tuần này (23:59 thứ Sáu). Nhờ Quản lý sửa giúp.';
    END IF;
    IF _week > (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date + 35 THEN
      RAISE EXCEPTION 'Chỉ đăng ký được tối đa 5 tuần tới';
    END IF;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=emp AND e.store_id=_store AND e.status='active') THEN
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

-- ───────────── schedule ─────────────
-- Replaces the week's schedule with _items = [{employee_id, date, shift_type_id}] (Quản lý trở
-- lên). Unchanged rows are kept as they are, so the history shows only real changes. Works on a
-- draft or a published week; a published week stays published and staff see the change.
CREATE FUNCTION public.brewsip_schedule_save(_store uuid, _week date, _items jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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
       WHERE e.id=n.employee_id AND e.store_id=_store AND e.status='active')) THEN
    RAISE EXCEPTION 'Có người không thuộc cửa hàng này hoặc đã nghỉ việc';
  END IF;
  -- A retired shift may stay where it already was, but cannot be newly used.
  IF EXISTS (SELECT 1 FROM _sch_new n LEFT JOIN public.shift_types t ON t.id=n.shift_type_id AND t.store_id=_store
       WHERE t.id IS NULL OR (NOT t.is_active AND NOT EXISTS (SELECT 1 FROM public.schedule_assignments a
         WHERE a.week_id=wid AND a.employee_id=n.employee_id AND a.work_date=n.work_date AND a.shift_type_id=n.shift_type_id))) THEN
    RAISE EXCEPTION 'Có ca không còn dùng ở cửa hàng này';
  END IF;

  DELETE FROM public.schedule_assignments a WHERE a.week_id=wid
    AND NOT EXISTS (SELECT 1 FROM _sch_new n WHERE n.employee_id=a.employee_id AND n.work_date=a.work_date AND n.shift_type_id=a.shift_type_id);
  INSERT INTO public.schedule_assignments(week_id, store_id, employee_id, work_date, shift_type_id, shift_name, start_time, end_time, assigned_by)
  SELECT DISTINCT wid, _store, n.employee_id, n.work_date, t.id, t.name, t.start_time, t.end_time, auth.uid()
  FROM _sch_new n JOIN public.shift_types t ON t.id=n.shift_type_id
  ON CONFLICT (employee_id, work_date, shift_type_id) DO NOTHING;

  -- Same person, same day, overlapping times (any store) → refuse the whole save.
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
  PERFORM private.v1_mark_extra(wid);
END $$;

CREATE FUNCTION public.brewsip_schedule_publish(_store uuid, _week date, _publish boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_check_week(_week);
  IF NOT private.v1_sched_admin(_store) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được công bố lịch' USING ERRCODE='42501';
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

-- The caller's own published shifts in a date range (all their stores), for the home page.
CREATE FUNCTION public.brewsip_my_shifts(_from date, _to date) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',a.id,'date',a.work_date,'store_id',a.store_id,'store_name',s.store_name,
    'shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI'),
    'extra',a.extra,'seen',a.seen_at IS NOT NULL)
    ORDER BY a.work_date, a.start_time), '[]'::jsonb)
  FROM public.schedule_assignments a
  JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
  JOIN public.employees e ON e.id=a.employee_id AND e.user_id=auth.uid()
  JOIN public.stores s ON s.id=a.store_id
  WHERE private.is_active_user() AND a.work_date BETWEEN _from AND least(_to, _from + 62)
$$;

-- The person confirms they saw shifts they were assigned outside their registration.
CREATE FUNCTION public.brewsip_shift_seen(_ids uuid[]) RETURNS int
LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
  WITH u AS (
    UPDATE public.schedule_assignments a SET seen_at = now()
    FROM public.employees e, public.schedule_weeks w
    WHERE a.id = ANY(_ids) AND a.extra AND a.seen_at IS NULL AND e.id = a.employee_id AND e.user_id = auth.uid()
      AND w.id = a.week_id AND w.status = 'published' AND private.is_active_user()
    RETURNING 1)
  SELECT count(*)::int FROM u
$$;

CREATE FUNCTION public.brewsip_schedule_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 16 $$;

REVOKE ALL ON FUNCTION private.v1_sched_admin(uuid), private.v1_my_employee(uuid), private.v1_reg_deadline(date),
  private.v1_check_week(date), private.v1_reg_covers(uuid,date,time,time), private.v1_mark_extra(uuid) FROM PUBLIC, anon, authenticated, service_role;
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['brewsip_shift_types(uuid)','brewsip_shift_type_save(uuid,uuid,text,time,time,int,boolean)',
    'brewsip_schedule_week(uuid,date)','brewsip_registration_save(uuid,date,uuid,jsonb)','brewsip_schedule_save(uuid,date,jsonb)',
    'brewsip_schedule_publish(uuid,date,boolean)','brewsip_my_shifts(date,date)','brewsip_shift_seen(uuid[])','brewsip_schedule_contract()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, service_role', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $$;
COMMIT;
