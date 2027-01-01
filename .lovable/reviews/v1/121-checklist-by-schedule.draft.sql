-- 121: checklist follows the schedule (Owner 2027-01-01: "tự xem lịch ... hôm nay không có ca thì checklist tự động đóng được không?"). Needs 61, 97, 98, 101.
-- * A shift's list opens only when somebody is on the PUBLISHED schedule for 30 minutes or more of it (Nghỉ có phép does not count), or has punched in.
--   A store that never made a schedule keeps its lists every day.
-- * A list already open for a shift that turns out to have nobody is closed again, of the last 3 days too, as far as nobody touched its tasks.
-- * Left-over work of earlier days waits while nobody is there: such shifts are passed over, and closed days do not use up the 3 days or the "quá 1 ngày".
-- * "Hủy việc này" needs no reason and leaves nothing to conclude; brewsip_checklist_act_many does one thing to many tasks.
-- The app before this keeps working. Rollback: 121-checklist-by-schedule.rollback.draft.sql
BEGIN;
CREATE FUNCTION private.v1_cl_manned(_store uuid, _date date, _slot text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT NOT EXISTS (SELECT 1 FROM public.schedule_weeks w WHERE w.store_id = _store)
    OR EXISTS (SELECT 1 FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id = a.week_id AND w.status = 'published'
      WHERE a.store_id = _store AND a.work_date = _date AND a.leave_reason IS NULL
        AND least(private.v1_vn_ts(_date, a.end_time), x.e) - greatest(private.v1_vn_ts(_date, a.start_time), x.b) >= interval '30 minutes')
    OR EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.store_id = _store AND r.work_date = _date AND r.check_in_at < x.e - interval '30 minutes'
      AND CASE WHEN r.check_out_at IS NOT NULL THEN r.check_out_at > x.b + interval '30 minutes'
        WHEN r.sched_end IS NOT NULL THEN private.v1_vn_ts(r.work_date, r.sched_end) > x.b + interval '30 minutes'
        -- Off the schedule and still in: the list is there at once, also for who comes early. After 10 hours = forgot Ra ca.
        WHEN r.check_in_at > now() - interval '10 hours' THEN now() >= x.b - interval '1 hour'
        ELSE r.check_in_at + interval '1 hour' > x.b + interval '30 minutes' END)
  FROM private.v1_cl_hours(_store) h, LATERAL (SELECT private.v1_cl_start(h, _date, _slot) AS b, private.v1_cl_end(h, _date, _slot) AS e) x $$;

-- Days from _from to _to on which nobody was there at all.
CREATE FUNCTION private.v1_cl_closed_days(_store uuid, _from date, _to date) RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT count(*)::int FROM generate_series(_from::timestamp, _to::timestamp, interval '1 day') g
  WHERE NOT (private.v1_cl_manned(_store, g::date, 'morning') OR private.v1_cl_manned(_store, g::date, 'afternoon') OR private.v1_cl_manned(_store, g::date, 'evening')) $$;

-- Takes away what opened for a shift nobody worked. A task somebody did, explained, gave away or judged stays.
CREATE FUNCTION private.v1_cl_close_empty(_store uuid, _today date, _h time[]) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r record; ids uuid[]; n integer;
BEGIN
  FOR r IN SELECT c.run_id, c.origin_date, c.origin_slot, count(*) AS total FROM public.checklist_tasks c
    WHERE c.store_id = _store AND c.origin_date BETWEEN _today - private.v1_cl_max_days() AND _today GROUP BY 1, 2, 3 LOOP
    CONTINUE WHEN private.v1_cl_manned(_store, r.origin_date, r.origin_slot);
    SELECT array_agg(c.id) INTO ids FROM public.checklist_tasks c WHERE c.run_id = r.run_id AND c.status IN ('pending','transferred') AND c.reviewed_at IS NULL AND NOT c.review_again
      AND NOT EXISTS (SELECT 1 FROM public.checklist_task_events v WHERE v.task_id = c.id)
      AND NOT EXISTS (SELECT 1 FROM public.checklist_task_transfers m WHERE m.task_id = c.id AND (m.reason IS NOT NULL OR m.started_by IS NOT NULL))
      AND NOT EXISTS (SELECT 1 FROM public.initiative_points p WHERE p.task_id = c.id)
      AND NOT EXISTS (SELECT 1 FROM public.checklist_task_reports p WHERE p.task_id = c.id)
      AND NOT EXISTS (SELECT 1 FROM public.checklist_task_results q WHERE q.run_id = c.run_id AND q.item_id = c.item_id AND (q.result IS NOT NULL OR q.verified_by IS NOT NULL))
      AND NOT EXISTS (SELECT 1 FROM public.checklist_item_responses q WHERE q.run_id = c.run_id AND q.item_id = c.item_id);
    n := coalesce(cardinality(ids), 0);
    -- Partly done while the shift can still get somebody: left whole, or the rest could not come back.
    CONTINUE WHEN n = 0 OR (n < r.total AND now() < private.v1_cl_end(_h, r.origin_date, r.origin_slot));
    DELETE FROM public.checklist_task_results q USING public.checklist_tasks c WHERE c.id = ANY(ids) AND q.run_id = c.run_id AND q.item_id = c.item_id;
    DELETE FROM public.checklist_task_transfers WHERE task_id = ANY(ids);
    DELETE FROM public.checklist_tasks WHERE id = ANY(ids);
    IF n = r.total THEN
      DELETE FROM public.checklist_shift_runs x WHERE x.id = r.run_id AND NOT x.busy AND x.note IS NULL
        AND NOT EXISTS (SELECT 1 FROM public.checklist_task_results q WHERE q.run_id = x.id) AND NOT EXISTS (SELECT 1 FROM public.checklist_item_responses q WHERE q.run_id = x.id)
        AND NOT EXISTS (SELECT 1 FROM public.shift_run_details q WHERE q.run_id = x.id) AND NOT EXISTS (SELECT 1 FROM public.shift_bonus_awards q WHERE q.run_id = x.id);
    END IF;
  END LOOP;
