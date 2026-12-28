-- Rollback for 86. The level of each mark is lost; marks, violations already filed and the "xin gấp" rules stay (switch those off in Vi phạm → Quy định).
BEGIN;
DO $do$ DECLARE x record; d text; BEGIN
  FOR x IN SELECT * FROM (VALUES
    ('private.v1_att_json(public.attendance_records)', $a$ 'late_asked', r.late_asked, 'late_choices', private.v1_late_choices(r),
    'late_points', (SELECT (v.rule_snapshot->>'point_deduction')::int FROM public.violation_records v WHERE v.id = r.late_violation_id AND v.status = 'approved'),$a$, ''),
    ('private.v1_att_remark(uuid,timestamptz,timestamptz)', $a$PERFORM private.v1_att_late_set(r.id, was, r.late_asked, why)$a$,
      $b$PERFORM public.brewsip_attendance_late(r.id, was, why)$b$)
  ) AS t(fn, a, b) LOOP
    d := pg_get_functiondef(x.fn::regprocedure);
    IF length(d) - length(replace(d, x.a, '')) <> length(x.a) THEN RAISE EXCEPTION '86 rollback: % is not the expected version', x.fn; END IF;
    EXECUTE replace(d, x.a, x.b);
  END LOOP;
END $do$;
-- As after 54; "xin gấp" rules are skipped so the full points stay right.
CREATE OR REPLACE FUNCTION public.brewsip_attendance_late(_record uuid, _status text, _reason text DEFAULT ''::text) RETURNS jsonb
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
       AND lower(v.violation_name) NOT LIKE '%xin gấp%'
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
DROP FUNCTION public.brewsip_attendance_late_level(uuid,text,text), private.v1_att_late_set(uuid,text,text,text), private.v1_late_choices(public.attendance_records),
  private.v1_late_rule(uuid,int,boolean), private.v1_late_early_used(public.attendance_records), private.v1_late_early_limit();
ALTER TABLE public.attendance_records DROP COLUMN late_asked;
NOTIFY pgrst, 'reload schema';
COMMIT;
