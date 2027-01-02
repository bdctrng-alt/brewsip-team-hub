-- Inverse of 129-shared-stock-list.draft.sql. Each store keeps its own copy of every item, as it is at the time of the rollback;
-- the three items that took the shared definition (Chanh vàng, Chanh xanh, Nước dừa at Cát Linh) keep it.
DO $$ DECLARE r record; BEGIN FOR r IN SELECT def FROM private.v1_129_before LOOP EXECUTE r.def; END LOOP; END $$;
DROP FUNCTION public.brewsip_stock_add_shared(uuid, uuid[]);
DROP TRIGGER v1_push ON public.stock_catalog;
DROP TRIGGER v1_push ON public.stock_items;
DROP TRIGGER v1_link ON public.stock_items;
DROP FUNCTION private.v1_stock_shared_ok(uuid, uuid);
DROP FUNCTION private.v1_stock_shared_with(uuid, uuid);
DROP FUNCTION private.v1_stock_catalog_push();
DROP FUNCTION private.v1_stock_item_push();
DROP FUNCTION private.v1_stock_item_link();
DROP INDEX public.stock_items_catalog;
ALTER TABLE public.stock_items DROP COLUMN catalog_id;
DROP TABLE public.stock_catalog;
DROP TABLE private.v1_129_before;