END $$;

-- One decision for many tasks. What cannot be done to a task (finished meanwhile, one's own reason) is left and counted.
CREATE FUNCTION public.brewsip_checklist_act_many(_tasks uuid[], _action text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE t uuid; ok integer := 0; why text;
BEGIN
  IF _action IS NULL OR _action NOT IN ('cancel','objective','done') OR coalesce(cardinality(_tasks), 0) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Chọn từ 1 đến 100 việc'; END IF;
  FOR t IN SELECT DISTINCT x FROM unnest(_tasks) x ORDER BY x LOOP
    BEGIN
      PERFORM public.brewsip_checklist_act(t, CASE _action WHEN 'cancel' THEN 'cancel' ELSE 'review' END, CASE WHEN _action = 'cancel' THEN '{}'::jsonb ELSE jsonb_build_object('decision', _action) END);
      ok := ok + 1;
    EXCEPTION WHEN raise_exception OR insufficient_privilege THEN why := coalesce(why, SQLERRM);
    END;
  END LOOP;
  IF ok = 0 THEN RAISE EXCEPTION '%', why; END IF;
  RETURN jsonb_build_object('done', ok, 'left', (SELECT count(DISTINCT x) FROM unnest(_tasks) x) - ok, 'why', why);
END $$;
REVOKE ALL ON FUNCTION public.brewsip_checklist_act_many(uuid[],text), private.v1_cl_manned(uuid,date,text), private.v1_cl_closed_days(uuid,date,date), private.v1_cl_close_empty(uuid,date,time[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_checklist_act_many(uuid[],text) TO authenticated;

DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    (1, 'private.v1_cl_sync(uuid)', $a$  -- Today, plus the last days nobody opened$a$, $b$  PERFORM private.v1_cl_close_empty(_store, today, h);
  -- Today, plus the last days nobody opened$b$),
    (2, 'private.v1_cl_sync(uuid)', $a$      nm := left(btrim(t.name), 70);$a$, $b$      CONTINUE WHEN NOT private.v1_cl_manned(_store, d, s); -- 121: nobody in that shift
      nm := left(btrim(t.name), 70);$b$),
    (3, 'private.v1_cl_step(public.checklist_tasks,timestamptz)', $a$nd > k.origin_date + private.v1_cl_max_days();
BEGIN$a$, $b$nd > k.origin_date + private.v1_cl_max_days() AND nd > k.origin_date + private.v1_cl_max_days() + private.v1_cl_closed_days(k.store_id, k.origin_date + 1, nd - 1);
BEGIN
  -- 121: nobody was in the shift that had it, so it goes on without a word.
  IF k.carry_count > 0 AND NOT stop AND k.block_reason IS NULL AND k.started_by IS NULL AND NOT private.v1_cl_manned(k.store_id, k.holder_date, k.holder_slot) THEN
    UPDATE public.checklist_tasks SET holder_date = nd, holder_slot = ns WHERE id = k.id RETURNING * INTO k;
    RETURN k;
  END IF;$b$),
    (4, 'private.v1_cl_json(public.checklist_tasks)', $a$      'mine', coalesce(k.done_by = auth.uid(), false),$a$, $b$      'mine', coalesce(k.done_by = auth.uid(), false),
      'closed_days', CASE WHEN k.carry_count > 0 AND private.v1_cl_open(k.status) THEN private.v1_cl_closed_days(k.store_id, k.origin_date + 1, private.v1_now_vn()::date) ELSE 0 END,$b$),
    (5, 'public.brewsip_approval_inbox()', $a$m.transferred_at < now() - interval '24 hours')$a$, $b$m.transferred_at < now() - interval '24 hours'
          AND m.transferred_at < now() - interval '24 hours' * (1 + private.v1_cl_closed_days(c.store_id, c.origin_date + 1, private.v1_now_vn()::date)))$b$),
    (6, 'public.brewsip_checklist_day(uuid,date)', $a$'end', to_char(h[s.i + 1], 'HH24:MI'),$a$, $b$'end', to_char(h[s.i + 1], 'HH24:MI'), 'manned', private.v1_cl_manned(_store, _date, s.slot),$b$),
    (7, 'public.brewsip_checklist_act(uuid,text,jsonb)', $a$    IF txt = '' THEN RAISE EXCEPTION 'Ghi lý do hủy việc này'; END IF;
$a$, ''),
    (8, 'public.brewsip_checklist_act(uuid,text,jsonb)', $a$SET status = 'cancelled' WHERE id = k.id;$a$, $b$SET status = 'cancelled', review_again = false, review_status = CASE review_status WHEN 'pending' THEN 'none' ELSE review_status END WHERE id = k.id;$b$),
    (9, 'public.brewsip_checklist_act(uuid,text,jsonb)', $a$'cancel', jsonb_build_object('note', txt));$a$, $b$'cancel', jsonb_build_object('note', nullif(txt, '')));$b$)) v(n, f, a, b) ORDER BY n LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '121: % (%) is not the expected version', r.f, r.n; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
-- Cancelled before this, yet still waiting in the bell.
UPDATE public.checklist_tasks SET review_status = 'none', review_again = false WHERE status = 'cancelled' AND review_status = 'pending';
NOTIFY pgrst, 'reload schema';
COMMIT;
