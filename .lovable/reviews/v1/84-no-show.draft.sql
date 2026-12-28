-- 84: "Tự ý bỏ ca" (Owner 2026-12-28: "Tự ý bỏ ca là một lỗi nặng… nó cũng sẽ ảnh hưởng đến xét tăng lương", and for a one-off
-- like oversleeping with a dead phone: "có bị đánh đổi quá nhiều không").
-- * Chấm công, a published shift that is over with no Vào ca: Quản lý trở lên press "Tự ý bỏ ca" (never automatic, a missing punch may be
--   a forgotten one). A violation is filed already approved, through the same door as "Đi muộn không phép" (37).
-- * First time: rule "Tự ý bỏ ca (lần đầu)". Another one within 3 months: rule "Tự ý bỏ ca (tái phạm)". Points are the rules' own (15 and 30),
--   changed in Vi phạm → Quy định. Several shifts missed on one day are one violation.
-- * A genuine reason: "Nghỉ có phép" as before, no points. Doing that later, typing the hours, handing the shift to somebody else, or
--   "Hủy trừ điểm" after an explanation takes the mark and its points back.
-- * Raise suggestion (52): two no-shows within 3 months = no suggestion for 3 months after the last one (raise_settings.no_show_months, Owner
--   edits it on Xét tăng lương; 0 = off). One alone blocks nothing by itself. People may still propose; the approver sees the reason.
--   A report written by hand with a rule named "… bỏ ca …" counts too.
-- No existing data is changed; the app before this keeps working.
-- Rollback: 84-no-show.rollback.draft.sql
BEGIN;
ALTER TABLE public.schedule_assignments
  ADD COLUMN no_show_violation_id uuid REFERENCES public.violation_records(id),
  ADD COLUMN no_show_note text,
  ADD COLUMN no_show_by uuid,
  ADD COLUMN no_show_at timestamptz;
CREATE INDEX schedule_assignments_no_show ON public.schedule_assignments(no_show_violation_id) WHERE no_show_violation_id IS NOT NULL;
ALTER TABLE public.raise_settings ADD COLUMN no_show_months int NOT NULL DEFAULT 3 CHECK (no_show_months BETWEEN 0 AND 12);

-- Within how long a second no-show is "tái phạm".
CREATE FUNCTION private.v1_no_show_window() RETURNS interval LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$ SELECT interval '3 months' $$;

-- Days with an approved no-show, marked here or reported by hand.
CREATE FUNCTION private.v1_no_show_days(_employee uuid) RETURNS SETOF date LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT DISTINCT v.incident_date FROM public.violation_records v
  WHERE v.employee_id=_employee AND v.status='approved' AND lower(v.rule_snapshot->>'violation_name') LIKE '%bỏ ca%' $$;

-- Is a no-show on this day a repeat? Looks both ways, so marking an older day last gives the same result.
CREATE FUNCTION private.v1_no_show_repeat(_employee uuid, _date date) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM private.v1_no_show_days(_employee) d
    WHERE d <> _date AND greatest(d, _date) <= least(d, _date) + private.v1_no_show_window()) $$;

CREATE FUNCTION private.v1_no_show_rule(_store uuid, _repeat boolean) RETURNS public.violation_rules LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT v FROM public.violation_rules v WHERE v.active AND (v.store_id=_store OR v.store_id IS NULL)
    AND lower(v.violation_name) LIKE '%bỏ ca%' AND (lower(v.violation_name) LIKE '%tái phạm%') = _repeat
  ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1 $$;

