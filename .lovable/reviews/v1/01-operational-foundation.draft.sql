-- CANONICAL ADDITIVE V1 DRAFT. NOT APPROVED. NEVER EXECUTED IN THIS TASK.
-- Depends on both historical migrations, Phase 1 security base and last-owner guard.
-- No accounts, Owner bootstrap, role mapping, demo rows, bucket writes or Part B.
-- Operator must verify target Staging, backup and rollback acceptance before execution.
BEGIN;
DO $$ BEGIN
  IF current_setting('server_version_num')::int < 170000 THEN
    RAISE EXCEPTION 'V1 ACL MAINTAIN requires reviewed PostgreSQL 17+';
  END IF;
  IF to_regprocedure('private.is_active_user()') IS NULL
    OR to_regprocedure('private.has_store_role(uuid,public.app_role[])') IS NULL
    OR to_regclass('public.employee_compensation') IS NULL
    OR to_regprocedure('private.guard_employee_identity()') IS NULL THEN
    RAISE EXCEPTION 'Required Phase 1 security foundation absent';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid='public.user_roles'::regclass AND NOT tgisinternal AND tgname='trg_last_owner_roles') THEN
    -- Exact guard name must match the canonical dependent script; fail closed.
    RAISE EXCEPTION 'Canonical last-owner guard is required';
  END IF;
  IF to_regclass('public.training_materials') IS NOT NULL OR to_regclass('private.v1_acl_backup') IS NOT NULL THEN
    RAISE EXCEPTION 'V1 already present or unexpected schema drift';
  END IF;
END $$;

-- Snapshot raw and effective ACL, ownership; inverse restoration requires reviewed tooling.
CREATE TABLE private.v1_acl_backup AS
SELECT c.oid, n.nspname, c.relname, c.relowner, c.relacl,
       coalesce(c.relacl,acldefault('r',c.relowner)) AS effective_acl
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relkind='r'
  AND c.relname IN ('stores','profiles','user_roles','user_store_access','employees','employee_compensation','violation_rules','violation_records','audit_logs');
REVOKE ALL ON private.v1_acl_backup FROM PUBLIC,anon,authenticated,service_role;
-- This is only extra table privileges, not service-role DML Part B.
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['stores','profiles','user_roles','user_store_access','employees','employee_compensation','violation_rules','violation_records','audit_logs'] LOOP
    EXECUTE format('REVOKE TRUNCATE,REFERENCES,TRIGGER,MAINTAIN ON public.%I FROM PUBLIC,anon,authenticated,service_role',t);
  END LOOP;
END $$;

CREATE FUNCTION private.v1_store_active(_store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT private.is_active_user() AND EXISTS(SELECT 1 FROM public.stores WHERE id=_store AND is_active)
$$;
REVOKE ALL ON FUNCTION private.v1_store_active(uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION private.v1_store_active(uuid) TO authenticated;

CREATE TABLE public.training_categories (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), store_id uuid NOT NULL REFERENCES public.stores(id),
 name text NOT NULL CHECK(length(btrim(name))>0), is_archived boolean NOT NULL DEFAULT false,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(id,store_id), UNIQUE(store_id,name)
);
GRANT SELECT,INSERT,UPDATE ON public.training_categories TO authenticated;
ALTER TABLE public.training_categories ENABLE ROW LEVEL SECURITY;
CREATE POLICY tc_read ON public.training_categories FOR SELECT TO authenticated USING(private.v1_store_active(store_id) AND private.has_store_access(store_id));
CREATE POLICY tc_write ON public.training_categories FOR INSERT TO authenticated WITH CHECK(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[]));
CREATE POLICY tc_edit ON public.training_categories FOR UPDATE TO authenticated USING(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[])) WITH CHECK(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[]));

CREATE TABLE public.training_materials (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), store_id uuid NOT NULL REFERENCES public.stores(id), category_id uuid,
 title text NOT NULL CHECK(length(btrim(title))>0), body text NOT NULL DEFAULT '',
 status text NOT NULL DEFAULT 'draft' CHECK(status IN ('draft','published','archived')),
 target_roles public.app_role[] NOT NULL DEFAULT ARRAY['staff','shift_leader','manager','partner']::public.app_role[],
 attachment_paths text[] NOT NULL DEFAULT '{}', revision int NOT NULL DEFAULT 1 CHECK(revision>0),
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(id,store_id), FOREIGN KEY(category_id,store_id) REFERENCES public.training_categories(id,store_id)
);
GRANT SELECT,INSERT,UPDATE ON public.training_materials TO authenticated;
ALTER TABLE public.training_materials ENABLE ROW LEVEL SECURITY;
CREATE POLICY tm_read ON public.training_materials FOR SELECT TO authenticated USING(private.v1_store_active(store_id) AND (private.has_store_role(store_id,ARRAY['manager']::public.app_role[]) OR (status='published' AND private.has_store_role(store_id,target_roles))));
CREATE POLICY tm_create ON public.training_materials FOR INSERT TO authenticated WITH CHECK(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[]));
CREATE POLICY tm_edit ON public.training_materials FOR UPDATE TO authenticated USING(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[])) WITH CHECK(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[]));

