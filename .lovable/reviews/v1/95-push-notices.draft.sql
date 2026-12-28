-- 95: notices on the phone (web push), Owner 2026-12-28.
-- Quản lý, Partner, Operating Partner, Owner: Vào ca / Ra ca, kiểm hàng xong, vi phạm, mục tiêu doanh thu, việc cần duyệt.
-- Nhân viên, Trưởng ca: lịch làm mới / đổi, hạn đăng ký ca, sắp vào ca, quên Ra ca, đổi ca, vi phạm, lương, đào tạo.
--
-- How it works
--   * Triggers only write one line to private.push_events; an error there never stops the work being saved.
--   * pg_cron runs private.v1_push_tick() every minute: it turns events into messages (who, what, where to go), adds the
--     reminders that depend on the clock, and pokes the edge function "push-send" (edge/push-send) through pg_net.
--   * What waits for a decision comes from brewsip_approval_inbox(), asked in each person's own name, so nobody is told
--     about something they may not see on Tổng quan.
--   * No amounts of money in any message: they show on a locked screen.
--   * Nobody is told about what they did themselves. 00:00-06:00 is quiet: nothing new is made up then.
-- New tables and functions only, no existing function or data is changed. Nothing is sent before private.push_config.url
-- is set (one UPDATE per project, see README) and somebody has pressed "Bật thông báo".
-- Rollback: 95-push-notices.rollback.draft.sql
BEGIN;

CREATE TABLE private.push_config (
  one boolean PRIMARY KEY DEFAULT true CHECK (one),
  url text,
  secret text NOT NULL DEFAULT encode(extensions.gen_random_bytes(32), 'hex'),
  public_key text,
  private_key jsonb
);
INSERT INTO private.push_config DEFAULT VALUES;
CREATE TABLE private.push_devices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  endpoint text NOT NULL UNIQUE,
  p256dh text NOT NULL,
  auth text NOT NULL,
  agent text,
  created_at timestamptz NOT NULL DEFAULT now(),
  seen_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON private.push_devices(user_id);
CREATE TABLE private.push_prefs (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  off text[] NOT NULL DEFAULT '{}',
  inbox_ready boolean NOT NULL DEFAULT false
);
CREATE TABLE private.push_inbox (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  kind text NOT NULL,
  store text NOT NULL,
  n int NOT NULL,
  PRIMARY KEY (user_id, kind, store)
);
CREATE TABLE private.push_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kind text NOT NULL,
  ref uuid NOT NULL,
  actor uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  run_at timestamptz NOT NULL DEFAULT now(),
  done_at timestamptz,
  error text
);
CREATE UNIQUE INDEX push_events_open ON private.push_events(kind, ref) WHERE done_at IS NULL;
CREATE TABLE private.push_queue (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  device_id uuid NOT NULL REFERENCES private.push_devices(id) ON DELETE CASCADE,
  key text NOT NULL,
  payload jsonb NOT NULL,
  ttl int NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  claimed_at timestamptz,
  tries int NOT NULL DEFAULT 0,
  sent_at timestamptz,
  error text,
  UNIQUE (device_id, key)
);
CREATE INDEX push_queue_open ON private.push_queue(id) WHERE sent_at IS NULL;
-- What each person was last told about their week: 'YYYY-MM-DD|HH:MI|HH:MI|shift'.
CREATE TABLE private.push_schedule (
  week_id uuid NOT NULL REFERENCES public.schedule_weeks(id) ON DELETE CASCADE,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE CASCADE,
  shifts text[] NOT NULL,
  PRIMARY KEY (week_id, employee_id)
);
-- Said once and never again (a month's target reached).
CREATE TABLE private.push_once (key text PRIMARY KEY, at timestamptz NOT NULL DEFAULT now());
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['push_config','push_devices','push_prefs','push_inbox','push_events','push_queue','push_schedule','push_once'] LOOP
    EXECUTE format('ALTER TABLE private.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON private.%I FROM PUBLIC, anon, authenticated, service_role', t);
  END LOOP;
END $$;

-- ---------------------------------------------------------------- small helpers
-- Ask the existing "may this person …" functions in somebody's name; NULL = nobody again.
CREATE FUNCTION private.v1_push_as(_user uuid) RETURNS void LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN _user IS NULL THEN '' ELSE jsonb_build_object('sub', _user, 'role', 'authenticated')::text END, true);
  PERFORM set_config('request.jwt.claim.sub', coalesce(_user::text, ''), true);
END $$;
CREATE FUNCTION private.v1_push_day(_d date) RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
  SELECT CASE extract(isodow FROM _d)::int WHEN 7 THEN 'CN' ELSE 'Thứ ' || (extract(isodow FROM _d)::int + 1) END || ' ' || to_char(_d, 'DD/MM') $$;
