-- Rollback of 63: KPI and the shift bonus read only the crew a manager recorded again. Data stays.
BEGIN;
DO $do$ DECLARE d text; r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_checklist_report(date,date,uuid,uuid,text,text,text)', $a$  -- 63: the same people as in KPI.
  crews AS MATERIALIZED (SELECT cr.* FROM unnest(ids) x CROSS JOIN LATERAL private.v1_cl_crew(x, _from, _to) cr),
$a$, $a$  -- Who was there: people who punched in during that shift, below Quản lý.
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
$a$),
    ('public.brewsip_checklist_report(date,date,uuid,uuid,text,text,text)', $a$        private.v1_cl_people(c, q.assigned_to, cr.people) AS people,
$a$, $a$        CASE WHEN q.assigned_to IS NOT NULL THEN ARRAY[q.assigned_to] WHEN cardinality(sd.staff_ids) > 0 THEN sd.staff_ids
          WHEN th.people IS NOT NULL THEN th.people WHEN ro.people IS NOT NULL THEN ro.people
          -- Still nobody: a task ticked in its own shift belongs to whoever ticked it. A missed one is never pinned on somebody by guessing.
          WHEN c.done_date = c.origin_date AND c.done_slot = c.origin_slot THEN ARRAY(SELECT e.id FROM public.employees e WHERE e.user_id = c.done_by
            AND private.v1_role_rank(private.v1_user_role_at(c.done_by, c.store_id)) < 30) ELSE '{}' END AS people,
$a$),
    ('public.brewsip_checklist_report(date,date,uuid,uuid,text,text,text)', $a$      LEFT JOIN crews cr ON cr.run_id = c.run_id
$a$, $a$      LEFT JOIN public.shift_run_details sd ON sd.run_id = c.run_id
      LEFT JOIN there th ON th.store_id = c.store_id AND th.work_date = c.origin_date AND th.slot = c.origin_slot
      LEFT JOIN rostered ro ON ro.store_id = c.store_id AND ro.work_date = c.origin_date AND ro.slot = c.origin_slot
$a$),
    ('private.v1_kpi_people(uuid,text,uuid)', $a$r.template_snapshot, coalesce(cr.people, '{}') AS staff_ids
    FROM public.checklist_shift_runs r LEFT JOIN private.v1_cl_crew(_store, d0, d1 - 1) cr ON cr.run_id=r.id
$a$, $a$r.template_snapshot, coalesce(sd.staff_ids, '{}') AS staff_ids, sd.shift_revenue
    FROM public.checklist_shift_runs r LEFT JOIN public.shift_run_details sd ON sd.run_id=r.id
$a$),
    ('private.v1_kpi_people(uuid,text,uuid)', $a$unnest(private.v1_cl_people(ct, tr.assigned_to, run.staff_ids)) who$a$, $a$unnest(CASE WHEN tr.assigned_to IS NOT NULL THEN ARRAY[tr.assigned_to] ELSE run.staff_ids END) who$a$),
    ('private.v1_bonus_compute(uuid,text)', $a$r.template_snapshot, coalesce(cr.people, '{}') AS staff_ids, sd.shift_revenue,$a$, $a$r.template_snapshot, sd.staff_ids, sd.shift_revenue,$a$),
    ('private.v1_bonus_compute(uuid,text)', $a$FROM public.checklist_shift_runs r JOIN public.shift_run_details sd ON sd.run_id=r.id LEFT JOIN private.v1_cl_crew(_store, d0, d1 - 1) cr ON cr.run_id=r.id
$a$, $a$FROM public.checklist_shift_runs r JOIN public.shift_run_details sd ON sd.run_id=r.id
$a$),
    ('public.brewsip_task_result_save(uuid,uuid,uuid,text,text)', $a$EXISTS (SELECT 1 FROM public.checklist_shift_runs r CROSS JOIN LATERAL private.v1_cl_crew(s, r.run_date, r.run_date) d JOIN public.employees e ON e.id = ANY(d.people)
                                      WHERE r.id=_run AND d.run_id=_run AND e.user_id=auth.uid())$a$, $a$EXISTS (SELECT 1 FROM public.shift_run_details d JOIN public.employees e ON e.id = ANY(d.staff_ids)
                                      WHERE d.run_id=_run AND e.user_id=auth.uid())$a$),
    ('public.brewsip_checklist_crew_save(uuid,date,text,uuid[])', $a$'Ca này đã có người làm ca.'$a$, $a$'Ca này đã có người làm ca. Sửa ở tab Chấm điểm ca.'$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF position(r.a IN d) = 0 THEN RAISE EXCEPTION '63: text to change not found in %', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DROP FUNCTION private.v1_cl_crew(uuid,date,date);
DROP FUNCTION private.v1_cl_people(public.checklist_tasks,uuid,uuid[]);
DO $do$ DECLARE r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_kpi_people(uuid,text,uuid)','17dbfbdc256d99894373b2b41e7587db'),
    ('private.v1_bonus_compute(uuid,text)','b20b45532b8bd995f602c5f06bcfb087'),
    ('public.brewsip_task_result_save(uuid,uuid,uuid,text,text)','a195f715455cf78c317e0fbd6e92dd25'),
    ('public.brewsip_checklist_report(date,date,uuid,uuid,text,text,text)','b5e2e91940aabf03e87ca0b4abfc7142'),
    ('public.brewsip_checklist_crew_save(uuid,date,text,uuid[])','32044882a70ee8e31fb67e50ab8adb43')) v(f, h) LOOP
    IF md5(regexp_replace(pg_get_functiondef(r.f::regprocedure), '\s+', '', 'g')) <> r.h THEN RAISE EXCEPTION '63 rollback: % is not the expected version', r.f; END IF;
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
