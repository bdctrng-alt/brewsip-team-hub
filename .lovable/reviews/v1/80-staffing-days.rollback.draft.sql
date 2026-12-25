-- Rollback of 80, back to 79. Days cannot be told apart finer than weekday / weekend there: a group holding any of Thứ 2 to Thứ 6 becomes "weekday",
-- a group of only Thứ 7 / Chủ nhật "weekend". Stores where that would make two hour ranges overlap keep only the group with the earliest day.
BEGIN;
ALTER TABLE public.staffing_needs ADD COLUMN day_kind text;
UPDATE public.staffing_needs SET day_kind = CASE WHEN days <@ '{6,7}'::int[] THEN 'weekend' ELSE 'weekday' END;
DELETE FROM public.staffing_needs n USING public.staffing_needs o
  WHERE o.store_id=n.store_id AND o.day_kind=n.day_kind AND o.days < n.days;
ALTER TABLE public.staffing_needs ALTER COLUMN day_kind SET NOT NULL,
  ADD CONSTRAINT staffing_needs_day_kind_check CHECK (day_kind IN ('weekday','weekend')),
  ADD CONSTRAINT staffing_needs_store_id_day_kind_start_time_key UNIQUE (store_id, day_kind, start_time),
  DROP COLUMN days;

CREATE OR REPLACE FUNCTION public.brewsip_staffing_save(_store uuid, _items jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(private.is_active_user() AND private.v1_sched_admin(_store), false) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên mới sửa được số người cần' USING ERRCODE='42501';
  END IF;
  IF jsonb_typeof(coalesce(_items,'[]'::jsonb)) <> 'array' OR jsonb_array_length(coalesce(_items,'[]'::jsonb)) > 40 THEN
    RAISE EXCEPTION 'Danh sách số người cần không hợp lệ';
  END IF;
  -- Two managers saving at once: one after the other.
  PERFORM pg_advisory_xact_lock(hashtextextended('staffing:' || _store, 0));
  DELETE FROM public.staffing_needs WHERE store_id=_store;
  INSERT INTO public.staffing_needs(store_id, day_kind, start_time, end_time, want, min_people, updated_by)
  SELECT _store, x->>'day_kind', (x->>'start')::time, (x->>'end')::time, (x->>'want')::int, (x->>'min')::int, auth.uid()
  FROM jsonb_array_elements(coalesce(_items,'[]'::jsonb)) x;
  IF EXISTS (SELECT 1 FROM public.staffing_needs a JOIN public.staffing_needs b ON b.store_id=a.store_id AND b.day_kind=a.day_kind AND b.id<>a.id
             AND a.start_time < b.end_time AND b.start_time < a.end_time WHERE a.store_id=_store) THEN
    RAISE EXCEPTION 'Có hai khung giờ trùng nhau';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.brewsip_schedule_plan(_store uuid, _week date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE d0 date; d1 date; today date := private.v1_now_vn()::date;
BEGIN
  PERFORM private.v1_check_week(_week);
  IF NOT coalesce(private.is_active_user() AND private.v1_sched_admin(_store), false) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được xếp lịch' USING ERRCODE='42501';
  END IF;
  -- Every month the week touches, whole.
  d0 := date_trunc('month', _week)::date;
  d1 := (date_trunc('month', _week + 6) + interval '1 month')::date - 1;
  RETURN jsonb_build_object(
    'needs', coalesce((SELECT jsonb_agg(jsonb_build_object('day_kind',n.day_kind,'start',to_char(n.start_time,'HH24:MI'),'end',to_char(n.end_time,'HH24:MI'),
        'want',n.want,'min',n.min_people) ORDER BY n.day_kind, n.start_time) FROM public.staffing_needs n WHERE n.store_id=_store), '[]'::jsonb),
    'people', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id',e.id,'start_date',e.start_date,
        'hours', coalesce((SELECT jsonb_object_agg(h.month, h.hours) FROM (
            SELECT to_char(z.day,'YYYY-MM') AS month, round(sum(z.mins)/60.0, 2) AS hours FROM (
              -- Worked. Without Ra ca yet (still working, or forgotten) the shift counts as scheduled.
              SELECT r.work_date AS day, CASE WHEN r.check_out_at IS NULL AND r.sched_start IS NOT NULL
                  THEN extract(epoch FROM r.sched_end - r.sched_start)/60 ELSE private.v1_att_minutes(r) + private.v1_att_ot(r) END AS mins
              FROM public.attendance_records r
              WHERE r.employee_id=e.id AND r.check_in_at IS NOT NULL AND r.work_date BETWEEN d0 AND d1 AND r.work_date NOT BETWEEN _week AND _week+6
              UNION ALL
              -- Still to come, drafts too.
              SELECT a.work_date, extract(epoch FROM a.end_time - a.start_time)/60 FROM public.schedule_assignments a
              WHERE a.employee_id=e.id AND a.leave_reason IS NULL AND a.work_date BETWEEN greatest(d0, today) AND d1 AND a.work_date NOT BETWEEN _week AND _week+6
                AND NOT EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL)) z
            GROUP BY 1) h), '{}'::jsonb),
        'busy', coalesce((SELECT jsonb_agg(jsonb_build_object('date',a.work_date,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI')))
            FROM public.schedule_assignments a WHERE a.employee_id=e.id AND a.store_id<>_store AND a.leave_reason IS NULL AND a.work_date BETWEEN _week AND _week+6), '[]'::jsonb)))
      FROM public.employees e WHERE private.v1_works_at(e.id, _store)), '[]'::jsonb));
END $$;
NOTIFY pgrst, 'reload schema';
COMMIT;