CREATE FUNCTION private.v1_push_hm(_t timestamptz) RETURNS text LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT to_char(_t AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI') $$;
-- "Ca Sáng": shift names may already start with "Ca".
CREATE FUNCTION private.v1_push_shift(_name text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
  SELECT CASE WHEN _name ~* '^ca\s' THEN 'ca' || substr(_name, 3) ELSE 'ca ' || _name END $$;
CREATE FUNCTION private.v1_push_can(_user uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.profiles p JOIN auth.users u ON u.id = p.id
    WHERE p.id = _user AND p.is_active AND (u.banned_until IS NULL OR u.banned_until <= now())) $$;
-- Quản lý and up at a store who have a phone switched on.
CREATE FUNCTION private.v1_push_bosses(_store uuid, _not uuid[] DEFAULT '{}') RETURNS SETOF uuid LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT x.user_id FROM (SELECT DISTINCT d.user_id FROM private.push_devices d) x
  WHERE NOT x.user_id = ANY(array_remove(coalesce(_not, '{}'), NULL)) AND private.v1_push_can(x.user_id)
    AND EXISTS (SELECT 1 FROM public.stores s WHERE s.id = _store AND s.is_active)
    AND private.v1_role_rank(private.v1_user_role_at(x.user_id, _store)) >= 30 $$;
CREATE FUNCTION private.v1_push_user(_employee uuid) RETURNS uuid LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT e.user_id FROM public.employees e WHERE e.id = _employee AND e.status = 'active' $$;
-- One message to every phone of one person. _more: store, jump (data-jump mark), kind + note (a row of the inbox), tag.
CREATE FUNCTION private.v1_push_add(_user uuid, _group text, _key text, _title text, _body text, _url text, _more jsonb DEFAULT '{}', _ttl int DEFAULT 21600)
RETURNS void LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN
  IF _user IS NULL OR NOT private.v1_push_can(_user)
     OR EXISTS (SELECT 1 FROM private.push_prefs p WHERE p.user_id = _user AND _group = ANY(p.off)) THEN RETURN; END IF;
  INSERT INTO private.push_queue(device_id, key, payload, ttl)
  SELECT d.id, _key, jsonb_strip_nulls(jsonb_build_object('title', left(_title, 120), 'body', left(_body, 300), 'url', _url, 'tag', _key) || coalesce(_more, '{}')), _ttl
  FROM private.push_devices d WHERE d.user_id = _user
  ON CONFLICT (device_id, key) DO NOTHING;
END $$;

-- ---------------------------------------------------------------- events
CREATE FUNCTION private.v1_push_note() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE k text; wait interval := '0';
BEGIN
  BEGIN
    IF TG_TABLE_NAME = 'attendance_records' THEN
      -- Only real scans at the counter: typed hours and "nối ca" have no device.
      IF TG_OP = 'INSERT' AND NEW.check_in_at IS NOT NULL AND NEW.in_source = 'qr' AND NEW.in_device IS NOT NULL THEN k := 'in';
      ELSIF TG_OP = 'UPDATE' AND OLD.check_out_at IS NULL AND NEW.check_out_at IS NOT NULL AND NEW.out_source = 'qr' AND NEW.out_device IS NOT NULL THEN k := 'out'; END IF;
    ELSIF TG_TABLE_NAME = 'stock_counts' THEN k := 'stock';
    ELSIF TG_TABLE_NAME = 'violation_records' THEN
      IF TG_OP = 'INSERT' THEN k := 'v_new';
      ELSIF NEW.status IS DISTINCT FROM OLD.status THEN k := 'v_' || NEW.status;
      ELSIF OLD.employee_explanation IS NULL AND NEW.employee_explanation IS NOT NULL THEN k := 'v_explain'; END IF;
    ELSIF TG_TABLE_NAME = 'shift_requests' THEN
      IF TG_OP = 'INSERT' OR NEW.status IS DISTINCT FROM OLD.status THEN k := 'r_' || NEW.status; END IF;
    ELSIF TG_TABLE_NAME = 'schedule_weeks' THEN
      -- Lưu lịch is often pressed several times in a row: wait until it has been still for 2 minutes.
      IF NEW.status = 'published' THEN k := 'schedule'; wait := '2 minutes'; END IF;
    ELSIF TG_TABLE_NAME = 'salary_advances' THEN
      IF NEW.status IS DISTINCT FROM OLD.status AND NEW.status IN ('approved','rejected') THEN k := 'advance'; END IF;
    ELSIF TG_TABLE_NAME = 'payroll_sheets' THEN
      IF NEW.status IS DISTINCT FROM OLD.status AND NEW.status IN ('approved','changes_requested') THEN k := 'pay_' || NEW.status; END IF;
    ELSIF TG_TABLE_NAME = 'monthly_bonus_sheets' THEN
      IF NEW.status IS DISTINCT FROM OLD.status AND NEW.status IN ('approved','changes_requested') THEN k := 'bonus_' || NEW.status; END IF;
    ELSIF TG_TABLE_NAME = 'training_materials' THEN
      IF NEW.status = 'published' AND (TG_OP = 'INSERT' OR OLD.status <> 'published') THEN k := 'training'; END IF;
    ELSIF TG_TABLE_NAME = 'shift_run_details' THEN
      IF NEW.shift_revenue IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.shift_revenue IS DISTINCT FROM OLD.shift_revenue) THEN
        INSERT INTO private.push_events(kind, ref, actor, run_at) VALUES ('rev_shift', NEW.run_id, auth.uid(), now() + interval '2 minutes')
        ON CONFLICT (kind, ref) WHERE done_at IS NULL DO UPDATE SET run_at = EXCLUDED.run_at;
      END IF;
    ELSIF TG_TABLE_NAME = 'revenue_kpis' THEN
      IF NEW.actual_revenue IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.actual_revenue IS DISTINCT FROM OLD.actual_revenue) THEN k := 'rev_month'; wait := '2 minutes'; END IF;
    END IF;
    IF k IS NOT NULL THEN
      INSERT INTO private.push_events(kind, ref, actor, run_at) VALUES (k, NEW.id, auth.uid(), now() + wait)
      ON CONFLICT (kind, ref) WHERE done_at IS NULL
        DO UPDATE SET run_at = least(EXCLUDED.run_at, private.push_events.created_at + interval '10 minutes'), actor = EXCLUDED.actor;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'push note %: %', TG_TABLE_NAME, SQLERRM;
  END;
  RETURN NULL;
END $$;
CREATE TRIGGER trg_push_note AFTER INSERT OR UPDATE OF check_out_at ON public.attendance_records FOR EACH ROW EXECUTE FUNCTION private.v1_push_note();
CREATE TRIGGER trg_push_note AFTER INSERT ON public.stock_counts FOR EACH ROW EXECUTE FUNCTION private.v1_push_note();
CREATE TRIGGER trg_push_note AFTER INSERT OR UPDATE ON public.violation_records FOR EACH ROW EXECUTE FUNCTION private.v1_push_note();
CREATE TRIGGER trg_push_note AFTER INSERT OR UPDATE OF status ON public.shift_requests FOR EACH ROW EXECUTE FUNCTION private.v1_push_note();
CREATE TRIGGER trg_push_note AFTER INSERT OR UPDATE ON public.schedule_weeks FOR EACH ROW EXECUTE FUNCTION private.v1_push_note();
CREATE TRIGGER trg_push_note AFTER UPDATE OF status ON public.salary_advances FOR EACH ROW EXECUTE FUNCTION private.v1_push_note();
CREATE TRIGGER trg_push_note AFTER UPDATE OF status ON public.payroll_sheets FOR EACH ROW EXECUTE FUNCTION private.v1_push_note();
CREATE TRIGGER trg_push_note AFTER UPDATE OF status ON public.monthly_bonus_sheets FOR EACH ROW EXECUTE FUNCTION private.v1_push_note();
CREATE TRIGGER trg_push_note AFTER INSERT OR UPDATE ON public.training_materials FOR EACH ROW EXECUTE FUNCTION private.v1_push_note();
CREATE TRIGGER trg_push_note AFTER INSERT OR UPDATE ON public.shift_run_details FOR EACH ROW EXECUTE FUNCTION private.v1_push_note();
CREATE TRIGGER trg_push_note AFTER INSERT OR UPDATE ON public.revenue_kpis FOR EACH ROW EXECUTE FUNCTION private.v1_push_note();

-- ---------------------------------------------------------------- the schedule: tell each person what changed for them
CREATE FUNCTION private.v1_push_shifts(_week_id uuid) RETURNS TABLE(employee_id uuid, shifts text[]) LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT a.employee_id, array_agg(a.work_date || '|' || to_char(a.start_time, 'HH24:MI') || '|' || to_char(a.end_time, 'HH24:MI') || '|' || a.shift_name ORDER BY a.work_date, a.start_time)
  FROM public.schedule_assignments a WHERE a.week_id = _week_id GROUP BY 1 $$;
-- ARRAY['2026-12-29|07:00|12:00|Sáng'] → "Sáng Thứ 3 29/12"; at most two are named.
CREATE FUNCTION private.v1_push_list(_shifts text[]) RETURNS text LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT string_agg(split_part(x, '|', 4) || ' ' || private.v1_push_day(split_part(x, '|', 1)::date), ', ' ORDER BY o) FILTER (WHERE o <= 2)
    || CASE WHEN count(*) > 2 THEN ' và ' || (count(*) - 2) || ' ca nữa' ELSE '' END
  FROM unnest(_shifts) WITH ORDINALITY AS z(x, o) $$;
