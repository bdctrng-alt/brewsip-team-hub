-- REVIEW ONLY. NOT APPROVED OR EXECUTED. Requires canonical 01 + Phase 1.
-- Each material belongs to one store. Assignments follow the current revision;
-- roles and ordering are authored through the parent material. No cross-store inference.
BEGIN;
DO $$ BEGIN
 IF to_regprocedure('public.brewsip_v1_contract()') IS NULL OR to_regclass('public.training_material_versions') IS NOT NULL THEN RAISE EXCEPTION 'Missing foundation or operations schema drift'; END IF;
 IF EXISTS(SELECT 1 FROM public.training_materials) OR EXISTS(SELECT 1 FROM public.checklist_templates) OR EXISTS(SELECT 1 FROM public.training_categories) OR EXISTS(SELECT 1 FROM public.training_completions) OR EXISTS(SELECT 1 FROM public.checklist_shift_runs) OR EXISTS(SELECT 1 FROM public.checklist_item_responses) THEN RAISE EXCEPTION 'This draft requires empty feature tables; historical backfill needs separate reviewed migration'; END IF;
END $$;
ALTER TABLE public.training_materials ADD COLUMN description text NOT NULL DEFAULT '', ADD COLUMN video_url text NOT NULL DEFAULT '', ADD COLUMN sort_order integer NOT NULL DEFAULT 0 CHECK(sort_order>=0), ADD COLUMN created_by uuid NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id);
ALTER TABLE public.training_materials ADD CONSTRAINT tm_video_https CHECK(video_url='' OR video_url ~ '^https://');
ALTER TABLE public.training_categories ADD COLUMN created_by uuid NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id);
ALTER TABLE public.checklist_templates ADD COLUMN created_by uuid NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id);
CREATE TABLE public.training_material_versions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), material_id uuid NOT NULL, store_id uuid NOT NULL, revision integer NOT NULL CHECK(revision>0), snapshot jsonb NOT NULL,
 created_by uuid NOT NULL REFERENCES public.profiles(id), created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(material_id,store_id) REFERENCES public.training_materials(id,store_id), UNIQUE(material_id,revision), UNIQUE(id,material_id,store_id)
);
REVOKE ALL ON public.training_material_versions FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.training_material_versions TO authenticated;
ALTER TABLE public.training_material_versions ENABLE ROW LEVEL SECURITY;
CREATE POLICY tmv_read ON public.training_material_versions FOR SELECT TO authenticated USING(private.v1_store_active(store_id) AND (private.has_store_role(store_id,ARRAY['manager']::public.app_role[]) OR EXISTS(SELECT 1 FROM public.training_completions c WHERE c.material_id=training_material_versions.material_id AND c.material_revision=training_material_versions.revision AND c.user_id=auth.uid())));
CREATE TABLE public.training_assignments (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), material_id uuid NOT NULL, store_id uuid NOT NULL, role public.app_role NOT NULL, is_active boolean NOT NULL, sort_order integer NOT NULL DEFAULT 0,
 created_by uuid NOT NULL REFERENCES public.profiles(id), created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(material_id,store_id) REFERENCES public.training_materials(id,store_id), UNIQUE(material_id,role), CHECK(role<>'owner')
);
REVOKE ALL ON public.training_assignments FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.training_assignments TO authenticated;
ALTER TABLE public.training_assignments ENABLE ROW LEVEL SECURITY;
CREATE POLICY ta_read ON public.training_assignments FOR SELECT TO authenticated USING(private.v1_store_active(store_id) AND (private.has_store_role(store_id,ARRAY['manager']::public.app_role[]) OR (is_active AND private.has_store_role(store_id,ARRAY[role]))));
CREATE TABLE public.checklist_template_versions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), template_id uuid NOT NULL, store_id uuid NOT NULL, version integer NOT NULL CHECK(version>0), snapshot jsonb NOT NULL,
 created_by uuid NOT NULL REFERENCES public.profiles(id), created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(template_id,store_id) REFERENCES public.checklist_templates(id,store_id), UNIQUE(template_id,version), UNIQUE(id,template_id,store_id)
);
REVOKE ALL ON public.checklist_template_versions FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.checklist_template_versions TO authenticated;
ALTER TABLE public.checklist_template_versions ENABLE ROW LEVEL SECURITY;
CREATE POLICY ctv_read ON public.checklist_template_versions FOR SELECT TO authenticated USING(private.v1_store_active(store_id) AND private.has_store_access(store_id));
ALTER TABLE public.training_completions ADD COLUMN material_version_id uuid NOT NULL, ADD COLUMN created_by uuid NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id), ADD CONSTRAINT tc_version_fk FOREIGN KEY(material_version_id,material_id,store_id) REFERENCES public.training_material_versions(id,material_id,store_id);
ALTER TABLE public.checklist_shift_runs ADD COLUMN template_version_id uuid NOT NULL, ADD CONSTRAINT cr_version_fk FOREIGN KEY(template_version_id,template_id,store_id) REFERENCES public.checklist_template_versions(id,template_id,store_id);
ALTER TABLE public.checklist_item_responses ADD COLUMN created_by uuid NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id);
-- Default privileges may have granted extra rights; revoke then grant exact operations.
REVOKE ALL ON public.training_categories,public.training_materials,public.training_completions,public.checklist_templates,public.checklist_shift_runs,public.checklist_item_responses FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT,INSERT,UPDATE ON public.training_categories,public.training_materials,public.checklist_templates,public.checklist_shift_runs,public.checklist_item_responses TO authenticated;
GRANT SELECT,INSERT ON public.training_completions TO authenticated;
-- Staff can open/finalize the same shared run. Partner remains read-only.
DROP POLICY cr_create ON public.checklist_shift_runs;
DROP POLICY cr_edit ON public.checklist_shift_runs;
CREATE POLICY cr_create ON public.checklist_shift_runs FOR INSERT TO authenticated WITH CHECK(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager','shift_leader','staff']::public.app_role[]));
CREATE POLICY cr_edit ON public.checklist_shift_runs FOR UPDATE TO authenticated USING(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager','shift_leader','staff']::public.app_role[])) WITH CHECK(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager','shift_leader','staff']::public.app_role[]));
CREATE OR REPLACE FUNCTION private.v1_guard_content() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM private.assert_active_writer(TG_TABLE_NAME,TG_OP);
 IF auth.uid() IS NULL OR NOT private.has_store_role(NEW.store_id,ARRAY['manager']::public.app_role[]) OR NOT private.v1_store_active(NEW.store_id) THEN RAISE EXCEPTION 'Content management denied'; END IF;
 IF TG_OP='INSERT' THEN NEW.created_by:=auth.uid(); NEW.created_at:=now();
 ELSE
  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.store_id IS DISTINCT FROM OLD.store_id OR NEW.created_by IS DISTINCT FROM OLD.created_by OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN RAISE EXCEPTION 'Content identity immutable'; END IF;
 END IF;
 IF TG_TABLE_NAME='training_materials' THEN
  IF cardinality(NEW.target_roles)=0 OR 'owner'::public.app_role=ANY(NEW.target_roles) THEN RAISE EXCEPTION 'Invalid assignment roles'; END IF;
  IF TG_OP='INSERT' THEN NEW.revision:=1;
  ELSIF (to_jsonb(NEW)-'status'-'sort_order'-'updated_at'-'revision') IS DISTINCT FROM (to_jsonb(OLD)-'status'-'sort_order'-'updated_at'-'revision') THEN NEW.revision:=OLD.revision+1;
  ELSE NEW.revision:=OLD.revision; END IF;
  IF EXISTS(SELECT 1 FROM unnest(NEW.attachment_paths) p WHERE p !~ ('^'||NEW.store_id::text||'/materials/'||NEW.id::text||'/[a-f0-9-]{36}\.(pdf|jpg|png|webp|mp4|webm)$') OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='brewsip-training' AND o.name=p)) THEN RAISE EXCEPTION 'Invalid material attachment'; END IF;
 ELSIF TG_TABLE_NAME='checklist_templates' THEN
  IF TG_OP='INSERT' THEN NEW.version:=1;
  ELSE
   IF EXISTS(SELECT 1 FROM public.checklist_shift_runs r CROSS JOIN LATERAL jsonb_array_elements(r.template_snapshot->'items') i WHERE r.template_id=OLD.id AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(NEW.items) n WHERE n->>'id'=i->>'id')) THEN RAISE EXCEPTION 'Cannot delete previously used item'; END IF;
   IF (to_jsonb(NEW)-'is_active'-'updated_at'-'version') IS DISTINCT FROM (to_jsonb(OLD)-'is_active'-'updated_at'-'version') THEN NEW.version:=OLD.version+1; ELSE NEW.version:=OLD.version; END IF;
  END IF;
  IF jsonb_typeof(NEW.items)<>'array' OR jsonb_array_length(NEW.items)=0 OR jsonb_array_length(NEW.items)>100 THEN RAISE EXCEPTION 'Template needs 1-100 items'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(NEW.items) x WHERE coalesce(btrim(x->>'label'),'')='' OR jsonb_typeof(x->'required') IS DISTINCT FROM 'boolean' OR jsonb_typeof(x->'evidence_required') IS DISTINCT FROM 'boolean') THEN RAISE EXCEPTION 'Invalid checklist item'; END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(NEW.items))<>(SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(NEW.items) x) THEN RAISE EXCEPTION 'Duplicate item ids'; END IF;
  PERFORM (x->>'id')::uuid FROM jsonb_array_elements(NEW.items) x;
 END IF;
 RETURN NEW;
