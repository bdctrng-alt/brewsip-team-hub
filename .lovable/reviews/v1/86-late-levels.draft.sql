-- 86: three levels for a late arrival, by when the person asked in the Zalo group (Owner 2026-12-28: "khi quản lý phê duyệt đi muộn hay không
-- thì sẽ dựa vào cái thời điểm mà bạn ý xin đi muộn… nên là sẽ có các cái mức chọn phạt điểm"; "5 lần trong một tháng cho một người").
-- On Chấm công, for a check-in more than 10 minutes late, Quản lý and up pick (attendance_records.late_asked):
--   early = asked 30 minutes or more before the shift: no points, at most 5 per person per calendar month (all stores); from the 6th as "short";
--   short = asked less than 30 minutes before: rules "Đi muộn …, xin gấp" (2, 3, 4, 8 points);
--   none  = asked once the shift had started, or not at all: the rules of 38 as before (3, 5, 8, 15).
-- Marks made before this stay as they are and do not count towards the 5. The app before this keeps working: its "Không phép" = none, its
-- "Có phép" = no points and not counted. Points: Vi phạm → Quy định; the 5: private.v1_late_early_limit.
-- Rollback: 86-late-levels.rollback.draft.sql
BEGIN;
ALTER TABLE public.attendance_records ADD COLUMN late_asked text CHECK (late_asked IN ('early','short','none'));

CREATE FUNCTION private.v1_late_early_limit() RETURNS int LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$ SELECT 5 $$;

-- Point-free late arrivals of this person in the month of this one, not counting this one.
CREATE FUNCTION private.v1_late_early_used(r public.attendance_records) RETURNS int LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT count(*)::int FROM public.attendance_records x WHERE x.employee_id=r.employee_id AND x.id<>r.id AND x.late_asked='early' AND x.late_status='excused'
    AND x.work_date >= date_trunc('month', r.work_date)::date AND x.work_date < (date_trunc('month', r.work_date) + interval '1 month')::date $$;

-- The store's rule for these minutes; _short = the rules with "xin gấp" in the name.
CREATE FUNCTION private.v1_late_rule(_store uuid, _minutes int, _short boolean) RETURNS public.violation_rules LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT v FROM public.violation_rules v WHERE v.active AND (v.store_id=_store OR v.store_id IS NULL)
    AND CASE WHEN _short THEN lower(v.violation_name) LIKE '%xin gấp%' AND private.v1_late_tier_match(v.violation_name, _minutes)
      -- 38: the tier covering the minutes, else a plain "Đi làm muộn" rule without numbers.
      ELSE lower(v.violation_name) NOT LIKE '%xin gấp%' AND (private.v1_late_tier_match(v.violation_name, _minutes)
        OR (lower(v.violation_name) LIKE '%muộn%' AND v.violation_name !~ '[0-9]')) END
  ORDER BY private.v1_late_tier_match(v.violation_name, _minutes) DESC, (v.store_id IS NULL), v.violation_code LIMIT 1 $$;

-- What each level would cost for this check-in, shown before the manager saves. NULL = not late.
CREATE FUNCTION private.v1_late_choices(r public.attendance_records) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT CASE WHEN private.v1_att_late(r) > 10 THEN (SELECT jsonb_build_object('used', private.v1_late_early_used(r), 'limit', private.v1_late_early_limit(),
      'short', (private.v1_late_rule(e.store_id, private.v1_att_late(r), true)).point_deduction,
      'none', (private.v1_late_rule(e.store_id, private.v1_att_late(r), false)).point_deduction)
    FROM public.employees e WHERE e.id=r.employee_id) END $$;

-- The body of brewsip_attendance_late (37, 38, 54), with the level. _asked 'early' decides the status by itself.
CREATE FUNCTION private.v1_att_late_set(_record uuid, _status text, _asked text, _reason text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r public.attendance_records; e public.employees; rule public.violation_rules; vid uuid; late int; why text; used int; is_short boolean;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id = _record FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy lần chấm công này'; END IF;
  IF NOT private.v1_sched_admin(r.store_id) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được đánh dấu đi muộn' USING ERRCODE = '42501';
  END IF;
  PERFORM private.v1_not_self(r.employee_id);
  PERFORM private.v1_require_open(r.store_id, r.work_date);
  why := nullif(btrim(coalesce(_reason, '')), '');
  IF length(coalesce(why, '')) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
  late := private.v1_att_late(r);
  -- One at a time per person, so the 5 a month hold at two counters.
  SELECT * INTO e FROM public.employees WHERE id = r.employee_id FOR UPDATE;
  used := private.v1_late_early_used(r);
  IF _asked = 'early' THEN _status := CASE WHEN used < private.v1_late_early_limit() THEN 'excused' ELSE 'unexcused' END; END IF;
  is_short := coalesce(_asked, '') IN ('early', 'short');
  IF _status IS NULL OR _status NOT IN ('excused', 'unexcused', 'clear') THEN RAISE EXCEPTION 'Lựa chọn không hợp lệ'; END IF;
  IF _status <> 'clear' AND late <= 10 THEN RAISE EXCEPTION 'Lần chấm công này không đi muộn quá 10 phút'; END IF;
  IF _status = r.late_status AND _asked IS NOT DISTINCT FROM r.late_asked THEN RETURN private.v1_att_json(r); END IF;
  -- Changing or clearing the mark cancels the violation created by an earlier one.
  IF r.late_violation_id IS NOT NULL THEN
    PERFORM set_config('brewsip.late_violation', r.late_violation_id::text, true);
    UPDATE public.violation_records SET status = 'rejected',
      decision_reason = 'Hủy: quản lý đổi đánh giá đi muộn' || coalesce(' (' || why || ')', '')
    WHERE id = r.late_violation_id AND status = 'approved';
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  IF _status = 'unexcused' THEN
    -- The violation belongs to the person's home store and uses that store's rules.
    rule := private.v1_late_rule(e.store_id, late, is_short);
    IF rule.id IS NULL THEN
      RAISE EXCEPTION 'Cửa hàng chính của nhân viên này chưa có lỗi "%" cho % phút. Vào Vi phạm → Quy định để thêm hoặc bật lại.',
        CASE WHEN is_short THEN 'Đi muộn …, xin gấp' ELSE 'Đi làm muộn' END, late;
    END IF;
    vid := gen_random_uuid();
    PERFORM set_config('brewsip.late_violation', vid::text, true);
    INSERT INTO public.violation_records(id, employee_id, store_id, violation_rule_id, incident_date, description, evidence_urls, decision_reason)
    VALUES (vid, e.id, e.store_id, rule.id, r.work_date,
      format('Đi muộn %s phút, %s: %s, vào lúc %s (ca bắt đầu %s).', late,
        CASE _asked WHEN 'early' THEN format('có xin trước nhưng đã hết %s lần không trừ điểm trong tháng', private.v1_late_early_limit())
          WHEN 'short' THEN 'xin gấp dưới 30 phút trước giờ vào ca' ELSE 'không xin trước giờ vào ca' END,
        coalesce(r.shift_name, 'ca làm'), to_char(r.check_in_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI'), to_char(r.sched_start, 'HH24:MI'))
        || coalesce(' Ghi chú: ' || why, ''),
      ARRAY[]::text[], 'Tự duyệt khi quản lý chọn mức đi muộn');
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  UPDATE public.attendance_records SET
    late_status = CASE WHEN _status = 'clear' THEN NULL ELSE _status END,
    late_asked = CASE WHEN _status = 'clear' THEN NULL ELSE _asked END,
    late_reason = CASE WHEN _status = 'clear' THEN NULL ELSE why END,
    late_by = CASE WHEN _status = 'clear' THEN NULL ELSE auth.uid() END,
    late_at = CASE WHEN _status = 'clear' THEN NULL ELSE now() END,
    late_violation_id = vid,
    updated_at = now()
  WHERE id = r.id RETURNING * INTO r;
  RETURN private.v1_att_json(r);
END $$;

CREATE FUNCTION public.brewsip_attendance_late_level(_record uuid, _level text, _note text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF _level IS NULL OR _level NOT IN ('early', 'short', 'none', 'clear') THEN RAISE EXCEPTION 'Lựa chọn không hợp lệ'; END IF;
  RETURN private.v1_att_late_set(_record, CASE _level WHEN 'clear' THEN 'clear' ELSE 'unexcused' END, nullif(_level, 'clear'), _note);
END $$;

-- For the app before this.
CREATE OR REPLACE FUNCTION public.brewsip_attendance_late(_record uuid, _status text, _reason text DEFAULT '') RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO '' AS $$
  SELECT private.v1_att_late_set(_record, _status, CASE WHEN _status='unexcused' THEN 'none' END, _reason) $$;

REVOKE ALL ON FUNCTION private.v1_late_early_limit(), private.v1_late_early_used(public.attendance_records), private.v1_late_rule(uuid,int,boolean),
  private.v1_late_choices(public.attendance_records), private.v1_att_late_set(uuid,text,text,text),
  public.brewsip_attendance_late_level(uuid,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_attendance_late_level(uuid,text,text) TO authenticated;

-- Small changes to two existing functions, by exact text; stops if one is not the expected version.
DO $do$ DECLARE x record; d text; BEGIN
  FOR x IN SELECT * FROM (VALUES
    ('private.v1_att_json(public.attendance_records)', $a$'late_violation_id', r.late_violation_id,$a$,
      $b$'late_violation_id', r.late_violation_id, 'late_asked', r.late_asked, 'late_choices', private.v1_late_choices(r),
    'late_points', (SELECT (v.rule_snapshot->>'point_deduction')::int FROM public.violation_records v WHERE v.id = r.late_violation_id AND v.status = 'approved'),$b$),
    ('private.v1_att_remark(uuid,timestamptz,timestamptz)', $a$PERFORM public.brewsip_attendance_late(r.id, was, why)$a$,
      $b$PERFORM private.v1_att_late_set(r.id, was, r.late_asked, why)$b$)
  ) AS t(fn, a, b) LOOP
    d := pg_get_functiondef(x.fn::regprocedure);
    IF length(d) - length(replace(d, x.a, '')) <> length(x.a) THEN RAISE EXCEPTION '86: % is not the expected version', x.fn; END IF;
    EXECUTE replace(d, x.a, x.b);
  END LOOP;
END $do$;

-- Four rules per active store (kept if there are some). Rules keep who made them: the Owner.
DO $seed$ DECLARE s record; own uuid; BEGIN
  SELECT u.user_id INTO own FROM public.user_roles u JOIN public.profiles p ON p.id=u.user_id AND p.is_active WHERE u.role='owner' ORDER BY p.created_at LIMIT 1;
  IF own IS NULL THEN RETURN; END IF;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',own,'role','authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', own::text, true);
  FOR s IN SELECT st.id, r.* FROM public.stores st CROSS JOIN (VALUES
        (1, 'Đi muộn 11–15 phút, xin gấp', 11, 2, 'V1'), (2, 'Đi muộn 16–30 phút, xin gấp', 16, 3, 'V1'),
        (3, 'Đi muộn 31–60 phút, xin gấp', 31, 4, 'V1'), (4, 'Đi muộn trên 60 phút, xin gấp', 61, 8, 'V2')) AS r(o, name, mins, pts, sev)
      WHERE private.v1_store_active(st.id) AND NOT EXISTS (SELECT 1 FROM public.violation_rules v WHERE v.store_id=st.id
        AND lower(v.violation_name) LIKE '%xin gấp%' AND private.v1_late_tier_match(v.violation_name, r.mins))
      ORDER BY st.id, r.o LOOP
    INSERT INTO public.violation_rules(violation_name, description, category, severity, point_deduction, store_id, active)
    VALUES (s.name, 'Có xin đi muộn nhưng dưới 30 phút trước giờ vào ca, hoặc đã hết 5 lần xin trước trong tháng. Quản lý chọn mức ở Lịch làm → Chấm công.',
      'Chuyên cần', s.sev::public.violation_severity, s.pts, s.id, true);
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
END $seed$;
NOTIFY pgrst, 'reload schema';
COMMIT;
