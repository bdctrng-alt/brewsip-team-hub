-- Rollback of 77. Violations already filed and the rules stay (history); switch the rules off in Quy định.
BEGIN;
DO $do$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname='pg_cron') THEN
    PERFORM cron.unschedule(j.jobname) FROM cron.job j WHERE j.jobname LIKE 'brewsip-no-registration-%';
  END IF;
  EXECUTE replace(pg_get_functiondef('public.brewsip_schedule_week(uuid,date)'::regprocedure), $a$    -- 77: for the notice "Bạn đang nghỉ … ngày liên tiếp"
    'off_min', private.v1_off_min(),
    'off_context', CASE WHEN adm THEN private.v1_off_context(_store,_week,NULL) WHEN me IS NOT NULL THEN private.v1_off_context(_store,_week,me) ELSE '[]'::jsonb END,
$a$, '');
  IF md5(pg_get_functiondef('public.brewsip_schedule_week(uuid,date)'::regprocedure)) <> '1ff6ac32e1735f12ffb3ae233b1a0605' THEN RAISE EXCEPTION '77 rollback: brewsip_schedule_week differs from before'; END IF;
END $do$;
DROP FUNCTION private.v1_off_context(uuid,date,uuid), private.v1_reg_miss_run(date), private.v1_reg_miss_points(uuid,date), private.v1_reg_miss_rule(uuid),
  private.v1_off_from(uuid,date), private.v1_off_applies(uuid), private.v1_off_min();
DROP TABLE private.reg_miss_log, private.reg_miss_start;
NOTIFY pgrst, 'reload schema';
COMMIT;