END $$;
CREATE FUNCTION private.v1_snapshot_content() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r public.app_role;
BEGIN
 IF TG_TABLE_NAME='training_materials' THEN
  IF TG_OP='INSERT' OR NEW.revision IS DISTINCT FROM OLD.revision THEN
   INSERT INTO public.training_material_versions(material_id,store_id,revision,snapshot,created_by) VALUES(NEW.id,NEW.store_id,NEW.revision,to_jsonb(NEW),auth.uid());
  END IF;
  UPDATE public.training_assignments SET is_active=false,updated_at=now() WHERE material_id=NEW.id;
  FOREACH r IN ARRAY NEW.target_roles LOOP
   INSERT INTO public.training_assignments(material_id,store_id,role,is_active,sort_order,created_by) VALUES(NEW.id,NEW.store_id,r,NEW.status='published',NEW.sort_order,auth.uid()) ON CONFLICT(material_id,role) DO UPDATE SET is_active=EXCLUDED.is_active,sort_order=EXCLUDED.sort_order,updated_at=now();
  END LOOP;
 ELSE
  IF TG_OP='INSERT' OR NEW.version IS DISTINCT FROM OLD.version THEN
   INSERT INTO public.checklist_template_versions(template_id,store_id,version,snapshot,created_by) VALUES(NEW.id,NEW.store_id,NEW.version,to_jsonb(NEW),auth.uid());
  END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER v1_snapshot AFTER INSERT OR UPDATE ON public.training_materials FOR EACH ROW EXECUTE FUNCTION private.v1_snapshot_content();