CREATE TABLE public.training_completions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), store_id uuid NOT NULL REFERENCES public.stores(id), material_id uuid NOT NULL,
 user_id uuid NOT NULL REFERENCES public.profiles(id), material_revision int NOT NULL,
 material_snapshot jsonb NOT NULL, completed_at timestamptz NOT NULL DEFAULT now(),
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(material_id,store_id) REFERENCES public.training_materials(id,store_id), UNIQUE(material_id,material_revision,user_id)
);
GRANT SELECT,INSERT ON public.training_completions TO authenticated;
ALTER TABLE public.training_completions ENABLE ROW LEVEL SECURITY;
CREATE POLICY tp_read ON public.training_completions FOR SELECT TO authenticated USING(private.v1_store_active(store_id) AND ((user_id=auth.uid() AND private.has_store_access(store_id)) OR private.has_store_role(store_id,ARRAY['manager','partner']::public.app_role[])));
CREATE POLICY tp_create ON public.training_completions FOR INSERT TO authenticated WITH CHECK(private.v1_store_active(store_id) AND user_id=auth.uid() AND private.has_store_access(store_id));

CREATE TABLE public.checklist_templates (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), store_id uuid NOT NULL REFERENCES public.stores(id),
 name text NOT NULL CHECK(length(btrim(name))>0), kind text NOT NULL CHECK(kind IN ('opening','handover','closing')),
 version int NOT NULL DEFAULT 1 CHECK(version>0), is_active boolean NOT NULL DEFAULT true,
 -- Items are ordered JSON snapshots with UUID id, label, required, evidence_required.
 -- This single source avoids maintaining two duplicate item/version systems.
 items jsonb NOT NULL DEFAULT '[]' CHECK(jsonb_typeof(items)='array'),
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), UNIQUE(id,store_id)
);
GRANT SELECT,INSERT,UPDATE ON public.checklist_templates TO authenticated;
ALTER TABLE public.checklist_templates ENABLE ROW LEVEL SECURITY;
CREATE POLICY ct_read ON public.checklist_templates FOR SELECT TO authenticated USING(private.v1_store_active(store_id) AND private.has_store_access(store_id));
CREATE POLICY ct_create ON public.checklist_templates FOR INSERT TO authenticated WITH CHECK(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[]));
CREATE POLICY ct_edit ON public.checklist_templates FOR UPDATE TO authenticated USING(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[])) WITH CHECK(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[]));

CREATE TABLE public.checklist_shift_runs (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), store_id uuid NOT NULL REFERENCES public.stores(id), template_id uuid NOT NULL,
 run_date date NOT NULL, shift text NOT NULL CHECK(length(btrim(shift))>0),
 kind text NOT NULL CHECK(kind IN ('opening','handover','closing')), template_snapshot jsonb NOT NULL,
 status text NOT NULL DEFAULT 'open' CHECK(status IN ('open','completed')),
 created_by uuid NOT NULL REFERENCES public.profiles(id), completed_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(template_id,store_id) REFERENCES public.checklist_templates(id,store_id), UNIQUE(id,store_id), UNIQUE(store_id,run_date,shift,kind)
);
GRANT SELECT,INSERT,UPDATE ON public.checklist_shift_runs TO authenticated;
ALTER TABLE public.checklist_shift_runs ENABLE ROW LEVEL SECURITY;
CREATE POLICY cr_read ON public.checklist_shift_runs FOR SELECT TO authenticated USING(private.v1_store_active(store_id) AND private.has_store_access(store_id));
CREATE POLICY cr_create ON public.checklist_shift_runs FOR INSERT TO authenticated WITH CHECK(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager','shift_leader']::public.app_role[]));
CREATE POLICY cr_edit ON public.checklist_shift_runs FOR UPDATE TO authenticated USING(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager','shift_leader']::public.app_role[])) WITH CHECK(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager','shift_leader']::public.app_role[]));