CREATE FUNCTION private.v1_push_schedule_run(_week_id uuid, _actor uuid, _event bigint, _quiet uuid[] DEFAULT NULL) RETURNS void LANGUAGE plpgsql SET search_path TO '' AS $$
DECLARE w public.schedule_weeks; r record; today text := private.v1_now_vn()::date::text; added text[]; gone text[]; coming text[]; sname text; span text; u uuid;
BEGIN
  SELECT * INTO w FROM public.schedule_weeks WHERE id = _week_id;
  IF w.id IS NULL OR w.status <> 'published' THEN RETURN; END IF;
  SELECT s.store_name INTO sname FROM public.stores s WHERE s.id = w.store_id;
  span := to_char(w.week_start, 'DD/MM') || '–' || to_char(w.week_start + 6, 'DD/MM');
  FOR r IN SELECT coalesce(n.employee_id, o.employee_id) AS emp, coalesce(n.shifts, '{}') AS now_, o.shifts AS was
           FROM private.v1_push_shifts(w.id) n FULL JOIN (SELECT * FROM private.push_schedule p WHERE p.week_id = w.id) o ON o.employee_id = n.employee_id
           WHERE n.shifts IS DISTINCT FROM o.shifts AND (_quiet IS NULL OR coalesce(n.employee_id, o.employee_id) = ANY(_quiet)) LOOP
    INSERT INTO private.push_schedule VALUES (w.id, r.emp, r.now_) ON CONFLICT (week_id, employee_id) DO UPDATE SET shifts = EXCLUDED.shifts;
    u := private.v1_push_user(r.emp);
    CONTINUE WHEN _quiet IS NOT NULL OR u IS NULL OR u IS NOT DISTINCT FROM _actor;
    coming := ARRAY(SELECT x FROM unnest(r.now_) x WHERE split_part(x, '|', 1) >= today ORDER BY x);
    IF r.was IS NULL THEN
      CONTINUE WHEN cardinality(coming) = 0;
      PERFORM private.v1_push_add(u, 'schedule', 'sched-' || _event, 'Có lịch làm tuần ' || span,
        format('%s: bạn có %s ca. Ca đầu: %s lúc %s.', sname, cardinality(coming), private.v1_push_list(coming[1:1]), split_part(coming[1], '|', 2)),
        '/lich-lam?tab=lich&week=' || w.week_start, jsonb_build_object('store', w.store_id, 'tag', 'sched-' || w.id));
    ELSE
      added := ARRAY(SELECT x FROM unnest(coming) x WHERE NOT x = ANY(r.was) ORDER BY x);
      gone := ARRAY(SELECT x FROM unnest(r.was) x WHERE split_part(x, '|', 1) >= today AND NOT x = ANY(r.now_) ORDER BY x);
      CONTINUE WHEN cardinality(added) = 0 AND cardinality(gone) = 0;
      PERFORM private.v1_push_add(u, 'schedule', 'sched-' || _event, 'Lịch làm của bạn vừa đổi',
        sname || ': ' || concat_ws('. ', 'Thêm ' || nullif(private.v1_push_list(added), ''), 'Bỏ ' || nullif(private.v1_push_list(gone), '')) || '.',
        '/lich-lam?tab=lich&week=' || w.week_start, jsonb_build_object('store', w.store_id, 'tag', 'sched-' || w.id));
    END IF;
  END LOOP;
END $$;

-- ---------------------------------------------------------------- one event → messages
CREATE FUNCTION private.v1_push_handle(ev private.push_events) RETURNS void LANGUAGE plpgsql SET search_path TO '' AS $$
DECLARE a public.attendance_records; v public.violation_records; q public.shift_requests; c public.stock_counts; k public.revenue_kpis;
  m public.training_materials; adv public.salary_advances; ps public.payroll_sheets; bs public.monthly_bonus_sheets; run public.checklist_shift_runs;
  u uuid; who text; who2 text; sname text; txt text; ref text := ev.kind || '-' || ev.ref; rep jsonb; n int; pts int; mon text; store uuid; target numeric; actual numeric; cfg jsonb; me uuid; subj uuid; other uuid;
