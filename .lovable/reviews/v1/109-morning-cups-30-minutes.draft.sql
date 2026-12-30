-- 109: the loose cups are counted within 30 minutes of the first Vào ca of the day, not until 12:00 (Owner 2026-12-31: after 5 hours of selling nobody remembers how many cups went). Needs 99, 100.
-- Counted from the first Vào ca because some mornings a store opens at 08:00. Correcting a count that was sent stays as it was: the sender for 10 minutes, Quản lý until 12:00.
BEGIN;
CREATE FUNCTION private.v1_stock_morning_open(_store uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT private.v1_stock_morning_open() AND NOT EXISTS (SELECT 1 FROM public.attendance_records a
    WHERE a.store_id = _store AND a.work_date = private.v1_stock_today() AND a.check_in_at <= now() - interval '30 minutes') $f$;
REVOKE ALL ON FUNCTION private.v1_stock_morning_open(uuid) FROM PUBLIC, anon, authenticated;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_stock_morning_day(uuid)', $a$'open', private.v1_stock_morning_open(),$a$, $a$'open', private.v1_stock_morning_open(_store),$a$),
    ('public.brewsip_stock_morning(uuid,uuid,jsonb)', $a$  IF m.id IS NOT NULL THEN$a$, $a$  IF m.id IS NULL AND NOT private.v1_stock_morning_open(_store) THEN RAISE EXCEPTION 'Quá 30 phút từ lúc mở quán rồi nên không đếm cốc sáng nay nữa.'; END IF;
  IF m.id IS NOT NULL THEN$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '109: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
COMMIT;
