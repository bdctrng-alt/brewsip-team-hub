-- 61: Checklist theo ca hoàn chỉnh (Owner 2026-12-24). One row per task and day (checklist_tasks) on top of the existing
-- templates and runs: the row keeps its id while it moves sáng → chiều → tối → next day.
--  * Templates get "slot" (Ca sáng / Ca chiều / Ca tối); tasks get guide, category, priority, transferable, assignee, food.
--  * private.v1_cl_sync(store) opens today's checklists and moves unfinished tasks. It runs whenever anybody opens or uses
--    the checklist, and dates every move at the end of the shift, so no background job is needed.
--  * KPI: a task that was not done no longer lowers anybody's score by itself. It waits for a manager: khách quan (shown as "Không tính lỗi") = not
--    counted, chủ quan ("Tính lỗi") = not done. Done early by another shift = not counted for the shift it belonged to.
--  * Điểm chủ động (initiative_points) are given by Quản lý and above only, never by a tick. Nhân viên and Trưởng ca are not
--    told about them anywhere (Owner 2026-12-24). They are kept apart and never enter KPI or bonus.
-- New tables have no client grants: the app only reaches them through the functions below.
-- Days before this runs keep the old rules (they have no checklist_tasks rows). Rollback: 61-…rollback.draft.sql
BEGIN;
DO $do$ DECLARE r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_guard_content()','dcd17b625a630c8db779e1ec9fe541fa'),
    ('private.v1_asset_access(text,text,boolean)','5d47806ea434fc65cbe48b9587a3e324'),
    ('public.brewsip_operational_progress(uuid)','de92b3763b5cc8da88d54e23db63b68f'),
    ('private.v1_bonus_compute(uuid,text)','8da5193f2c87d203b46e2c6d277a69cd'),
    ('private.v1_kpi_people(uuid,text,uuid)','6dd002cf0a6f57c04d21f08d26c9b8ba'),
    ('public.brewsip_performance(uuid,uuid,date,date,integer)','b0113d663f7c33ae6251aac8242acd38'),
    ('public.brewsip_store_overview(text)','21cae7b9dc355de03e2d9e50ccd43b34'),
    ('public.brewsip_task_result_save(uuid,uuid,uuid,text,text)','8cd361bf4c8fc645be5dcc2588191f53'),
    ('public.brewsip_attendance_scan(text)','e350f81728ef815800029e941f3936ba'),
    ('public.brewsip_attendance_punch(text,text,text)','90d05c501355c140d4d0f45943282e58'),
    ('public.brewsip_approval_inbox()','77fa03b621c2775102b2f63f73fe7822')) v(f, h) LOOP
    IF md5(regexp_replace(pg_get_functiondef(r.f::regprocedure), '\s+', '', 'g')) <> r.h THEN RAISE EXCEPTION '61: % is not the expected version', r.f; END IF;
  END LOOP;
END $do$;

-- ---------------------------------------------------------------- tables
ALTER TABLE public.checklist_templates ADD COLUMN slot text CHECK (slot IN ('morning','afternoon','evening'));

CREATE TABLE public.checklist_tasks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  run_id uuid NOT NULL REFERENCES public.checklist_shift_runs(id) ON DELETE RESTRICT,
  template_id uuid NOT NULL REFERENCES public.checklist_templates(id) ON DELETE RESTRICT,
  item_id uuid NOT NULL,
  sort_order integer NOT NULL,
  label text NOT NULL,
  guide text NOT NULL DEFAULT '',
  category text NOT NULL DEFAULT '',
  priority text NOT NULL DEFAULT 'normal' CHECK (priority IN ('low','normal','high')),
  weight integer NOT NULL DEFAULT 2 CHECK (weight BETWEEN 1 AND 3),
  required boolean NOT NULL,
  evidence_required boolean NOT NULL,
  transferable boolean NOT NULL,
  food boolean NOT NULL DEFAULT false,
  standard text NOT NULL DEFAULT '',
  shelf_hours numeric(6,1) CHECK (shelf_hours > 0),
  origin_date date NOT NULL,
  origin_slot text NOT NULL CHECK (origin_slot IN ('morning','afternoon','evening')),
  due_at timestamptz NOT NULL,
  holder_date date NOT NULL,
  holder_slot text NOT NULL CHECK (holder_slot IN ('morning','afternoon','evening')),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','in_progress','completed','completed_early','blocked','transferred','cancelled')),
  carry_count integer NOT NULL DEFAULT 0,
  stopped_at timestamptz,
  -- Who the receiving shift gave a handed-over task to. The person it belonged to stays in checklist_task_results, which KPI reads.
  helper_id uuid REFERENCES public.employees(id) ON DELETE RESTRICT,
  first_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  started_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  started_at timestamptz,
  block_reason text CHECK (block_reason IN ('busy','understaffed','no_stock','equipment','priority','untrained','other')),
  block_note text NOT NULL DEFAULT '',
  block_paths text[] NOT NULL DEFAULT '{}',
  blocked_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  blocked_at timestamptz,
  done_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  done_at timestamptz,
  done_date date,
  done_slot text CHECK (done_slot IN ('morning','afternoon','evening')),
  done_note text NOT NULL DEFAULT '',
  evidence_paths text[] NOT NULL DEFAULT '{}',
  expires_at timestamptz,
  review_status text NOT NULL DEFAULT 'none' CHECK (review_status IN ('none','pending','objective','subjective','done')),
  reviewed_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  reviewed_at timestamptz,
  review_note text NOT NULL DEFAULT '',
  -- Something changed after the conclusion (a new staff reason, an undone tick): the conclusion stands, the manager looks again.
  review_again boolean NOT NULL DEFAULT false,
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (run_id, item_id),
  CHECK ((status IN ('completed','completed_early')) = (done_at IS NOT NULL)),
  CHECK (status <> 'blocked' OR block_reason IS NOT NULL),
  CONSTRAINT checklist_tasks_other_note CHECK (block_reason IS DISTINCT FROM 'other' OR btrim(block_note) <> '')
);
CREATE INDEX checklist_tasks_day ON public.checklist_tasks(store_id, origin_date);
CREATE INDEX checklist_tasks_open ON public.checklist_tasks(store_id, holder_date) WHERE stopped_at IS NULL AND status IN ('pending','in_progress','blocked','transferred');
CREATE INDEX checklist_tasks_review ON public.checklist_tasks(store_id) WHERE review_status = 'pending' OR review_again;
CREATE INDEX checklist_tasks_template ON public.checklist_tasks(template_id, origin_date);
CREATE TRIGGER v1_updated BEFORE UPDATE ON public.checklist_tasks FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- One row each time a shift ends with the task unfinished. to_slot NULL = it stops there (may not be handed over).
CREATE TABLE public.checklist_task_transfers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  task_id uuid NOT NULL REFERENCES public.checklist_tasks(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  seq integer NOT NULL,
  from_date date NOT NULL,
  from_slot text NOT NULL,
  to_date date,
  to_slot text,
  reason text CHECK (reason IN ('busy','understaffed','no_stock','equipment','priority','untrained','other')),
  note text NOT NULL DEFAULT '',
  evidence_paths text[] NOT NULL DEFAULT '{}',
  reported_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  reported_at timestamptz,
  reason_by_manager boolean NOT NULL DEFAULT false,
  started_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  assigned_to uuid REFERENCES public.employees(id) ON DELETE RESTRICT,
  transferred_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (task_id, seq),
  CONSTRAINT checklist_task_transfers_other_note CHECK (reason IS DISTINCT FROM 'other' OR btrim(note) <> '')
);
CREATE INDEX checklist_task_transfers_store ON public.checklist_task_transfers(store_id, from_date);

