-- Rollback of 52: no suggestion, Trưởng ca can't propose. Proposals already sent stay (amounts are stored in full).
DO $do$
DECLARE x record; d text;
BEGIN
  FOR x IN SELECT * FROM (VALUES
    (1, 'private.v1_raise_facts(uuid)', $a$private.v1_last_raise(e.id)$a$,
      $b$(SELECT max(coalesce(r.effective_date, r.decided_at::date)) FROM public.raise_proposals r WHERE r.employee_id=e.id AND r.status='approved')$b$),
    (2, 'public.brewsip_raise_candidates(uuid)', $a$private.v1_raise_can_propose_for(e.id)$a$,
      $b$private.v1_raise_can_propose(e.store_id)
    AND (e.user_id IS DISTINCT FROM auth.uid() OR private.is_owner())$b$),
    (3, 'public.brewsip_propose_raise(uuid,numeric,numeric,text)', 'private.v1_raise_snapshot(e.id)', 'private.v1_raise_facts(e.id)'),
    (4, 'public.brewsip_resubmit_raise(uuid,numeric,numeric,text)', 'private.v1_raise_snapshot(p.employee_id)', 'private.v1_raise_facts(p.employee_id)'),
    (5, 'public.brewsip_raise_proposals(uuid,text,integer)', $a$OR private.v1_raise_can_propose(r.store_id)
      OR ((r.proposed_by=auth.uid()) AND private.v1_store_active(r.store_id) AND private.v1_role_exact(r.store_id, ARRAY['shift_leader']::public.app_role[])))$a$,
      'OR private.v1_raise_can_propose(r.store_id))'),
    (6, 'public.brewsip_raise_proposals(uuid,text,integer)',
      $a$r.reason, CASE WHEN private.can_view_compensation(r.employee_id) OR (r.proposed_by=auth.uid()) THEN r.facts ELSE r.facts - 'add' END,$a$, 'r.reason, r.facts,')
    -- Step 5 of 52 stays on purpose: the total stays hidden from whoever proposed "tăng thêm" without seeing the pay.
  ) AS t(o, fn, a, b) ORDER BY o LOOP
    d := pg_get_functiondef(x.fn::regprocedure);
    IF position(x.a IN d) = 0 THEN RAISE EXCEPTION '52 rollback: % không đúng phiên bản mong đợi (bước %)', x.fn, x.o; END IF;
    EXECUTE replace(d, x.a, x.b);
  END LOOP;
END $do$;
DROP FUNCTION public.brewsip_raise_suggestions(uuid), public.brewsip_raise_settings_save(jsonb),
  public.brewsip_propose_raise_add(uuid,uuid,numeric,numeric,text), private.v1_raise_snapshot(uuid), private.v1_raise_suggest(uuid,jsonb),
  private.v1_raise_level(jsonb,date,boolean,jsonb), private.v1_raise_months(uuid,uuid), private.v1_raise_can_propose_for(uuid), private.v1_last_raise(uuid);
DROP TABLE public.raise_settings;
