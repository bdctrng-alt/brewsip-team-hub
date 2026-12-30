-- 105: Kiểm hàng, "1,5 gói" (Owner 2026-12-30: muối hồng còn 1,5 gói thì nhân viên không nhập được; he sets it per item himself). Needs 100.
-- decimals = the count of this item may be a part of a unit. On for every item to begin with; "Danh sách món" switches it.
-- The numbers themselves were always numeric(12,2); only the app refused them. Items counted as "dây + cái" stay whole in the app.
-- An app version that does not send "decimals" leaves it as it is. Rollback: 105-stock-decimals.rollback.draft.sql
BEGIN;
ALTER TABLE public.stock_items ADD COLUMN decimals boolean NOT NULL DEFAULT true;
SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_day(uuid,date)', $a$'counted', i.counted,$a$, $a$'counted', i.counted, 'decimals', i.decimals,$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$AND counted <> (_data->>'counted')::boolean;$a$, $a$AND counted <> (_data->>'counted')::boolean;
  UPDATE public.stock_items SET decimals = (_data->>'decimals')::boolean WHERE id = _id AND decimals <> (_data->>'decimals')::boolean;$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '105: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
