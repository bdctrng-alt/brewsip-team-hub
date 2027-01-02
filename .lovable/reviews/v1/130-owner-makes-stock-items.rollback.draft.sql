-- Inverse of 130-owner-makes-stock-items.draft.sql: back to 129 (Quản lý make items; an item one store has is theirs to change).
DROP FUNCTION public.brewsip_stock_chain_set(uuid, uuid, boolean);
DROP FUNCTION public.brewsip_stock_chain();
CREATE OR REPLACE FUNCTION private.v1_stock_shared_ok(_catalog uuid, _store uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT private.is_owner() OR cardinality(private.v1_stock_shared_with(_catalog, _store)) = 0 $function$;
DO $patch$
DECLARE d text;
BEGIN
  d := pg_get_functiondef('private.v1_stock_recipe_save(uuid,uuid,jsonb)'::regprocedure);
  EXECUTE replace(d, 'AND per IS NOT NULL AND private.is_owner();', 'AND per IS NOT NULL;');
  d := pg_get_functiondef('public.brewsip_stock_add_shared(uuid,uuid[])'::regprocedure);
  EXECUTE replace(d, E'\n  IF NOT private.is_owner() THEN RAISE EXCEPTION ''Chỉ chủ đưa món vào cửa hàng. Hãy báo chủ món cần thêm.'' USING ERRCODE = ''42501''; END IF;', '');
  d := pg_get_functiondef('public.brewsip_stock_day(uuid,date)'::regprocedure);
  EXECUTE replace(replace(d, $a$ 'can_add_items', private.is_owner(),$a$, ''), $a$'shared', CASE WHEN ed AND private.is_owner() THEN$a$, $a$'shared', CASE WHEN ed THEN$a$);
END $patch$;
-- brewsip_stock_item_save: run its definition from 129-shared-stock-list.draft.sql again.
