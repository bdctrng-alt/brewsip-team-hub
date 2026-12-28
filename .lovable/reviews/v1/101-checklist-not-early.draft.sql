-- 101: some checklist tasks may not be done early (Owner 2026-12-29: "bật đèn trước 4:30 để làm gì, kiểm két ca tối").
-- * A task in a template gets "no_early": it opens when its shift starts, or at "open_from" (HH:MM), such as 16:30 for the lights.
-- * Until then nobody can tick it, Quản lý and Owner included. Everything else can still be done early by an earlier shift.
-- Run after 98. No existing task is changed; the app before this keeps working. Rollback: 101-checklist-not-early.rollback.draft.sql
BEGIN;
ALTER TABLE public.checklist_tasks ADD COLUMN opens_at timestamptz;

DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_cl_template_guard()', $a$    OR (x ? 'food' AND$a$, $a$    OR (x ? 'no_early' AND jsonb_typeof(x->'no_early') <> 'boolean')
    OR (x ? 'open_from' AND coalesce(x->>'open_from','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$')
    OR (x ? 'food' AND$a$),
    ('private.v1_cl_make_tasks()', $a$ i int; due timestamptz; e uuid;$a$, $a$ i int; due timestamptz; e uuid; opens timestamptz;$a$),
    ('private.v1_cl_make_tasks()', $a$    INSERT INTO public.checklist_tasks($a$, $a$    -- 101: not before its shift, or its own hour. An hour after the shift is over would never open: the start of the shift then.
    opens := CASE WHEN (x->>'no_early')::boolean THEN private.v1_cl_start(h, NEW.run_date, s) END;
    IF opens IS NOT NULL AND x ? 'open_from' AND private.v1_vn_ts(NEW.run_date, (x->>'open_from')::time) < private.v1_cl_end(h, NEW.run_date, s) THEN
      opens := private.v1_vn_ts(NEW.run_date, (x->>'open_from')::time); END IF;
    INSERT INTO public.checklist_tasks($a$),
    ('private.v1_cl_make_tasks()', $a$holder_date, holder_slot, created_by)$a$, $a$holder_date, holder_slot, created_by, opens_at)$a$),
    ('private.v1_cl_make_tasks()', $a$NEW.run_date, s, due, NEW.run_date, s, NEW.created_by);$a$, $a$NEW.run_date, s, due, NEW.run_date, s, NEW.created_by, opens);$a$),
    ('private.v1_cl_finish(public.checklist_tasks,jsonb)', $a$  IF NOT k.transferable AND k.stopped_at IS NOT NULL$a$, $a$  IF k.opens_at > now() THEN RAISE EXCEPTION 'Việc này không làm trước được. Từ % mới làm.', to_char(k.opens_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI'); END IF;
  IF NOT k.transferable AND k.stopped_at IS NOT NULL$a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '101: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