-- NULL = no block. `until` is the last day without a suggestion.
CREATE FUNCTION private.v1_no_show_block(_employee uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT jsonb_build_object('before', z.p, 'last', z.d, 'until', z.til) FROM (
    SELECT x.d, x.p, (x.d + make_interval(months => (SELECT s.no_show_months FROM public.raise_settings s)))::date AS til
    FROM (SELECT d, lag(d) OVER (ORDER BY d) AS p FROM private.v1_no_show_days(_employee) d) x
    WHERE x.d <= x.p + private.v1_no_show_window() ORDER BY x.d DESC LIMIT 1) z
  WHERE z.til > z.d AND private.v1_now_vn()::date <= z.til $$;

-- Takes the points back once no other shift of that day still stands on the same violation.
CREATE FUNCTION private.v1_no_show_drop(_violation uuid, _assignment uuid, _why text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.schedule_assignments a WHERE a.no_show_violation_id=_violation AND a.id<>_assignment) THEN RETURN; END IF;
  PERFORM set_config('brewsip.late_violation', _violation::text, true);
  UPDATE public.violation_records SET status='rejected', decision_reason=left('Hủy: ' || _why, 1000) WHERE id=_violation AND status='approved';
  PERFORM set_config('brewsip.late_violation', '', true);
END $$;

-- Every way a marked shift stops being a no-show.
CREATE FUNCTION private.v1_no_show_shift() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'Ca % ngày % đã ghi "Tự ý bỏ ca". Bỏ đánh dấu ở Chấm công trước khi xóa ca.', OLD.shift_name, to_char(OLD.work_date,'DD/MM');
  END IF;
  IF NEW.no_show_violation_id IS NOT DISTINCT FROM OLD.no_show_violation_id AND (NEW.leave_reason IS NOT NULL OR NEW.employee_id<>OLD.employee_id) THEN
    PERFORM private.v1_no_show_drop(OLD.no_show_violation_id, OLD.id,
      CASE WHEN NEW.employee_id<>OLD.employee_id THEN 'ca đã chuyển cho người khác' ELSE 'quản lý ghi nghỉ có phép (' || NEW.leave_reason || ')' END);
    NEW.no_show_violation_id := NULL; NEW.no_show_note := NULL; NEW.no_show_by := NULL; NEW.no_show_at := NULL;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_no_show_shift BEFORE UPDATE OR DELETE ON public.schedule_assignments
  FOR EACH ROW WHEN (OLD.no_show_violation_id IS NOT NULL) EXECUTE FUNCTION private.v1_no_show_shift();

CREATE FUNCTION private.v1_no_show_punched() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE vid uuid;
BEGIN
  SELECT a.no_show_violation_id INTO vid FROM public.schedule_assignments a WHERE a.id=NEW.assignment_id AND a.no_show_violation_id IS NOT NULL;
  IF vid IS NOT NULL THEN
    PERFORM private.v1_no_show_drop(vid, NEW.assignment_id, 'ca này đã có giờ vào ca');
    UPDATE public.schedule_assignments SET no_show_violation_id=NULL, no_show_note=NULL, no_show_by=NULL, no_show_at=NULL WHERE id=NEW.assignment_id;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_no_show_punched AFTER INSERT OR UPDATE OF assignment_id, check_in_at ON public.attendance_records
  FOR EACH ROW WHEN (NEW.assignment_id IS NOT NULL AND NEW.check_in_at IS NOT NULL) EXECUTE FUNCTION private.v1_no_show_punched();

-- For one row of Chấm công: the mark, or what pressing the button would cost. NULL while the shift is not over, was worked or excused.
CREATE FUNCTION private.v1_no_show_json(a public.schedule_assignments) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT CASE
    WHEN a.no_show_violation_id IS NOT NULL THEN (SELECT jsonb_build_object('marked', true, 'points', (v.rule_snapshot->>'point_deduction')::int,
        'repeat', lower(v.rule_snapshot->>'violation_name') LIKE '%tái phạm%', 'note', a.no_show_note, 'by_name', private.v1_person_label(a.no_show_by))
      FROM public.violation_records v WHERE v.id=a.no_show_violation_id)
    WHEN a.leave_reason IS NULL AND now() >= private.v1_vn_ts(a.work_date, a.end_time) AND NOT private.v1_is_self(a.employee_id)
      AND NOT EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL)
    THEN (SELECT jsonb_build_object('marked', false, 'repeat', x.again, 'points', (private.v1_no_show_rule(e.store_id, x.again)).point_deduction)
      FROM public.employees e CROSS JOIN LATERAL (SELECT private.v1_no_show_repeat(e.id, a.work_date) AS again) x WHERE e.id=a.employee_id) END $$;