BEGIN
  IF ev.kind IN ('in','out') THEN
    SELECT * INTO a FROM public.attendance_records WHERE id = ev.ref;
    -- Late news about somebody at the door is no news.
    IF a.id IS NULL OR ev.created_at < now() - interval '30 minutes' THEN RETURN; END IF;
    SELECT e.full_name, e.user_id INTO who, subj FROM public.employees e WHERE e.id = a.employee_id;
    SELECT s.store_name INTO sname FROM public.stores s WHERE s.id = a.store_id;
    IF ev.kind = 'in' THEN
      txt := who || ' vào ' || CASE WHEN a.assignment_id IS NULL THEN 'làm ngoài lịch' ELSE private.v1_push_shift(a.shift_name) END;
      sname := sname || ' · ' || private.v1_push_hm(a.check_in_at) || CASE WHEN a.assignment_id IS NOT NULL AND private.v1_att_late(a) > 0 THEN ' · muộn ' || private.v1_att_late(a) || ' phút' ELSE '' END;
    ELSE
      txt := who || ' ra ca' || CASE WHEN a.assignment_id IS NULL THEN ' (ngoài lịch)' ELSE substr(private.v1_push_shift(a.shift_name), 3) END;
      sname := sname || ' · ' || private.v1_push_hm(a.check_out_at)
        || CASE WHEN a.assignment_id IS NOT NULL AND private.v1_att_early(a) > private.v1_ot_auto_max() THEN ' · về sớm ' || private.v1_att_early(a) || ' phút' ELSE '' END
        || CASE WHEN private.v1_att_pending(a) THEN ' · có giờ làm thêm chờ duyệt' ELSE '' END;
    END IF;
    FOR u IN SELECT private.v1_push_bosses(a.store_id, ARRAY[ev.actor, subj]) LOOP
      PERFORM private.v1_push_add(u, 'punch', ref, txt, sname, '/lich-lam?tab=cham-cong', jsonb_build_object('store', a.store_id), 7200);
    END LOOP;

  ELSIF ev.kind = 'stock' THEN
    SELECT * INTO c FROM public.stock_counts WHERE id = ev.ref AND voided_at IS NULL;
    IF c.id IS NULL THEN RETURN; END IF;
    SELECT s.store_name INTO sname FROM public.stores s WHERE s.id = c.store_id;
    FOR u IN SELECT private.v1_push_bosses(c.store_id, ARRAY[ev.actor]) LOOP
      IF txt IS NULL THEN
        PERFORM private.v1_push_as(u);
        rep := public.brewsip_stock_report(c.store_id, c.work_date);
        PERFORM private.v1_push_as(NULL);
        SELECT count(*) INTO n FROM jsonb_array_elements(rep->'need') x WHERE x->>'why' IS NOT NULL;
        txt := concat_ws(' · ', private.v1_person_label(c.actor_id) || ' gửi lúc ' || private.v1_push_hm(c.at),
          CASE WHEN n > 0 THEN n || ' món cần đặt thêm' ELSE 'chưa món nào cần đặt thêm' END,
          CASE WHEN jsonb_array_length(rep->'missing') > 0 THEN jsonb_array_length(rep->'missing') || ' món chưa đếm' END);
      END IF;
      PERFORM private.v1_push_add(u, 'stock', ref, sname || ' đã kiểm hàng xong', txt, '/kho?tab=hom-nay&date=' || c.work_date, jsonb_build_object('store', c.store_id));
    END LOOP;

  ELSIF ev.kind LIKE 'v\_%' THEN
    SELECT * INTO v FROM public.violation_records WHERE id = ev.ref;
    IF v.id IS NULL THEN RETURN; END IF;
    me := ev.actor;
    -- SQL 77 files in the Owner's name; the Owner did not do it himself.
    IF v.description LIKE 'Hệ thống tự ghi%' THEN me := NULL; END IF;
    SELECT e.full_name, e.user_id INTO who, subj FROM public.employees e WHERE e.id = v.employee_id;
    SELECT s.store_name INTO sname FROM public.stores s WHERE s.id = v.store_id;
    pts := coalesce((v.rule_snapshot->>'point_deduction')::int, 0);
    who2 := coalesce(v.rule_snapshot->>'violation_name', 'Vi phạm');
    txt := who2 || CASE WHEN pts > 0 THEN ' (−' || pts || ' điểm)' ELSE '' END || ' · ngày ' || to_char(v.incident_date, 'DD/MM');
    rep := jsonb_build_object('store', v.store_id, 'tag', 'v-' || v.id);
    IF ev.kind = 'v_new' AND v.status IN ('pending','approved') THEN
      FOR u IN SELECT private.v1_push_bosses(v.store_id, ARRAY[me, subj]) LOOP
        PERFORM private.v1_push_add(u, 'violation', ref, CASE WHEN v.status = 'pending' THEN 'Biên bản chờ duyệt: ' ELSE 'Vi phạm mới: ' END || who, txt || ' · ' || sname, '/vi-pham?id=' || v.id, rep);
      END LOOP;
    ELSIF ev.kind = 'v_explain' THEN
      FOR u IN SELECT private.v1_push_bosses(v.store_id, ARRAY[me, subj]) LOOP
        PERFORM private.v1_push_add(u, 'violation', ref, who || ' vừa giải trình', txt || ' · ' || sname, '/vi-pham?id=' || v.id, rep);
      END LOOP;
    END IF;
    u := private.v1_push_user(v.employee_id);
    IF u IS NOT DISTINCT FROM me THEN RETURN; END IF;
    IF ev.kind = 'v_new' AND v.status = 'pending' THEN
      PERFORM private.v1_push_add(u, 'mine', ref, 'Bạn có biên bản vi phạm đang chờ duyệt', txt || '. Bấm để xem và giải trình.', '/vi-pham?id=' || v.id, rep);
    ELSIF ev.kind IN ('v_new','v_approved') AND v.status = 'approved' THEN
      PERFORM private.v1_push_add(u, 'mine', 'v_approved-' || v.id, 'Bạn bị ghi lỗi vi phạm', txt || '. Bạn có ' || private.v1_explain_days() || ' ngày để giải trình.', '/vi-pham?id=' || v.id, rep);
    ELSIF ev.kind = 'v_rejected' AND v.status = 'rejected' THEN
      PERFORM private.v1_push_add(u, 'mine', ref, 'Biên bản của bạn không bị trừ điểm', who2 || ' · ngày ' || to_char(v.incident_date, 'DD/MM'), '/vi-pham?id=' || v.id, rep);
    END IF;

  ELSIF ev.kind LIKE 'r\_%' THEN
    SELECT * INTO q FROM public.shift_requests WHERE id = ev.ref;
    -- Answered, decided or withdrawn meanwhile: that has its own event.
    IF q.id IS NULL OR 'r_' || q.status <> ev.kind THEN RETURN; END IF;
    SELECT e.full_name INTO who FROM public.employees e WHERE e.id = q.requester_id;
    SELECT e.full_name INTO who2 FROM public.employees e WHERE e.id = q.cover_id;
    SELECT s.store_name INTO sname FROM public.stores s WHERE s.id = q.store_id;
    subj := private.v1_push_user(q.requester_id); other := private.v1_push_user(q.cover_id);
    txt := q.shift_name || ' ' || private.v1_push_day(q.work_date) || ' ' || to_char(q.start_time, 'HH24:MI') || '–' || to_char(q.end_time, 'HH24:MI')
      || CASE WHEN q.kind = 'swap' THEN ' ⇄ ' || q.cover_shift_name || ' ' || private.v1_push_day(q.cover_date) || ' ' || to_char(q.cover_start, 'HH24:MI') || '–' || to_char(q.cover_end, 'HH24:MI') ELSE '' END;
    rep := jsonb_build_object('store', q.store_id, 'tag', 'req-' || q.id);
    IF ev.kind = 'r_waiting_cover' THEN
      PERFORM private.v1_push_add(other, 'mine', ref, who || CASE q.kind WHEN 'swap' THEN ' muốn đổi ca với bạn' ELSE ' nhờ bạn làm hộ' END, txt || '. Bấm để trả lời.', '/lich-lam?tab=xin-nghi', rep || '{"jump":"shift_cover"}');
    ELSIF ev.kind = 'r_pending' THEN
      FOR u IN SELECT private.v1_push_bosses(q.store_id, ARRAY[ev.actor, subj, other]) LOOP
        PERFORM private.v1_push_add(u, 'approve', ref, CASE q.kind WHEN 'leave' THEN who || ' xin nghỉ' WHEN 'swap' THEN who || ' và ' || who2 || ' xin đổi ca' ELSE who || ' nhờ ' || who2 || ' làm hộ' END,
          txt || ' · ' || sname || '. Chờ bạn duyệt.', '/lich-lam?tab=xin-nghi', rep || '{"jump":"shift_request"}');
      END LOOP;
    ELSIF ev.kind = 'r_declined' THEN
      PERFORM private.v1_push_add(subj, 'mine', ref, who2 || CASE q.kind WHEN 'swap' THEN ' không đổi ca được' ELSE ' không làm hộ được' END, txt, '/lich-lam?tab=xin-nghi', rep);
    ELSIF ev.kind IN ('r_approved','r_rejected') THEN
      -- The shifts have moved: this message says so, the next Lưu lịch must not say it again.
      IF ev.kind = 'r_approved' THEN
        PERFORM private.v1_push_schedule_run(w.week_id, NULL, ev.id, ARRAY[q.requester_id, q.cover_id])
          FROM (SELECT DISTINCT x.week_id FROM public.schedule_assignments x WHERE x.id IN (q.assignment_id, q.cover_assignment_id)) w;
      END IF;
      FOR u IN SELECT DISTINCT z FROM unnest(ARRAY[subj, other]) z WHERE z IS NOT NULL AND z IS DISTINCT FROM ev.actor LOOP
        PERFORM private.v1_push_add(u, 'mine', ref, CASE q.kind WHEN 'leave' THEN 'Xin nghỉ' WHEN 'swap' THEN 'Đổi ca' ELSE 'Làm hộ' END || CASE WHEN ev.kind = 'r_approved' THEN ' đã được duyệt' ELSE ' không được duyệt' END,
          txt || CASE WHEN q.kind = 'cover' THEN ' · ' || who2 || ' làm thay ' || who ELSE '' END, '/lich-lam?tab=xin-nghi', rep);
      END LOOP;
    END IF;

  ELSIF ev.kind = 'schedule' THEN
    PERFORM private.v1_push_schedule_run(ev.ref, ev.actor, ev.id);

  ELSIF ev.kind = 'advance' THEN
    SELECT * INTO adv FROM public.salary_advances WHERE id = ev.ref;
    PERFORM private.v1_push_add(private.v1_push_user(adv.employee_id), 'mine', ref, CASE adv.status WHEN 'approved' THEN 'Ứng lương đã được duyệt' ELSE 'Ứng lương không được duyệt' END, 'Bấm để xem chi tiết.', '/bang-luong', jsonb_build_object('store', adv.store_id))
      WHERE adv.status IN ('approved','rejected') AND private.v1_push_user(adv.employee_id) IS DISTINCT FROM ev.actor;

  ELSIF ev.kind LIKE 'pay\_%' THEN
    SELECT * INTO ps FROM public.payroll_sheets WHERE id = ev.ref;
    IF ps.id IS NULL OR 'pay_' || ps.status <> ev.kind THEN RETURN; END IF;
    SELECT s.store_name INTO sname FROM public.stores s WHERE s.id = ps.store_id;
    mon := right(ps.month, 2) || '/' || left(ps.month, 4);
    IF ps.status = 'changes_requested' THEN
      PERFORM private.v1_push_add(ps.prepared_by, 'approve', 'pay-' || ev.id, 'Bảng lương tháng ' || mon || ' cần sửa lại', sname || '. Bấm để xem lý do.', '/bang-luong?month=' || ps.month, jsonb_build_object('store', ps.store_id)) WHERE ps.prepared_by IS DISTINCT FROM ev.actor;
    ELSE
      FOR u IN SELECT DISTINCT private.v1_push_user(l.employee_id) FROM public.payroll_lines l WHERE l.sheet_id = ps.id LOOP
        CONTINUE WHEN u IS NOT DISTINCT FROM ev.actor;
        PERFORM private.v1_push_add(u, 'mine', 'pay-' || ev.id, 'Đã có phiếu lương tháng ' || mon, sname || '. Bấm để xem.', '/bang-luong?month=' || ps.month, jsonb_build_object('store', ps.store_id));
      END LOOP;
    END IF;

  ELSIF ev.kind LIKE 'bonus\_%' THEN
    SELECT * INTO bs FROM public.monthly_bonus_sheets WHERE id = ev.ref;
    IF bs.id IS NULL OR 'bonus_' || bs.status <> ev.kind THEN RETURN; END IF;
    SELECT s.store_name INTO sname FROM public.stores s WHERE s.id = bs.store_id;
    mon := right(bs.month, 2) || '/' || left(bs.month, 4);
    IF bs.status = 'changes_requested' THEN
      PERFORM private.v1_push_add(bs.prepared_by, 'approve', 'bonus-' || ev.id, 'Bảng thưởng tháng ' || mon || ' cần sửa lại', sname || '. Bấm để xem lý do.', '/kpi-thuong?tab=bang-thuong&month=' || bs.month, jsonb_build_object('store', bs.store_id)) WHERE bs.prepared_by IS DISTINCT FROM ev.actor;
    ELSE
      FOR u IN SELECT DISTINCT private.v1_push_user(l.employee_id) FROM public.monthly_bonus_lines l WHERE l.sheet_id = bs.id LOOP
        CONTINUE WHEN u IS NOT DISTINCT FROM ev.actor;
        PERFORM private.v1_push_add(u, 'mine', 'bonus-' || ev.id, 'Đã chốt điểm KPI và thưởng tháng ' || mon, sname || '. Bấm để xem.', '/kpi-thuong?tab=bang-thuong&month=' || bs.month, jsonb_build_object('store', bs.store_id));
      END LOOP;
    END IF;

  ELSIF ev.kind = 'training' THEN
    SELECT * INTO m FROM public.training_materials WHERE id = ev.ref AND status = 'published';
    IF m.id IS NULL THEN RETURN; END IF;
    FOR u, store IN SELECT DISTINCT ON (d.user_id) d.user_id, s.id FROM private.push_devices d CROSS JOIN public.stores s
        WHERE s.is_active AND (m.store_id IS NULL OR s.id = m.store_id OR EXISTS (SELECT 1 FROM public.training_material_stores z WHERE z.material_id = m.id AND z.store_id = s.id))
          AND private.v1_user_role_at(d.user_id, s.id) = ANY(m.target_roles::text[]) AND d.user_id IS DISTINCT FROM ev.actor LOOP
      PERFORM private.v1_push_add(u, 'mine', 'training-' || ev.id, 'Có bài đào tạo mới', m.title, '/dao-tao', jsonb_build_object('store', store));
    END LOOP;

  ELSIF ev.kind IN ('rev_shift','rev_month') THEN
    IF ev.kind = 'rev_shift' THEN
      SELECT * INTO run FROM public.checklist_shift_runs WHERE id = ev.ref;
      store := run.store_id; mon := to_char(run.run_date, 'YYYY-MM');
    ELSE
      SELECT * INTO k FROM public.revenue_kpis WHERE id = ev.ref;
      store := k.store_id; mon := k.month;
    END IF;
    IF store IS NULL THEN RETURN; END IF;
    SELECT s.store_name INTO sname FROM public.stores s WHERE s.id = store;
    cfg := private.v1_bonus_settings(store, mon);
    IF run.id IS NOT NULL AND run.run_date >= private.v1_now_vn()::date - 2 THEN
      SELECT d.shift_revenue INTO actual FROM public.shift_run_details d WHERE d.run_id = run.id;
      target := (cfg->>CASE WHEN run.shift ILIKE '%tối%' THEN 'shift_target_evening' ELSE 'shift_target' END)::numeric;
      IF target > 0 AND actual >= target THEN
        FOR u IN SELECT private.v1_push_bosses(store, ARRAY[ev.actor]) LOOP
          PERFORM private.v1_push_add(u, 'revenue', ref, sname || ': ' || private.v1_push_shift(run.shift) || ' đạt mục tiêu doanh thu', private.v1_push_day(run.run_date), '/kpi-thuong?tab=doanh-thu-ca', jsonb_build_object('store', store));
        END LOOP;
      END IF;
    END IF;
    -- The month: the same figures as the bonus sheet (85).
    SELECT * INTO k FROM public.revenue_kpis x WHERE x.store_id = store AND x.month = mon;
    target := CASE WHEN k.target_status = 'approved' THEN k.target_revenue ELSE (cfg->>'revenue_target')::numeric END;
    actual := coalesce(k.actual_revenue, private.v1_shift_revenue_month(store, (mon || '-01')::date, ((mon || '-01')::date + interval '1 month')::date));
    IF target > 0 AND actual >= target AND mon >= to_char(private.v1_now_vn() - interval '1 month', 'YYYY-MM') THEN
      INSERT INTO private.push_once(key) VALUES ('month-' || store || '-' || mon) ON CONFLICT DO NOTHING;
      IF FOUND THEN
        FOR u IN SELECT private.v1_push_bosses(store) LOOP
          PERFORM private.v1_push_add(u, 'revenue', 'month-' || store || '-' || mon, sname || ' đạt mục tiêu doanh thu tháng ' || right(mon, 2), 'Bấm để xem KPI & Thưởng.', '/kpi-thuong?month=' || mon, jsonb_build_object('store', store));
        END LOOP;
      END IF;
    END IF;
  END IF;
