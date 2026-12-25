-- 76: Kho hàng, Trưởng ca types the numbers of a bill too (Owner 2026-12-25 "Mở cho trưởng ca"). Needs 75.
-- Only that: after "Vào ca", for their own store. Dropping somebody's bill, correcting later, recipes and the day report stay with Quản lý and up.
-- Rollback: 76-stock-bills-leader.rollback.draft.sql
BEGIN;
CREATE FUNCTION private.v1_stock_bill_taker(_store uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT private.v1_kpi_can(_store, ARRAY['partner','manager','shift_leader']::public.app_role[]) $$;
REVOKE ALL ON FUNCTION private.v1_stock_bill_taker(uuid) FROM PUBLIC, anon, authenticated;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_bill_done(uuid,jsonb,text)', $a$  PERFORM private.v1_stock_admin(b.store_id);$a$, $a$  PERFORM private.v1_stock_worker(b.store_id);
  IF NOT private.v1_stock_bill_taker(b.store_id) THEN RAISE EXCEPTION 'Chỉ Trưởng ca trở lên nhập được bill' USING ERRCODE = '42501'; END IF;$a$),
    ('private.v1_asset_access(text,text,boolean)', $a$(b.actor_id=auth.uid() OR private.v1_sched_admin(s))$a$, $a$(b.actor_id=auth.uid() OR private.v1_stock_bill_taker(s))$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$DECLARE mgr boolean;$a$, $a$DECLARE mgr boolean; take boolean;$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$  mgr := private.v1_sched_admin(_store);$a$, $a$  mgr := private.v1_sched_admin(_store); take := private.v1_stock_bill_taker(_store);$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$'can_manage', mgr,$a$, $a$'can_manage', mgr, 'can_take_bills', take,$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$'last_in', CASE WHEN mgr THEN$a$, $a$'last_in', CASE WHEN take THEN$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$OR mgr AND b.done_at IS NULL$a$, $a$OR take AND b.done_at IS NULL$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '76: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
