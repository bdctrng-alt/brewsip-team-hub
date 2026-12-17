-- ROLLBACK for V1 DRAFT 16. Removes only what 16 added; shift lists, registrations and schedules
-- entered after 16 are lost, so take a backup first. Nothing else is touched.
BEGIN;
DROP FUNCTION IF EXISTS public.brewsip_shift_types(uuid), public.brewsip_shift_type_save(uuid,uuid,text,time,time,int,boolean),
  public.brewsip_schedule_week(uuid,date), public.brewsip_registration_save(uuid,date,uuid,jsonb), public.brewsip_schedule_save(uuid,date,jsonb),
  public.brewsip_schedule_publish(uuid,date,boolean), public.brewsip_my_shifts(date,date), public.brewsip_shift_seen(uuid[]), public.brewsip_schedule_contract();
DROP FUNCTION IF EXISTS private.v1_sched_admin(uuid), private.v1_my_employee(uuid), private.v1_reg_deadline(date), private.v1_check_week(date),
  private.v1_reg_covers(uuid,date,time,time), private.v1_mark_extra(uuid);
DROP TABLE IF EXISTS public.schedule_assignments, public.schedule_weeks, public.shift_registrations, public.shift_types;
COMMIT;
