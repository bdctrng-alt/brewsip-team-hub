-- Takes 114 back. The lines written so far are lost with the table; sheets already saved keep their figures.
BEGIN;
DO $do$ DECLARE d text; i int; j int; BEGIN
  d := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure);
  i := position('  -- 114: shipping' IN d); j := position($a$  people := coalesce((SELECT jsonb_agg(p || jsonb_build_object('total',$a$ IN d);
  IF i = 0 OR j < i THEN RAISE EXCEPTION '114 rollback: v1_bonus_compute is not the expected version'; END IF;
  d := left(d, i - 1) || substr(d, j);
  EXECUTE replace(d, $b$ - (p->>'ship_cut')::numeric$b$, '');
END $do$;
DROP FUNCTION public.brewsip_ship_fee_save(uuid,uuid,date,integer,text), public.brewsip_ship_fee_remove(uuid), public.brewsip_ship_fees(text,uuid),
  private.v1_ship_cap(), private.v1_ship_from();
DROP TABLE private.ship_fees;
NOTIFY pgrst, 'reload schema';
COMMIT;
