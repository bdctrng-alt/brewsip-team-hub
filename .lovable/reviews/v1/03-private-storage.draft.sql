-- REVIEW ONLY. NOT EXECUTED. Requires 02 and private buckets provisioned through
-- Storage API on isolated Staging ONLY (see README). Never writes storage.buckets.
BEGIN;
DO $$ BEGIN
 IF to_regclass('public.training_assignments') IS NULL THEN RAISE EXCEPTION 'Version foundation required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.buckets WHERE id='brewsip-training' AND NOT public) OR NOT EXISTS(SELECT 1 FROM storage.buckets WHERE id='brewsip-checklists' AND NOT public) THEN RAISE EXCEPTION 'Private operational buckets required'; END IF;
 -- Existing broad/permissive policies combine with OR; operator must review before proceeding.
 IF EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='storage' AND tablename='objects' AND permissive='PERMISSIVE' AND roles && ARRAY['public','anon','authenticated']::name[]) THEN RAISE EXCEPTION 'Review existing Storage policies before using this draft; no policies are silently removed'; END IF;
END $$;
CREATE FUNCTION private.v1_asset_access(_bucket text,_path text,_write boolean) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE s uuid; record_id uuid;
BEGIN
 IF NOT private.is_active_user() OR _path !~ '^[a-f0-9-]{36}/(materials|runs)/[a-f0-9-]{36}/[a-f0-9-]{36}\.(pdf|jpg|png|webp|mp4|webm)$' THEN RETURN false; END IF;
 BEGIN s:=split_part(_path,'/',1)::uuid; record_id:=split_part(_path,'/',3)::uuid; EXCEPTION WHEN invalid_text_representation THEN RETURN false; END;
 IF NOT private.v1_store_active(s) THEN RETURN false; END IF;
 IF _bucket='brewsip-training' AND split_part(_path,'/',2)='materials' THEN
  IF _write THEN RETURN private.has_store_role(s,ARRAY['manager']::public.app_role[]) AND EXISTS(SELECT 1 FROM public.training_materials m WHERE m.id=record_id AND m.store_id=s); END IF;
  RETURN (private.has_store_role(s,ARRAY['manager']::public.app_role[]) AND EXISTS(SELECT 1 FROM public.training_materials m WHERE m.id=record_id AND m.store_id=s))
   OR (private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.training_materials m WHERE m.id=record_id AND m.store_id=s AND _path=ANY(m.attachment_paths) AND m.status='published' AND private.has_store_role(s,m.target_roles)))
   OR (private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.training_completions c WHERE c.material_id=record_id AND c.store_id=s AND c.user_id=auth.uid() AND c.material_snapshot->'attachment_paths' ? _path));
 ELSIF _bucket='brewsip-checklists' AND split_part(_path,'/',2)='runs' AND _path ~ '\.(jpg|png|webp)$' THEN
  IF _write THEN RETURN private.has_store_role(s,ARRAY['manager','shift_leader','staff']::public.app_role[]) AND EXISTS(SELECT 1 FROM public.checklist_shift_runs r WHERE r.id=record_id AND r.store_id=s AND r.status='open'); END IF;
  RETURN private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.checklist_shift_runs r WHERE r.id=record_id AND r.store_id=s);
 END IF;
 RETURN false;
END $$;
REVOKE ALL ON FUNCTION private.v1_asset_access(text,text,boolean) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION private.v1_asset_access(text,text,boolean) TO authenticated;
CREATE POLICY brewsip_asset_read ON storage.objects FOR SELECT TO authenticated USING(bucket_id IN ('brewsip-training','brewsip-checklists') AND private.v1_asset_access(bucket_id,name,false));
CREATE POLICY brewsip_asset_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK(bucket_id IN ('brewsip-training','brewsip-checklists') AND private.v1_asset_access(bucket_id,name,true));
-- No UPDATE/DELETE policy: attachments use new UUID paths; history never loses assets.
CREATE FUNCTION public.brewsip_operational_progress(_store uuid DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT jsonb_build_object(
 'assigned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND (_store IS NULL OR m.store_id=_store)),
 'learned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND (_store IS NULL OR m.store_id=_store) AND EXISTS(SELECT 1 FROM public.training_completions c WHERE c.material_id=m.id AND c.material_revision=m.revision AND c.user_id=auth.uid())),
 'today_runs',(SELECT count(*) FROM public.checklist_shift_runs r WHERE r.run_date=(now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AND (_store IS NULL OR r.store_id=_store)),
 'today_done',(SELECT count(*) FROM public.checklist_shift_runs r WHERE r.run_date=(now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AND r.status='completed' AND (_store IS NULL OR r.store_id=_store)))
$$;
REVOKE ALL ON FUNCTION public.brewsip_operational_progress(uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_operational_progress(uuid) TO authenticated;
CREATE FUNCTION public.brewsip_operations_contract() RETURNS integer LANGUAGE sql STABLE SET search_path='' AS $$ SELECT 2 $$;
REVOKE ALL ON FUNCTION public.brewsip_operations_contract() FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_operations_contract() TO authenticated;
COMMIT;
