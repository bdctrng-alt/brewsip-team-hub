-- Inverse of 23-multi-store-staff.draft.sql: restores the patched functions, then drops what 23 added.
-- Run only if no extra-store data must be kept (the table is dropped).
CREATE FUNCTION private.v1_patch23(_fn regprocedure, _old text, _new text) RETURNS void
LANGUAGE plpgsql SET search_path='' AS $$
DECLARE def text := pg_get_functiondef(_fn); n int;
BEGIN
  n := (length(def) - length(replace(def, _old, ''))) / length(_old);
  IF n <> 1 THEN RAISE EXCEPTION '23: % matched % times: %', _fn, n, left(_old, 80); END IF;
  EXECUTE replace(def, _old, _new);
END $$;
SELECT private.v1_patch23('private.v1_bonus_compute(uuid,text)',
  $x$WHERE private.v1_at_store(e.id, _store)
      AND greatest(10, private.v1_role_rank(private.v1_user_role_at(e.user_id, _store))) < 30
      AND (private.v1_works_at(e.id, _store) OR ts.id IS NOT NULL)$x$,
  $x$WHERE e.store_id=_store AND private.v1_employee_rank(e.id) < 30 AND (e.status='active' OR ts.id IS NOT NULL)$x$);
SELECT private.v1_patch23('private.v1_bonus_compute(uuid,text)',
  $x$SELECT e.id, e.full_name, e.employee_code, private.v1_position_at(e.id, _store) AS position,
      CASE WHEN e.store_id=_store THEN e.date_of_birth END AS date_of_birth,$x$,
  $x$SELECT e.id, e.full_name, e.employee_code, e.position, e.date_of_birth,$x$);
SELECT private.v1_patch23('private.v1_advance_quote(uuid,uuid)',
  $x$WHERE a.employee_id=_employee AND a.store_id=_store AND a.month=to_char(today,'YYYY-MM')$x$,
  $x$WHERE a.employee_id=_employee AND a.month=to_char(today,'YYYY-MM')$x$);
SELECT private.v1_patch23('private.v1_advance_quote(uuid,uuid)',
  $x$FROM private.v1_store_pay(_employee, _store) c;$x$,
  $x$FROM public.employee_compensation c WHERE c.employee_id=_employee;$x$);
SELECT private.v1_patch23('public.brewsip_advance_list(uuid,text)',
  $x$private.v1_pay_visible_at(a.employee_id, _store)$x$,
  $x$private.v1_pay_visible(a.employee_id)$x$);
SELECT private.v1_patch23('public.brewsip_payroll_month(uuid,text)',
  $x$private.v1_pay_visible_at(c.employee_id, _store)$x$,
  $x$private.v1_pay_visible(c.employee_id)$x$);
SELECT private.v1_patch23('public.brewsip_payroll_month(uuid,text)',
  $x$private.v1_pay_visible_at(l.employee_id, _store)$x$,
  $x$private.v1_pay_visible(l.employee_id)$x$);
SELECT private.v1_patch23('private.v1_payroll_compute(uuid,text)',
  $x$LEFT JOIN LATERAL private.v1_store_pay(p.id, _store) c ON true$x$,
  $x$LEFT JOIN public.employee_compensation c ON c.employee_id=p.id$x$);
SELECT private.v1_patch23('private.v1_payroll_compute(uuid,text)',
  $x$WHERE private.v1_at_store(e.id, _store) AND (private.v1_works_at(e.id, _store)$x$,
  $x$WHERE e.store_id=_store AND (e.status='active'$x$);
SELECT private.v1_patch23('public.brewsip_timesheet_save(uuid,text,jsonb)',
  $x$e.id::text=x->>'employee_id' AND private.v1_at_store(e.id, _store)$x$,
  $x$e.id::text=x->>'employee_id' AND e.store_id=_store$x$);
SELECT private.v1_patch23('public.brewsip_timesheet_from_attendance(uuid,text)',
  $x$SELECT e.id FROM public.employees e WHERE private.v1_works_at(e.id, _store)$x$,
  $x$SELECT e.id FROM public.employees e WHERE e.store_id=_store AND e.status='active'$x$);
SELECT private.v1_patch23('public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text)',
  $x$NOT coalesce(private.v1_works_at(_employee, _store), false)$x$,
  $x$NOT EXISTS (SELECT 1 FROM public.employees WHERE id=_employee AND store_id=_store)$x$);
SELECT private.v1_patch23('public.brewsip_attendance_day(uuid,date)',
  $x$FROM public.employees e WHERE private.v1_works_at(e.id, _store)$x$,
  $x$FROM public.employees e WHERE e.store_id=_store AND e.status='active'$x$);
SELECT private.v1_patch23('public.brewsip_schedule_week(uuid,date)',
  $x$'code',e.employee_code,'position',private.v1_position_at(e.id, _store)))$x$,
  $x$'code',e.employee_code,'position',e.position))$x$);
SELECT private.v1_patch23('public.brewsip_schedule_week(uuid,date)',
  $x$'position',private.v1_position_at(e.id, _store)) ORDER BY e.full_name) FROM public.employees e WHERE private.v1_works_at(e.id, _store)$x$,
  $x$'position',e.position) ORDER BY e.full_name) FROM public.employees e WHERE e.store_id=_store AND e.status='active'$x$);
SELECT private.v1_patch23('public.brewsip_schedule_save(uuid,date,jsonb)',
  $x$e.id=n.employee_id AND private.v1_works_at(e.id, _store)$x$,
  $x$e.id=n.employee_id AND e.store_id=_store AND e.status='active'$x$);
SELECT private.v1_patch23('public.brewsip_registration_save(uuid,date,uuid,jsonb)',
  $x$e.id=emp AND private.v1_works_at(e.id, _store)$x$,
  $x$e.id=emp AND e.store_id=_store AND e.status='active'$x$);
SELECT private.v1_patch23('private.v1_my_employee(uuid)',
  $x$private.v1_works_at(e.id, _store)$x$,
  $x$e.store_id = _store AND e.status = 'active'$x$);
DROP FUNCTION private.v1_patch23(regprocedure, text, text);
DROP FUNCTION public.brewsip_store_links(uuid), public.brewsip_store_link_save(uuid,uuid,text,numeric,numeric,boolean,text),
  public.brewsip_multistore_contract();
DROP TABLE public.employee_store_links;
DROP FUNCTION private.v1_link_guard(), private.v1_at_store(uuid,uuid), private.v1_works_at(uuid,uuid),
  private.v1_position_at(uuid,uuid), private.v1_store_pay(uuid,uuid), private.v1_pay_visible_at(uuid,uuid),
  private.v1_link_can_edit(uuid,uuid);