CREATE TRIGGER v1_snapshot AFTER INSERT OR UPDATE ON public.checklist_templates FOR EACH ROW EXECUTE FUNCTION private.v1_snapshot_content();
CREATE FUNCTION private.v1_no_history_change() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$ BEGIN RAISE EXCEPTION 'Historical versions and completions are append-only'; END $$;
CREATE TRIGGER v1_immutable BEFORE UPDATE OR DELETE ON public.training_material_versions FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE TRIGGER v1_immutable BEFORE UPDATE OR DELETE ON public.checklist_template_versions FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE TRIGGER v1_immutable BEFORE UPDATE OR DELETE ON public.training_completions FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
-- Version snapshot and actor are derived, never trusted from REST input.
CREATE OR REPLACE FUNCTION private.v1_guard_history() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m public.training_materials; t public.checklist_templates; r public.checklist_shift_runs; item jsonb; v uuid;
BEGIN
 PERFORM private.assert_active_writer(TG_TABLE_NAME,TG_OP);
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Feature write requires verified caller'; END IF;
 IF TG_OP='UPDATE' AND (NEW.id IS DISTINCT FROM OLD.id OR NEW.created_at IS DISTINCT FROM OLD.created_at OR NEW.created_by IS DISTINCT FROM OLD.created_by) THEN RAISE EXCEPTION 'Historical identity immutable'; END IF;
 IF TG_TABLE_NAME='training_completions' THEN
  IF TG_OP<>'INSERT' THEN RAISE EXCEPTION 'Completion append-only'; END IF;
  SELECT * INTO STRICT m FROM public.training_materials WHERE id=NEW.material_id AND store_id=NEW.store_id FOR SHARE;
  IF m.status<>'published' OR NEW.material_revision<>m.revision OR NEW.user_id<>auth.uid() OR NOT private.v1_store_active(m.store_id) OR NOT private.has_store_role(m.store_id,m.target_roles) THEN RAISE EXCEPTION 'Training acknowledgment denied or stale'; END IF;
  SELECT id INTO STRICT v FROM public.training_material_versions WHERE material_id=m.id AND revision=m.revision;
  NEW.material_version_id:=v; NEW.material_snapshot:=to_jsonb(m); NEW.completed_at:=now(); NEW.created_by:=auth.uid(); NEW.created_at:=now();
 ELSIF TG_TABLE_NAME='checklist_shift_runs' THEN
  IF TG_OP='INSERT' THEN
   SELECT * INTO STRICT t FROM public.checklist_templates WHERE id=NEW.template_id AND store_id=NEW.store_id FOR UPDATE;
   IF NOT t.is_active THEN RAISE EXCEPTION 'Inactive template'; END IF;
   SELECT id INTO STRICT v FROM public.checklist_template_versions WHERE template_id=t.id AND version=t.version;
   NEW.template_version_id:=v; NEW.kind:=t.kind; NEW.template_snapshot:=to_jsonb(t); NEW.created_by:=auth.uid(); NEW.created_at:=now(); NEW.status:='open'; NEW.completed_at:=NULL;
  ELSE
   IF OLD.status='completed' OR (to_jsonb(NEW)-'status'-'completed_at'-'updated_at') IS DISTINCT FROM (to_jsonb(OLD)-'status'-'completed_at'-'updated_at') THEN RAISE EXCEPTION 'Run history immutable'; END IF;
   IF NEW.status='completed' THEN
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(OLD.template_snapshot->'items') x WHERE (x->>'required')::boolean AND NOT EXISTS(SELECT 1 FROM public.checklist_item_responses q WHERE q.run_id=OLD.id AND q.item_id=(x->>'id')::uuid AND q.completed AND (NOT (x->>'evidence_required')::boolean OR cardinality(q.evidence_paths)>0))) THEN RAISE EXCEPTION 'Mandatory items incomplete'; END IF;
    NEW.completed_at:=now();
   ELSE NEW.completed_at:=NULL; END IF;
  END IF;
 ELSE
  SELECT * INTO STRICT r FROM public.checklist_shift_runs WHERE id=NEW.run_id AND store_id=NEW.store_id FOR UPDATE;
  IF r.status<>'open' THEN RAISE EXCEPTION 'Completed run immutable'; END IF;
  IF TG_OP='UPDATE' AND (NEW.run_id IS DISTINCT FROM OLD.run_id OR NEW.store_id IS DISTINCT FROM OLD.store_id OR NEW.item_id IS DISTINCT FROM OLD.item_id) THEN RAISE EXCEPTION 'Response identity immutable'; END IF;
  SELECT x INTO item FROM jsonb_array_elements(r.template_snapshot->'items') x WHERE x->>'id'=NEW.item_id::text;
  IF item IS NULL THEN RAISE EXCEPTION 'Item not in run snapshot'; END IF;
  IF NEW.completed AND (item->>'evidence_required')::boolean AND cardinality(NEW.evidence_paths)=0 THEN RAISE EXCEPTION 'Evidence required'; END IF;
  IF EXISTS(SELECT 1 FROM unnest(NEW.evidence_paths) p WHERE p !~ ('^'||r.store_id::text||'/runs/'||r.id::text||'/[a-f0-9-]{36}\.(jpg|png|webp)$') OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='brewsip-checklists' AND o.name=p)) THEN RAISE EXCEPTION 'Invalid evidence object'; END IF;
  IF TG_OP='INSERT' THEN NEW.created_by:=auth.uid(); NEW.created_at:=now(); END IF;
  NEW.performed_by:=auth.uid(); NEW.performed_at:=now();
 END IF;
 RETURN NEW;
