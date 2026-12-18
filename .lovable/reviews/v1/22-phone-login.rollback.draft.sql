-- Inverse of 22. Phone logins already created stay (they are ordinary Auth accounts linked to
-- their employee); only the functions are removed. Users still flagged must_change_password keep
-- the flag in app_metadata, which the older app ignores.
BEGIN;
-- Remove the one line 22 added to the two Phase 1 guards.
DO $$ DECLARE f text; d text;
BEGIN
  FOREACH f IN ARRAY ARRAY['private.guard_employee_identity()','private.guard_store_permission()'] LOOP
    d := pg_get_functiondef(f::regprocedure);
    IF position('v1_login_grant_ok' IN d) > 0 THEN
      EXECUTE regexp_replace(d, E'\n  IF private\\.v1_login_grant_ok[^\n]*-- 22 phone login', '');
    END IF;
  END LOOP;
END $$;
DROP FUNCTION IF EXISTS private.v1_login_grant_ok(text,text,jsonb,jsonb);
DROP FUNCTION IF EXISTS public.brewsip_password_changed();
DROP FUNCTION IF EXISTS public.brewsip_reset_login_password(uuid);
DROP FUNCTION IF EXISTS public.brewsip_create_phone_login(uuid, public.app_role);
DROP FUNCTION IF EXISTS public.brewsip_login_status(uuid[]);
DROP FUNCTION IF EXISTS private.v1_temp_password();
DROP FUNCTION IF EXISTS private.v1_can_manage_login(uuid);
DROP FUNCTION IF EXISTS private.v1_phone_email(text);
DROP FUNCTION IF EXISTS private.v1_login_phone(text);
DROP FUNCTION IF EXISTS public.brewsip_login_contract();
COMMIT;
