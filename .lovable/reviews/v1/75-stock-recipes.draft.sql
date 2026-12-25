-- 75: Kho hàng, what goes into a made item (Owner 2026-12-25: "công thức thì tao tự điền"). Needs 74.
-- Only compared with the closing count, for Quản lý and up: batches still take nothing off the stock and staff do not see recipes.
-- made_only = that ingredient goes into made items and nothing else, so a difference means something. Rich or Whip also go into drinks sold in FABi.
-- A changed recipe is a new row; the old one gets ended_at. Rollback: 75-stock-recipes.rollback.draft.sql
BEGIN;
ALTER TABLE public.stock_items ADD COLUMN made_only boolean NOT NULL DEFAULT false;
CREATE TABLE public.stock_recipes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  made_id uuid NOT NULL REFERENCES public.stock_items(id),
  item_id uuid NOT NULL REFERENCES public.stock_items(id),
  -- For one batch_unit of the made item: 200 g.
  qty numeric(12,3) NOT NULL CHECK (qty > 0),
  unit text NOT NULL CHECK (length(btrim(unit)) BETWEEN 1 AND 20),
  -- How many of that unit are in one unit of the ingredient (1 gói = 1000 g), when the item itself does not say.
  per_unit numeric(12,3) CHECK (per_unit > 0),
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  ended_at timestamptz,
  CHECK (made_id <> item_id)
);
CREATE UNIQUE INDEX stock_recipes_now ON public.stock_recipes(made_id, item_id) WHERE ended_at IS NULL;
CREATE INDEX stock_recipes_item ON public.stock_recipes(item_id) WHERE ended_at IS NULL;
ALTER TABLE public.stock_recipes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.stock_recipes FROM PUBLIC, anon, authenticated;

-- _rows = [{"item", "qty", "unit", "per", "made_only"}], the whole recipe. NULL = an app version that does not know recipes: nothing changes.
CREATE FUNCTION private.v1_stock_recipe_save(_made uuid, _store uuid, _rows jsonb) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE x jsonb; i public.stock_items; q numeric; per numeric; u text;
BEGIN
  IF _rows IS NULL OR jsonb_typeof(_rows) <> 'array' THEN RETURN; END IF;
  IF jsonb_array_length(_rows) > 30 THEN RAISE EXCEPTION 'Công thức tối đa 30 nguyên liệu'; END IF;
  IF jsonb_array_length(_rows) > 0 AND NOT EXISTS (SELECT 1 FROM public.stock_items s WHERE s.id = _made AND s.kind = 'made') THEN RAISE EXCEPTION 'Chỉ món tự làm mới có công thức'; END IF;
  IF (SELECT count(*) <> count(DISTINCT v->>'item') FROM jsonb_array_elements(_rows) v) THEN RAISE EXCEPTION 'Công thức có một nguyên liệu ghi hai lần'; END IF;
  UPDATE public.stock_recipes r SET ended_at = now() WHERE r.made_id = _made AND r.ended_at IS NULL AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(_rows) v
    WHERE (v->>'item')::uuid = r.item_id AND (v->>'qty')::numeric = r.qty AND btrim(v->>'unit') = r.unit AND (v->>'per')::numeric IS NOT DISTINCT FROM r.per_unit);
  FOR x IN SELECT v FROM jsonb_array_elements(_rows) v LOOP
    SELECT * INTO i FROM public.stock_items s WHERE s.id = (x->>'item')::uuid AND s.store_id = _store AND s.kind = 'bought';
    IF i.id IS NULL THEN RAISE EXCEPTION 'Nguyên liệu trong công thức phải là món mua về của cửa hàng này'; END IF;
    q := (x->>'qty')::numeric; per := (x->>'per')::numeric; u := btrim(coalesce(x->>'unit', ''));
    IF q IS NULL OR q <= 0 OR q > 1000000 OR per <= 0 OR per > 1000000 OR u = '' THEN RAISE EXCEPTION 'Nhập lượng “%” trong công thức', i.name; END IF;
    INSERT INTO public.stock_recipes(made_id, item_id, qty, unit, per_unit, created_by) VALUES (_made, i.id, q, u, per, auth.uid()) ON CONFLICT DO NOTHING;
    -- "1 gói = 1000 g" is the same fact the closing count needs.
    UPDATE public.stock_items s SET sub_per_unit = per WHERE s.id = i.id AND s.sub_unit = u AND s.sub_per_unit IS NULL AND per IS NOT NULL;
    UPDATE public.stock_items s SET made_only = (x->>'made_only')::boolean WHERE s.id = i.id AND s.made_only <> (x->>'made_only')::boolean;
  END LOOP;
END $$;
REVOKE ALL ON FUNCTION private.v1_stock_recipe_save(uuid, uuid, jsonb) FROM PUBLIC, anon, authenticated;
-- What the batches written down between the count before and the count at _at should have taken, in the unit of the ingredient.
-- NULL = in no recipe, no count before, or a unit that cannot be worked out.
CREATE FUNCTION private.v1_stock_recipe_used(i public.stock_items, _at timestamptz) RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT CASE WHEN count(*) = count(z.per) THEN sum(z.made * z.qty / z.per) END
  FROM (SELECT r.qty, CASE WHEN r.unit = i.unit THEN 1 WHEN r.unit = i.sub_unit THEN coalesce(i.sub_per_unit, r.per_unit) ELSE r.per_unit END AS per,
      (SELECT coalesce(sum(m.qty), 0) FROM public.stock_moves m WHERE m.item_id = r.made_id AND m.action = 'make' AND m.voided_at IS NULL AND m.unit = s.batch_unit AND m.at > p.at AND m.at <= _at) AS made
    FROM public.stock_recipes r JOIN public.stock_items s ON s.id = r.made_id
      JOIN (SELECT max(c.at) AS at FROM public.stock_counts c JOIN public.stock_count_lines l ON l.count_id = c.id WHERE l.item_id = i.id AND c.voided_at IS NULL AND c.at < _at) p ON p.at IS NOT NULL
    WHERE r.item_id = i.id AND r.ended_at IS NULL) z $$;
REVOKE ALL ON FUNCTION private.v1_stock_recipe_used(public.stock_items, timestamptz) FROM PUBLIC, anon, authenticated;

SET LOCAL check_function_bodies = off;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.brewsip_stock_day(uuid,date)', $a$'counted', i.counted,$a$, $a$'counted', i.counted, 'made_only', mgr AND i.made_only,
        'recipe', CASE WHEN mgr THEN (SELECT jsonb_agg(jsonb_build_object('item', w.item_id, 'qty', w.qty, 'unit', w.unit, 'per', w.per_unit) ORDER BY w.created_at, w.id) FROM public.stock_recipes w WHERE w.made_id = i.id AND w.ended_at IS NULL) END,$a$),
    ('public.brewsip_stock_report(uuid,date)', $a$'usual', a.usual * u.days,$a$, $a$'usual', a.usual * u.days, 'per', i.sub_per_unit, 'made_only', i.made_only, 'recipe', CASE WHEN l.unit = i.unit THEN private.v1_stock_recipe_used(i, c.at) END,$a$),
    ('public.brewsip_stock_item_save(uuid,uuid,jsonb)', $a$AND counted <> (_data->>'counted')::boolean;$a$, $a$AND counted <> (_data->>'counted')::boolean;
  PERFORM private.v1_stock_recipe_save(_id, _store, _data->'recipe');$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '75: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
