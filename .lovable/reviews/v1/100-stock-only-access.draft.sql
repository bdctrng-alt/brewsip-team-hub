-- 100: "làm Kho hàng" at another store, and nothing else there (Owner 2026-12-29: a Thái Phiên manager looks after Cát Linh's stock).
-- A row in stock_keepers lets a person who is Quản lý or up at some store do another store's Kho hàng without Vào ca there:
-- see it (Hôm nay), enter goods and bills, count, correct with a reason. The item list and the recipes stay with that store's own Quản lý and up.
-- It is not a store role: lịch, chấm công, vi phạm, lương, notices and everything else keep asking user_store_access.
-- Independent of 99. The DO block may be run again: after 99 goes live on a database that already has 100, run it once more.
BEGIN;
SET LOCAL check_function_bodies = off;
CREATE TABLE IF NOT EXISTS public.stock_keepers (
  user_id uuid NOT NULL REFERENCES public.profiles(id), store_id uuid NOT NULL REFERENCES public.stores(id),
  granted_by uuid NOT NULL, granted_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (user_id, store_id));
ALTER TABLE public.stock_keepers ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.stock_keepers FROM PUBLIC, anon, authenticated;

-- Whoever stops being Quản lý or up loses the stock of the other store too.
CREATE OR REPLACE FUNCTION private.v1_runs_a_store(_user uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT EXISTS (SELECT 1 FROM public.user_store_access a WHERE a.user_id = _user AND a.role IN ('manager','partner','operating_partner')) $f$;
CREATE OR REPLACE FUNCTION private.v1_stock_keeper(_store uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT private.v1_store_active(_store) AND EXISTS (SELECT 1 FROM public.stock_keepers k WHERE k.user_id = auth.uid() AND k.store_id = _store)
    AND private.v1_runs_a_store(auth.uid()) $f$;
-- Quản lý and up as far as Kho hàng is concerned.
CREATE OR REPLACE FUNCTION private.v1_stock_manager(_store uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT private.v1_sched_admin(_store) OR private.v1_stock_keeper(_store) $f$;
CREATE OR REPLACE FUNCTION private.v1_stock_bill_taker(_store uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT private.v1_kpi_can(_store, ARRAY['partner','manager','shift_leader']::public.app_role[]) OR private.v1_stock_keeper(_store) $f$;

-- The item list and recipes.
CREATE OR REPLACE FUNCTION private.v1_stock_list_admin(_store uuid) RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  PERFORM private.v1_stock_view(_store);
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên của cửa hàng này sửa được danh sách món' USING ERRCODE = '42501'; END IF;
END $f$;

DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_stock_view(uuid)', 'NOT private.has_store_access(_store)', 'NOT (private.has_store_access(_store) OR private.v1_stock_keeper(_store))'),
    ('private.v1_asset_access(text,text,boolean)', 'RETURN private.has_store_access(s) AND NOT EXISTS(SELECT 1 FROM public.stock_bills', 'RETURN (private.has_store_access(s) OR private.v1_stock_keeper(s)) AND NOT EXISTS(SELECT 1 FROM public.stock_bills'),
    ('private.v1_asset_access(text,text,boolean)', 'RETURN private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.stock_bills', 'RETURN (private.has_store_access(s) OR private.v1_stock_keeper(s)) AND EXISTS(SELECT 1 FROM public.stock_bills')) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    CONTINUE WHEN position(r.b IN d) > 0;
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '100: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
  FOR r IN SELECT f, to_regprocedure(f) AS id FROM unnest(ARRAY['private.v1_stock_admin(uuid)', 'private.v1_stock_must_punch(uuid)', 'private.v1_stock_morning_redo(public.stock_mornings)',
      'public.brewsip_stock_bill_void(uuid)', 'public.brewsip_stock_count(uuid,uuid,jsonb,boolean)', 'public.brewsip_stock_count_fix(uuid,uuid,numeric,numeric,text)',
      'public.brewsip_stock_day(uuid,date)', 'public.brewsip_stock_fix(uuid,text,numeric,numeric)']) f
      -- the morning count of 99 may not be there yet
      WHERE f NOT LIKE '%morning%' OR to_regclass('public.stock_mornings') IS NOT NULL LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    CONTINUE WHEN position('private.v1_stock_manager(' IN d) > 0;
    IF position('private.v1_sched_admin(' IN d) = 0 THEN RAISE EXCEPTION '100: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, 'private.v1_sched_admin(', 'private.v1_stock_manager(');
  END LOOP;
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', 'private.v1_stock_admin(', 'private.v1_stock_list_admin('),
    ('public.brewsip_stock_sort(uuid,uuid[])', 'private.v1_stock_admin(', 'private.v1_stock_list_admin('),
    ('public.brewsip_stock_day(uuid,date)', $a$'can_manage', mgr,$a$, $a$'can_manage', mgr, 'can_edit_items', private.v1_sched_admin(_store),$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$'recipe', CASE WHEN mgr THEN$a$, $a$'recipe', CASE WHEN private.v1_sched_admin(_store) THEN$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    CONTINUE WHEN position(r.b IN d) > 0;
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '100: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;

-- The stores this person only does the stock of (for the store picker on Kho hàng).
CREATE OR REPLACE FUNCTION public.brewsip_my_stock_stores() RETURNS TABLE(id uuid, store_name text, is_active boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT s.id, s.store_name, s.is_active FROM public.stock_keepers k JOIN public.stores s ON s.id = k.store_id
  WHERE k.user_id = auth.uid() AND private.v1_stock_keeper(k.store_id)
    AND NOT EXISTS (SELECT 1 FROM public.user_store_access a WHERE a.user_id = k.user_id AND a.store_id = k.store_id)
  ORDER BY s.store_name $f$;
CREATE OR REPLACE FUNCTION public.brewsip_admin_stock_keepers() RETURNS TABLE(user_id uuid, store_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN QUERY SELECT k.user_id, k.store_id FROM public.stock_keepers k;
END $f$;
CREATE OR REPLACE FUNCTION public.brewsip_admin_set_stock_keeper(_user uuid, _store uuid, _on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  PERFORM private.v1_require_owner();
  IF _on THEN
    IF NOT private.v1_store_active(_store) THEN RAISE EXCEPTION 'Cửa hàng này đã ngừng hoạt động.'; END IF;
    IF NOT private.v1_runs_a_store(_user) THEN RAISE EXCEPTION 'Chỉ cấp được cho người đang là Quản lý trở lên ở một cửa hàng.'; END IF;
    IF EXISTS (SELECT 1 FROM public.user_store_access a WHERE a.user_id = _user AND a.store_id = _store) THEN RAISE EXCEPTION 'Người này đã có vai trò ở cửa hàng này rồi.'; END IF;
    INSERT INTO public.stock_keepers(user_id, store_id, granted_by) VALUES (_user, _store, auth.uid()) ON CONFLICT DO NOTHING;
  ELSE
    DELETE FROM public.stock_keepers k WHERE k.user_id = _user AND k.store_id = _store;
  END IF;
  IF NOT FOUND THEN RETURN; END IF;
  PERFORM private.v1_admin_audit('stock_access_changed', 'stock_keepers', _user, jsonb_build_object('store', _store, 'on', _on), NULL);
END $f$;

REVOKE ALL ON FUNCTION private.v1_runs_a_store(uuid), private.v1_stock_list_admin(uuid), private.v1_stock_keeper(uuid), private.v1_stock_manager(uuid), private.v1_stock_bill_taker(uuid),
  public.brewsip_my_stock_stores(), public.brewsip_admin_stock_keepers(), public.brewsip_admin_set_stock_keeper(uuid, uuid, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_my_stock_stores(), public.brewsip_admin_stock_keepers(), public.brewsip_admin_set_stock_keeper(uuid, uuid, boolean) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
