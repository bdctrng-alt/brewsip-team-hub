-- Rollback of 95: no more notices on phones. Phones that were switched on have to be switched on again later.
-- The edge function "push-send" may stay (without its functions here it does nothing) or be deleted in the dashboard.
BEGIN;
DO $do$ DECLARE t text; f regprocedure; BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(j.jobname) FROM cron.job j WHERE j.jobname = 'brewsip-push';
  END IF;
  FOREACH t IN ARRAY ARRAY['attendance_records','stock_counts','violation_records','shift_requests','schedule_weeks','salary_advances','payroll_sheets','monthly_bonus_sheets','training_materials','shift_run_details','revenue_kpis'] LOOP
    EXECUTE format('DROP TRIGGER trg_push_note ON public.%I', t);
  END LOOP;
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
      WHERE (n.nspname = 'private' AND p.proname LIKE 'v1\_push\_%') OR (n.nspname = 'public' AND p.proname LIKE 'brewsip\_push\_%') LOOP
    EXECUTE 'DROP FUNCTION ' || f;
  END LOOP;
END $do$;
DROP TABLE private.push_once, private.push_schedule, private.push_queue, private.push_events, private.push_inbox, private.push_prefs, private.push_devices, private.push_config;
NOTIFY pgrst, 'reload schema';
COMMIT;
