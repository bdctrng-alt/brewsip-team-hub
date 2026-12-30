-- Back to "until 12:00" (99).
BEGIN;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_stock_morning_day(uuid)', $a$private.v1_stock_morning_open(_store)$a$, $a$private.v1_stock_morning_open()$a$),
    ('public.brewsip_stock_morning(uuid,uuid,jsonb)', $a$  IF m.id IS NULL AND NOT private.v1_stock_morning_open(_store) THEN RAISE EXCEPTION 'Quá 60 phút từ lúc mở quán rồi nên không đếm cốc sáng nay nữa.'; END IF;
$a$, '')) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '109: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DROP FUNCTION private.v1_stock_morning_open(uuid);
COMMIT;
