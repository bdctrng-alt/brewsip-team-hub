-- Takes 66 back; run it before the rollback of 65. The photos stay in the bucket, the list of bills is lost: export stock_bills first.
BEGIN;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_asset_access(text,text,boolean)', $a$/(materials|runs|initiative|bills)/$a$, $a$/(materials|runs|initiative)/$a$),
    ('private.v1_asset_access(text,text,boolean)', $a$ ELSIF _bucket='brewsip-checklists' AND split_part(_path,'/',2)='bills' AND _path ~ '\.(jpg|png|webp)$' THEN
  IF _write THEN RETURN private.has_store_access(s) AND NOT EXISTS(SELECT 1 FROM public.stock_bills b WHERE b.id=record_id); END IF;
  RETURN private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.stock_bills b WHERE b.id=record_id AND b.store_id=s AND (b.actor_id=auth.uid() OR private.v1_sched_admin(s)));
 END IF;
 RETURN false;$a$, $a$ END IF;
 RETURN false;$a$),
    ('public.brewsip_stock_count(uuid,uuid,jsonb,boolean)', $a$(l.total > (p.total + p.came) * 1.05 + 0.5 AND NOT EXISTS (SELECT 1 FROM public.stock_bills b WHERE b.store_id = _store AND b.done_at IS NULL AND b.voided_at IS NULL) OR$a$,
      $a$(l.total > (p.total + p.came) * 1.05 + 0.5 OR$a$),
    ('private.v1_stock_move_json(public.stock_moves)', $a$'finished', m.finished_at IS NOT NULL, 'by_bill', m.bill_id IS NOT NULL,$a$, $a$'finished', m.finished_at IS NOT NULL,$a$),
    ('public.brewsip_stock_day(uuid,date)', $a$    'bills', coalesce((SELECT jsonb_agg(jsonb_build_object('id', b.id, 'date', b.work_date, 'at', b.at, 'by', private.v1_person_label(b.actor_id), 'paths', b.paths, 'done', b.done_at IS NOT NULL,
        'done_by', private.v1_person_label(b.done_by), 'can_undo', b.done_at IS NULL AND (mgr OR b.actor_id = auth.uid() AND b.at > now() - interval '10 minutes')) ORDER BY b.at DESC)
        FROM public.stock_bills b WHERE b.store_id = _store AND b.voided_at IS NULL AND (b.work_date = d OR mgr AND b.done_at IS NULL)), '[]'),
    'expiring', coalesce($a$, $a$    'expiring', coalesce($a$)) v(f, a, b) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> length(r.a) THEN RAISE EXCEPTION '66: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
DROP FUNCTION public.brewsip_stock_bill_add(uuid,uuid,text[]), public.brewsip_stock_bill_done(uuid,jsonb), public.brewsip_stock_bill_void(uuid);
ALTER TABLE public.stock_moves DROP COLUMN bill_id;
DROP TABLE public.stock_bills;
NOTIFY pgrst, 'reload schema';
COMMIT;
