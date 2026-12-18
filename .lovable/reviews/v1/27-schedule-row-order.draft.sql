-- 27: Staff order in Lịch làm set by hand (Owner request 2026-12-18: "Cách 2, quản lý cũng có thể xếp").
-- Run after 23 + 26 (brewsip_schedule_week below = the live 23/26 body + ordering).
-- * New table schedule_row_order (store, employee, pos): one order per store, so a person working at 2 stores
--   can sit in a different place in each. RLS on, no direct access (REVOKE ALL), audit trigger like SQL 16.
-- * brewsip_schedule_order_save(store, ids[]): Quản lý trở lên of that store (v1_sched_admin, same people who
--   arrange shifts) replace the whole order; ids not working at the store are ignored.
-- * brewsip_schedule_week: employees sorted by that order, people without a place go last by name. The staff
--   view (published week) now uses the same order. No other change; old app keeps working.
-- Rollback: 27-schedule-row-order.rollback.draft.sql.

CREATE TABLE public.schedule_row_order (
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE CASCADE,
  pos int NOT NULL CHECK (pos >= 1),
  updated_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (store_id, employee_id)
);
ALTER TABLE public.schedule_row_order ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.schedule_row_order FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER trg_audit_schedule_row_order AFTER INSERT OR UPDATE OR DELETE ON public.schedule_row_order
  FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

CREATE FUNCTION public.brewsip_schedule_order_save(_store uuid, _ids uuid[]) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT (private.is_active_user() AND private.v1_sched_admin(_store)) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên mới sắp xếp được thứ tự nhân viên' USING ERRCODE='42501';
  END IF;
  IF coalesce(array_length(_ids, 1), 0) > 500 THEN RAISE EXCEPTION 'Danh sách quá dài'; END IF;
  DELETE FROM public.schedule_row_order WHERE store_id=_store;
  INSERT INTO public.schedule_row_order (store_id, employee_id, pos, updated_by)
  SELECT _store, x.id, row_number() OVER (ORDER BY min(x.n)), auth.uid()
  FROM unnest(_ids) WITH ORDINALITY AS x(id, n)
  WHERE private.v1_works_at(x.id, _store)
  GROUP BY x.id;
END $$;
REVOKE ALL ON FUNCTION public.brewsip_schedule_order_save(uuid, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_schedule_order_save(uuid, uuid[]) TO authenticated;

CREATE OR REPLACE FUNCTION public.brewsip_schedule_week(_store uuid, _week date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    'registration_open', _week = private.v1_next_week() AND now() <= private.v1_reg_deadline(_week),
    'next_week', private.v1_next_week(),
    'can_manage', adm,
    'my_employee_id', me,
    'status', coalesce(w.status, 'draft'),
    'published_at', w.published_at,
    'updated_at', w.updated_at,
    'shift_types', public.brewsip_shift_types(_store),
    'employees', CASE WHEN adm THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name,'code',e.employee_code,
        'position',private.v1_position_at(e.id, _store)) ORDER BY o.pos NULLS LAST, e.full_name)
        FROM public.employees e
        LEFT JOIN public.schedule_row_order o ON o.store_id=_store AND o.employee_id=e.id   -- SQL 27: order set by hand
        WHERE private.v1_works_at(e.id, _store)
          -- Owner 2026-12-18: Owner / Partner / Operating Partner do not work shifts, so they get no row
          -- (account role rank >= 40, or position "Partner"/"Operating Partner" on a record without such a
          -- role). Quản lý stays. Anyone already scheduled this week stays listed so their shifts still show.
          AND ((private.v1_employee_rank(e.id) < 40 AND coalesce(e.position,'') NOT IN ('Partner','Operating Partner'))
               OR EXISTS (SELECT 1 FROM public.schedule_assignments a WHERE a.week_id=w.id AND a.employee_id=e.id))), '[]'::jsonb)
      WHEN show THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name,'code',e.employee_code,'position',private.v1_position_at(e.id, _store))
          ORDER BY o.pos NULLS LAST, e.full_name)
        FROM public.employees e
        LEFT JOIN public.schedule_row_order o ON o.store_id=_store AND o.employee_id=e.id
        WHERE EXISTS (SELECT 1 FROM public.schedule_assignments a WHERE a.week_id=w.id AND a.employee_id=e.id)), '[]'::jsonb)
      ELSE '[]'::jsonb END,
    'registrations', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id',r.employee_id,'date',r.work_date,'shift_type_id',r.shift_type_id))
        FROM public.shift_registrations r WHERE r.store_id=_store AND r.work_date BETWEEN _week AND _week+6
          AND (adm OR r.employee_id = me)), '[]'::jsonb),
    'assignments', CASE WHEN show THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'employee_id',a.employee_id,'date',a.work_date,
        'shift_type_id',a.shift_type_id,'shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI'),
        'extra',a.extra,'seen',a.seen_at IS NOT NULL))
        FROM public.schedule_assignments a WHERE a.week_id=w.id), '[]'::jsonb) ELSE '[]'::jsonb END
  );
END $function$;
