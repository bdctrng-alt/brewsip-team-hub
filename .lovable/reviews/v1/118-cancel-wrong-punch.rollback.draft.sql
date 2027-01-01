-- Inverse of 118. Stops while a punch is still cancelled: press "Khôi phục" on it first, so no time is lost.
BEGIN;
DO $do$ BEGIN
  IF EXISTS (SELECT 1 FROM public.attendance_records WHERE voided_at IS NOT NULL) THEN RAISE EXCEPTION '118: restore the cancelled punches first'; END IF;
END $do$;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    (1, 'public.brewsip_attendance_day(uuid,date)', $a$r.work_date=_date AND r.assignment_id IS NULL AND r.voided_at IS NULL)$a$, $b$r.work_date=_date AND r.assignment_id IS NULL)$b$),
    (2, 'public.brewsip_attendance_day(uuid,date)', $a$'voided', coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'name', e.full_name, 'check_in', r.voided_in, 'check_out', r.voided_out,
        'by_name', private.v1_person_label(r.voided_by), 'at', r.voided_at, 'self', private.v1_is_self(r.employee_id)) ORDER BY r.voided_in)
      FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id
      WHERE r.store_id=_store AND r.work_date=_date AND r.voided_at IS NOT NULL), '[]'::jsonb),
    'employees', coalesce(($a$, $b$'employees', coalesce(($b$),
    (3, 'public.brewsip_my_attendance(date,date)', $a$WHERE r.voided_at IS NULL AND r.work_date BETWEEN _from AND$a$, $b$WHERE r.work_date BETWEEN _from AND$b$),
    (4, 'public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text)', $a$IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy bản chấm công'; END IF;
    IF r.voided_at IS NOT NULL THEN RAISE EXCEPTION 'Lượt này đã hủy. Bấm Khôi phục trước khi sửa.'; END IF;$a$, $b$IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy bản chấm công'; END IF;$b$),
    (5, 'private.v1_push_note()', $a$OLD.check_in_at IS NOT NULL AND OLD.check_out_at IS NULL AND NEW.check_out_at IS NOT NULL$a$, $b$OLD.check_out_at IS NULL AND NEW.check_out_at IS NOT NULL$b$),
    (6, 'private.v1_push_handle(private.push_events)', $a$IF a.id IS NULL OR a.voided_at IS NOT NULL OR ev.created_at$a$, $b$IF a.id IS NULL OR ev.created_at$b$),
    (7, 'private.v1_push_clock()', $a$(y.check_out_at IS NULL AND y.voided_at IS NULL))$a$, $b$y.check_out_at IS NULL)$b$)) v(n, f, a, b) ORDER BY n LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '118: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DROP FUNCTION public.brewsip_attendance_void(uuid,boolean);
ALTER TABLE public.attendance_records DROP CONSTRAINT attendance_records_voided_check,
  DROP COLUMN voided_at, DROP COLUMN voided_by, DROP COLUMN voided_in, DROP COLUMN voided_out;
COMMIT;