CREATE TABLE public.checklist_item_responses (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), store_id uuid NOT NULL REFERENCES public.stores(id), run_id uuid NOT NULL,
 item_id uuid NOT NULL, completed boolean NOT NULL DEFAULT false, performed_by uuid NOT NULL REFERENCES public.profiles(id),
 performed_at timestamptz NOT NULL DEFAULT now(), note text NOT NULL DEFAULT '', evidence_paths text[] NOT NULL DEFAULT '{}',
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(run_id,store_id) REFERENCES public.checklist_shift_runs(id,store_id), UNIQUE(run_id,item_id)
);
GRANT SELECT,INSERT,UPDATE ON public.checklist_item_responses TO authenticated;
ALTER TABLE public.checklist_item_responses ENABLE ROW LEVEL SECURITY;
CREATE POLICY ci_read ON public.checklist_item_responses FOR SELECT TO authenticated USING(private.v1_store_active(store_id) AND private.has_store_access(store_id));
CREATE POLICY ci_create ON public.checklist_item_responses FOR INSERT TO authenticated WITH CHECK(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager','shift_leader','staff']::public.app_role[]));
CREATE POLICY ci_edit ON public.checklist_item_responses FOR UPDATE TO authenticated USING(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager','shift_leader','staff']::public.app_role[])) WITH CHECK(private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager','shift_leader','staff']::public.app_role[]));

-- No DELETE/TRUNCATE grants: archive materials/categories and deactivate templates.
-- No service-role feature grants: this tranche has no privileged feature backend.
CREATE FUNCTION private.v1_guard_content() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM private.assert_active_writer(TG_TABLE_NAME,TG_OP);
 IF TG_OP='UPDATE' AND (NEW.id IS DISTINCT FROM OLD.id OR NEW.store_id IS DISTINCT FROM OLD.store_id) THEN RAISE EXCEPTION 'Store identity immutable'; END IF;
 IF TG_TABLE_NAME='training_materials' AND TG_OP='INSERT' THEN NEW.revision:=1; END IF;
 IF TG_TABLE_NAME='training_materials' AND TG_OP='UPDATE' THEN
   IF (to_jsonb(NEW)-'status'-'updated_at'-'revision') IS DISTINCT FROM (to_jsonb(OLD)-'status'-'updated_at'-'revision') THEN
     NEW.revision:=OLD.revision+1;
   ELSE NEW.revision:=OLD.revision; END IF;
 END IF;
 IF TG_TABLE_NAME='checklist_templates' THEN
   IF TG_OP='UPDATE' AND EXISTS(SELECT 1 FROM public.checklist_shift_runs WHERE template_id=OLD.id)
     AND (to_jsonb(NEW)-'is_active'-'updated_at') IS DISTINCT FROM (to_jsonb(OLD)-'is_active'-'updated_at') THEN
     RAISE EXCEPTION 'Used template immutable; create a new version';
   END IF;
   IF jsonb_array_length(NEW.items)=0 THEN RAISE EXCEPTION 'Template needs items'; END IF;
   IF EXISTS(SELECT 1 FROM jsonb_array_elements(NEW.items) x WHERE coalesce(x->>'id','')='' OR coalesce(btrim(x->>'label'),'')='' OR jsonb_typeof(x->'required') IS DISTINCT FROM 'boolean' OR jsonb_typeof(x->'evidence_required') IS DISTINCT FROM 'boolean') THEN RAISE EXCEPTION 'Invalid checklist item'; END IF;
   IF (SELECT count(*) FROM jsonb_array_elements(NEW.items))<>(SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(NEW.items) x) THEN RAISE EXCEPTION 'Duplicate item ids'; END IF;
   PERFORM (x->>'id')::uuid FROM jsonb_array_elements(NEW.items) x;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.v1_guard_content() FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.v1_guard_history() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m public.training_materials; t public.checklist_templates; r public.checklist_shift_runs; item jsonb;
