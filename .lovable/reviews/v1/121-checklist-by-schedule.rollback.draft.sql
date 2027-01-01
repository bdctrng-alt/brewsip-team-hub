-- Inverse of 121. Lists taken away for empty shifts do not come back; tasks cancelled meanwhile stay cancelled.
BEGIN;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    (1, 'private.v1_cl_sync(uuid)', $a$  PERFORM private.v1_cl_close_empty(_store, today, h);
  -- Today, plus the last days nobody opened$a$, $b$  -- Today, plus the last days nobody opened$b$),
    (2, 'private.v1_cl_sync(uuid)', $a$      CONTINUE WHEN NOT private.v1_cl_manned(_store, d, s); -- 121: nobody in that shift
      nm := left(btrim(t.name), 70);$a$, $b$      nm := left(btrim(t.name), 70);$b$),
    (3, 'private.v1_cl_step(public.checklist_tasks,timestamptz)', $a$nd > k.origin_date + private.v1_cl_max_days() AND nd > k.origin_date + private.v1_cl_max_days() + private.v1_cl_closed_days(k.store_id, k.origin_date + 1, nd - 1);
BEGIN
  -- 121: nobody was in the shift that had it, so it goes on without a word.
  IF k.carry_count > 0 AND NOT stop AND k.block_reason IS NULL AND k.started_by IS NULL AND NOT private.v1_cl_manned(k.store_id, k.holder_date, k.holder_slot) THEN
    UPDATE public.checklist_tasks SET holder_date = nd, holder_slot = ns WHERE id = k.id RETURNING * INTO k;
    RETURN k;
  END IF;$a$, $b$nd > k.origin_date + private.v1_cl_max_days();
BEGIN$b$),
    (4, 'private.v1_cl_json(public.checklist_tasks)', $a$      'mine', coalesce(k.done_by = auth.uid(), false),
      'closed_days', CASE WHEN k.carry_count > 0 AND private.v1_cl_open(k.status) THEN private.v1_cl_closed_days(k.store_id, k.origin_date + 1, private.v1_now_vn()::date) ELSE 0 END,$a$, $b$      'mine', coalesce(k.done_by = auth.uid(), false),$b$),
    (5, 'public.brewsip_approval_inbox()', $a$m.transferred_at < now() - interval '24 hours'
          AND m.transferred_at < now() - interval '24 hours' * (1 + private.v1_cl_closed_days(c.store_id, c.origin_date + 1, private.v1_now_vn()::date)))$a$, $b$m.transferred_at < now() - interval '24 hours')$b$),
    (6, 'public.brewsip_checklist_day(uuid,date)', $a$'end', to_char(h[s.i + 1], 'HH24:MI'), 'manned', private.v1_cl_manned(_store, _date, s.slot),$a$, $b$'end', to_char(h[s.i + 1], 'HH24:MI'),$b$),
    (7, 'public.brewsip_checklist_act(uuid,text,jsonb)', $a$  ELSIF _action = 'cancel' THEN
    IF NOT private.v1_cl_open(k.status) THEN RAISE EXCEPTION 'Việc này không còn mở'; END IF;
$a$, $b$  ELSIF _action = 'cancel' THEN
    IF NOT private.v1_cl_open(k.status) THEN RAISE EXCEPTION 'Việc này không còn mở'; END IF;
    IF txt = '' THEN RAISE EXCEPTION 'Ghi lý do hủy việc này'; END IF;
$b$),
    (8, 'public.brewsip_checklist_act(uuid,text,jsonb)', $a$SET status = 'cancelled', review_again = false, review_status = CASE review_status WHEN 'pending' THEN 'none' ELSE review_status END WHERE id = k.id;$a$, $b$SET status = 'cancelled' WHERE id = k.id;$b$),
    (9, 'public.brewsip_checklist_act(uuid,text,jsonb)', $a$'cancel', jsonb_build_object('note', nullif(txt, '')));$a$, $b$'cancel', jsonb_build_object('note', txt));$b$)) v(n, f, a, b) ORDER BY n LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '121: % (%) is not the expected version', r.f, r.n; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DROP FUNCTION public.brewsip_checklist_act_many(uuid[],text);
DROP FUNCTION private.v1_cl_close_empty(uuid,date,time[]);
DROP FUNCTION private.v1_cl_closed_days(uuid,date,date);
DROP FUNCTION private.v1_cl_manned(uuid,date,text);
NOTIFY pgrst, 'reload schema';
COMMIT;
