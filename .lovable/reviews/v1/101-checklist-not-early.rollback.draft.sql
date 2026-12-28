-- Undoes 101. Tasks made while it was on can be ticked at any hour again; "no_early" and "open_from" in a template are then ignored.
BEGIN;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_cl_template_guard()', $a$    OR (x ? 'no_early' AND jsonb_typeof(x->'no_early') <> 'boolean')
    OR (x ? 'open_from' AND coalesce(x->>'open_from','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$')
    OR (x ? 'food' AND$a$, $a$    OR (x ? 'food' AND$a$),
    ('private.v1_cl_make_tasks()', $a$ i int; due timestamptz; e uuid; opens timestamptz;$a$, $a$ i int; due timestamptz; e uuid;$a$),
    ('private.v1_cl_make_tasks()', $a$    -- 101: not before its shift, or its own hour. An hour after the shift is over would never open: the start of the shift then.
    opens := CASE WHEN (x->>'no_early')::boolean THEN private.v1_cl_start(h, NEW.run_date, s) END;
    IF opens IS NOT NULL AND x ? 'open_from' AND private.v1_vn_ts(NEW.run_date, (x->>'open_from')::time) < private.v1_cl_end(h, NEW.run_date, s) THEN
      opens := private.v1_vn_ts(NEW.run_date, (x->>'open_from')::time); END IF;
    INSERT INTO public.checklist_tasks($a$, $a$    INSERT INTO public.checklist_tasks($a$),
    ('private.v1_cl_make_tasks()', $a$holder_date, holder_slot, created_by, opens_at)$a$, $a$holder_date, holder_slot, created_by)$a$),
    ('private.v1_cl_make_tasks()', $a$NEW.run_date, s, due, NEW.run_date, s, NEW.created_by, opens);$a$, $a$NEW.run_date, s, due, NEW.run_date, s, NEW.created_by);$a$),
    ('private.v1_cl_finish(public.checklist_tasks,jsonb)', $a$  IF k.opens_at > now() THEN RAISE EXCEPTION 'Việc này không làm trước được. Từ % mới làm.', to_char(k.opens_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI'); END IF;
  IF NOT k.transferable AND k.stopped_at IS NOT NULL$a$, $a$  IF NOT k.transferable AND k.stopped_at IS NOT NULL$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '101: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
ALTER TABLE public.checklist_tasks DROP COLUMN opens_at;
NOTIFY pgrst, 'reload schema';
COMMIT;