BEGIN
 PERFORM private.assert_active_writer(TG_TABLE_NAME,TG_OP);
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Feature write requires verified caller'; END IF;
 IF TG_TABLE_NAME='training_completions' THEN
   SELECT * INTO STRICT m FROM public.training_materials WHERE id=NEW.material_id AND store_id=NEW.store_id FOR SHARE;
   IF m.status<>'published' OR NOT private.has_store_role(m.store_id,m.target_roles) OR NEW.user_id<>auth.uid() THEN RAISE EXCEPTION 'Training acknowledgment denied'; END IF;
   NEW.material_revision:=m.revision; NEW.material_snapshot:=to_jsonb(m); NEW.completed_at:=now();
 ELSIF TG_TABLE_NAME='checklist_shift_runs' THEN
   IF TG_OP='INSERT' THEN
     SELECT * INTO STRICT t FROM public.checklist_templates WHERE id=NEW.template_id AND store_id=NEW.store_id FOR UPDATE;
     IF NOT t.is_active THEN RAISE EXCEPTION 'Inactive template'; END IF;
     NEW.kind:=t.kind; NEW.template_snapshot:=to_jsonb(t); NEW.created_by:=auth.uid(); NEW.status:='open'; NEW.completed_at:=NULL;
   ELSE
     IF OLD.status='completed' OR (to_jsonb(NEW)-'status'-'completed_at'-'updated_at') IS DISTINCT FROM (to_jsonb(OLD)-'status'-'completed_at'-'updated_at') THEN RAISE EXCEPTION 'Run history immutable'; END IF;
     IF NEW.status='completed' THEN
       IF EXISTS(SELECT 1 FROM jsonb_array_elements(OLD.template_snapshot->'items') x WHERE (x->>'required')::boolean AND NOT EXISTS(SELECT 1 FROM public.checklist_item_responses q WHERE q.run_id=OLD.id AND q.item_id=(x->>'id')::uuid AND q.completed)) THEN RAISE EXCEPTION 'Mandatory items incomplete'; END IF;
       NEW.completed_at:=now();
     ELSE NEW.completed_at:=NULL; END IF;
   END IF;
 ELSE
   SELECT * INTO STRICT r FROM public.checklist_shift_runs WHERE id=NEW.run_id AND store_id=NEW.store_id FOR UPDATE;
   IF r.status<>'open' THEN RAISE EXCEPTION 'Completed run immutable'; END IF;
   IF TG_OP='UPDATE' AND (NEW.run_id<>OLD.run_id OR NEW.store_id<>OLD.store_id OR NEW.item_id<>OLD.item_id) THEN RAISE EXCEPTION 'Response identity immutable'; END IF;
   SELECT x INTO item FROM jsonb_array_elements(r.template_snapshot->'items') x WHERE x->>'id'=NEW.item_id::text;
   IF item IS NULL THEN RAISE EXCEPTION 'Item not in run snapshot'; END IF;
   IF NEW.completed AND (item->>'evidence_required')::boolean AND cardinality(NEW.evidence_paths)=0 THEN RAISE EXCEPTION 'Evidence required'; END IF;
   NEW.performed_by:=auth.uid(); NEW.performed_at:=now();
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.v1_guard_history() FROM PUBLIC,anon,authenticated,service_role;

DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['training_categories','training_materials','training_completions','checklist_templates','checklist_shift_runs','checklist_item_responses'] LOOP
   EXECUTE format('CREATE INDEX %I ON public.%I(store_id)',t||'_store_idx',t);
   EXECUTE format('CREATE TRIGGER v1_updated BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.set_updated_at()',t);
   EXECUTE format('CREATE TRIGGER v1_audit AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.write_audit_log()',t);
 END LOOP;
 FOREACH t IN ARRAY ARRAY['training_categories','training_materials','checklist_templates'] LOOP
   EXECUTE format('CREATE TRIGGER v1_content BEFORE INSERT OR UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION private.v1_guard_content()',t);
 END LOOP;
 FOREACH t IN ARRAY ARRAY['training_completions','checklist_shift_runs','checklist_item_responses'] LOOP
   EXECUTE format('CREATE TRIGGER v1_history BEFORE INSERT OR UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION private.v1_guard_history()',t);
 END LOOP;
END $$;
CREATE INDEX tm_category_idx ON public.training_materials(category_id,store_id);
CREATE INDEX tp_user_idx ON public.training_completions(user_id);
CREATE INDEX tp_material_idx ON public.training_completions(material_id,store_id);
CREATE INDEX cr_template_idx ON public.checklist_shift_runs(template_id,store_id);
CREATE INDEX cr_creator_idx ON public.checklist_shift_runs(created_by);
CREATE INDEX ci_actor_idx ON public.checklist_item_responses(performed_by);
-- UNIQUE(run_id,item_id) covers the run FK and item lookup.

-- Narrow employee history RPC: never returns salary-bearing old/new audit JSON.
CREATE FUNCTION public.employee_history(_employee uuid)
RETURNS TABLE(id uuid,action text,created_at timestamptz,old_status text,new_status text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT a.id,a.action,a.created_at,a.old_data->>'status',a.new_data->>'status'
 FROM public.audit_logs a JOIN public.employees e ON e.id=a.record_id
 WHERE e.id=_employee AND a.table_name='employees' AND private.v1_store_active(e.store_id)
 AND (private.is_own_employee(e.id) OR private.has_store_role(e.store_id,ARRAY['manager','partner']::public.app_role[]))
 ORDER BY a.created_at DESC LIMIT 100
$$;
REVOKE ALL ON FUNCTION public.employee_history(uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.employee_history(uuid) TO authenticated;

-- Contract intentionally installed LAST, after operator verification of this draft.
-- A contract is schema compatibility, not evidence of completed security acceptance.
CREATE FUNCTION public.brewsip_v1_contract() RETURNS int LANGUAGE sql STABLE SET search_path='' AS $$ SELECT 1 $$;
REVOKE ALL ON FUNCTION public.brewsip_v1_contract() FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_v1_contract() TO authenticated;
COMMIT;
