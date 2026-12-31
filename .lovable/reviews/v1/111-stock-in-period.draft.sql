-- 111: goods that came in over a week or a month, for Kho hàng → Xem kho (Owner 2026-12-31). Read-only; Quản lý of the store and above. Needs 105.
-- One row per item and unit (an item whose unit was changed has two). "waiting" = bills photographed in those days whose numbers nobody typed yet, so they are not in the totals.
BEGIN;
CREATE FUNCTION public.brewsip_stock_in(_store uuid, _from date, _to date) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  PERFORM private.v1_stock_admin(_store);
  IF _from IS NULL OR _to IS NULL OR _to < _from OR _to - _from > 366 THEN RAISE EXCEPTION 'Khoảng ngày không hợp lệ'; END IF;
  RETURN jsonb_build_object(
    'items', coalesce((SELECT jsonb_agg(jsonb_build_object('item_id', g.id, 'item', g.name, 'unit', g.unit, 'sub_unit', g.sub_unit, 'qty', g.qty, 'sub', g.sub, 'moves', g.moves) ORDER BY g.sort_order, g.created_at, g.unit)
      FROM (SELECT i.id, i.name, i.sort_order, i.created_at, m.unit, max(m.sub_unit) AS sub_unit, sum(m.qty) AS qty, sum(coalesce(m.sub, 0)) AS sub,
          jsonb_agg(jsonb_build_object('id', m.id, 'date', m.work_date, 'by', private.v1_person_label(m.actor_id), 'qty', m.qty, 'sub', coalesce(m.sub, 0), 'supplier', coalesce(b.supplier, '')) ORDER BY m.at DESC, m.seq DESC) AS moves
        FROM public.stock_moves m JOIN public.stock_items i ON i.id = m.item_id LEFT JOIN public.stock_bills b ON b.id = m.bill_id
        WHERE m.store_id = _store AND m.action = 'in' AND m.voided_at IS NULL AND m.qty + coalesce(m.sub, 0) > 0 AND m.work_date BETWEEN _from AND _to
        GROUP BY i.id, m.unit) g), '[]'),
    'waiting', (SELECT count(*) FROM public.stock_bills b WHERE b.store_id = _store AND b.voided_at IS NULL AND b.done_at IS NULL AND b.work_date BETWEEN _from AND _to));
END $f$;
REVOKE ALL ON FUNCTION public.brewsip_stock_in(uuid, date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_stock_in(uuid, date, date) TO authenticated;
COMMIT;
