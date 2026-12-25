-- 80: Số người cần: choose the days yourself (Owner 2026-12-25: Thứ 2 đến Thứ 6 and Thứ 7, Chủ nhật could not be changed).
-- * staffing_needs.days (1 = Thứ 2 … 7 = Chủ nhật) takes the place of day_kind. Numbers entered with 79 keep their days:
--   weekday = Thứ 2 to Thứ 6, or the whole week when that store has no weekend numbers.
-- * brewsip_staffing_save and brewsip_schedule_plan: as in 79, with days. Both still understand day_kind, so the app published before this keeps working.
-- Rollback: 80-staffing-days.rollback.draft.sql
BEGIN;
ALTER TABLE public.staffing_needs ADD COLUMN days int[];
UPDATE public.staffing_needs n SET days = CASE WHEN n.day_kind='weekend' THEN '{6,7}'::int[]
  WHEN EXISTS (SELECT 1 FROM public.staffing_needs w WHERE w.store_id=n.store_id AND w.day_kind='weekend') THEN '{1,2,3,4,5}'::int[]
  ELSE '{1,2,3,4,5,6,7}'::int[] END;
ALTER TABLE public.staffing_needs ALTER COLUMN days SET NOT NULL,
  ADD CONSTRAINT staffing_needs_days_check CHECK (cardinality(days) BETWEEN 1 AND 7 AND days <@ '{1,2,3,4,5,6,7}'::int[]),
  DROP COLUMN day_kind;

CREATE OR REPLACE FUNCTION public.brewsip_staffing_save(_store uuid, _items jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE own_weekend boolean := coalesce(_items,'[]'::jsonb) @> '[{"day_kind":"weekend"}]';
BEGIN
  IF NOT coalesce(private.is_active_user() AND private.v1_sched_admin(_store), false) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên mới sửa được số người cần' USING ERRCODE='42501';
  END IF;
  IF jsonb_typeof(coalesce(_items,'[]'::jsonb)) <> 'array' OR jsonb_array_length(coalesce(_items,'[]'::jsonb)) > 70 THEN
    RAISE EXCEPTION 'Danh sách số người cần không hợp lệ';
  END IF;
  -- Two managers saving at once: one after the other.
  PERFORM pg_advisory_xact_lock(hashtextextended('staffing:' || _store, 0));
  DELETE FROM public.staffing_needs WHERE store_id=_store;
  INSERT INTO public.staffing_needs(store_id, days, start_time, end_time, want, min_people, updated_by)
  SELECT _store, CASE WHEN x ? 'days' THEN ARRAY(SELECT DISTINCT v::int FROM jsonb_array_elements_text(x->'days') v ORDER BY 1)
      -- The app as it was with 79.
      WHEN x->>'day_kind'='weekend' THEN '{6,7}'::int[] WHEN own_weekend THEN '{1,2,3,4,5}'::int[] ELSE '{1,2,3,4,5,6,7}'::int[] END,
    (x->>'start')::time, (x->>'end')::time, (x->>'want')::int, (x->>'min')::int, auth.uid()
  FROM jsonb_array_elements(coalesce(_items,'[]'::jsonb)) x;
  IF EXISTS (SELECT 1 FROM public.staffing_needs a JOIN public.staffing_needs b ON b.store_id=a.store_id AND b.days && a.days AND b.id<>a.id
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
    'needs', coalesce((SELECT jsonb_agg(jsonb_build_object('days',n.days,'day_kind',CASE WHEN n.days <@ '{6,7}'::int[] THEN 'weekend' ELSE 'weekday' END,'start',to_char(n.start_time,'HH24:MI'),'end',to_char(n.end_time,'HH24:MI'),
        'want',n.want,'min',n.min_people) ORDER BY n.days, n.start_time) FROM public.staffing_needs n WHERE n.store_id=_store), '[]'::jsonb),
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