END $$;

-- ---------------------------------------------------------------- what depends on the clock
CREATE FUNCTION private.v1_push_clock() RETURNS void LANGUAGE plpgsql SET search_path TO '' AS $$
DECLARE r record; vn timestamp := private.v1_now_vn(); today date := vn::date; wk date := private.v1_next_week(); slot int; pts int;
BEGIN
  -- 30 minutes before a shift, unless it follows straight on from the one before or they are already in.
  FOR r IN SELECT a.*, e.user_id, s.store_name FROM public.schedule_assignments a
      JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published'
      JOIN public.employees e ON e.id = a.employee_id AND e.status = 'active' JOIN public.stores s ON s.id = a.store_id
      WHERE a.work_date = today AND a.leave_reason IS NULL AND a.start_time > vn::time AND a.start_time <= vn::time + interval '30 minutes' AND vn::time < time '23:30'
        AND EXISTS (SELECT 1 FROM private.push_devices d WHERE d.user_id = e.user_id)
        AND NOT EXISTS (SELECT 1 FROM public.schedule_assignments b WHERE b.employee_id = a.employee_id AND b.work_date = a.work_date AND b.id <> a.id
          AND b.leave_reason IS NULL AND b.end_time <= a.start_time AND b.end_time >= a.start_time - interval '15 minutes')
        AND NOT EXISTS (SELECT 1 FROM public.attendance_records y WHERE y.employee_id = a.employee_id AND y.work_date = a.work_date
          AND (y.assignment_id = a.id OR y.check_out_at IS NULL)) LOOP
    PERFORM private.v1_push_add(r.user_id, 'schedule', 'start-' || r.id, 'Sắp vào ' || private.v1_push_shift(r.shift_name) || ' lúc ' || to_char(r.start_time, 'HH24:MI'),
      r.store_name || '. Đến quán nhớ quét mã QR ở quầy để Vào ca.', '/cham-cong', jsonb_build_object('store', r.store_id), 1800);
  END LOOP;
  -- 15 minutes after the end without Ra ca.
  FOR r IN SELECT a.*, e.user_id, s.store_name FROM public.attendance_records a
      JOIN public.employees e ON e.id = a.employee_id AND e.status = 'active' JOIN public.stores s ON s.id = a.store_id
      WHERE a.work_date >= today - 1 AND a.check_in_at IS NOT NULL AND a.check_out_at IS NULL AND a.sched_end IS NOT NULL
        AND private.v1_vn_ts(a.work_date, a.sched_end) BETWEEN now() - interval '75 minutes' AND now() - interval '15 minutes'
        AND EXISTS (SELECT 1 FROM private.push_devices d WHERE d.user_id = e.user_id)
        AND NOT EXISTS (SELECT 1 FROM public.schedule_assignments b JOIN public.schedule_weeks w ON w.id = b.week_id AND w.status = 'published'
          WHERE b.employee_id = a.employee_id AND b.work_date = a.work_date
          AND b.leave_reason IS NULL AND b.start_time >= a.sched_end AND b.start_time <= a.sched_end + interval '15 minutes') LOOP
    PERFORM private.v1_push_add(r.user_id, 'schedule', 'leave-' || r.id, 'Bạn chưa Ra ca', r.store_name || ': ' || private.v1_push_shift(r.shift_name) || ' hết lúc ' || to_char(r.sched_end, 'HH24:MI')
      || '. Quét mã QR ở quầy để Ra ca. Nếu đã về, nhắn Quản lý ghi giờ ra.', '/cham-cong', jsonb_build_object('store', r.store_id), 3600);
  END LOOP;
  -- Next week's shifts: Thursday 10:00 and Friday 17:00 to whoever has registered nowhere.
  slot := CASE WHEN extract(isodow FROM vn) = 4 AND extract(hour FROM vn) IN (10, 11) THEN 1 WHEN extract(isodow FROM vn) = 5 AND extract(hour FROM vn) IN (17, 18) THEN 2 END;
  IF slot IS NOT NULL THEN
    FOR r IN SELECT e.id, e.user_id, e.store_id FROM public.employees e JOIN public.stores s ON s.id = e.store_id AND s.is_active
        WHERE e.status = 'active' AND coalesce(e.start_date, wk) <= wk AND EXISTS (SELECT 1 FROM private.push_devices d WHERE d.user_id = e.user_id)
          AND private.v1_off_applies(e.id) AND EXISTS (SELECT 1 FROM public.shift_types t WHERE t.store_id = e.store_id AND t.is_active)
          AND NOT EXISTS (SELECT 1 FROM public.shift_registrations g WHERE g.employee_id = e.id AND g.work_date BETWEEN wk AND wk + 6) LOOP
      pts := private.v1_reg_miss_points(r.id, wk);
      PERFORM private.v1_push_add(r.user_id, 'schedule', 'reg-' || wk || '-' || slot, CASE slot WHEN 1 THEN 'Bạn chưa đăng ký ca tuần sau' ELSE 'Hôm nay hết hạn đăng ký ca' END,
        'Tuần ' || to_char(wk, 'DD/MM') || '–' || to_char(wk + 6, 'DD/MM') || ', hạn 23:59 thứ Sáu.' || CASE WHEN pts > 0 THEN ' Không đăng ký ca nào bị trừ ' || pts || ' điểm.' ELSE '' END,
        '/lich-lam?tab=dang-ky', jsonb_build_object('store', r.store_id, 'tag', 'reg-' || wk));
    END LOOP;
  END IF;
