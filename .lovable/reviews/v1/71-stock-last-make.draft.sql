-- 71: Kho hàng, the board "Hôm nay đã làm" (Owner 2026-12-25). Each item carries its newest batch, so the next shift sees when kem mặn was last made. Needs 70.
-- Read-only: one more field in brewsip_stock_day. Rollback: 71-stock-last-make.rollback.draft.sql
BEGIN;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE a text := $a$'due', private.v1_stock_due(i))$a$; d text := pg_get_functiondef('public.brewsip_stock_day(uuid,date)'::regprocedure); BEGIN
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION '71: brewsip_stock_day is not the expected version'; END IF;
  EXECUTE replace(d, a, $a$'due', private.v1_stock_due(i), 'last_make', (SELECT private.v1_stock_move_json(m) FROM public.stock_moves m
          WHERE m.item_id = i.id AND m.action = 'make' AND m.voided_at IS NULL AND m.work_date <= d ORDER BY m.at DESC, m.seq DESC LIMIT 1))$a$);
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
