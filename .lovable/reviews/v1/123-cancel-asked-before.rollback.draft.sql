-- Rollback of 123. Reports already cancelled stay cancelled.
BEGIN;
DO $do$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.brewsip_violation_cancel(uuid,text,timestamptz)'::regprocedure),
    $a$ IF v.employee_explanation IS NULL AND NOT EXISTS (SELECT 1 FROM private.reg_miss_log l WHERE l.violation_id=v.id) THEN$a$,
    $a$ IF v.employee_explanation IS NULL THEN$a$);
  IF md5(pg_get_functiondef('public.brewsip_violation_cancel(uuid,text,timestamptz)'::regprocedure)) <> '0fd3596a746666f515e040cdba6c578a' THEN
    RAISE EXCEPTION '123 rollback: brewsip_violation_cancel differs from before'; END IF;
END $do$;
COMMIT;
