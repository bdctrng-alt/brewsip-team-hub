-- Rollback of 93: flat shift bonus again (92's v1_bonus_compute), helper dropped.
BEGIN;
DO $do$
DECLARE d text := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure); p text[]; i int;
BEGIN
  p := ARRAY[
    $a$    SELECT run.id AS run_id, run.run_date, run.shift, run.shift_revenue, run.target, who,
      private.v1_slot_minutes(_store, who, run.run_date, private.v1_cl_slot_of(NULL, NULL, run.shift)) AS minutes,$a$,
    $a$    SELECT run.id AS run_id, run.run_date, run.shift, run.shift_revenue, run.target, who,$a$,
    $a$'minutes', per.minutes, 'amount', CASE WHEN reason IS NULL THEN least((cfg->>'shift_bonus')::numeric,
        round(per.minutes * coalesce((cfg->>'shift_bonus_per_hour')::numeric, 10000) / 60, -3)) ELSE 0 END, 'reason', reason)$a$,
    $a$'amount', CASE WHEN reason IS NULL THEN (cfg->>'shift_bonus')::numeric ELSE 0 END, 'reason', reason)$a$];
  FOR i IN 1..array_length(p, 1) BY 2 LOOP
    IF length(d) - length(replace(d, p[i], '')) <> length(p[i]) THEN RAISE EXCEPTION '93 rollback: patch % not found', (i + 1) / 2; END IF;
    d := replace(d, p[i], p[i + 1]);
  END LOOP;
  EXECUTE d;
END $do$;
DROP FUNCTION private.v1_slot_minutes(uuid, uuid, date, text);
COMMIT;
