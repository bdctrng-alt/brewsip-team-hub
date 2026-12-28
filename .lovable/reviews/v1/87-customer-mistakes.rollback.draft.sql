-- Rollback for 87. The list of mistakes is lost; violations already filed stay, and the three rules stay switched off.
-- After it, those violations cost the shift bonus of the whole day again, like any other.
BEGIN;
DO $do$ DECLARE d text; b text := ' AND private.v1_violation_hits_run(v.id, run.id)'; BEGIN
  d := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure);
  IF length(d) - length(replace(d, b, '')) <> length(b) THEN RAISE EXCEPTION '87 rollback: v1_bonus_compute is not the expected version'; END IF;
  EXECUTE replace(d, b, '');
END $do$;
DROP FUNCTION public.brewsip_customer_mistakes(uuid,text);
DROP FUNCTION public.brewsip_customer_mistake_remove(uuid);
DROP FUNCTION public.brewsip_customer_mistake_save(uuid,uuid,date,text,text,text,text);
DROP FUNCTION private.v1_violation_hits_run(uuid,uuid);
DROP FUNCTION private.v1_mistake_rule(uuid,text);
DROP FUNCTION private.v1_mistakes_month(uuid,text);
DROP FUNCTION private.v1_mistake_free();
DROP TABLE public.customer_mistakes;
DO $off$ DECLARE own uuid; BEGIN
  SELECT u.user_id INTO own FROM public.user_roles u JOIN public.profiles p ON p.id=u.user_id AND p.is_active WHERE u.role='owner' ORDER BY p.created_at LIMIT 1;
  IF own IS NOT NULL THEN
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',own,'role','authenticated')::text, true);
    PERFORM set_config('request.jwt.claim.sub', own::text, true);
    UPDATE public.violation_rules SET active = false WHERE customer_fault IS NOT NULL;
    PERFORM set_config('request.jwt.claims', '', true);
    PERFORM set_config('request.jwt.claim.sub', '', true);
  END IF;
END $off$;
ALTER TABLE public.violation_rules DROP COLUMN customer_fault;
NOTIFY pgrst, 'reload schema';
COMMIT;