CREATE FUNCTION public.brewsip_attendance_no_show(_assignment uuid, _mark boolean, _note text DEFAULT '') RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a public.schedule_assignments; e public.employees; rule public.violation_rules; vid uuid; again boolean; at_store uuid;
  why text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  SELECT * INTO a FROM public.schedule_assignments WHERE id=_assignment;
  IF NOT FOUND OR NOT private.v1_sched_admin(a.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được ghi tự ý bỏ ca' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_not_self(a.employee_id);
  PERFORM private.v1_require_open(a.store_id, a.work_date);
  IF length(coalesce(why,'')) > 500 THEN RAISE EXCEPTION 'Ghi chú tối đa 500 ký tự'; END IF;
  -- One at a time per person: two shifts of one day must end up on one violation.
  SELECT * INTO e FROM public.employees WHERE id=a.employee_id FOR UPDATE;
  SELECT * INTO a FROM public.schedule_assignments WHERE id=_assignment FOR UPDATE;
  IF NOT coalesce(_mark, false) THEN
    IF a.no_show_violation_id IS NULL THEN RETURN; END IF;
    PERFORM private.v1_no_show_drop(a.no_show_violation_id, a.id, 'quản lý bỏ đánh dấu tự ý bỏ ca' || coalesce(' (' || why || ')', ''));
    UPDATE public.schedule_assignments SET no_show_violation_id=NULL, no_show_note=NULL, no_show_by=NULL, no_show_at=NULL WHERE id=a.id;
    RETURN;
  END IF;
  IF a.no_show_violation_id IS NOT NULL THEN RETURN; END IF;
  PERFORM private.v1_att_roll(a.employee_id); -- "nối ca" may still owe this shift its punch
  IF NOT EXISTS (SELECT 1 FROM public.schedule_weeks w WHERE w.id=a.week_id AND w.status='published') THEN RAISE EXCEPTION 'Lịch tuần này chưa công bố'; END IF;
  IF now() < private.v1_vn_ts(a.work_date, a.end_time) THEN RAISE EXCEPTION 'Ca này chưa kết thúc'; END IF;
  IF a.leave_reason IS NOT NULL THEN RAISE EXCEPTION 'Ca này đã ghi nghỉ có phép'; END IF;
  IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL) THEN
    RAISE EXCEPTION 'Ca này đã có giờ vào ca. Đến trễ thì tính là đi muộn, không phải bỏ ca.'; END IF;
  SELECT x.no_show_violation_id INTO vid FROM public.schedule_assignments x
   WHERE x.employee_id=a.employee_id AND x.work_date=a.work_date AND x.no_show_violation_id IS NOT NULL LIMIT 1;
  IF vid IS NULL THEN
    IF EXISTS (SELECT 1 FROM public.violation_records v WHERE v.employee_id=e.id AND v.incident_date=a.work_date AND v.status IN ('pending','approved')
        AND lower(v.rule_snapshot->>'violation_name') LIKE '%bỏ ca%') THEN
      RAISE EXCEPTION 'Đã có biên bản bỏ ca của người này trong ngày %. Xem ở trang Vi phạm.', to_char(a.work_date,'DD/MM'); END IF;
    again := private.v1_no_show_repeat(e.id, a.work_date);
    -- The person's main store, as for late arrivals; the store of the shift when this manager has no role there.
    at_store := CASE WHEN private.has_store_role(e.store_id, ARRAY['manager']::public.app_role[]) THEN e.store_id ELSE a.store_id END;
    rule := private.v1_no_show_rule(at_store, again);
    IF rule.id IS NULL THEN
      RAISE EXCEPTION 'Cửa hàng chưa có lỗi "Tự ý bỏ ca (%)". Vào Vi phạm → Quy định để thêm hoặc bật lại.', CASE WHEN again THEN 'tái phạm' ELSE 'lần đầu' END; END IF;
    vid := gen_random_uuid();
    PERFORM set_config('brewsip.late_violation', vid::text, true);
    INSERT INTO public.violation_records(id, employee_id, store_id, violation_rule_id, incident_date, description, evidence_urls, decision_reason)
    VALUES (vid, e.id, at_store, rule.id, a.work_date,
      format('Tự ý bỏ ca%s: %s %s–%s, không vào ca và không báo.', CASE WHEN again THEN ' (tái phạm trong 3 tháng)' ELSE '' END, a.shift_name,
        to_char(a.start_time,'HH24:MI'), to_char(a.end_time,'HH24:MI')) || coalesce(' Ghi chú: ' || why, ''),
      ARRAY[]::text[], 'Tự duyệt khi quản lý ghi tự ý bỏ ca');
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  UPDATE public.schedule_assignments SET no_show_violation_id=vid, no_show_note=why, no_show_by=auth.uid(), no_show_at=now() WHERE id=a.id;
END $$;

