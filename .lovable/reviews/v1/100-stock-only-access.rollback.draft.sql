-- Undoes 100. Who was allowed goes too (stock_keepers); what they wrote in Kho hàng stays.
BEGIN;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT p.oid::regprocedure AS f FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
      WHERE n.nspname IN ('public','private') AND p.proname NOT IN ('v1_stock_manager','v1_stock_keeper','v1_stock_bill_taker','brewsip_my_stock_stores')
        AND (position('private.v1_stock_manager(' IN p.prosrc) > 0 OR position('private.v1_stock_keeper(' IN p.prosrc) > 0 OR position('private.v1_stock_list_admin(' IN p.prosrc) > 0) LOOP
    d := pg_get_functiondef(r.f);
    d := replace(d, 'private.v1_stock_manager(', 'private.v1_sched_admin(');
    d := replace(d, 'NOT (private.has_store_access(_store) OR private.v1_stock_keeper(_store))', 'NOT private.has_store_access(_store)');
    d := replace(d, '(private.has_store_access(s) OR private.v1_stock_keeper(s))', 'private.has_store_access(s)');
    d := replace(d, 'private.v1_stock_list_admin(', 'private.v1_stock_admin(');
    d := replace(d, $a$ 'can_edit_items', private.v1_sched_admin(_store),$a$, '');
    d := replace(d, $a$'recipe', CASE WHEN private.v1_sched_admin(_store) THEN$a$, $a$'recipe', CASE WHEN mgr THEN$a$);
    EXECUTE d;
  END LOOP;
END $do$;
CREATE OR REPLACE FUNCTION private.v1_stock_bill_taker(_store uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT private.v1_kpi_can(_store, ARRAY['partner','manager','shift_leader']::public.app_role[]) $f$;
DROP FUNCTION public.brewsip_admin_set_stock_keeper(uuid, uuid, boolean);
DROP FUNCTION public.brewsip_admin_stock_keepers();
DROP FUNCTION public.brewsip_my_stock_stores();
DROP FUNCTION private.v1_stock_manager(uuid);
DROP FUNCTION private.v1_stock_keeper(uuid);
DROP FUNCTION private.v1_stock_list_admin(uuid);
DROP FUNCTION private.v1_runs_a_store(uuid);
DROP TABLE public.stock_keepers;
NOTIFY pgrst, 'reload schema';
COMMIT;
