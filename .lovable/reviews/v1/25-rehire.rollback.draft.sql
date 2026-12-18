-- Inverse of 25-rehire.draft.sql. Logins locked by 25 stay locked (unlock them in Cài đặt or rehire first).
DROP TRIGGER trg_employee_status_sync ON public.employees;
DROP TRIGGER trg_employee_status_guard ON public.employees;
DROP FUNCTION public.brewsip_employee_rehire(uuid,date,text), public.brewsip_employee_status_events(uuid),
  public.brewsip_rehire_contract();
DROP FUNCTION private.v1_status_sync(), private.v1_status_guard(), private.v1_can_rehire(uuid),
  private.v1_set_login_locked(uuid, boolean);
DROP TABLE public.employee_status_events;
