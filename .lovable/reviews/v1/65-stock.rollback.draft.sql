-- Takes 65 back. Everything written in Kho is lost: export the six tables first.
BEGIN;
DO $do$ DECLARE r record; BEGIN
  FOR r IN SELECT p.oid::regprocedure AS f FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE (n.nspname = 'private' AND p.proname LIKE 'v1\_stock\_%') OR (n.nspname = 'public' AND p.proname LIKE 'brewsip\_stock\_%') LOOP
    EXECUTE format('DROP FUNCTION %s CASCADE', r.f);
  END LOOP;
END $do$;
DROP TABLE public.stock_changes, public.stock_count_lines, public.stock_counts, public.stock_moves, public.stock_orders, public.stock_items;
NOTIFY pgrst, 'reload schema';
COMMIT;
