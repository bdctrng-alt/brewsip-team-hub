-- 118: "Hủy, chấm nhầm" on an off-schedule punch (Owner 2027-01-01). Needs 54, 84, 95, 116.
-- Nothing is deleted: the two times move to voided_in / voided_out, so everything that reads check_in_at (hours, pay, meals,
-- who is at work, the next Vào ca) no longer sees the punch. The row leaves the lists of Quản lý and of the person; "Khôi phục" puts it back.
BEGIN;
ALTER TABLE public.attendance_records
  ADD COLUMN voided_at timestamptz,
  ADD COLUMN voided_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  ADD COLUMN voided_in timestamptz,
  ADD COLUMN voided_out timestamptz,
  ADD CONSTRAINT attendance_records_voided_check CHECK (voided_at IS NULL
    OR (check_in_at IS NULL AND check_out_at IS NULL AND assignment_id IS NULL AND voided_in IS NOT NULL AND voided_by IS NOT NULL));

CREATE FUNCTION public.brewsip_attendance_void(_record uuid, _void boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r public.attendance_records;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id=_record FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_sched_admin(r.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được hủy chấm công' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_not_self(r.employee_id);
  PERFORM private.v1_require_open(r.store_id, r.work_date);
  -- Tapped twice, or already done by another manager.
  IF _void IS NULL OR _void = (r.voided_at IS NOT NULL) THEN RETURN; END IF;
  IF _void THEN
    IF r.assignment_id IS NOT NULL THEN RAISE EXCEPTION 'Lượt này đã gắn vào ca trong lịch nên không hủy được. Bấm Sửa để sửa giờ.'; END IF;
    IF r.check_in_at IS NULL THEN RAISE EXCEPTION 'Lượt này không có giờ vào'; END IF;
    UPDATE public.attendance_records SET voided_at=now(), voided_by=auth.uid(), voided_in=check_in_at, voided_out=check_out_at,
      check_in_at=NULL, check_out_at=NULL, updated_by=auth.uid(), updated_at=now() WHERE id=r.id;
    INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
    VALUES (r.id, r.check_in_at, r.check_out_at, NULL, NULL, 'Hủy, chấm nhầm', auth.uid());
  ELSE
    -- Same lock as Vào ca: one person never has two open punches.
    PERFORM pg_advisory_xact_lock(hashtextextended('punch:' || r.employee_id, 0));
    IF r.voided_out IS NULL AND EXISTS (SELECT 1 FROM public.attendance_records x WHERE x.employee_id=r.employee_id
        AND x.check_in_at IS NOT NULL AND x.check_out_at IS NULL AND x.work_date >= private.v1_now_vn()::date - 1) THEN
      RAISE EXCEPTION 'Người này đang trong một ca khác. Chờ Ra ca rồi khôi phục.';
    END IF;
    UPDATE public.attendance_records SET check_in_at=voided_in, check_out_at=voided_out, voided_at=NULL, voided_by=NULL,
      voided_in=NULL, voided_out=NULL, updated_by=auth.uid(), updated_at=now() WHERE id=r.id;
    INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
    VALUES (r.id, NULL, NULL, r.voided_in, r.voided_out, 'Khôi phục lượt đã hủy', auth.uid());
  END IF;
END $$;
REVOKE ALL ON FUNCTION public.brewsip_attendance_void(uuid,boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_attendance_void(uuid,boolean) TO authenticated;

DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    (1, 'public.brewsip_attendance_day(uuid,date)', $a$r.work_date=_date AND r.assignment_id IS NULL)$a$, $b$r.work_date=_date AND r.assignment_id IS NULL AND r.voided_at IS NULL)$b$),
    (2, 'public.brewsip_attendance_day(uuid,date)', $a$'employees', coalesce(($a$, $b$'voided', coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'name', e.full_name, 'check_in', r.voided_in, 'check_out', r.voided_out,
        'by_name', private.v1_person_label(r.voided_by), 'at', r.voided_at, 'self', private.v1_is_self(r.employee_id)) ORDER BY r.voided_in)
      FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id
      WHERE r.store_id=_store AND r.work_date=_date AND r.voided_at IS NOT NULL), '[]'::jsonb),
    'employees', coalesce(($b$),
    (3, 'public.brewsip_my_attendance(date,date)', $a$WHERE r.work_date BETWEEN _from AND$a$, $b$WHERE r.voided_at IS NULL AND r.work_date BETWEEN _from AND$b$),
    (4, 'public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text)', $a$IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy bản chấm công'; END IF;$a$, $b$IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy bản chấm công'; END IF;
    IF r.voided_at IS NOT NULL THEN RAISE EXCEPTION 'Lượt này đã hủy. Bấm Khôi phục trước khi sửa.'; END IF;$b$),
    (5, 'private.v1_push_note()', $a$OLD.check_out_at IS NULL AND NEW.check_out_at IS NOT NULL$a$, $b$OLD.check_in_at IS NOT NULL AND OLD.check_out_at IS NULL AND NEW.check_out_at IS NOT NULL$b$),
    (6, 'private.v1_push_handle(private.push_events)', $a$IF a.id IS NULL OR ev.created_at$a$, $b$IF a.id IS NULL OR a.voided_at IS NOT NULL OR ev.created_at$b$),
    (7, 'private.v1_push_clock()', $a$y.check_out_at IS NULL)$a$, $b$(y.check_out_at IS NULL AND y.voided_at IS NULL))$b$)) v(n, f, a, b) ORDER BY n LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '118: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
COMMIT;