CREATE TABLE public.checklist_task_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  task_id uuid NOT NULL REFERENCES public.checklist_tasks(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  actor_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  action text NOT NULL,
  detail jsonb NOT NULL DEFAULT '{}',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX checklist_task_events_task ON public.checklist_task_events(task_id, created_at);
CREATE TRIGGER v1_immutable BEFORE UPDATE OR DELETE ON public.checklist_task_events FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();

CREATE TABLE public.initiative_points (
  id uuid PRIMARY KEY,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  work_date date NOT NULL,
  slot text NOT NULL CHECK (slot IN ('morning','afternoon','evening')),
  category text NOT NULL CHECK (category IN ('early_work','extra_cleaning','prepare_stock','help_colleague','solve_problem','improvement')),
  content text NOT NULL CHECK (length(btrim(content)) BETWEEN 1 AND 1000),
  points integer CHECK (points BETWEEN 1 AND 10),
  evidence_paths text[] NOT NULL DEFAULT '{}',
  task_id uuid REFERENCES public.checklist_tasks(id) ON DELETE RESTRICT,
  -- skipped = a manager looked at the task and gives nothing; revoked = points given, then taken back.
  status text NOT NULL CHECK (status IN ('approved','skipped','revoked')),
  note text NOT NULL DEFAULT '',
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  revoked_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  revoked_at timestamptz,
  CHECK ((status = 'skipped') = (points IS NULL)),
  CHECK (status <> 'skipped' OR task_id IS NOT NULL),
  CHECK ((status = 'revoked') = (revoked_at IS NOT NULL))
);
CREATE UNIQUE INDEX initiative_points_task ON public.initiative_points(task_id) WHERE status = 'approved';
CREATE INDEX initiative_points_store ON public.initiative_points(store_id, work_date);
CREATE INDEX initiative_points_person ON public.initiative_points(employee_id, work_date);
CREATE TRIGGER v1_updated BEFORE UPDATE ON public.initiative_points FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER v1_audit AFTER INSERT OR UPDATE OR DELETE ON public.initiative_points FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

ALTER TABLE public.checklist_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_task_transfers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_task_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.initiative_points ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.checklist_tasks, public.checklist_task_transfers, public.checklist_task_events, public.initiative_points FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------- shifts of the day
CREATE FUNCTION private.v1_cl_slot_of(_slot text, _kind text, _name text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT coalesce(_slot, CASE
    WHEN normalize(coalesce(_name,'')) ~* 's[áÁ]ng' THEN 'morning'
    WHEN normalize(coalesce(_name,'')) ~* 'chi[ềỀ]u' THEN 'afternoon'
    WHEN normalize(coalesce(_name,'')) ~* 't[ốỐ]i' THEN 'evening'
    WHEN _kind = 'handover' THEN 'afternoon' WHEN _kind = 'closing' THEN 'evening' ELSE 'morning' END) $$;
CREATE FUNCTION private.v1_cl_idx(_slot text) RETURNS integer
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$ SELECT CASE _slot WHEN 'morning' THEN 1 WHEN 'afternoon' THEN 2 ELSE 3 END $$;
CREATE FUNCTION private.v1_cl_ord(_date date, _slot text) RETURNS integer
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$ SELECT (_date - date '2020-01-01') * 3 + private.v1_cl_idx(_slot) $$;
-- How many days an unfinished task keeps moving. After that it stays where it is, still to be done, until somebody does it
-- or a manager cancels it: it never drops off the list.
CREATE FUNCTION private.v1_cl_max_days() RETURNS integer
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$ SELECT 3 $$;
-- Start of sáng, chiều, tối and the end of tối, from the store's own Khung ca ("Ca Sáng…", "Ca Chiều…", "Ca Tối…").
CREATE FUNCTION private.v1_cl_hours(_store uuid) RETURNS time[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT CASE WHEN m < a AND a < e AND e < z THEN ARRAY[m, a, e, z] ELSE ARRAY['07:00','12:00','18:00','23:00']::time[] END FROM (
    SELECT min(start_time) FILTER (WHERE n ~* '^ca s[áÁ]ng') m, min(start_time) FILTER (WHERE n ~* '^ca chi[ềỀ]u') a,
      min(start_time) FILTER (WHERE n ~* '^ca t[ốỐ]i') e, max(end_time) FILTER (WHERE n ~* '^ca t[ốỐ]i') z
    FROM (SELECT normalize(btrim(name)) n, start_time, end_time FROM public.shift_types WHERE store_id = _store AND is_active) s) x $$;
CREATE FUNCTION private.v1_cl_start(_h time[], _date date, _slot text) RETURNS timestamptz
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$ SELECT private.v1_vn_ts(_date, _h[private.v1_cl_idx(_slot)]) $$;
CREATE FUNCTION private.v1_cl_end(_h time[], _date date, _slot text) RETURNS timestamptz
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$ SELECT private.v1_vn_ts(_date, _h[private.v1_cl_idx(_slot) + 1]) $$;
CREATE FUNCTION private.v1_cl_now_slot(_h time[]) RETURNS text
LANGUAGE sql STABLE SET search_path = '' AS $$
  SELECT CASE WHEN n < _h[2] THEN 'morning' WHEN n < _h[3] THEN 'afternoon' ELSE 'evening' END FROM (SELECT private.v1_now_vn()::time n) x $$;
-- The shifts a person is on the published schedule for that day (Full sáng counts as sáng and chiều).
CREATE FUNCTION private.v1_cl_person_slots(_store uuid, _user uuid, _date date) RETURNS text[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce(array_agg(s.slot ORDER BY s.i), '{}') FROM (VALUES ('morning',1),('afternoon',2),('evening',3)) s(slot, i)
  WHERE EXISTS (SELECT 1 FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published'
    JOIN public.employees e ON e.id = a.employee_id AND e.user_id = _user, private.v1_cl_hours(_store) h
    WHERE a.store_id = _store AND a.work_date = _date AND a.leave_reason IS NULL
      AND least(a.end_time, h[s.i + 1]) - greatest(a.start_time, h[s.i]) >= interval '30 minutes') $$;
-- Until when somebody works on without a break from that shift: 14:30 for ca sáng of a Full sáng person. Null = not on the schedule for it.
CREATE FUNCTION private.v1_cl_stays(_store uuid, _user uuid, _date date, _slot text) RETURNS timestamptz
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE h time[] := private.v1_cl_hours(_store); i integer := private.v1_cl_idx(_slot); t time; n time;
BEGIN
  SELECT max(a.end_time) INTO t FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published'
    JOIN public.employees e ON e.id = a.employee_id AND e.user_id = _user
    WHERE a.store_id = _store AND a.work_date = _date AND a.leave_reason IS NULL AND least(a.end_time, h[i + 1]) - greatest(a.start_time, h[i]) >= interval '30 minutes';
  WHILE t IS NOT NULL LOOP
    SELECT max(a.end_time) INTO n FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published'
      JOIN public.employees e ON e.id = a.employee_id AND e.user_id = _user
      WHERE a.store_id = _store AND a.work_date = _date AND a.leave_reason IS NULL AND a.end_time > t AND a.start_time - t <= interval '15 minutes';
    EXIT WHEN n IS NULL;
    t := n;
  END LOOP;
  -- Not on the schedule that day but punched in since that shift: at work until Ra ca. After 10 hours it is a forgotten Ra ca.
  IF t IS NULL AND EXISTS (SELECT 1 FROM public.attendance_records r JOIN public.employees e ON e.id = r.employee_id AND e.user_id = _user
      WHERE r.store_id = _store AND r.work_date = _date AND r.assignment_id IS NULL AND r.check_out_at IS NULL AND r.check_in_at > now() - interval '10 hours'
        AND least(now(), private.v1_cl_end(h, _date, _slot)) - greatest(r.check_in_at, private.v1_cl_start(h, _date, _slot)) >= interval '30 minutes')
    AND cardinality(private.v1_cl_person_slots(_store, _user, _date)) = 0 THEN RETURN now() + interval '1 minute'; END IF;
  RETURN private.v1_vn_ts(_date, t);
END $$;

-- Somebody of that shift (or only _only) is still at work past its end, inside their own hours, such as a Full sáng person.
CREATE FUNCTION private.v1_cl_crew_in(_store uuid, _date date, _slot text, _except uuid, _only uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.attendance_records r JOIN public.employees e ON e.id = r.employee_id
    WHERE r.store_id = _store AND r.work_date = _date AND r.check_in_at IS NOT NULL AND r.check_out_at IS NULL
      AND r.employee_id IS DISTINCT FROM _except AND (_only IS NULL OR r.employee_id = _only)
      AND private.v1_role_rank(private.v1_user_role_at(e.user_id, _store)) BETWEEN 10 AND 20 AND private.v1_cl_stays(_store, e.user_id, _date, _slot) > now()) $$;

-- ---------------------------------------------------------------- template rules
CREATE FUNCTION private.v1_cl_template_guard() RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(NEW.items) x WHERE
       (x ? 'guide' AND (jsonb_typeof(x->'guide') <> 'string' OR length(x->>'guide') > 2000))
    OR (x ? 'category' AND (jsonb_typeof(x->'category') <> 'string' OR length(x->>'category') > 60))
    OR (x ? 'priority' AND coalesce(x->>'priority','') NOT IN ('low','normal','high'))
    OR (x ? 'weight' AND coalesce(x->>'weight','') NOT IN ('1','2','3'))
    OR (x ? 'transferable' AND jsonb_typeof(x->'transferable') <> 'boolean')
    OR (x ? 'food' AND jsonb_typeof(x->'food') <> 'boolean')
    OR (x ? 'standard' AND (jsonb_typeof(x->'standard') <> 'string' OR length(x->>'standard') > 1000))
    OR (x ? 'assignee' AND coalesce(x->>'assignee','') !~* '^[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$')
    OR (x ? 'shelf_hours' AND (jsonb_typeof(x->'shelf_hours') <> 'number' OR (x->>'shelf_hours')::numeric NOT BETWEEN 0.5 AND 2000))) THEN
    RAISE EXCEPTION 'Thông tin việc trong mẫu checklist không hợp lệ';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER v1_task_fields BEFORE INSERT OR UPDATE ON public.checklist_templates FOR EACH ROW EXECUTE FUNCTION private.v1_cl_template_guard();

-- ---------------------------------------------------------------- tasks of a run
CREATE FUNCTION private.v1_cl_make_tasks() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE h time[] := private.v1_cl_hours(NEW.store_id); s text; m text[]; x jsonb; i int; due timestamptz; e uuid;
BEGIN
  -- Old days, and a second list of the same template on one day, stay as they were before 61.
  IF NEW.run_date < private.v1_now_vn()::date - private.v1_cl_max_days()
     OR EXISTS (SELECT 1 FROM public.checklist_tasks t WHERE t.template_id = NEW.template_id AND t.origin_date = NEW.run_date) THEN RETURN NEW; END IF;
  s := private.v1_cl_slot_of(NEW.template_snapshot->>'slot', NEW.kind, NEW.template_snapshot->>'name');
  FOR x, i IN SELECT v, o FROM jsonb_array_elements(NEW.template_snapshot->'items') WITH ORDINALITY z(v, o) LOOP
    m := regexp_match(coalesce(x->>'time',''), '^\s*(\d{1,2})\s*[h:]\s*(\d{2})?\s*$');
    due := private.v1_cl_end(h, NEW.run_date, s);
    IF m IS NOT NULL AND m[1]::int < 24 AND coalesce(m[2],'0')::int < 60 THEN
      due := private.v1_vn_ts(NEW.run_date, make_time(m[1]::int, coalesce(m[2],'0')::int, 0));
      IF due < private.v1_cl_start(h, NEW.run_date, s) OR due > private.v1_cl_end(h, NEW.run_date, s) THEN due := private.v1_cl_end(h, NEW.run_date, s); END IF;
    END IF;
    INSERT INTO public.checklist_tasks(store_id, run_id, template_id, item_id, sort_order, label, guide, category, priority, weight, required,
      evidence_required, transferable, food, standard, shelf_hours, origin_date, origin_slot, due_at, holder_date, holder_slot, created_by)
    VALUES (NEW.store_id, NEW.id, NEW.template_id, (x->>'id')::uuid, i, btrim(x->>'label'), coalesce(x->>'guide',''), coalesce(btrim(x->>'category'),''),
      coalesce(x->>'priority','normal'), least(3, greatest(1, coalesce((x->>'weight')::int, 2))), (x->>'required')::boolean, (x->>'evidence_required')::boolean,
      coalesce((x->>'transferable')::boolean, true), coalesce((x->>'food')::boolean, false), coalesce(x->>'standard',''), (x->>'shelf_hours')::numeric,
      NEW.run_date, s, due, NEW.run_date, s, NEW.created_by);
    e := (x->>'assignee')::uuid;
    IF e IS NOT NULL AND private.v1_works_at(e, NEW.store_id) THEN
      INSERT INTO public.checklist_task_results(run_id, store_id, item_id, assigned_to) VALUES (NEW.id, NEW.store_id, (x->>'id')::uuid, e) ON CONFLICT DO NOTHING;
    END IF;
  END LOOP;
  RETURN NEW;
END $$;
CREATE TRIGGER v1_make_tasks AFTER INSERT ON public.checklist_shift_runs FOR EACH ROW EXECUTE FUNCTION private.v1_cl_make_tasks();

CREATE FUNCTION private.v1_cl_open(_status text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$ SELECT _status IN ('pending','in_progress','blocked','transferred') $$;
-- Still to be done after its own shift. A task that may not change shift (chốt két) counts until a manager has decided.
CREATE FUNCTION private.v1_cl_stuck(k public.checklist_tasks) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$ SELECT private.v1_cl_open(k.status) AND k.carry_count > 0 AND (k.transferable OR k.review_status = 'pending') $$;

-- One hand-over: the shift that has the task now leaves it to the next one, or it stops there.
CREATE FUNCTION private.v1_cl_step(k public.checklist_tasks, _at timestamptz) RETURNS public.checklist_tasks LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE nd date := k.holder_date + CASE WHEN k.holder_slot = 'evening' THEN 1 ELSE 0 END;
  ns text := CASE k.holder_slot WHEN 'morning' THEN 'afternoon' WHEN 'afternoon' THEN 'evening' ELSE 'morning' END;
  stop boolean := NOT k.transferable OR nd > k.origin_date + private.v1_cl_max_days();
BEGIN
  INSERT INTO public.checklist_task_transfers(task_id, store_id, seq, from_date, from_slot, to_date, to_slot, reason, note, evidence_paths,
    reported_by, reported_at, started_by, assigned_to, transferred_at)
  VALUES (k.id, k.store_id, k.carry_count + 1, k.holder_date, k.holder_slot, CASE WHEN NOT stop THEN nd END, CASE WHEN NOT stop THEN ns END,
    k.block_reason, k.block_note, k.block_paths, k.blocked_by, k.blocked_at, k.started_by,
    CASE WHEN k.carry_count = 0 THEN (SELECT q.assigned_to FROM public.checklist_task_results q WHERE q.run_id = k.run_id AND q.item_id = k.item_id) END, _at);
  -- Only the shift the task belonged to is asked why; taking a task over never brings the fault along.
  UPDATE public.checklist_tasks SET carry_count = carry_count + 1, helper_id = NULL,
    review_status = CASE WHEN carry_count = 0 AND review_status = 'none' THEN 'pending' ELSE review_status END WHERE id = k.id RETURNING * INTO k;
  IF stop THEN UPDATE public.checklist_tasks SET stopped_at = _at WHERE id = k.id RETURNING * INTO k;
  ELSE
    UPDATE public.checklist_tasks SET holder_date = nd, holder_slot = ns, status = 'transferred', block_reason = NULL, block_note = '', block_paths = '{}',
      blocked_by = NULL, blocked_at = NULL, started_by = NULL, started_at = NULL WHERE id = k.id RETURNING * INTO k;
  END IF;
  RETURN k;
END $$;

-- Opens the day's lists, then hands over what each ended shift left unfinished.
CREATE FUNCTION private.v1_cl_sync(_store uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE today date := private.v1_now_vn()::date; h time[] := private.v1_cl_hours(_store); d date; t record; r record; k public.checklist_tasks; s text; nm text;
BEGIN
  IF auth.uid() IS NULL OR NOT private.v1_store_active(_store) THEN RETURN; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('brewsip-checklist:' || _store, 0));
  -- A template changed or switched off today: lists nobody has touched yet are opened again from the new version.
  FOR r IN SELECT n.id FROM public.checklist_shift_runs n JOIN public.checklist_templates tp ON tp.id = n.template_id
    WHERE n.store_id = _store AND n.run_date = today AND n.status = 'open' AND NOT n.busy AND n.note IS NULL
      AND (NOT tp.is_active OR (n.template_snapshot->>'version')::int <> tp.version)
      AND EXISTS (SELECT 1 FROM public.checklist_tasks c WHERE c.run_id = n.id)
      AND NOT EXISTS (SELECT 1 FROM public.checklist_tasks c WHERE c.run_id = n.id AND (c.status <> 'pending' OR c.stopped_at IS NOT NULL OR c.review_status <> 'none'
            OR EXISTS (SELECT 1 FROM public.checklist_task_events v WHERE v.task_id = c.id)
            OR now() >= private.v1_cl_end(h, c.origin_date, c.origin_slot)))
      AND NOT EXISTS (SELECT 1 FROM public.checklist_item_responses q WHERE q.run_id = n.id)
      AND NOT EXISTS (SELECT 1 FROM public.shift_run_details q WHERE q.run_id = n.id)
      AND NOT EXISTS (SELECT 1 FROM public.checklist_task_results q WHERE q.run_id = n.id AND (q.result IS NOT NULL OR q.verified_by IS NOT NULL)) LOOP
    DELETE FROM public.checklist_task_results WHERE run_id = r.id;
    DELETE FROM public.checklist_tasks WHERE run_id = r.id;
    DELETE FROM public.checklist_shift_runs WHERE id = r.id;
  END LOOP;
  -- Today, plus the last days nobody opened the app although people worked.
  FOR d IN SELECT today - g FROM generate_series(private.v1_cl_max_days() - 1, 0, -1) g LOOP
    CONTINUE WHEN d < today AND NOT (EXISTS (SELECT 1 FROM public.checklist_tasks c WHERE c.store_id = _store AND c.origin_date < d)
      AND EXISTS (SELECT 1 FROM public.attendance_records a WHERE a.store_id = _store AND a.work_date = d AND a.check_in_at IS NOT NULL));
    FOR t IN SELECT tp.* FROM public.checklist_templates tp WHERE tp.store_id = _store AND tp.is_active
        AND NOT EXISTS (SELECT 1 FROM public.checklist_shift_runs n WHERE n.template_id = tp.id AND n.run_date = d)
        AND EXISTS (SELECT 1 FROM jsonb_array_elements(tp.items) x WHERE NOT (x ? 'weekdays') OR jsonb_array_length(x->'weekdays') = 0
              OR (x->'weekdays') @> to_jsonb(extract(isodow FROM d)::int)) ORDER BY tp.created_at LOOP
      s := private.v1_cl_slot_of(t.slot, t.kind, t.name);
      CONTINUE WHEN private.v1_cl_end(h, d, s) <= t.updated_at; -- set up after that shift was over
      nm := left(btrim(t.name), 70);
      -- The shift bonus reads "tối" in the name to use the evening target.
      IF s = 'evening' AND normalize(nm) !~* 't[ốỐ]i' THEN nm := nm || ' · Ca tối'; END IF;
      INSERT INTO public.checklist_shift_runs(store_id, template_id, run_date, shift, kind, template_snapshot, created_by)
        VALUES (_store, t.id, d, nm, t.kind, '{}', auth.uid()) ON CONFLICT (store_id, run_date, shift, kind) DO NOTHING;
    END LOOP;
  END LOOP;
  FOR k IN SELECT * FROM public.checklist_tasks c WHERE c.store_id = _store AND c.stopped_at IS NULL AND private.v1_cl_open(c.status)
      AND c.holder_date <= today AND private.v1_cl_end(h, c.holder_date, c.holder_slot) <= now() ORDER BY c.id FOR UPDATE LOOP
    WHILE k.stopped_at IS NULL AND private.v1_cl_end(h, k.holder_date, k.holder_slot) <= now() LOOP
      k := private.v1_cl_step(k, private.v1_cl_end(h, k.holder_date, k.holder_slot));
    END LOOP;
  END LOOP;
END $$;

-- ---------------------------------------------------------------- KPI
-- What a manager decided about an unfinished task always wins over a mark given in "Chấm điểm ca", so KPI and the report agree.
-- done / missed / exempt count as before; pending = waits for a manager, open = its shift is not over yet.
CREATE FUNCTION private.v1_cl_result(k public.checklist_tasks) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE k.review_status WHEN 'objective' THEN 'exempt' WHEN 'subjective' THEN 'missed' WHEN 'done' THEN 'done' WHEN 'pending' THEN 'pending' ELSE
    CASE k.status WHEN 'completed' THEN 'done' WHEN 'completed_early' THEN 'exempt' WHEN 'cancelled' THEN 'exempt' ELSE 'open' END END $$;
CREATE FUNCTION private.v1_cl_run_done(_run uuid, _status text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT _status = 'completed' OR (EXISTS (SELECT 1 FROM public.checklist_tasks c WHERE c.run_id = _run)
    AND NOT EXISTS (SELECT 1 FROM public.checklist_tasks c WHERE c.run_id = _run AND private.v1_cl_open(c.status))) $$;

-- Finished by Nhân viên or Trưởng ca for a shift that was not theirs, and no manager has looked at it yet.
-- Own duty never counts: done in its own shift, assigned to that person, or a shift that person was rostered for.
CREATE FUNCTION private.v1_cl_helped(_store uuid, _from date, _to date) RETURNS TABLE(task_id uuid, employee_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT c.id, e.id FROM public.checklist_tasks c JOIN public.employees e ON e.user_id = c.done_by AND private.v1_works_at(e.id, _store)
  WHERE c.store_id = _store AND c.done_date BETWEEN _from AND _to AND c.status IN ('completed','completed_early')
    AND NOT (c.done_date = c.origin_date AND c.done_slot = c.origin_slot)
    AND private.v1_role_rank(private.v1_user_role_at(e.user_id, _store)) BETWEEN 10 AND 20
    AND NOT EXISTS (SELECT 1 FROM public.checklist_task_results q WHERE q.run_id = c.run_id AND q.item_id = c.item_id AND q.assigned_to = e.id)
    AND NOT c.origin_slot = ANY(private.v1_cl_person_slots(_store, c.done_by, c.origin_date))
    AND NOT EXISTS (SELECT 1 FROM public.initiative_points p WHERE p.task_id = c.id AND p.status IN ('approved','skipped')) $$;

-- ---------------------------------------------------------------- Ra ca (Owner 2026-12-24)
-- Whoever leaves is asked why for the unfinished work they answer for; the last one of a shift hands the rest over at once.
-- Shifts of that day the person really worked in (more than 30 minutes), within their schedule when they have one.
CREATE FUNCTION private.v1_cl_worked(o public.attendance_records) RETURNS text[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce(array_agg(z.slot ORDER BY z.i), '{}') FROM private.v1_cl_hours(o.store_id) h, private.v1_cl_person_slots(o.store_id, auth.uid(), o.work_date) mine,
    (VALUES ('morning',1),('afternoon',2),('evening',3)) z(slot, i)
  WHERE (cardinality(mine) = 0 OR z.slot = ANY(mine))
    AND (SELECT sum(greatest(interval '0', least(coalesce(a.check_out_at, now()), private.v1_cl_end(h, o.work_date, z.slot)) - greatest(a.check_in_at, private.v1_cl_start(h, o.work_date, z.slot))))
      FROM public.attendance_records a WHERE a.employee_id = o.employee_id AND a.store_id = o.store_id AND a.work_date = o.work_date AND a.check_in_at IS NOT NULL) > interval '30 minutes' $$;
-- Nobody below Quản lý is left for the rest of that shift: none punched in, none still to come.
CREATE FUNCTION private.v1_cl_last(_store uuid, _me uuid, _date date, _slot text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  WITH crew AS (SELECT e.id FROM public.employees e WHERE private.v1_role_rank(private.v1_user_role_at(e.user_id, _store)) BETWEEN 10 AND 20),
  plan AS (SELECT a.id, a.employee_id, private.v1_vn_ts(a.work_date, a.start_time) AS b, private.v1_vn_ts(a.work_date, a.end_time) AS e
    FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published'
    WHERE a.store_id = _store AND a.work_date = _date AND a.leave_reason IS NULL AND a.employee_id IN (SELECT id FROM crew)),
  -- Punched in and not out. Long after the end of their shift = forgot Ra ca, so not there.
  here AS (SELECT r.employee_id FROM public.attendance_records r WHERE r.store_id = _store AND r.work_date = _date AND r.employee_id <> _me AND r.employee_id IN (SELECT id FROM crew)
      AND r.check_in_at IS NOT NULL AND r.check_out_at IS NULL AND (r.sched_end IS NULL OR now() <= private.v1_vn_ts(r.work_date, r.sched_end) + interval '60 minutes'
        OR EXISTS (SELECT 1 FROM plan p WHERE p.employee_id = r.employee_id AND now() BETWEEN p.b AND p.e)))
  SELECT NOT EXISTS (SELECT 1 FROM here) AND NOT EXISTS (SELECT 1 FROM plan p, private.v1_cl_hours(_store) h
    -- 30 minutes late without a punch = did not come.
    WHERE p.b > now() - interval '30 minutes' AND (p.employee_id <> _me OR p.b > now()) AND NOT EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id = p.id)
      AND least(p.e, private.v1_cl_end(h, _date, _slot)) - greatest(p.b, now()) >= interval '30 minutes') $$;
-- What the caller has to explain before Ra ca: work given to them, and shared work they are the last one of the shift for (over or still running) that nobody explained yet.
-- "slot" = the running shift that ends with them.
CREATE FUNCTION private.v1_cl_leaving(o public.attendance_records) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE none jsonb := '{"slot": null, "tasks": []}'; h time[]; mine text[]; s text; j jsonb;
BEGIN
  IF o.id IS NULL OR coalesce(private.v1_role_rank(private.v1_user_role_at(auth.uid(), o.store_id)), 0) NOT BETWEEN 10 AND 20 THEN RETURN none; END IF;
  PERFORM private.v1_cl_sync(o.store_id);
  h := private.v1_cl_hours(o.store_id); mine := private.v1_cl_worked(o); s := private.v1_cl_now_slot(h);
  IF NOT s = ANY(mine) OR o.work_date <> private.v1_now_vn()::date OR now() >= private.v1_cl_end(h, o.work_date, s) OR NOT private.v1_cl_last(o.store_id, o.employee_id, o.work_date, s) THEN s := NULL; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'label', c.label, 'slot', c.origin_slot, 'date', c.origin_date, 'transferable', c.transferable, 'personal', c.personal,
      'moved', c.moved, 'done', NOT private.v1_cl_open(c.status)) ORDER BY c.origin_date, private.v1_cl_idx(c.origin_slot), c.sort_order, c.label), '[]') INTO j
  FROM (SELECT t.*, m.id IS NOT NULL AS moved, coalesce(q.assigned_to = o.employee_id OR t.helper_id = o.employee_id, false) AS personal
    FROM public.checklist_tasks t LEFT JOIN public.checklist_task_results q ON q.run_id = t.run_id AND q.item_id = t.item_id
    LEFT JOIN public.checklist_task_transfers m ON m.task_id = t.id AND m.seq = 1 AND m.reason IS NULL AND t.review_status = 'pending' AND t.origin_date = o.work_date AND t.origin_slot = ANY(mine)
      -- Shared work is not asked from ca sáng while a Full sáng person is still in: they can finish it, and answer for it at their own Ra ca.
      AND (q.assigned_to = o.employee_id OR (q.assigned_to IS NULL AND NOT private.v1_cl_crew_in(o.store_id, o.work_date, t.origin_slot, o.employee_id, NULL)))
    WHERE t.store_id = o.store_id AND t.status <> 'cancelled' AND (m.id IS NOT NULL
      OR (private.v1_cl_open(t.status) AND t.stopped_at IS NULL AND t.block_reason IS NULL AND t.holder_date = o.work_date AND t.holder_slot = ANY(mine)
        AND (t.helper_id = o.employee_id OR (t.carry_count = 0 AND (q.assigned_to = o.employee_id OR (q.assigned_to IS NULL AND t.holder_slot = s))))))) c;
  RETURN jsonb_build_object('slot', s, 'tasks', j);
EXCEPTION WHEN OTHERS THEN
  -- Trouble with the checklist never keeps anybody from Vào ca or Ra ca.
  RAISE WARNING 'checklist at Ra ca: %', SQLERRM;
  RETURN none;
END $$;
-- Vào ca / Ra ca with the checklist around it. _reasons = [{"task", "reason", "note"}]. _ask = false: the app version before 61, which cannot ask.
CREATE FUNCTION private.v1_cl_punch(_code text, _action text, _note text, _reasons jsonb, _ask boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE d public.kiosk_devices; me uuid; o public.attendance_records; k public.checklist_tasks; j jsonb; t jsonb; x jsonb; r jsonb; why text; txt text; missing integer := 0;
BEGIN
  IF _action IS DISTINCT FROM 'out' THEN RETURN private.v1_att_punch(_code, _action, _note, true); END IF;
  d := private.v1_qr_check(_code);
  me := private.v1_my_employee(d.store_id);
  IF me IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtextextended('punch:' || me, 0));
    PERFORM private.v1_att_roll(me);
    SELECT * INTO o FROM public.attendance_records WHERE employee_id = me AND store_id = d.store_id AND check_in_at IS NOT NULL AND check_out_at IS NULL
      AND work_date >= private.v1_now_vn()::date - 1 ORDER BY check_in_at DESC LIMIT 1;
  END IF;
  j := private.v1_cl_leaving(o);
  FOR t IN SELECT v FROM jsonb_array_elements(j->'tasks') v LOOP
    SELECT v INTO x FROM jsonb_array_elements(coalesce(_reasons, '[]')) v WHERE v->>'task' = t->>'id' LIMIT 1;
    why := x->>'reason'; txt := left(btrim(coalesce(x->>'note', '')), 1000);
    IF why IS NULL THEN missing := missing + 1; CONTINUE; END IF;
    IF why NOT IN ('busy','understaffed','no_stock','equipment','priority','untrained','other') THEN RAISE EXCEPTION 'Chọn lý do chưa làm được'; END IF;
    IF why = 'other' AND txt = '' THEN RAISE EXCEPTION 'Ghi rõ lý do khác là gì'; END IF;
    IF (t->>'moved')::boolean THEN
      UPDATE public.checklist_task_transfers SET reason = why, note = txt, reported_by = auth.uid(), reported_at = now() WHERE task_id = (t->>'id')::uuid AND seq = 1 AND reason IS NULL;
      SELECT * INTO k FROM public.checklist_tasks WHERE id = (t->>'id')::uuid;
      PERFORM private.v1_cl_event(k, 'explain', jsonb_build_object('reason', why, 'seq', 1, 'note', nullif(txt, ''), 'at_out', true));
    ELSE
      UPDATE public.checklist_tasks SET status = 'blocked', block_reason = why, block_note = txt, blocked_by = auth.uid(), blocked_at = now(), first_by = coalesce(first_by, auth.uid()),
        review_again = review_again OR (carry_count = 0 AND reviewed_at IS NOT NULL) WHERE id = (t->>'id')::uuid RETURNING * INTO k;
      PERFORM private.v1_cl_event(k, 'block', jsonb_build_object('reason', why, 'note', nullif(txt, ''), 'at_out', true));
    END IF;
  END LOOP;
  IF _ask AND missing > 0 THEN RAISE EXCEPTION 'Còn % việc trong checklist chưa xong và chưa ghi lý do. Tải lại trang, chọn lý do rồi bấm Ra ca.', missing; END IF;
  r := private.v1_att_punch(_code, _action, _note, true);
  IF j->>'slot' IS NOT NULL THEN
    FOR k IN SELECT * FROM public.checklist_tasks c WHERE c.store_id = o.store_id AND c.holder_date = o.work_date AND c.holder_slot = j->>'slot' AND c.stopped_at IS NULL
        AND private.v1_cl_open(c.status) ORDER BY c.id FOR UPDATE LOOP
      k := private.v1_cl_step(k, now());
      r := r || jsonb_build_object('handed_over', coalesce((r->>'handed_over')::int, 0) + CASE WHEN k.stopped_at IS NULL THEN 1 ELSE 0 END);
    END LOOP;
  END IF;
  RETURN r;
END $$;
CREATE FUNCTION public.brewsip_attendance_punch(_code text, _action text, _note text, _reasons jsonb) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$ SELECT private.v1_cl_punch(_code, _action, _note, _reasons, true) $$;

DO $do$ DECLARE d text; r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_guard_content()', $a$   IF EXISTS(SELECT 1 FROM public.checklist_shift_runs r CROSS JOIN LATERAL jsonb_array_elements(r.template_snapshot->'items') i WHERE r.template_id=OLD.id AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(NEW.items) n WHERE n->>'id'=i->>'id')) THEN RAISE EXCEPTION 'Cannot delete previously used item'; END IF;
$a$, $a$   -- 61: a used task may be removed; past days keep their own snapshot and the old version stays in checklist_template_versions.
$a$),
    ('private.v1_asset_access(text,text,boolean)', '/(materials|runs)/', '/(materials|runs|initiative)/'),
    ('private.v1_asset_access(text,text,boolean)', $a$r.id=record_id AND r.store_id=s AND r.status='open'); END IF;$a$,
      $a$r.id=record_id AND r.store_id=s AND (r.status='open' OR EXISTS(SELECT 1 FROM public.checklist_tasks c WHERE c.run_id=r.id AND private.v1_cl_open(c.status)))); END IF;$a$),
    ('private.v1_asset_access(text,text,boolean)', $a$ END IF;
 RETURN false;$a$, $a$ ELSIF _bucket='brewsip-checklists' AND split_part(_path,'/',2)='initiative' AND _path ~ '\.(jpg|png|webp)$' THEN
  IF _write THEN RETURN private.v1_sched_admin(s) AND NOT EXISTS(SELECT 1 FROM public.initiative_points p WHERE p.id=record_id); END IF;
  RETURN private.v1_sched_admin(s) AND EXISTS(SELECT 1 FROM public.initiative_points p WHERE p.id=record_id AND p.store_id=s);
 END IF;
 RETURN false;$a$),
    ('private.v1_kpi_people(uuid,text,uuid)', $a$coalesce(tr.result, CASE WHEN q.completed THEN 'done' WHEN run.status='completed' THEN 'missed' END) AS result$a$,
      $a$coalesce(CASE WHEN ct.review_status='none' OR ct.id IS NULL THEN tr.result END, CASE WHEN ct.id IS NOT NULL THEN nullif(nullif(private.v1_cl_result(ct), 'open'), 'pending') WHEN q.completed THEN 'done' WHEN run.status='completed' THEN 'missed' END) AS result$a$),
    ('private.v1_kpi_people(uuid,text,uuid)', $a$    CROSS JOIN LATERAL unnest(CASE WHEN tr.assigned_to$a$,
      $a$    LEFT JOIN public.checklist_tasks ct ON ct.run_id=run.id AND ct.item_id=(x->>'id')::uuid
    CROSS JOIN LATERAL unnest(CASE WHEN tr.assigned_to$a$),
    ('private.v1_bonus_compute(uuid,text)', $a$q.item_id=(x->>'id')::uuid
        WHERE$a$, $a$q.item_id=(x->>'id')::uuid
        LEFT JOIN public.checklist_tasks ct ON ct.run_id=run.id AND ct.item_id=(x->>'id')::uuid
        WHERE$a$),
    ('private.v1_bonus_compute(uuid,text)', $a$coalesce(tr.result, CASE WHEN q.completed THEN 'done' ELSE 'missed' END) NOT IN ('done','exempt')$a$,
      $a$coalesce(CASE WHEN ct.review_status='none' OR ct.id IS NULL THEN tr.result END, CASE WHEN ct.id IS NOT NULL THEN private.v1_cl_result(ct) WHEN q.completed THEN 'done' ELSE 'missed' END) NOT IN ('done','exempt','pending')$a$),
    ('public.brewsip_task_result_save(uuid,uuid,uuid,text,text)', $a$  INSERT INTO public.checklist_task_results(run_id, store_id$a$, $a$  -- 61: one place to decide about work a shift did not finish
  IF _result IS DISTINCT FROM (SELECT t.result FROM public.checklist_task_results t WHERE t.run_id=_run AND t.item_id=_item) THEN
    IF EXISTS (SELECT 1 FROM public.checklist_tasks c WHERE c.run_id=_run AND c.item_id=_item AND c.review_status<>'none') THEN
      RAISE EXCEPTION 'Ca này chưa làm xong việc đó. Hãy chọn Tính lỗi hay Không tính lỗi ở tab Việc tồn đọng.'; END IF;
    IF _result IN ('failed','missed') AND reason IS NULL THEN RAISE EXCEPTION 'Ghi lý do không đạt hoặc không làm'; END IF;
  END IF;
  INSERT INTO public.checklist_task_results(run_id, store_id$a$),
    ('public.brewsip_operational_progress(uuid)', $a$r.status='completed'$a$, $a$private.v1_cl_run_done(r.id, r.status)$a$),
    ('public.brewsip_performance(uuid,uuid,date,date,integer)', $a$r.status='completed'$a$, $a$private.v1_cl_run_done(r.id, r.status)$a$),
    ('public.brewsip_store_overview(text)', $a$FILTER (WHERE r.status = 'completed') AS done$a$, $a$FILTER (WHERE private.v1_cl_run_done(r.id, r.status)) AS done$a$),
    ('public.brewsip_attendance_scan(text)', $a$    'note_after', private.v1_ot_auto_max(),$a$, $a$    'note_after', private.v1_ot_auto_max(), 'leaving', private.v1_cl_leaving(o),$a$),
    ('public.brewsip_attendance_punch(text,text,text)', 'private.v1_att_punch(_code, _action, _note, true)', 'private.v1_cl_punch(_code, _action, _note, NULL, false)'),
    ('public.brewsip_approval_inbox()', $a$    IF private.v1_pay_approver(s.id) THEN
$a$, $a$    -- 61: checklist
    IF private.has_store_role(s.id, ARRAY['manager']::public.app_role[]) THEN
      SELECT count(*) INTO n FROM public.checklist_tasks c WHERE c.store_id = s.id AND (c.review_status = 'pending' OR c.review_again);
      IF n > 0 THEN out := out || jsonb_build_object('kind','checklist_review','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
    END IF;
    IF private.v1_sched_admin(s.id) THEN
      SELECT count(*) INTO n FROM public.checklist_tasks c WHERE c.store_id = s.id AND private.v1_cl_stuck(c) AND c.transferable
        AND EXISTS (SELECT 1 FROM public.checklist_task_transfers m WHERE m.task_id = c.id AND m.seq = 1 AND m.transferred_at < now() - interval '24 hours');
      IF n > 0 THEN out := out || jsonb_build_object('kind','checklist_stuck','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      SELECT count(*) INTO n FROM private.v1_cl_helped(s.id, private.v1_now_vn()::date - 6, private.v1_now_vn()::date) c;
      IF n > 0 THEN out := out || jsonb_build_object('kind','initiative','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
    END IF;
    IF private.v1_pay_approver(s.id) THEN
$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF position(r.a IN d) = 0 THEN RAISE EXCEPTION '61: text to change not found in %', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;

-- ---------------------------------------------------------------- reading
CREATE FUNCTION private.v1_cl_moves(_task uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('seq', m.seq, 'from_date', m.from_date, 'from_slot', m.from_slot, 'to_date', m.to_date, 'to_slot', m.to_slot,
    'reason', m.reason, 'note', m.note, 'paths', m.evidence_paths, 'reported_by', private.v1_person_label(m.reported_by), 'reported_at', m.reported_at, 'by_manager', m.reason_by_manager, 'mine', coalesce(m.reported_by = auth.uid(), false) AND NOT m.reason_by_manager, 'started_by', private.v1_person_label(m.started_by),
    'assigned_to', (SELECT e.full_name FROM public.employees e WHERE e.id = m.assigned_to), 'at', m.transferred_at) ORDER BY m.seq), '[]'::jsonb)
  FROM public.checklist_task_transfers m WHERE m.task_id = _task $$;
CREATE FUNCTION private.v1_cl_json(k public.checklist_tasks) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT to_jsonb(k) - 'created_by' - 'first_by' - 'started_by' - 'blocked_by' - 'done_by' - 'reviewed_by' - 'template_id' - 'helper_id'
    || jsonb_build_object('store_name', (SELECT s.store_name FROM public.stores s WHERE s.id = k.store_id),
      'assigned_to', w.id, 'assigned_name', (SELECT e.full_name FROM public.employees e WHERE e.id = w.id),
      'first_name', private.v1_person_label(k.first_by), 'started_name', private.v1_person_label(k.started_by),
      'blocked_name', private.v1_person_label(k.blocked_by), 'done_name', private.v1_person_label(k.done_by), 'reviewed_name', private.v1_person_label(k.reviewed_by),
      'mine', coalesce(k.done_by = auth.uid(), false),
      -- What staff added to a reason already sent (seq = the shift it is about), and every conclusion so far: neither replaces what was there.
      'extra_reasons', CASE WHEN k.carry_count = 0 AND k.block_reason IS NULL THEN '[]'::jsonb ELSE (SELECT coalesce(jsonb_agg(v.detail || jsonb_build_object('by', private.v1_person_label(v.actor_id), 'at', v.created_at)
          ORDER BY v.created_at), '[]') FROM public.checklist_task_events v WHERE v.task_id = k.id AND v.action = 'explain' AND v.detail ? 'extra') END,
      'decisions', CASE WHEN k.reviewed_at IS NULL THEN '[]'::jsonb ELSE (SELECT coalesce(jsonb_agg(v.detail || jsonb_build_object('by', private.v1_person_label(v.actor_id), 'at', v.created_at)
          ORDER BY v.created_at), '[]') FROM public.checklist_task_events v WHERE v.task_id = k.id AND v.action IN ('review','reject') AND v.detail ? 'decision') END,
      'moves', CASE WHEN k.carry_count = 0 THEN '[]'::jsonb ELSE private.v1_cl_moves(k.id) END)
  FROM (SELECT 1) one LEFT JOIN public.checklist_task_results q ON q.run_id = k.run_id AND q.item_id = k.item_id
    CROSS JOIN LATERAL (SELECT CASE WHEN k.carry_count > 0 THEN k.helper_id ELSE q.assigned_to END AS id) w $$;

CREATE FUNCTION private.v1_cl_require(_store uuid) RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF _store IS NULL OR NOT private.v1_store_active(_store) OR NOT private.has_store_access(_store) THEN
    RAISE EXCEPTION 'Bạn không có quyền xem checklist của cửa hàng này' USING ERRCODE = '42501'; END IF;
END $$;

CREATE FUNCTION public.brewsip_checklist_day(_store uuid, _date date DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE today date := private.v1_now_vn()::date; h time[]; lead boolean; sees boolean;
BEGIN
  PERFORM private.v1_cl_require(_store);
  PERFORM private.v1_cl_sync(_store);
  _date := coalesce(_date, today);
  h := private.v1_cl_hours(_store);
  lead := private.has_store_role(_store, ARRAY['manager','shift_leader']::public.app_role[]);
  sees := lead OR private.v1_sched_admin(_store);
  RETURN jsonb_build_object('today', today, 'date', _date, 'now_slot', private.v1_cl_now_slot(h),
    'my_slots', private.v1_cl_person_slots(_store, auth.uid(), _date),
    'on_shift', private.v1_on_shift(_store),
    'must_punch', NOT private.v1_sched_admin(_store) AND EXISTS (SELECT 1 FROM public.kiosk_devices v WHERE v.store_id = _store AND v.revoked_at IS NULL),
    'can_perform', private.has_store_role(_store, ARRAY['manager','shift_leader','staff']::public.app_role[]),
    'can_assign', lead, 'can_manage', private.has_store_role(_store, ARRAY['manager']::public.app_role[]), 'can_report', private.v1_sched_admin(_store),
    'has_templates', EXISTS (SELECT 1 FROM public.checklist_templates v WHERE v.store_id = _store AND v.is_active),
    'slots', (SELECT jsonb_agg(jsonb_build_object('slot', s.slot, 'start', to_char(h[s.i], 'HH24:MI'), 'end', to_char(h[s.i + 1], 'HH24:MI'),
        'revenue', CASE WHEN sees THEN (SELECT max(sd.shift_revenue) FROM public.shift_run_details sd WHERE sd.run_id IN (SELECT c.run_id FROM public.checklist_tasks c
            WHERE c.store_id = _store AND c.origin_date = _date AND c.origin_slot = s.slot)) END,
        'busy', EXISTS (SELECT 1 FROM public.checklist_shift_runs n WHERE n.busy AND n.id IN (SELECT c.run_id FROM public.checklist_tasks c
            WHERE c.store_id = _store AND c.origin_date = _date AND c.origin_slot = s.slot)),
        'scheduled', (SELECT count(DISTINCT a.employee_id) FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published'
            WHERE a.store_id = _store AND a.work_date = _date AND a.leave_reason IS NULL AND least(a.end_time, h[s.i + 1]) - greatest(a.start_time, h[s.i]) >= interval '30 minutes'),
        'present', (SELECT count(DISTINCT a.employee_id) FROM public.attendance_records a WHERE a.store_id = _store AND a.work_date = _date AND a.check_in_at IS NOT NULL
            AND a.check_in_at < private.v1_cl_end(h, _date, s.slot) - interval '15 minutes'
            AND coalesce(a.check_out_at, least(now(), private.v1_vn_ts(_date, coalesce(a.sched_end, h[4])))) > private.v1_cl_start(h, _date, s.slot) + interval '15 minutes')) ORDER BY s.i)
      FROM (VALUES ('morning',1),('afternoon',2),('evening',3)) s(slot, i)),
    'staff', CASE WHEN lead THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id', e.id, 'name', e.full_name) ORDER BY e.full_name) FROM public.employees e
        WHERE private.v1_works_at(e.id, _store) AND private.v1_role_rank(private.v1_user_role_at(e.user_id, _store)) < 40), '[]'::jsonb) ELSE '[]'::jsonb END,
    'tasks', coalesce((SELECT jsonb_agg(private.v1_cl_json(c) ORDER BY private.v1_cl_ord(c.origin_date, c.origin_slot), c.run_id, c.sort_order) FROM public.checklist_tasks c
      WHERE c.store_id = _store AND (c.origin_date = _date OR c.done_date = _date OR (_date = today AND c.origin_date < today AND (c.review_status = 'pending' OR c.review_again OR (c.transferable AND private.v1_cl_open(c.status)))))), '[]'::jsonb));
END $$;

CREATE FUNCTION public.brewsip_checklist_task_history(_task uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.checklist_tasks;
BEGIN
  SELECT * INTO k FROM public.checklist_tasks WHERE id = _task;
  PERFORM private.v1_cl_require(k.store_id);
  RETURN jsonb_build_object('created_at', k.created_at, 'created_by', private.v1_person_label(k.created_by), 'moves', private.v1_cl_moves(k.id),
    'events', coalesce((SELECT jsonb_agg(jsonb_build_object('action', v.action, 'by', private.v1_person_label(v.actor_id), 'at', v.created_at, 'detail', v.detail) ORDER BY v.created_at)
      FROM public.checklist_task_events v WHERE v.task_id = _task), '[]'::jsonb));
END $$;

-- ---------------------------------------------------------------- acting
CREATE FUNCTION private.v1_cl_event(k public.checklist_tasks, _action text, _detail jsonb) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  INSERT INTO public.checklist_task_events(task_id, store_id, actor_id, action, detail) VALUES (k.id, k.store_id, auth.uid(), _action, jsonb_strip_nulls(_detail)) $$;
CREATE FUNCTION private.v1_cl_check_paths(_store uuid, _kind text, _id uuid, _paths text[]) RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF cardinality(_paths) > 10 OR EXISTS (SELECT 1 FROM unnest(_paths) p WHERE p !~ ('^' || _store || '/' || _kind || '/' || _id || '/[a-f0-9-]{36}\.(jpg|png|webp)$')
      OR NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id = 'brewsip-checklists' AND o.name = p)) THEN
    RAISE EXCEPTION 'Ảnh không hợp lệ, hãy tải lại ảnh'; END IF;
END $$;
-- Which shift the caller is doing the task in: the clock, corrected by their own schedule and a short grace after the shift.
CREATE FUNCTION private.v1_cl_doing(k public.checklist_tasks, _h time[], OUT d date, OUT s text, OUT grace boolean) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE over timestamptz := private.v1_cl_end(_h, k.origin_date, k.origin_slot); stays timestamptz := private.v1_cl_stays(k.store_id, auth.uid(), k.origin_date, k.origin_slot); mine text[];
BEGIN
  d := private.v1_now_vn()::date; s := private.v1_cl_now_slot(_h); grace := false;
  -- Full sáng, Hành chính…: still at work, so it is still their own work, done in time.
  IF now() >= over AND (now() < greatest(stays, over + CASE WHEN stays IS NOT NULL THEN interval '30 minutes' ELSE interval '0' END)
      OR (k.stopped_at <= over AND now() < over + interval '60 minutes')) THEN d := k.origin_date; s := k.origin_slot; grace := true; RETURN; END IF;
  mine := private.v1_cl_person_slots(k.store_id, auth.uid(), d);
  IF cardinality(mine) > 0 AND NOT s = ANY(mine) THEN
    SELECT x INTO s FROM unnest(mine) x ORDER BY abs(private.v1_cl_idx(x) - private.v1_cl_idx(s)), private.v1_cl_idx(x) DESC LIMIT 1;
  END IF;
END $$;
-- The old per-list ticks stay in step, for people still on the previous app version and for "Số việc đã làm" of each person.
CREATE FUNCTION private.v1_cl_mirror(k public.checklist_tasks, _done boolean) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.checklist_shift_runs r WHERE r.id = k.run_id AND r.status = 'open') THEN RETURN; END IF;
  IF NOT _done AND NOT EXISTS (SELECT 1 FROM public.checklist_item_responses q WHERE q.run_id = k.run_id AND q.item_id = k.item_id) THEN RETURN; END IF;
  PERFORM set_config('brewsip.checklist', 'on', true);
  INSERT INTO public.checklist_item_responses(store_id, run_id, item_id, completed, performed_by, note, evidence_paths)
    VALUES (k.store_id, k.run_id, k.item_id, _done, auth.uid(), left(k.done_note, 2000), k.evidence_paths)
    ON CONFLICT (run_id, item_id) DO UPDATE SET completed = EXCLUDED.completed, performed_by = EXCLUDED.performed_by, note = EXCLUDED.note, evidence_paths = EXCLUDED.evidence_paths;
  PERFORM set_config('brewsip.checklist', '', true);
END $$;
CREATE FUNCTION private.v1_cl_finish(k public.checklist_tasks, _data jsonb) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE h time[] := private.v1_cl_hours(k.store_id); at record; early boolean; until timestamptz; on_time boolean;
  paths text[] := coalesce((SELECT array_agg(x) FROM jsonb_array_elements_text(_data->'paths') x), '{}'); note text := left(btrim(coalesce(_data->>'note','')), 2000);
BEGIN
  IF k.status IN ('completed','completed_early') THEN
    RAISE EXCEPTION 'Việc này đã được % làm xong lúc %', coalesce(private.v1_person_label(k.done_by), 'quản lý xác nhận'), to_char(k.done_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM'); END IF;
  IF k.status = 'cancelled' THEN RAISE EXCEPTION 'Quản lý đã hủy việc này'; END IF;
  IF k.origin_date > private.v1_now_vn()::date THEN RAISE EXCEPTION 'Chưa tới ngày làm việc này'; END IF;
  IF NOT k.transferable AND k.stopped_at IS NOT NULL AND now() > greatest(k.stopped_at, private.v1_cl_end(h, k.origin_date, k.origin_slot)) + interval '60 minutes'
     AND now() > coalesce(private.v1_cl_stays(k.store_id, auth.uid(), k.origin_date, k.origin_slot), k.stopped_at) THEN
    RAISE EXCEPTION 'Ca này đã kết thúc nên không tick được nữa. Nếu đã làm mà quên tick, báo quản lý xác nhận.' USING ERRCODE = '42501'; END IF;
  PERFORM private.v1_cl_check_paths(k.store_id, 'runs', k.run_id, paths);
  IF k.evidence_required AND cardinality(paths) = 0 THEN RAISE EXCEPTION 'Cần chụp ảnh trước khi đánh dấu xong'; END IF;
  SELECT * INTO at FROM private.v1_cl_doing(k, h);
  early := private.v1_cl_ord(at.d, at.s) < private.v1_cl_ord(k.origin_date, k.origin_slot);
  IF k.food THEN
    IF NOT coalesce((_data->>'sop_ok')::boolean, false) THEN RAISE EXCEPTION 'Việc này dùng nguyên liệu: xác nhận đã làm đúng định mức, SOP và ghi hạn dùng'; END IF;
    until := now() + k.shelf_hours * interval '1 hour';
    IF early AND until < private.v1_cl_end(h, k.origin_date, k.origin_slot) THEN
      RAISE EXCEPTION 'Làm bây giờ thì % đã hết hạn, chưa hết ca cần dùng. Hãy làm muộn hơn.', to_char(until AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM'); END IF;
  END IF;
  -- Ticked a little late by the shift it belongs to: done in shift, nothing to explain.
  on_time := at.d = k.origin_date AND at.s = k.origin_slot AND (at.grace OR now() < private.v1_cl_end(h, k.origin_date, k.origin_slot));
  -- Owner 2026-12-24: ca chiều does it while a Full sáng person of ca sáng is still in = colleagues helping out. The doer is kept, nobody is asked why.
  on_time := on_time OR private.v1_cl_crew_in(k.store_id, k.origin_date, k.origin_slot, NULL,
    (SELECT q.assigned_to FROM public.checklist_task_results q WHERE q.run_id = k.run_id AND q.item_id = k.item_id));
  UPDATE public.checklist_tasks SET status = CASE WHEN early THEN 'completed_early' ELSE 'completed' END, done_by = auth.uid(), done_at = now(), done_date = at.d, done_slot = at.s,
    done_note = note, evidence_paths = paths, expires_at = until, first_by = coalesce(first_by, auth.uid()),
    review_status = CASE WHEN on_time AND review_status = 'pending' AND reviewed_at IS NULL THEN 'none' ELSE review_status END
    WHERE id = k.id RETURNING * INTO k;
  PERFORM private.v1_cl_event(k, 'done', jsonb_build_object('date', at.d, 'slot', at.s, 'early', early, 'note', nullif(note,''), 'photos', nullif(cardinality(paths),0), 'expires_at', until));
END $$;
CREATE FUNCTION private.v1_cl_reopen(k public.checklist_tasks) RETURNS public.checklist_tasks LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.initiative_points p WHERE p.task_id = k.id AND p.status = 'approved') THEN
    -- Staff are not told about the points.
    RAISE EXCEPTION '%', CASE WHEN private.has_store_role(k.store_id, ARRAY['manager']::public.app_role[])
      THEN 'Việc này đã được cộng điểm chủ động. Hãy thu hồi điểm ở mục Điểm chủ động trước.' ELSE 'Quản lý đã xem việc này. Hãy nhờ Quản lý mở lại.' END; END IF;
  -- Done again later, maybe by somebody else: the manager looks again.
  DELETE FROM public.initiative_points WHERE task_id = k.id AND status = 'skipped';
  UPDATE public.checklist_tasks SET status = CASE WHEN block_reason IS NOT NULL THEN 'blocked' WHEN carry_count > 0 AND transferable THEN 'transferred' ELSE 'pending' END,
    done_by = NULL, done_at = NULL, done_date = NULL, done_slot = NULL, done_note = '', evidence_paths = '{}', expires_at = NULL,
    started_by = NULL, started_at = NULL,
    review_again = review_again OR review_status = 'done',
    review_status = CASE WHEN review_status = 'done' OR (review_status = 'none' AND carry_count > 0) THEN 'pending' ELSE review_status END
    WHERE id = k.id RETURNING * INTO k;
  RETURN k;
END $$;

CREATE FUNCTION public.brewsip_checklist_act(_task uuid, _action text, _data jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.checklist_tasks; uid uuid := auth.uid(); mgr boolean; lead boolean; who uuid; why text; txt text := left(btrim(coalesce(_data->>'note','')), 1000);
  paths text[] := coalesce((SELECT array_agg(x) FROM jsonb_array_elements_text(_data->'paths') x), '{}'); own boolean; was text; pre text; n integer; m public.checklist_task_transfers; extra boolean;
BEGIN
  SELECT * INTO k FROM public.checklist_tasks WHERE id = _task;
  PERFORM private.v1_cl_require(k.store_id);
  mgr := private.has_store_role(k.store_id, ARRAY['manager']::public.app_role[]);
  lead := private.has_store_role(k.store_id, ARRAY['manager','shift_leader']::public.app_role[]);
  IF NOT private.has_store_role(k.store_id, ARRAY['manager','shift_leader','staff']::public.app_role[]) THEN
    RAISE EXCEPTION 'Tài khoản của bạn chỉ xem được checklist' USING ERRCODE = '42501'; END IF;
  IF _action IN ('assign') AND NOT lead THEN RAISE EXCEPTION 'Chỉ Trưởng ca trở lên được giao việc' USING ERRCODE = '42501'; END IF;
  IF _action IN ('cancel','review','reject') AND NOT mgr THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được xác nhận' USING ERRCODE = '42501'; END IF;
  IF _action IN ('start','done','undo','block') AND NOT private.v1_sched_admin(k.store_id) AND NOT private.v1_on_shift(k.store_id)
     AND EXISTS (SELECT 1 FROM public.kiosk_devices v WHERE v.store_id = k.store_id AND v.revoked_at IS NULL) THEN
    RAISE EXCEPTION 'Bạn cần quét QR ở quầy và bấm Vào ca trước khi làm checklist' USING ERRCODE = '42501'; END IF;
  PERFORM private.v1_cl_sync(k.store_id);
  SELECT * INTO k FROM public.checklist_tasks WHERE id = _task FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Mẫu checklist vừa được sửa. Hãy tải lại trang.'; END IF;
  SELECT q.assigned_to INTO who FROM public.checklist_task_results q WHERE q.run_id = k.run_id AND q.item_id = k.item_id;
  own := NOT private.is_owner() AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id = who AND e.user_id = uid);

  IF _action = 'start' THEN
    IF NOT private.v1_cl_open(k.status) OR (k.stopped_at IS NOT NULL AND NOT k.transferable) THEN RAISE EXCEPTION 'Việc này không còn mở'; END IF;
    IF k.status = 'in_progress' THEN RAISE EXCEPTION '% đang làm việc này', private.v1_person_label(k.started_by); END IF;
    UPDATE public.checklist_tasks SET status = 'in_progress', started_by = uid, started_at = now(), first_by = coalesce(first_by, uid) WHERE id = k.id;
    PERFORM private.v1_cl_event(k, 'start', '{}');
  ELSIF _action = 'done' THEN
    PERFORM private.v1_cl_finish(k, _data);
    SELECT * INTO k FROM public.checklist_tasks WHERE id = _task;
    PERFORM private.v1_cl_mirror(k, true);
  ELSIF _action = 'undo' THEN
    IF k.status NOT IN ('completed','completed_early') THEN RAISE EXCEPTION 'Việc này chưa được đánh dấu xong'; END IF;
    IF NOT mgr AND (k.done_by IS DISTINCT FROM uid OR k.done_at < now() - interval '30 minutes') THEN
      RAISE EXCEPTION 'Chỉ bỏ được việc chính bạn vừa tick trong 30 phút. Quá giờ thì nhờ quản lý.' USING ERRCODE = '42501'; END IF;
    PERFORM private.v1_require_open(k.store_id, k.origin_date);
    PERFORM private.v1_cl_event(k, 'undo', jsonb_build_object('done_by', private.v1_person_label(k.done_by), 'done_at', k.done_at));
    k := private.v1_cl_reopen(k);
    PERFORM private.v1_cl_mirror(k, false);
    PERFORM private.v1_cl_sync(k.store_id);
  ELSIF _action IN ('block','explain') THEN
    why := _data->>'reason';
    IF why IS NULL OR why NOT IN ('busy','understaffed','no_stock','equipment','priority','untrained','other') THEN RAISE EXCEPTION 'Chọn lý do chưa làm được'; END IF;
    IF why = 'other' AND txt = '' THEN RAISE EXCEPTION 'Ghi rõ lý do khác là gì'; END IF;
    PERFORM private.v1_cl_check_paths(k.store_id, 'runs', k.run_id, paths);
    IF _action = 'block' THEN
      IF NOT private.v1_cl_open(k.status) OR (k.stopped_at IS NOT NULL AND NOT k.transferable) THEN RAISE EXCEPTION 'Việc này không còn mở'; END IF;
      -- Owner 2026-12-24: a reason that was sent is final. More can only be added beside it ("explain").
      IF k.block_reason IS NOT NULL THEN RAISE EXCEPTION 'Lý do đã gửi thì không sửa được. Hãy bấm Bổ sung lý do.'; END IF;
      UPDATE public.checklist_tasks SET status = 'blocked', block_reason = why, block_note = txt, block_paths = paths, blocked_by = uid, blocked_at = now(),
        first_by = coalesce(first_by, uid),
        -- A reason never changes a conclusion by itself: the conclusion stays and the manager is asked to look again.
        review_again = review_again OR (carry_count = 0 AND reviewed_at IS NOT NULL) WHERE id = k.id;
    ELSE
      -- seq = the shift it is about: a hand-over, or carry_count + 1 for the shift that has the task now.
      -- The first one is what a manager judges; later ones only complete the record.
      n := coalesce((_data->>'seq')::int, 1);
      own := n = k.carry_count + 1 AND k.block_reason IS NOT NULL AND private.v1_cl_open(k.status);
      IF n = 1 AND k.review_status IN ('none','done') AND NOT own THEN RAISE EXCEPTION 'Việc này không cần ghi lý do'; END IF;
      IF n = 1 AND k.reviewed_at IS NOT NULL THEN PERFORM private.v1_require_open(k.store_id, k.origin_date); END IF;
      UPDATE public.checklist_task_transfers SET reason = why, note = txt, evidence_paths = paths, reported_by = uid, reported_at = now()
        WHERE task_id = k.id AND seq = n AND reason IS NULL;
      IF NOT FOUND THEN
        -- There is a reason already: it stays, this one goes beside it.
        IF NOT own AND NOT EXISTS (SELECT 1 FROM public.checklist_task_transfers x WHERE x.task_id = k.id AND x.seq = n) THEN RAISE EXCEPTION 'Chưa có lý do nào để bổ sung'; END IF;
        extra := true;
      END IF;
      IF n = 1 AND k.reviewed_at IS NOT NULL THEN UPDATE public.checklist_tasks SET review_again = true WHERE id = k.id; END IF;
    END IF;
    PERFORM private.v1_cl_event(k, _action, jsonb_build_object('reason', why, 'seq', n, 'extra', extra, 'note', nullif(txt,''), 'photos', nullif(cardinality(paths),0)));
  ELSIF _action = 'assign' THEN
    PERFORM private.v1_require_open(k.store_id, k.origin_date);
    who := nullif(_data->>'employee','')::uuid;
    IF who IS NOT NULL AND NOT private.v1_works_at(who, k.store_id) THEN RAISE EXCEPTION 'Người được giao phải đang làm ở cửa hàng này'; END IF;
    IF k.carry_count > 0 THEN UPDATE public.checklist_tasks SET helper_id = who WHERE id = k.id;
    ELSE
      INSERT INTO public.checklist_task_results(run_id, store_id, item_id, assigned_to) VALUES (k.run_id, k.store_id, k.item_id, who)
        ON CONFLICT (run_id, item_id) DO UPDATE SET assigned_to = EXCLUDED.assigned_to, updated_at = now();
    END IF;
    PERFORM private.v1_cl_event(k, 'assign', jsonb_build_object('to', (SELECT e.full_name FROM public.employees e WHERE e.id = who)));
  ELSIF _action = 'cancel' THEN
    IF NOT private.v1_cl_open(k.status) THEN RAISE EXCEPTION 'Việc này không còn mở'; END IF;
    IF txt = '' THEN RAISE EXCEPTION 'Ghi lý do hủy việc này'; END IF;
    PERFORM private.v1_require_open(k.store_id, k.origin_date);
    UPDATE public.checklist_tasks SET status = 'cancelled' WHERE id = k.id;
    PERFORM private.v1_cl_event(k, 'cancel', jsonb_build_object('note', txt));
  ELSIF _action = 'review' THEN
    was := _data->>'decision';
    IF was IS NULL OR was NOT IN ('objective','subjective','done') THEN RAISE EXCEPTION 'Chọn Không tính lỗi hoặc Tính lỗi'; END IF;
    IF k.review_status = 'none' THEN RAISE EXCEPTION 'Việc này chưa cần xác nhận'; END IF;
    SELECT * INTO m FROM public.checklist_task_transfers x WHERE x.task_id = k.id AND x.seq = 1;
    IF own OR (NOT private.is_owner() AND ((m.reported_by = uid AND NOT m.reason_by_manager) OR (m.id IS NULL AND k.blocked_by = uid))) THEN
      RAISE EXCEPTION 'Không tự xác nhận lý do của chính mình' USING ERRCODE = '42501'; END IF;
    -- Owner 2026-12-24: the reason sounds right = no fault, nothing to write. It does not = a fault, and the manager writes why.
    IF was = 'subjective' AND txt = '' THEN RAISE EXCEPTION 'Ghi lý do vì sao tính lỗi'; END IF;
    PERFORM private.v1_require_open(k.store_id, k.origin_date);
    -- Nobody wrote why: the manager may pick the cause. Never guessed; without one it stays "chưa ghi lý do".
    why := _data->>'reason';
    IF was IN ('objective','subjective') AND m.id IS NOT NULL AND (m.reason IS NULL OR m.reason_by_manager) THEN
      IF why IS DISTINCT FROM m.reason AND why IS NOT NULL THEN
        IF why NOT IN ('busy','understaffed','no_stock','equipment','priority','untrained','other') THEN RAISE EXCEPTION 'Lý do không hợp lệ'; END IF;
        IF why = 'other' AND txt = '' THEN RAISE EXCEPTION 'Ghi rõ lý do khác là gì'; END IF;
        UPDATE public.checklist_task_transfers SET reason = why, note = CASE WHEN why = 'other' THEN txt ELSE '' END, reported_by = uid, reported_at = now(), reason_by_manager = true WHERE id = m.id;
      ELSE why := NULL; END IF;
    ELSE why := NULL; END IF;
    IF k.review_status = was AND k.reviewed_at IS NOT NULL AND NOT k.review_again AND why IS NULL AND k.review_note = txt THEN
      RAISE EXCEPTION 'Việc này đang được kết luận như vậy rồi'; END IF;
    pre := CASE WHEN k.reviewed_at IS NOT NULL THEN k.review_status END;
    IF was = 'done' THEN
      IF NOT private.v1_cl_open(k.status) THEN RAISE EXCEPTION 'Việc này đã được làm xong hoặc đã hủy'; END IF;
      UPDATE public.checklist_tasks SET status = 'completed', done_at = now(), done_date = origin_date, done_slot = origin_slot, done_note = txt WHERE id = k.id;
    ELSIF pre = 'done' THEN
      -- Not done after all: the task is open again where it was.
      k := private.v1_cl_reopen(k);
    END IF;
    UPDATE public.checklist_tasks SET review_status = was, reviewed_by = uid, reviewed_at = now(), review_note = txt, review_again = false WHERE id = k.id;
    UPDATE public.checklist_task_results SET result = CASE was WHEN 'objective' THEN 'exempt' WHEN 'subjective' THEN 'missed' ELSE 'done' END,
      result_reason = coalesce(nullif(txt,''), 'Không tính lỗi'), verified_by = uid, verified_at = now(), updated_at = now()
      WHERE run_id = k.run_id AND item_id = k.item_id AND result IS NOT NULL;
    PERFORM private.v1_cl_event(k, 'review', jsonb_build_object('decision', was, 'from', pre, 'reason', why, 'note', nullif(txt,'')));
    PERFORM private.v1_cl_sync(k.store_id);
  ELSIF _action = 'reject' THEN
    IF k.status NOT IN ('completed','completed_early') THEN RAISE EXCEPTION 'Việc này chưa được đánh dấu xong'; END IF;
    IF txt = '' THEN RAISE EXCEPTION 'Ghi lý do không đạt'; END IF;
    IF k.done_by = uid AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không tự chấm việc của chính mình' USING ERRCODE = '42501'; END IF;
    PERFORM private.v1_require_open(k.store_id, k.origin_date);
    was := k.review_status;
    own := k.done_date = k.origin_date AND k.done_slot = k.origin_slot;
    PERFORM private.v1_cl_event(k, 'reject', jsonb_build_object('note', txt, 'done_by', private.v1_person_label(k.done_by), 'done_at', k.done_at,
      'decision', CASE WHEN own AND was IN ('none','done') THEN 'subjective' END));
    k := private.v1_cl_reopen(k);
    -- Ticked by its own shift without being done: chủ quan. Ticked by another shift: the shift it belongs to is not to blame.
    IF own AND was IN ('none','done') THEN
      UPDATE public.checklist_tasks SET review_status = 'subjective', reviewed_by = uid, reviewed_at = now(), review_note = txt, review_again = false WHERE id = k.id RETURNING * INTO k;
      UPDATE public.checklist_task_results SET result = 'failed', result_reason = txt, verified_by = uid, verified_at = now(), updated_at = now()
        WHERE run_id = k.run_id AND item_id = k.item_id AND result IS NOT NULL;
    END IF;
    PERFORM private.v1_cl_mirror(k, false);
    PERFORM private.v1_cl_sync(k.store_id);
  ELSE RAISE EXCEPTION 'Thao tác không hợp lệ'; END IF;
  SELECT * INTO k FROM public.checklist_tasks WHERE id = _task;
  RETURN private.v1_cl_json(k);
END $$;

-- A tick made in the per-list window (or by the previous app version) counts the same as one made on the new page.
CREATE FUNCTION private.v1_cl_from_response() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.checklist_tasks;
BEGIN
  IF current_setting('brewsip.checklist', true) = 'on' OR auth.uid() IS NULL THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' AND NEW.completed = OLD.completed THEN RETURN NEW; END IF;
  IF TG_OP = 'INSERT' AND NOT NEW.completed THEN RETURN NEW; END IF;
  SELECT * INTO k FROM public.checklist_tasks WHERE run_id = NEW.run_id AND item_id = NEW.item_id FOR UPDATE;
  IF NOT FOUND THEN RETURN NEW; END IF;
  IF NEW.completed AND private.v1_cl_open(k.status) THEN
    PERFORM private.v1_cl_finish(k, jsonb_build_object('note', NEW.note, 'paths', to_jsonb(NEW.evidence_paths), 'sop_ok', true));
  ELSIF NOT NEW.completed AND k.status IN ('completed','completed_early') THEN
    IF NOT private.has_store_role(k.store_id, ARRAY['manager']::public.app_role[]) AND (k.done_by IS DISTINCT FROM auth.uid() OR k.done_at < now() - interval '30 minutes') THEN
      RAISE EXCEPTION 'Chỉ bỏ được việc chính bạn vừa tick trong 30 phút. Quá giờ thì nhờ quản lý.' USING ERRCODE = '42501'; END IF;
    PERFORM private.v1_cl_event(k, 'undo', jsonb_build_object('done_by', private.v1_person_label(k.done_by), 'done_at', k.done_at));
    k := private.v1_cl_reopen(k);
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER v1_to_task AFTER INSERT OR UPDATE ON public.checklist_item_responses FOR EACH ROW EXECUTE FUNCTION private.v1_cl_from_response();

-- ---------------------------------------------------------------- backlog and report (Quản lý, Operating Partner, Partner, Owner)
CREATE FUNCTION public.brewsip_checklist_backlog(_store uuid, _from date, _to date) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.v1_cl_require(_store);
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên xem được danh sách tồn đọng' USING ERRCODE = '42501'; END IF;
  IF _from IS NULL OR _to IS NULL OR _to < _from OR _to - _from > 92 THEN RAISE EXCEPTION 'Khoảng ngày không hợp lệ'; END IF;
  PERFORM private.v1_cl_sync(_store);
  RETURN jsonb_build_object('can_manage', private.has_store_role(_store, ARRAY['manager']::public.app_role[]),
    'tasks', coalesce((SELECT jsonb_agg(private.v1_cl_json(c) || jsonb_build_object(
        'shift_revenue', (SELECT sd.shift_revenue FROM public.shift_run_details sd WHERE sd.run_id = c.run_id),
        'shift_busy', (SELECT n.busy FROM public.checklist_shift_runs n WHERE n.id = c.run_id),
        'shift_note', (SELECT n.note FROM public.checklist_shift_runs n WHERE n.id = c.run_id)) ORDER BY c.review_status = 'pending' OR c.review_again DESC, private.v1_cl_open(c.status) DESC, c.origin_date DESC, private.v1_cl_idx(c.origin_slot), c.sort_order)
      FROM (SELECT * FROM public.checklist_tasks c WHERE c.store_id = _store AND (c.review_status = 'pending' OR c.review_again OR private.v1_cl_stuck(c) OR (c.origin_date BETWEEN _from AND _to AND (c.carry_count > 0 OR c.review_status <> 'none')))
        ORDER BY c.review_status = 'pending' OR c.review_again OR private.v1_cl_stuck(c) DESC, c.origin_date DESC, c.id LIMIT 400) c), '[]'::jsonb));
END $$;

CREATE FUNCTION public.brewsip_checklist_report(_from date, _to date, _store uuid DEFAULT NULL, _employee uuid DEFAULT NULL, _slot text DEFAULT NULL,
  _category text DEFAULT NULL, _reason text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s uuid; ids uuid[] := '{}'; out jsonb;
BEGIN
  IF _from IS NULL OR _to IS NULL OR _to < _from OR _to - _from > 92 THEN RAISE EXCEPTION 'Khoảng ngày không hợp lệ (tối đa 3 tháng)'; END IF;
  FOR s IN SELECT id FROM public.stores WHERE (_store IS NULL OR id = _store) AND private.v1_sched_admin(id) LOOP ids := ids || s; PERFORM private.v1_cl_sync(s); END LOOP;
  IF cardinality(ids) = 0 THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên xem được báo cáo checklist' USING ERRCODE = '42501'; END IF;
  WITH hrs AS MATERIALIZED (SELECT x AS store_id, private.v1_cl_hours(x) AS h FROM unnest(ids) x),
  zero AS (SELECT jsonb_build_object('assigned',0,'on_time',0,'early',0,'forgot',0,'objective',0,'subjective',0,'waiting',0,'open',0,'moved',0,'undone',0,'missed',0,'repeated',0) AS n),
  -- Who was there: people who punched in during that shift, below Quản lý.
  there AS MATERIALIZED (
    SELECT a.store_id, a.work_date, z.slot, array_agg(DISTINCT a.employee_id) AS people
    FROM public.attendance_records a JOIN hrs ON hrs.store_id = a.store_id JOIN public.employees e ON e.id = a.employee_id
    CROSS JOIN (VALUES ('morning'),('afternoon'),('evening')) z(slot)
    WHERE a.work_date BETWEEN _from AND _to AND a.check_in_at IS NOT NULL AND private.v1_role_rank(private.v1_user_role_at(e.user_id, a.store_id)) < 30
      AND a.check_in_at < private.v1_cl_end(hrs.h, a.work_date, z.slot) - interval '30 minutes'
      AND coalesce(a.check_out_at, private.v1_vn_ts(a.work_date, coalesce(a.sched_end, hrs.h[4]))) > private.v1_cl_start(hrs.h, a.work_date, z.slot) + interval '30 minutes'
    GROUP BY 1, 2, 3),
  -- Nobody punched in: people on the published schedule for that shift.
  rostered AS MATERIALIZED (
    SELECT a.store_id, a.work_date, z.slot, array_agg(DISTINCT a.employee_id) AS people
    FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published' JOIN hrs ON hrs.store_id = a.store_id JOIN public.employees e ON e.id = a.employee_id
    CROSS JOIN (VALUES ('morning',1),('afternoon',2),('evening',3)) z(slot, i)
    WHERE a.work_date BETWEEN _from AND _to AND a.leave_reason IS NULL AND private.v1_role_rank(private.v1_user_role_at(e.user_id, a.store_id)) < 30
      AND least(a.end_time, hrs.h[z.i + 1]) - greatest(a.start_time, hrs.h[z.i]) >= interval '30 minutes'
    GROUP BY 1, 2, 3),
  -- One row per task whatever number of shifts it went through. "outcome" puts it in exactly one column, so every table adds up to the total.
  base AS MATERIALIZED (
    SELECT z.*, z.verdict IN ('objective','subjective','pending') AS missed,
      CASE z.verdict WHEN 'objective' THEN 'objective' WHEN 'subjective' THEN 'subjective' WHEN 'pending' THEN 'waiting' WHEN 'done' THEN 'forgot'
        ELSE CASE z.status WHEN 'completed' THEN 'on_time' WHEN 'completed_early' THEN 'early' ELSE 'open' END END AS outcome
    FROM (SELECT c.*, (SELECT e.id FROM public.employees e WHERE e.user_id = c.done_by LIMIT 1) AS doer,
        CASE WHEN q.assigned_to IS NOT NULL THEN ARRAY[q.assigned_to] WHEN cardinality(sd.staff_ids) > 0 THEN sd.staff_ids
          WHEN th.people IS NOT NULL THEN th.people WHEN ro.people IS NOT NULL THEN ro.people
          -- Still nobody: a task ticked in its own shift belongs to whoever ticked it. A missed one is never pinned on somebody by guessing.
          WHEN c.done_date = c.origin_date AND c.done_slot = c.origin_slot THEN ARRAY(SELECT e.id FROM public.employees e WHERE e.user_id = c.done_by
            AND private.v1_role_rank(private.v1_user_role_at(c.done_by, c.store_id)) < 30) ELSE '{}' END AS people,
        private.v1_cl_end(hrs.h, c.origin_date, c.origin_slot) <= now() AS over,
        CASE WHEN c.review_status <> 'none' THEN c.review_status WHEN q.result IN ('failed','missed') THEN 'subjective' WHEN q.result = 'exempt' THEN 'objective' ELSE 'none' END AS verdict,
        private.v1_cl_stuck(c) AS undone, coalesce(m.reason, CASE WHEN m.id IS NOT NULL THEN 'none' ELSE coalesce(c.block_reason, 'graded') END) AS miss_reason,
        c.review_status NOT IN ('none','done') AND EXISTS (SELECT 1 FROM public.checklist_task_transfers y WHERE y.task_id = c.id AND y.to_slot IS NOT NULL) AS moved
      FROM public.checklist_tasks c JOIN hrs ON hrs.store_id = c.store_id
      LEFT JOIN public.checklist_task_results q ON q.run_id = c.run_id AND q.item_id = c.item_id
      LEFT JOIN public.shift_run_details sd ON sd.run_id = c.run_id
      LEFT JOIN there th ON th.store_id = c.store_id AND th.work_date = c.origin_date AND th.slot = c.origin_slot
      LEFT JOIN rostered ro ON ro.store_id = c.store_id AND ro.work_date = c.origin_date AND ro.slot = c.origin_slot
      LEFT JOIN public.checklist_task_transfers m ON m.task_id = c.id AND m.seq = 1
      -- Cancelled after its shift missed it: the miss still counts.
      WHERE c.origin_date BETWEEN _from AND _to AND (c.status <> 'cancelled' OR c.review_status <> 'none') AND (_slot IS NULL OR c.origin_slot = _slot) AND (_category IS NULL OR c.category = _category)) z),
  f AS MATERIALIZED (SELECT * FROM base WHERE _reason IS NULL OR (missed AND miss_reason = _reason)),
  k AS MATERIALIZED (SELECT * FROM f WHERE _employee IS NULL OR _employee = ANY(people)),
  pts AS MATERIALIZED (SELECT p.* FROM public.initiative_points p WHERE p.store_id = ANY(ids) AND p.status = 'approved' AND p.work_date BETWEEN _from AND _to
    AND (_employee IS NULL OR p.employee_id = _employee) AND (_slot IS NULL OR p.slot = _slot)),
  sums AS (SELECT 'total' AS dim, NULL::text AS key, NULL::text AS name, k.* FROM k
    UNION ALL SELECT 'slot', k.origin_slot, NULL, k.* FROM k
    UNION ALL SELECT 'store', k.store_id::text, (SELECT x.store_name FROM public.stores x WHERE x.id = k.store_id), k.* FROM k
    UNION ALL SELECT 'task', k.store_id || ':' || k.item_id, k.label, k.* FROM k
    UNION ALL SELECT 'category', k.category, NULL, k.* FROM k
    UNION ALL SELECT 'reason', k.miss_reason, NULL, k.* FROM k WHERE k.missed
    -- Work of the whole shift is on the line of each person there. Work nobody is known for is listed apart ("no_crew").
    UNION ALL SELECT 'person', p::text, NULL, k.* FROM k CROSS JOIN LATERAL unnest(k.people) p
      WHERE _employee IS NULL OR p = _employee),
  agg AS (SELECT dim, key, max(name) AS name, jsonb_build_object('assigned', count(*), 'on_time', count(*) FILTER (WHERE outcome = 'on_time'), 'early', count(*) FILTER (WHERE outcome = 'early'), 'forgot', count(*) FILTER (WHERE outcome = 'forgot'), 'objective', count(*) FILTER (WHERE outcome = 'objective'),
      'subjective', count(*) FILTER (WHERE outcome = 'subjective'), 'waiting', count(*) FILTER (WHERE outcome = 'waiting'), 'open', count(*) FILTER (WHERE outcome = 'open'),
      'moved', count(*) FILTER (WHERE moved), 'undone', count(*) FILTER (WHERE undone), 'missed', count(*) FILTER (WHERE missed), 'repeated', count(*) FILTER (WHERE missed AND carry_count > 1)) AS n
    FROM sums GROUP BY dim, key),
  doers AS (SELECT doer AS id, count(*) AS done, count(*) FILTER (WHERE status = 'completed_early') AS ahead, count(*) FILTER (WHERE carry_count > 0 AND missed) AS rescued
    FROM f WHERE doer IS NOT NULL AND (_employee IS NULL OR doer = _employee) GROUP BY doer),
  points AS (SELECT employee_id AS id, sum(points) AS points FROM pts GROUP BY employee_id)
  SELECT jsonb_build_object('from', _from, 'to', _to,
    'total', coalesce((SELECT n FROM agg WHERE dim = 'total'), (SELECT n FROM zero))
      || jsonb_build_object('points', (SELECT coalesce(sum(points), 0) FROM pts)),
    'slots', (SELECT coalesce(jsonb_agg(n || jsonb_build_object('key', key) ORDER BY private.v1_cl_idx(key)), '[]') FROM agg WHERE dim = 'slot'),
    'stores', (SELECT coalesce(jsonb_agg(n || jsonb_build_object('key', key, 'name', name) ORDER BY name), '[]') FROM agg WHERE dim = 'store'),
    'categories', (SELECT coalesce(jsonb_agg(n || jsonb_build_object('key', key) ORDER BY key), '[]') FROM agg WHERE dim = 'category'),
    'tasks', (SELECT coalesce(jsonb_agg(n || jsonb_build_object('key', key, 'name', name) ORDER BY (n->>'missed')::int DESC, name), '[]')
      FROM (SELECT * FROM agg WHERE dim = 'task' AND (n->>'missed')::int > 0 ORDER BY (n->>'missed')::int DESC, name LIMIT 20) z),
    'reasons', (SELECT coalesce(jsonb_agg(n || jsonb_build_object('key', key) ORDER BY (n->>'missed')::int DESC, key), '[]') FROM agg WHERE dim = 'reason'),
    'nobody', (SELECT count(*) FROM k WHERE cardinality(people) = 0),
    'no_crew', (SELECT coalesce(jsonb_agg(jsonb_build_object('store', z.store_id, 'store_name', s.store_name, 'date', z.origin_date, 'slot', z.origin_slot, 'tasks', z.n,
        'can_fill', private.has_store_role(z.store_id, ARRAY['manager']::public.app_role[]) AND NOT private.v1_month_locked(z.store_id, z.origin_date))
        ORDER BY z.origin_date DESC, private.v1_cl_idx(z.origin_slot), s.store_name), '[]')
      FROM (SELECT store_id, origin_date, origin_slot, count(*) AS n FROM k WHERE over AND cardinality(people) = 0 GROUP BY 1, 2, 3) z JOIN public.stores s ON s.id = z.store_id),
    'crew', (SELECT coalesce(jsonb_agg(jsonb_build_object('store', x, 'id', e.id, 'name', e.full_name) ORDER BY e.full_name), '[]') FROM unnest(ids) x JOIN public.employees e
        ON private.v1_works_at(e.id, x) AND private.v1_role_rank(private.v1_user_role_at(e.user_id, x)) < 30),
    'people', (SELECT coalesce(jsonb_agg(coalesce(p.n, zero.n) || jsonb_build_object('id', e.id, 'name', e.full_name, 'done', coalesce(d.done, 0), 'ahead', coalesce(d.ahead, 0),
        'rescued', coalesce(d.rescued, 0), 'points', coalesce(i.points, 0)) ORDER BY coalesce((p.n->>'subjective')::int, 0) DESC, e.full_name), '[]')
      FROM public.employees e CROSS JOIN zero LEFT JOIN agg p ON p.dim = 'person' AND p.key = e.id::text LEFT JOIN doers d ON d.id = e.id LEFT JOIN points i ON i.id = e.id WHERE coalesce(p.key::uuid, d.id, i.id) IS NOT NULL),
    'filters', jsonb_build_object(
      'people', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.full_name) ORDER BY e.full_name), '[]') FROM public.employees e
        WHERE EXISTS (SELECT 1 FROM unnest(ids) x WHERE private.v1_at_store(e.id, x))),
      'categories', (SELECT coalesce(jsonb_agg(DISTINCT c.category), '[]') FROM public.checklist_tasks c WHERE c.store_id = ANY(ids) AND c.origin_date BETWEEN _from AND _to AND c.category <> ''))) INTO out;
  RETURN out;
END $$;

-- Who worked a shift, when neither QR nor the schedule says so. Fills only what is empty; the shift's revenue stays.
CREATE FUNCTION public.brewsip_checklist_crew_save(_store uuid, _date date, _slot text, _staff uuid[]) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE who uuid[] := (SELECT array_agg(DISTINCT x) FROM unnest(_staff) x WHERE x IS NOT NULL);
BEGIN
  PERFORM private.v1_cl_require(_store);
  IF NOT private.has_store_role(_store, ARRAY['manager']::public.app_role[]) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được ghi người làm ca' USING ERRCODE = '42501'; END IF;
  IF who IS NULL THEN RAISE EXCEPTION 'Chọn ít nhất một người'; END IF;
  IF _slot IS NULL OR _slot NOT IN ('morning','afternoon','evening') OR _date IS NULL OR private.v1_cl_end(private.v1_cl_hours(_store), _date, _slot) > now() THEN
    RAISE EXCEPTION 'Ca này chưa kết thúc'; END IF;
  PERFORM private.v1_require_open(_store, _date);
  IF EXISTS (SELECT 1 FROM unnest(who) x WHERE NOT private.v1_at_store(x, _store)
      OR private.v1_role_rank(private.v1_user_role_at((SELECT e.user_id FROM public.employees e WHERE e.id = x), _store)) >= 30) THEN
    RAISE EXCEPTION 'Chọn Nhân viên hoặc Trưởng ca của cửa hàng này'; END IF;
  INSERT INTO public.shift_run_details AS d (run_id, store_id, staff_ids, entered_by)
    SELECT DISTINCT c.run_id, _store, who, auth.uid() FROM public.checklist_tasks c WHERE c.store_id = _store AND c.origin_date = _date AND c.origin_slot = _slot
    ON CONFLICT (run_id) DO UPDATE SET staff_ids = EXCLUDED.staff_ids, entered_by = EXCLUDED.entered_by, updated_at = now() WHERE cardinality(d.staff_ids) = 0;
  IF NOT FOUND THEN RAISE EXCEPTION 'Ca này đã có người làm ca. Sửa ở tab Chấm điểm ca.'; END IF;
END $$;

-- ---------------------------------------------------------------- điểm chủ động
-- Points for a finished task (_task), or for anything else a manager saw. _points NULL = looked at, no points.
CREATE FUNCTION public.brewsip_initiative_award(_id uuid, _store uuid, _employee uuid, _date date, _slot text, _category text, _content text, _points integer,
  _paths text[] DEFAULT '{}', _task uuid DEFAULT NULL, _note text DEFAULT '')
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.checklist_tasks; today date := private.v1_now_vn()::date;
BEGIN
  PERFORM private.v1_cl_require(_store);
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được cộng điểm chủ động' USING ERRCODE = '42501'; END IF;
  IF _task IS NOT NULL THEN
    SELECT * INTO k FROM public.checklist_tasks WHERE id = _task AND store_id = _store FOR UPDATE;
    -- Points may still be given after "Không cộng".
    IF _points IS NOT NULL THEN DELETE FROM public.initiative_points WHERE task_id = _task AND status = 'skipped'; END IF;
    SELECT h.employee_id INTO _employee FROM private.v1_cl_helped(_store, k.done_date, k.done_date) h WHERE h.task_id = _task;
    IF NOT FOUND THEN RAISE EXCEPTION 'Việc này là việc trong ca của người làm, hoặc đã được xem rồi'; END IF;
    _date := k.done_date; _slot := k.done_slot;
  ELSE
    IF _points IS NULL THEN RAISE EXCEPTION 'Điểm từ 1 đến 10'; END IF;
    IF _date IS NULL OR _date > today OR _date < today - 31 THEN RAISE EXCEPTION 'Chỉ cộng được cho việc trong 31 ngày gần đây'; END IF;
    IF _employee IS NULL OR NOT private.v1_works_at(_employee, _store) OR NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id = _employee
        AND coalesce(private.v1_role_rank(private.v1_user_role_at(e.user_id, _store)), 0) <= 20) THEN
      RAISE EXCEPTION 'Chọn Nhân viên hoặc Trưởng ca đang làm ở cửa hàng này'; END IF;
  END IF;
  IF _slot IS NULL OR _slot NOT IN ('morning','afternoon','evening') THEN RAISE EXCEPTION 'Chọn ca làm'; END IF;
  IF length(btrim(coalesce(_content,''))) NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Ghi việc nhân viên đã chủ động làm'; END IF;
  IF _points NOT BETWEEN 1 AND 10 THEN RAISE EXCEPTION 'Điểm từ 1 đến 10'; END IF;
  PERFORM private.v1_cl_check_paths(_store, 'initiative', _id, coalesce(_paths, '{}'));
  INSERT INTO public.initiative_points(id, store_id, employee_id, work_date, slot, category, content, points, evidence_paths, task_id, status, note, created_by)
    VALUES (_id, _store, _employee, _date, _slot, _category, btrim(_content), _points, coalesce(_paths, '{}'), _task,
      CASE WHEN _points IS NULL THEN 'skipped' ELSE 'approved' END, left(btrim(coalesce(_note,'')), 1000), auth.uid());
  RETURN _id;
END $$;

CREATE FUNCTION public.brewsip_initiative_revoke(_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE p public.initiative_points;
BEGIN
  SELECT * INTO p FROM public.initiative_points WHERE id = _id FOR UPDATE;
  PERFORM private.v1_cl_require(p.store_id);
  IF NOT private.v1_sched_admin(p.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được thu hồi điểm' USING ERRCODE = '42501'; END IF;
  IF p.status <> 'approved' THEN RAISE EXCEPTION 'Điểm này không còn để thu hồi'; END IF;
  UPDATE public.initiative_points SET status = 'revoked', revoked_by = auth.uid(), revoked_at = now() WHERE id = _id;
END $$;

CREATE FUNCTION public.brewsip_initiative_list(_store uuid, _month text) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE d0 date; d1 date;
BEGIN
  PERFORM private.v1_cl_require(_store);
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được xem mục này' USING ERRCODE = '42501'; END IF;
  IF _month IS NULL OR _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD'); d1 := (d0 + interval '1 month')::date - 1;
  RETURN jsonb_build_object('staff', coalesce((SELECT jsonb_agg(jsonb_build_object('id', e.id, 'name', e.full_name) ORDER BY e.full_name) FROM public.employees e
        WHERE private.v1_works_at(e.id, _store) AND coalesce(private.v1_role_rank(private.v1_user_role_at(e.user_id, _store)), 0) <= 20), '[]'::jsonb),
    'waiting', coalesce((SELECT jsonb_agg(jsonb_build_object('task_id', c.id, 'label', c.label, 'employee_id', e.id, 'name', e.full_name, 'date', c.done_date, 'slot', c.done_slot,
        'done_at', c.done_at, 'origin_date', c.origin_date, 'origin_slot', c.origin_slot, 'early', c.status = 'completed_early', 'note', c.done_note, 'paths', c.evidence_paths) ORDER BY c.done_at DESC)
      FROM private.v1_cl_helped(_store, d0, d1) h JOIN public.checklist_tasks c ON c.id = h.task_id JOIN public.employees e ON e.id = h.employee_id), '[]'::jsonb),
    'totals', coalesce((SELECT jsonb_agg(jsonb_build_object('id', x.employee_id, 'name', e.full_name, 'points', x.points, 'count', x.n) ORDER BY x.points DESC, e.full_name)
      FROM (SELECT p.employee_id, sum(p.points) points, count(*) n FROM public.initiative_points p
        WHERE p.store_id = _store AND p.status = 'approved' AND p.work_date BETWEEN d0 AND d1 GROUP BY 1) x JOIN public.employees e ON e.id = x.employee_id), '[]'::jsonb),
    'items', coalesce((SELECT jsonb_agg(jsonb_build_object('id', p.id, 'employee_id', p.employee_id, 'name', e.full_name, 'date', p.work_date, 'slot', p.slot, 'category', p.category,
        'content', p.content, 'points', p.points, 'paths', p.evidence_paths, 'task_id', p.task_id, 'task_slot', (SELECT c.origin_slot FROM public.checklist_tasks c WHERE c.id = p.task_id),
        'status', p.status, 'note', p.note, 'by', private.v1_person_label(p.created_by), 'at', p.created_at,
        'revoked_by', private.v1_person_label(p.revoked_by), 'revoked_at', p.revoked_at) ORDER BY p.work_date DESC, p.created_at DESC)
      FROM public.initiative_points p JOIN public.employees e ON e.id = p.employee_id
      WHERE p.store_id = _store AND p.work_date BETWEEN d0 AND d1), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.brewsip_checklist_contract() RETURNS integer LANGUAGE sql IMMUTABLE SET search_path = '' AS $$ SELECT 61 $$;

-- ---------------------------------------------------------------- who may call
DO $do$ DECLARE r record; BEGIN
  FOR r IN SELECT p.oid::regprocedure AS f, n.nspname, p.proname FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE (n.nspname = 'private' AND p.proname LIKE 'v1\_cl\_%')
       OR (n.nspname = 'public' AND p.proname IN ('brewsip_checklist_day','brewsip_checklist_task_history','brewsip_checklist_act','brewsip_checklist_backlog','brewsip_checklist_report','brewsip_checklist_crew_save',
         'brewsip_initiative_award','brewsip_initiative_list','brewsip_initiative_revoke'))
       OR p.oid = 'public.brewsip_attendance_punch(text,text,text,jsonb)'::regprocedure LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', r.f);
    IF r.nspname = 'public' OR r.proname = 'v1_cl_run_done' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.f); END IF;
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
