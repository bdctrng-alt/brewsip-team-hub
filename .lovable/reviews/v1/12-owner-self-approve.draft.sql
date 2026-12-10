-- V1 DRAFT 12 — OWNER MAY APPROVE THEIR OWN ITEMS (Owner decision 2026-12-10: "owner được tự duyệt").
-- Order: … → 11b → 12. Staging first. Everyone else keeps the no-self-approval rule; approvals
-- are still recorded (approved_by / decided_by columns, audit log).
BEGIN;
DO $$ DECLARE d text; BEGIN
  -- Violations
  d := pg_get_functiondef('private.v1_guard_violation()'::regprocedure);
  IF position('IF OLD.reported_by = auth.uid() THEN' IN d) = 0 THEN RAISE EXCEPTION 'Run 11b first'; END IF;
  EXECUTE replace(d, 'IF OLD.reported_by = auth.uid() THEN', 'IF OLD.reported_by = auth.uid() AND NOT private.is_owner() THEN');
  -- Raises
  d := pg_get_functiondef('public.brewsip_decide_raise(uuid,boolean,text,date)'::regprocedure);
  IF position('IF p.proposed_by = auth.uid() THEN' IN d) = 0 THEN RAISE EXCEPTION 'brewsip_decide_raise changed; review 12'; END IF;
  EXECUTE replace(d, 'IF p.proposed_by = auth.uid() THEN', 'IF p.proposed_by = auth.uid() AND NOT private.is_owner() THEN');
  -- KPI target and bonus split
  d := pg_get_functiondef('public.brewsip_kpi_decide_target(uuid,boolean,text)'::regprocedure);
  IF position('IF k.set_by = auth.uid() THEN' IN d) = 0 THEN RAISE EXCEPTION 'brewsip_kpi_decide_target changed; review 12'; END IF;
  EXECUTE replace(d, 'IF k.set_by = auth.uid() THEN', 'IF k.set_by = auth.uid() AND NOT private.is_owner() THEN');
  d := pg_get_functiondef('public.brewsip_kpi_decide_split(uuid,boolean,text)'::regprocedure);
  IF position('IF k.split_by = auth.uid() THEN' IN d) = 0 THEN RAISE EXCEPTION 'brewsip_kpi_decide_split changed; review 12'; END IF;
  EXECUTE replace(d, 'IF k.split_by = auth.uid() THEN', 'IF k.split_by = auth.uid() AND NOT private.is_owner() THEN');
  -- Training already lets the Owner publish their own material (11b).
END $$;
COMMIT;