REVOKE ALL ON FUNCTION private.v1_no_show_window(), private.v1_no_show_days(uuid), private.v1_no_show_repeat(uuid,date), private.v1_no_show_rule(uuid,boolean),
  private.v1_no_show_block(uuid), private.v1_no_show_drop(uuid,uuid,text), private.v1_no_show_shift(), private.v1_no_show_punched(),
  private.v1_no_show_json(public.schedule_assignments), public.brewsip_attendance_no_show(uuid,boolean,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_attendance_no_show(uuid,boolean,text) TO authenticated;

-- Small additions to five existing functions, by exact text; stops if one is not the expected version.
DO $do$ DECLARE x record; d text; BEGIN
  FOR x IN SELECT * FROM (VALUES
    ('public.brewsip_attendance_day(uuid,date)', $a$'leave_reason', a.leave_reason,$a$, $b$'leave_reason', a.leave_reason, 'no_show', private.v1_no_show_json(a),$b$),
    ('public.brewsip_approval_inbox()', $a$a.leave_reason IS NULL AND NOT private.v1_is_self(a.employee_id)$a$,
      $b$a.leave_reason IS NULL AND a.no_show_violation_id IS NULL AND NOT private.v1_is_self(a.employee_id)$b$),
    ('public.brewsip_violation_cancel(uuid,text,timestamptz)', $a$ WHERE early_violation_id=v.id AND early_status='unexcused';
$a$, $b$ WHERE early_violation_id=v.id AND early_status='unexcused';
 UPDATE public.schedule_assignments SET leave_reason=left('Chấp nhận giải trình: ' || why, 500), leave_by=auth.uid(), leave_at=now()
 WHERE no_show_violation_id=v.id;
$b$),
    ('private.v1_raise_suggest(uuid,jsonb)', $a$(SELECT private.v1_last_raise(e.id) AS d) lr
$a$, $b$(SELECT private.v1_last_raise(e.id) AS d) lr
  CROSS JOIN LATERAL (SELECT private.v1_no_show_block(e.id) AS b) ns
$b$),
    ('private.v1_raise_suggest(uuid,jsonb)', $a$         ELSE private.v1_raise_level($a$,
      $b$         WHEN ns.b IS NOT NULL THEN jsonb_build_object('level', 'none', 'no_show', ns.b, 'missing', jsonb_build_array(
           format('Tự ý bỏ ca 2 lần trong 3 tháng (%s và %s): chưa gợi ý tăng lương đến hết %s',
             to_char((ns.b->>'before')::date,'DD/MM/YYYY'), to_char((ns.b->>'last')::date,'DD/MM/YYYY'), to_char((ns.b->>'until')::date,'DD/MM/YYYY'))))
         ELSE private.v1_raise_level($b$),
    ('public.brewsip_raise_settings_save(jsonb)', $a$updated_by=auth.uid(), updated_at=now()$a$,
      $b$no_show_months=coalesce((_s->>'no_show_months')::int, no_show_months), updated_by=auth.uid(), updated_at=now()$b$)
  ) AS t(fn, a, b) LOOP
    d := pg_get_functiondef(x.fn::regprocedure);
    IF length(d) - length(replace(d, x.a, '')) <> length(x.a) THEN RAISE EXCEPTION '84: % is not the expected version', x.fn; END IF;
    EXECUTE replace(d, x.a, x.b);
  END LOOP;
END $do$;

-- Two rules per active store (kept if there are some). Rules keep who made them: the Owner.
DO $seed$ DECLARE s record; own uuid; BEGIN
  SELECT u.user_id INTO own FROM public.user_roles u JOIN public.profiles p ON p.id=u.user_id AND p.is_active WHERE u.role='owner' ORDER BY p.created_at LIMIT 1;
  IF own IS NULL THEN RETURN; END IF;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',own,'role','authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', own::text, true);
  FOR s IN SELECT st.id, r.* FROM public.stores st CROSS JOIN (VALUES
        ('Tự ý bỏ ca (lần đầu)', 15, 'V3', false, 'Có ca mà không đến và không báo. Quản lý ghi ở Lịch làm → Chấm công. Có lý do chính đáng thì ghi Nghỉ có phép, không trừ điểm.'),
        ('Tự ý bỏ ca (tái phạm)', 30, 'V4', true, 'Bỏ ca lần nữa trong vòng 3 tháng. Ngoài trừ điểm, app ngừng gợi ý tăng lương 3 tháng (Owner sửa ở Xét tăng lương).')
      ) AS r(name, pts, sev, again, des)
      WHERE private.v1_store_active(st.id)
      AND NOT EXISTS (SELECT 1 FROM public.violation_rules v WHERE v.store_id=st.id AND lower(v.violation_name) LIKE '%bỏ ca%'
        AND (lower(v.violation_name) LIKE '%tái phạm%') = r.again) LOOP
    INSERT INTO public.violation_rules(violation_name, description, category, severity, point_deduction, store_id, active)
    VALUES (s.name, s.des, 'Chuyên cần', s.sev::public.violation_severity, s.pts, s.id, true);
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
END $seed$;
NOTIFY pgrst, 'reload schema';
COMMIT;
