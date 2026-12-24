-- Takes 65 back. Keeps the three tables and what was written in them; without the functions nobody can reach them.
-- To run 65 again afterwards, first rename or drop the tables prep_events, prep_batches, prep_items.
BEGIN;
DO $do$ DECLARE r record; BEGIN
  FOR r IN SELECT p.oid::regprocedure AS f FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE (n.nspname = 'private' AND p.proname LIKE 'v1\_prep\_%') OR (n.nspname = 'public' AND p.proname LIKE 'brewsip\_prep\_%') LOOP
    EXECUTE format('DROP FUNCTION %s', r.f);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