END $$;
-- Read visibility uses assignments generated by the authoring transaction.
DROP POLICY tm_read ON public.training_materials;
CREATE POLICY tm_read ON public.training_materials FOR SELECT TO authenticated USING(private.v1_store_active(store_id) AND (private.has_store_role(store_id,ARRAY['manager']::public.app_role[]) OR (status='published' AND EXISTS(SELECT 1 FROM public.training_assignments a WHERE a.material_id=training_materials.id AND a.is_active AND private.has_store_role(a.store_id,ARRAY[a.role])))));
DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['training_material_versions','training_assignments','checklist_template_versions'] LOOP
  EXECUTE format('CREATE INDEX %I ON public.%I(store_id)',t||'_store_idx',t);
  EXECUTE format('CREATE INDEX %I ON public.%I(created_by)',t||'_creator_idx',t);
  EXECUTE format('CREATE TRIGGER v1_audit AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.write_audit_log()',t);
 END LOOP;
 FOREACH t IN ARRAY ARRAY['training_materials','training_categories','checklist_templates','training_completions','checklist_item_responses'] LOOP
  EXECUTE format('CREATE INDEX %I ON public.%I(created_by)',t||'_creator_idx',t);
 END LOOP;
END $$;
CREATE INDEX tm_order_idx ON public.training_materials(store_id,sort_order,id);
CREATE INDEX cr_date_idx ON public.checklist_shift_runs(run_date,store_id,kind);
CREATE INDEX tp_user_date_idx ON public.training_completions(user_id,completed_at DESC);
CREATE INDEX tp_version_idx ON public.training_completions(material_version_id,material_id,store_id);
CREATE INDEX cr_version_idx ON public.checklist_shift_runs(template_version_id,template_id,store_id);
REVOKE ALL ON FUNCTION private.v1_guard_content(),private.v1_guard_history(),private.v1_snapshot_content(),private.v1_no_history_change() FROM PUBLIC,anon,authenticated,service_role;
COMMIT;
