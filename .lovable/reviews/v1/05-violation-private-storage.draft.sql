-- REVIEW ONLY / NOT APPROVED / NOT EXECUTED. Requires 04 + private bucket provisioned by Storage API.
BEGIN;
DO $$ BEGIN
 IF to_regclass('public.performance_reviews') IS NULL THEN RAISE EXCEPTION '04 required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.buckets WHERE id='brewsip-violations' AND NOT public AND file_size_limit<=10485760 AND allowed_mime_types <@ ARRAY['image/jpeg','image/png','image/webp']::text[]) THEN RAISE EXCEPTION 'Private image bucket with 10MB size and MIME restrictions required'; END IF;
 -- Existing broad policies OR together: allow only reviewed policies that cannot match this bucket.
 IF EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='storage' AND tablename='objects' AND permissive='PERMISSIVE' AND roles && ARRAY['public','anon','authenticated']::name[] AND policyname NOT IN ('brewsip_asset_read','brewsip_asset_insert')) THEN RAISE EXCEPTION 'Unexpected Storage policies: review before continuing'; END IF;
END $$;
CREATE FUNCTION private.v1_violation_file(_path text,_write boolean) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE s uuid; rid uuid; v public.violation_records%ROWTYPE;
BEGIN
 IF _path !~ '^[a-f0-9-]{36}/violations/[a-f0-9-]{36}/[a-f0-9-]{36}\.(jpg|png|webp)$' THEN RETURN false; END IF;
 BEGIN s:=split_part(_path,'/',1)::uuid;rid:=split_part(_path,'/',3)::uuid; EXCEPTION WHEN invalid_text_representation THEN RETURN false; END;
 SELECT * INTO v FROM public.violation_records WHERE id=rid AND store_id=s;
 IF NOT FOUND OR NOT private.v1_violation_visible(rid) THEN RETURN false; END IF;
 IF _write THEN RETURN v.status='pending' AND (private.is_own_employee(v.employee_id) OR v.reported_by=auth.uid() OR private.has_store_role(s,ARRAY['manager']::public.app_role[])); END IF;
 RETURN EXISTS(SELECT 1 FROM public.violation_evidence e WHERE e.violation_record_id=rid AND e.path=_path);
END $$;
REVOKE ALL ON FUNCTION private.v1_violation_file(text,boolean) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION private.v1_violation_file(text,boolean) TO authenticated;
CREATE POLICY v1_violation_image_read ON storage.objects FOR SELECT TO authenticated USING(bucket_id='brewsip-violations' AND private.v1_violation_file(name,false));
CREATE POLICY v1_violation_image_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK(bucket_id='brewsip-violations' AND private.v1_violation_file(name,true));
-- No update/delete, no bucket table writes. Immutable evidence retains private UUID paths.
CREATE FUNCTION public.brewsip_attach_violation_evidence(_record uuid,_path text) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v public.violation_records%ROWTYPE; result uuid;
BEGIN
 SELECT * INTO v FROM public.violation_records WHERE id=_record FOR UPDATE;
 IF NOT FOUND OR NOT private.v1_violation_file(_path,true) OR split_part(_path,'/',3)<>_record::text OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='brewsip-violations' AND name=_path AND owner_id=auth.uid()::text) THEN RAISE EXCEPTION 'Own uploaded image and pending authorized record required'; END IF;
 IF (SELECT count(*) FROM public.violation_evidence WHERE violation_record_id=_record)>=50 THEN RAISE EXCEPTION 'Maximum 50 evidence images'; END IF;
 INSERT INTO public.violation_evidence(violation_record_id,store_id,path,created_by) VALUES(v.id,v.store_id,_path,auth.uid()) RETURNING id INTO result;
 UPDATE public.violation_records SET updated_at=clock_timestamp() WHERE id=_record;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.brewsip_attach_violation_evidence(uuid,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_attach_violation_evidence(uuid,text) TO authenticated;
CREATE TRIGGER v1_evidence_audit AFTER INSERT ON public.violation_evidence FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE FUNCTION public.brewsip_performance_contract() RETURNS integer LANGUAGE sql STABLE SET search_path='' AS $$ SELECT 3 $$;
REVOKE ALL ON FUNCTION public.brewsip_performance_contract() FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_performance_contract() TO authenticated;
COMMIT;