END $$;

-- What waits for a decision: say so when a line of "Việc cần bạn duyệt" grows. Violations and shift requests have their own messages.
CREATE FUNCTION private.v1_push_inbox_run() RETURNS void LANGUAGE plpgsql SET search_path TO '' AS $$
DECLARE u uuid; ready boolean; box jsonb; x jsonb; was int; nm text;
BEGIN
  FOR u IN SELECT DISTINCT d.user_id FROM private.push_devices d WHERE private.v1_user_top_rank(d.user_id) >= 30 AND private.v1_push_can(d.user_id) LOOP
    PERFORM private.v1_push_as(u);
    box := public.brewsip_approval_inbox()->'items';
    PERFORM private.v1_push_as(NULL);
    INSERT INTO private.push_prefs(user_id) VALUES (u) ON CONFLICT DO NOTHING;
    SELECT p.inbox_ready INTO ready FROM private.push_prefs p WHERE p.user_id = u;
    FOR x IN SELECT * FROM jsonb_array_elements(box) LOOP
      CONTINUE WHEN x->>'kind' IN ('violation','shift_request');
      SELECT i.n INTO was FROM private.push_inbox i WHERE i.user_id = u AND i.kind = x->>'kind' AND i.store = coalesce(x->>'store_id', '');
      nm := CASE x->>'kind' WHEN 'no_count' THEN 'Chưa kiểm hàng cuối ngày' WHEN 'attendance' THEN 'Chấm công cần xử lý' WHEN 'make_up' THEN 'Cần xếp lịch bù'
        WHEN 'advance' THEN 'Ứng lương chờ duyệt' WHEN 'payroll' THEN 'Bảng lương chờ duyệt' WHEN 'bonus_sheet' THEN 'Bảng thưởng tháng chờ duyệt'
        WHEN 'kpi_target' THEN 'Mục tiêu doanh thu chờ duyệt' WHEN 'kpi_split' THEN 'Chia thưởng doanh thu chờ duyệt' WHEN 'raise' THEN 'Đề xuất tăng lương chờ duyệt'
        WHEN 'training' THEN 'Bài đào tạo chờ duyệt' WHEN 'checklist_review' THEN 'Checklist chờ kết luận trách nhiệm' WHEN 'checklist_stuck' THEN 'Việc checklist tồn quá 1 ngày'
        WHEN 'initiative' THEN 'Chờ xét điểm chủ động' END;
      IF ready AND nm IS NOT NULL AND (x->>'count')::int > coalesce(was, 0) THEN
        PERFORM private.v1_push_add(u, 'approve', 'box-' || (x->>'kind') || '-' || coalesce(x->>'store_id', '') || '-' || extract(epoch FROM now())::bigint, nm,
          concat_ws(' · ', x->>'store_name', (x->>'count') || ' việc', x->>'note'), '/',
          jsonb_build_object('store', x->>'store_id', 'kind', x->>'kind', 'note', x->>'note', 'tag', 'box-' || (x->>'kind') || '-' || coalesce(x->>'store_id', '')));
      END IF;
    END LOOP;
    DELETE FROM private.push_inbox i WHERE i.user_id = u;
    INSERT INTO private.push_inbox SELECT u, y->>'kind', coalesce(y->>'store_id', ''), (y->>'count')::int FROM jsonb_array_elements(box) y;
    UPDATE private.push_prefs SET inbox_ready = true WHERE user_id = u AND NOT inbox_ready;
  END LOOP;
