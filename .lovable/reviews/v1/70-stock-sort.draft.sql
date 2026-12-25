-- 70: Kho hàng, Quản lý puts the items in the order of the closing count (Owner 2026-12-25: "tao có thể sắp xếp lại"). Needs 65.
-- One new function, no data changed. Rollback: 70-stock-sort.rollback.draft.sql
BEGIN;
CREATE FUNCTION public.brewsip_stock_sort(_store uuid, _items uuid[]) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.v1_stock_admin(_store);
  PERFORM pg_advisory_xact_lock(hashtextextended('brewsip-stock:' || _store, 0));
  -- Every item of this store exactly once: an item added meanwhile, or one of another store, is refused.
  IF ARRAY(SELECT x FROM unnest(_items) x ORDER BY x) IS DISTINCT FROM ARRAY(SELECT i.id FROM public.stock_items i WHERE i.store_id = _store ORDER BY i.id) THEN
    RAISE EXCEPTION 'Danh sách món vừa thay đổi, tải lại trang rồi sắp xếp lại';
  END IF;
  UPDATE public.stock_items i SET sort_order = z.n * 10 FROM unnest(_items) WITH ORDINALITY z(id, n)
    WHERE i.id = z.id AND i.store_id = _store AND i.sort_order <> z.n * 10;
END $$;
REVOKE ALL ON FUNCTION public.brewsip_stock_sort(uuid, uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_stock_sort(uuid, uuid[]) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
