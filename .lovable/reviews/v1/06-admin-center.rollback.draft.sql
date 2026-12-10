-- ROLLBACK DRAFT FOR 06. NOT APPROVED. NEVER EXECUTED. Fail-closed: refuses when admin data exists
-- that would be lost (invitations or multi-store links), so history is never silently dropped.
BEGIN;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.account_invitations) OR EXISTS (SELECT 1 FROM public.training_material_stores) THEN
    RAISE EXCEPTION 'Admin data exists; export and approve explicitly before rollback';
  END IF;
END $$;
DROP FUNCTION public.brewsip_person_names(uuid[]), public.brewsip_admin_set_material_store(uuid,uuid,boolean),
  public.brewsip_admin_store_scope(uuid), public.brewsip_admin_audit(text,text,int,int),
  public.brewsip_admin_set_owner(uuid,boolean,text), public.brewsip_admin_set_store_role(uuid,uuid,public.app_role,boolean,text),
  public.brewsip_admin_set_active(uuid,boolean,text), public.brewsip_admin_link_account(uuid,uuid),
  public.brewsip_admin_cancel_invitation(uuid), public.brewsip_admin_mark_link_failed(uuid),
  public.brewsip_admin_link_invitation(uuid), public.brewsip_admin_record_invited_user(uuid,uuid),
  public.brewsip_admin_open_invitation(uuid), public.brewsip_admin_begin_invitation(uuid,text,public.app_role),
  public.brewsip_admin_accounts(text), public.brewsip_admin_save_store(uuid,text,text,text,boolean,timestamptz),
  public.brewsip_admin_stores(), public.brewsip_admin_contract();
DROP POLICY tm_read_linked ON public.training_materials;
DROP TABLE public.training_material_stores, public.account_invitations;
DO $$ DECLARE p record; t text; BEGIN
  FOR p IN SELECT schemaname, tablename, policyname, qual FROM pg_policies WHERE cmd='SELECT' AND qual LIKE '%v1_store_readable%' LOOP
    EXECUTE format('ALTER POLICY %I ON %I.%I USING (%s)', p.policyname, p.schemaname, p.tablename, replace(p.qual,'v1_store_readable','v1_store_active'));
  END LOOP;
  FOREACH t IN ARRAY ARRAY['user_store_access','employees','training_assignments','checklist_shift_runs'] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_active_store_%1$s ON public.%1$I', t);
  END LOOP;
END $$;
DROP FUNCTION private.v1_require_active_store(), private.v1_store_readable(uuid), private.v1_require_owner(),
  private.v1_admin_audit(text,text,uuid,jsonb,text);
DROP INDEX public.employees_user_unique, public.stores_code_ci;
DROP TRIGGER trg_store_no_delete ON public.stores; DROP TRIGGER trg_store_updated ON public.stores;
DROP FUNCTION private.v1_no_store_delete();
ALTER TABLE public.stores DROP CONSTRAINT stores_code_format, DROP COLUMN updated_at;
-- audit_logs.reason is retained on purpose: audit history is never dropped.
-- Stores DELETE privilege is NOT re-granted (hard delete stays disallowed).
COMMIT;