END $$;

-- ---------------------------------------------------------------- once a minute
CREATE FUNCTION private.v1_push_poke() RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE c private.push_config;
BEGIN
  SELECT * INTO c FROM private.push_config;
  IF c.url IS NULL OR to_regnamespace('net') IS NULL THEN RETURN; END IF;
  EXECUTE 'SELECT net.http_post(url := $1, body := ''{}''::jsonb, headers := $2, timeout_milliseconds := 20000)'
    USING c.url, jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', c.secret);
END $$;
CREATE FUNCTION private.v1_push_tick() RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE ev private.push_events; vn timestamp := private.v1_now_vn(); msg text;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtextextended('brewsip-push', 0)) THEN RETURN; END IF;
  IF extract(hour FROM vn) >= 6 THEN
    FOR ev IN SELECT * FROM private.push_events e WHERE e.done_at IS NULL AND e.run_at <= now() ORDER BY e.id LIMIT 200 LOOP
      msg := NULL;
      BEGIN PERFORM private.v1_push_handle(ev);
      EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 500); RAISE WARNING 'push event % %: %', ev.id, ev.kind, SQLERRM; END;
      PERFORM private.v1_push_as(NULL);
      UPDATE private.push_events SET done_at = now(), error = msg WHERE id = ev.id;
    END LOOP;
    BEGIN PERFORM private.v1_push_clock();
    EXCEPTION WHEN OTHERS THEN RAISE WARNING 'push clock: %', SQLERRM; END;
    IF extract(minute FROM vn)::int % 5 = 0 THEN
      BEGIN PERFORM private.v1_push_inbox_run();
      EXCEPTION WHEN OTHERS THEN RAISE WARNING 'push inbox: %', SQLERRM; END;
      PERFORM private.v1_push_as(NULL);
    END IF;
  ELSIF extract(hour FROM vn) = 3 AND extract(minute FROM vn) = 0 THEN
    DELETE FROM private.push_queue WHERE created_at < now() - interval '14 days';
    DELETE FROM private.push_events WHERE done_at < now() - interval '14 days';
    -- A line a minute would fill the log of pg_cron; only this job's own lines.
    IF to_regclass('cron.job_run_details') IS NOT NULL THEN
      EXECUTE $q$DELETE FROM cron.job_run_details d USING cron.job j WHERE j.jobid = d.jobid AND j.jobname = 'brewsip-push' AND d.end_time < now() - interval '1 day'$q$;
    END IF;
  END IF;
  IF EXISTS (SELECT 1 FROM private.push_queue q WHERE q.sent_at IS NULL AND q.tries < 3 AND q.created_at > now() - interval '1 hour'
      AND (q.claimed_at IS NULL OR q.claimed_at < now() - interval '2 minutes')) THEN
    PERFORM private.v1_push_poke();
  END IF;
END $$;

-- ---------------------------------------------------------------- the edge function's side (service role + secret)
CREATE FUNCTION public.brewsip_push_claim(_secret text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE c private.push_config; items jsonb;
BEGIN
  SELECT * INTO c FROM private.push_config;
  IF _secret IS DISTINCT FROM c.secret THEN RAISE EXCEPTION 'no' USING ERRCODE = '42501'; END IF;
  WITH z AS (UPDATE private.push_queue q SET claimed_at = now(), tries = q.tries + 1
    WHERE q.id IN (SELECT y.id FROM private.push_queue y WHERE y.sent_at IS NULL AND y.tries < 3 AND y.created_at > now() - interval '1 hour'
      AND (y.claimed_at IS NULL OR y.claimed_at < now() - interval '2 minutes') ORDER BY y.id LIMIT 100 FOR UPDATE SKIP LOCKED) RETURNING q.*)
  SELECT jsonb_agg(jsonb_build_object('id', z.id, 'payload', z.payload, 'ttl', z.ttl, 'endpoint', d.endpoint, 'p256dh', d.p256dh, 'auth', d.auth) ORDER BY z.id)
    INTO items FROM z JOIN private.push_devices d ON d.id = z.device_id;
  RETURN jsonb_build_object('public_key', c.public_key, 'private_key', c.private_key, 'items', coalesce(items, '[]'));
END $$;
-- Made once, by the edge function, so the private key is never seen by anybody. The first one stays.
-- (WHERE one: the API refuses an UPDATE without WHERE.)
CREATE FUNCTION public.brewsip_push_keys(_secret text, _public text, _private jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE c private.push_config;
BEGIN
  SELECT * INTO c FROM private.push_config FOR UPDATE;
  IF _secret IS DISTINCT FROM c.secret THEN RAISE EXCEPTION 'no' USING ERRCODE = '42501'; END IF;
  IF c.public_key IS NULL THEN UPDATE private.push_config SET public_key = _public, private_key = _private WHERE one RETURNING * INTO c; END IF;
  RETURN jsonb_build_object('public_key', c.public_key, 'private_key', c.private_key);
END $$;
CREATE FUNCTION public.brewsip_push_done(_secret text, _results jsonb) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF _secret IS DISTINCT FROM (SELECT c.secret FROM private.push_config c) THEN RAISE EXCEPTION 'no' USING ERRCODE = '42501'; END IF;
  UPDATE private.push_queue q SET sent_at = CASE WHEN (x->>'ok')::boolean THEN now() END, error = left(x->>'error', 300)
    FROM jsonb_array_elements(_results) x WHERE q.id = (x->>'id')::bigint;
  -- The phone says this address is gone (notices switched off, app removed).
  DELETE FROM private.push_devices d USING private.push_queue q, jsonb_array_elements(_results) x
    WHERE q.id = (x->>'id')::bigint AND (x->>'gone')::boolean AND d.id = q.device_id;
END $$;

-- ---------------------------------------------------------------- the app's side
CREATE FUNCTION public.brewsip_push_state(_endpoint text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE me uuid := auth.uid();
BEGIN
  IF me IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản không hoạt động' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object('key', (SELECT c.public_key FROM private.push_config c),
    'on', EXISTS (SELECT 1 FROM private.push_devices d WHERE d.user_id = me AND d.endpoint = _endpoint),
    'devices', (SELECT count(*) FROM private.push_devices d WHERE d.user_id = me),
    'off', coalesce((SELECT to_jsonb(p.off) FROM private.push_prefs p WHERE p.user_id = me), '[]'),
    'groups', CASE WHEN private.v1_user_top_rank(me) >= 30 THEN '["punch","stock","violation","revenue","approve","schedule","mine"]'::jsonb ELSE '["schedule","mine"]'::jsonb END);
END $$;
CREATE FUNCTION public.brewsip_push_save(_endpoint text, _p256dh text, _auth text, _agent text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE me uuid := auth.uid();
BEGIN
  IF me IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản không hoạt động' USING ERRCODE = '42501'; END IF;
  -- Only the push services of the phones and browsers: the server posts to this address.
  IF _endpoint IS NULL OR length(_endpoint) > 1000 OR _endpoint !~ '^https://(fcm\.googleapis\.com|([a-z0-9-]+\.)*push\.apple\.com|([a-z0-9-]+\.)*push\.services\.mozilla\.com|([a-z0-9-]+\.)*notify\.windows\.com)/'
     OR _p256dh !~ '^[A-Za-z0-9_-]{87}$' OR _auth !~ '^[A-Za-z0-9_-]{22}$' THEN RAISE EXCEPTION 'Máy này không nhận được thông báo'; END IF;
  INSERT INTO private.push_prefs(user_id) VALUES (me) ON CONFLICT DO NOTHING;
  -- First phone (again): what already waits is on Tổng quan, only tell about new things.
  IF NOT EXISTS (SELECT 1 FROM private.push_devices d WHERE d.user_id = me) THEN UPDATE private.push_prefs SET inbox_ready = false WHERE user_id = me; END IF;
  -- A phone belongs to whoever is signed in on it now; messages waiting for the person before are dropped.
  DELETE FROM private.push_devices d WHERE d.endpoint = _endpoint AND d.user_id <> me;
  INSERT INTO private.push_devices(user_id, endpoint, p256dh, auth, agent) VALUES (me, _endpoint, _p256dh, _auth, left(_agent, 300))
  ON CONFLICT (endpoint) DO UPDATE SET p256dh = EXCLUDED.p256dh, auth = EXCLUDED.auth, agent = EXCLUDED.agent, seen_at = now();
  DELETE FROM private.push_devices d WHERE d.user_id = me AND d.id NOT IN (SELECT y.id FROM private.push_devices y WHERE y.user_id = me ORDER BY y.seen_at DESC LIMIT 10);
END $$;
CREATE FUNCTION public.brewsip_push_remove(_endpoint text) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path TO '' AS $$
  DELETE FROM private.push_devices d WHERE d.user_id = auth.uid() AND d.endpoint = _endpoint $$;
CREATE FUNCTION public.brewsip_push_prefs(_off text[]) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản không hoạt động' USING ERRCODE = '42501'; END IF;
  IF NOT coalesce(_off, '{}') <@ ARRAY['punch','stock','violation','revenue','approve','schedule','mine'] THEN RAISE EXCEPTION 'Loại thông báo không hợp lệ'; END IF;
  INSERT INTO private.push_prefs(user_id, off) VALUES (auth.uid(), coalesce(_off, '{}')) ON CONFLICT (user_id) DO UPDATE SET off = EXCLUDED.off;
END $$;
-- "Gửi thử": to this phone only, at once.
CREATE FUNCTION public.brewsip_push_test(_endpoint text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản không hoạt động' USING ERRCODE = '42501'; END IF;
  INSERT INTO private.push_queue(device_id, key, payload, ttl)
  SELECT d.id, 'test-' || (extract(epoch FROM now())::bigint / 10), '{"title":"Brewsip","body":"Thông báo đã bật trên máy này.","url":"/thong-bao","tag":"test"}', 600
  FROM private.push_devices d WHERE d.user_id = auth.uid() AND d.endpoint = _endpoint ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN RAISE EXCEPTION 'Vừa gửi thử rồi, chờ vài giây rồi bấm lại'; END IF;
  PERFORM private.v1_push_poke();
END $$;

-- ---------------------------------------------------------------- who may call what
REVOKE ALL ON FUNCTION private.v1_push_as(uuid), private.v1_push_day(date), private.v1_push_hm(timestamptz), private.v1_push_shift(text), private.v1_push_can(uuid),
  private.v1_push_bosses(uuid, uuid[]), private.v1_push_user(uuid), private.v1_push_add(uuid, text, text, text, text, text, jsonb, int), private.v1_push_note(),
  private.v1_push_shifts(uuid), private.v1_push_list(text[]), private.v1_push_schedule_run(uuid, uuid, bigint, uuid[]), private.v1_push_handle(private.push_events),
  private.v1_push_clock(), private.v1_push_inbox_run(), private.v1_push_poke(), private.v1_push_tick() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.brewsip_push_claim(text), public.brewsip_push_keys(text, text, jsonb), public.brewsip_push_done(text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_push_claim(text), public.brewsip_push_keys(text, text, jsonb), public.brewsip_push_done(text, jsonb) TO service_role;
REVOKE ALL ON FUNCTION public.brewsip_push_state(text), public.brewsip_push_save(text, text, text, text), public.brewsip_push_remove(text), public.brewsip_push_prefs(text[]), public.brewsip_push_test(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_push_state(text), public.brewsip_push_save(text, text, text, text), public.brewsip_push_remove(text), public.brewsip_push_prefs(text[]), public.brewsip_push_test(text) TO authenticated;

-- Schedules already out were seen in the app: only what changes from now on is told.
INSERT INTO private.push_schedule SELECT w.id, x.employee_id, x.shifts FROM public.schedule_weeks w CROSS JOIN LATERAL private.v1_push_shifts(w.id) x WHERE w.status = 'published' AND w.week_start >= current_date - 14;

DO $do$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'pg_net') THEN CREATE EXTENSION IF NOT EXISTS pg_net; END IF;
  IF EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'pg_cron') THEN
    CREATE EXTENSION IF NOT EXISTS pg_cron;
    PERFORM cron.schedule('brewsip-push', '* * * * *', 'select private.v1_push_tick()');
  END IF;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
