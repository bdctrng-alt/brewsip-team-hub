-- REVIEW ONLY / NOT APPROVED / NOT EXECUTED. Requires canonical Phase 1 + V1 01-03.
-- Preserves original guard_violation_record and write_audit_log; adds stricter guards.
-- Existing violation rows require a separately reviewed snapshot import (never infer past points).
BEGIN;
DO $$ BEGIN
 IF to_regprocedure('public.brewsip_operations_contract()') IS NULL OR to_regprocedure('private.v1_store_active(uuid)') IS NULL THEN RAISE EXCEPTION 'V1 01-03 required'; END IF;
 IF EXISTS(SELECT 1 FROM public.violation_records) THEN RAISE EXCEPTION 'Existing violations require verified historical snapshots before this draft'; END IF;
 IF EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename IN ('violation_rules','violation_records') AND policyname NOT IN ('vrules_select','vrules_owner_all','vrec_select','vrec_insert','vrec_update','vrec_delete')) THEN RAISE EXCEPTION 'Unexpected violation policies; review drift'; END IF;
END $$;
ALTER TABLE public.violation_rules ADD COLUMN store_id uuid REFERENCES public.stores(id) ON DELETE RESTRICT;
ALTER TABLE public.violation_rules ADD CONSTRAINT v1_nonnegative_points CHECK(point_deduction BETWEEN 0 AND 10000);
CREATE INDEX v1_rule_store ON public.violation_rules(store_id);
ALTER TABLE public.violation_records ADD COLUMN rule_snapshot jsonb NOT NULL;
ALTER TABLE public.violation_records ADD COLUMN decision_reason text;
CREATE INDEX v1_violation_period ON public.violation_records(store_id,incident_date,status);
CREATE TABLE public.violation_record_events (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), violation_record_id uuid NOT NULL REFERENCES public.violation_records(id) ON DELETE RESTRICT,
 store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT, actor_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
 event_type text NOT NULL CHECK(event_type IN ('reported','status','explanation')), from_status text, to_status text NOT NULL,
 explanation text, reason text, old_snapshot jsonb, new_snapshot jsonb NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON public.violation_record_events FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.violation_record_events TO authenticated;
ALTER TABLE public.violation_record_events ENABLE ROW LEVEL SECURITY;
CREATE INDEX v1_event_record ON public.violation_record_events(violation_record_id,created_at);
CREATE INDEX v1_event_store ON public.violation_record_events(store_id);
CREATE INDEX v1_event_actor ON public.violation_record_events(actor_id);
CREATE TABLE public.violation_rule_versions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rule_id uuid NOT NULL REFERENCES public.violation_rules(id) ON DELETE RESTRICT,
 store_id uuid REFERENCES public.stores(id) ON DELETE RESTRICT, actor_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
 snapshot jsonb NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON public.violation_rule_versions FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.violation_rule_versions TO authenticated;
ALTER TABLE public.violation_rule_versions ENABLE ROW LEVEL SECURITY;
CREATE INDEX v1_rule_version_rule ON public.violation_rule_versions(rule_id,created_at);
CREATE INDEX v1_rule_version_store ON public.violation_rule_versions(store_id);
CREATE INDEX v1_rule_version_actor ON public.violation_rule_versions(actor_id);
CREATE TABLE public.violation_evidence (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), violation_record_id uuid NOT NULL REFERENCES public.violation_records(id) ON DELETE RESTRICT,
 store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT, path text NOT NULL UNIQUE,
 created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT, created_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON public.violation_evidence FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.violation_evidence TO authenticated;
ALTER TABLE public.violation_evidence ENABLE ROW LEVEL SECURITY;
CREATE INDEX v1_evidence_record ON public.violation_evidence(violation_record_id);
CREATE INDEX v1_evidence_store ON public.violation_evidence(store_id);
CREATE INDEX v1_evidence_actor ON public.violation_evidence(created_by);
CREATE FUNCTION private.v1_violation_visible(_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT EXISTS(SELECT 1 FROM public.violation_records v WHERE v.id=_id AND private.v1_store_active(v.store_id) AND (private.has_store_role(v.store_id,ARRAY['partner','manager','shift_leader']::public.app_role[]) OR private.is_own_employee(v.employee_id)))
$$;
REVOKE ALL ON FUNCTION private.v1_violation_visible(uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION private.v1_violation_visible(uuid) TO authenticated;
CREATE POLICY v1_events_read ON public.violation_record_events FOR SELECT TO authenticated USING(private.v1_violation_visible(violation_record_id));
CREATE POLICY v1_evidence_read ON public.violation_evidence FOR SELECT TO authenticated USING(private.v1_violation_visible(violation_record_id));
CREATE POLICY v1_rule_history_read ON public.violation_rule_versions FOR SELECT TO authenticated USING(private.is_active_user() AND (private.is_owner() OR (store_id IS NOT NULL AND private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[]))));
-- Guarded replacement of canonical policies only; scope is narrowed, RBAC helpers unchanged.
DROP POLICY vrules_owner_all ON public.violation_rules;
DROP POLICY vrules_select ON public.violation_rules;
REVOKE DELETE ON public.violation_rules FROM authenticated;
CREATE POLICY vrules_select ON public.violation_rules FOR SELECT TO authenticated USING(private.has_any_access() AND (store_id IS NULL OR (private.v1_store_active(store_id) AND private.has_store_access(store_id))));
CREATE POLICY v1_rules_insert ON public.violation_rules FOR INSERT TO authenticated WITH CHECK(private.is_active_user() AND (private.is_owner() OR (store_id IS NOT NULL AND private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[]))));
CREATE POLICY v1_rules_update ON public.violation_rules FOR UPDATE TO authenticated USING(private.is_active_user() AND (private.is_owner() OR (store_id IS NOT NULL AND private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[])))) WITH CHECK(private.is_active_user() AND (private.is_owner() OR (store_id IS NOT NULL AND private.v1_store_active(store_id) AND private.has_store_role(store_id,ARRAY['manager']::public.app_role[]))));
-- Restrictive policy ANDs canonical rules, including any future permissive policy.
CREATE POLICY v1_records_active ON public.violation_records AS RESTRICTIVE FOR ALL TO authenticated USING(private.v1_store_active(store_id)) WITH CHECK(private.v1_store_active(store_id));
REVOKE DELETE ON public.violation_records FROM authenticated;
CREATE FUNCTION private.v1_guard_violation() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r public.violation_rules%ROWTYPE;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Violation history cannot be deleted'; END IF;
 IF NOT private.v1_store_active(NEW.store_id) THEN RAISE EXCEPTION 'Inactive store or account'; END IF;
 IF TG_OP='INSERT' THEN
  IF NOT private.has_store_role(NEW.store_id,ARRAY['manager','shift_leader']::public.app_role[]) THEN RAISE EXCEPTION 'Report permission required'; END IF;
  SELECT * INTO r FROM public.violation_rules WHERE id=NEW.violation_rule_id AND active AND (store_id IS NULL OR store_id=NEW.store_id) FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Rule is inactive or belongs to another store'; END IF;
  NEW.rule_snapshot:=jsonb_build_object('violation_code',r.violation_code,'violation_name',r.violation_name,'category',r.category,'severity',r.severity,'point_deduction',r.point_deduction);
  NEW.decision_reason:=NULL;
 ELSE
  IF OLD.status<>'pending' THEN RAISE EXCEPTION 'Processed violation is immutable'; END IF;
  IF NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls THEN RAISE EXCEPTION 'Report facts and snapshot are immutable'; END IF;
  IF NEW.employee_explanation IS DISTINCT FROM OLD.employee_explanation AND NOT private.is_own_employee(OLD.employee_id) THEN RAISE EXCEPTION 'Only affected employee may explain'; END IF;
  IF NEW.status<>OLD.status THEN
   IF NOT private.has_store_role(OLD.store_id,ARRAY['manager']::public.app_role[]) OR NEW.status::text NOT IN ('approved','rejected') OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN RAISE EXCEPTION 'Manager permission and decision reason required'; END IF;
  ELSIF NEW.decision_reason IS DISTINCT FROM OLD.decision_reason THEN RAISE EXCEPTION 'Reason may change only with decision'; END IF;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.v1_guard_violation() FROM PUBLIC,anon,authenticated,service_role;
-- Runs after trg_guard_violation; old identity/approval/explanation protections remain.
CREATE TRIGGER v1_violation_guard BEFORE INSERT OR UPDATE OR DELETE ON public.violation_records FOR EACH ROW EXECUTE FUNCTION private.v1_guard_violation();
CREATE FUNCTION private.v1_record_event() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF TG_OP='INSERT' THEN INSERT INTO public.violation_record_events(violation_record_id,store_id,actor_id,event_type,to_status,new_snapshot) VALUES(NEW.id,NEW.store_id,auth.uid(),'reported',NEW.status::text,to_jsonb(NEW));
 ELSIF NEW.status IS DISTINCT FROM OLD.status OR NEW.employee_explanation IS DISTINCT FROM OLD.employee_explanation THEN
 INSERT INTO public.violation_record_events(violation_record_id,store_id,actor_id,event_type,from_status,to_status,explanation,reason,old_snapshot,new_snapshot) VALUES(NEW.id,NEW.store_id,auth.uid(),CASE WHEN NEW.status<>OLD.status THEN 'status' ELSE 'explanation' END,OLD.status::text,NEW.status::text,NEW.employee_explanation,NEW.decision_reason,to_jsonb(OLD),to_jsonb(NEW)); END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.v1_record_event() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER v1_violation_event AFTER INSERT OR UPDATE ON public.violation_records FOR EACH ROW EXECUTE FUNCTION private.v1_record_event();
CREATE FUNCTION private.v1_rule_event() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Verified active actor required'; END IF;
 IF NOT (private.is_owner() OR (NEW.store_id IS NOT NULL AND private.v1_store_active(NEW.store_id) AND private.has_store_role(NEW.store_id,ARRAY['manager']::public.app_role[]))) THEN RAISE EXCEPTION 'Rule management denied'; END IF;
 IF TG_OP='UPDATE' AND NEW.store_id IS DISTINCT FROM OLD.store_id THEN RAISE EXCEPTION 'Rule scope is immutable'; END IF;
 IF TG_OP='UPDATE' AND NOT EXISTS(SELECT 1 FROM public.violation_rule_versions WHERE rule_id=OLD.id) THEN
  INSERT INTO public.violation_rule_versions(rule_id,store_id,actor_id,snapshot) VALUES(OLD.id,OLD.store_id,auth.uid(),to_jsonb(OLD));
 END IF;
 INSERT INTO public.violation_rule_versions(rule_id,store_id,actor_id,snapshot) VALUES(NEW.id,NEW.store_id,auth.uid(),to_jsonb(NEW)); RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.v1_rule_event() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER v1_rule_event AFTER INSERT OR UPDATE ON public.violation_rules FOR EACH ROW EXECUTE FUNCTION private.v1_rule_event();
CREATE TRIGGER v1_rule_history_immutable BEFORE UPDATE OR DELETE ON public.violation_rule_versions FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE TRIGGER v1_event_immutable BEFORE UPDATE OR DELETE ON public.violation_record_events FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE TRIGGER v1_evidence_immutable BEFORE UPDATE OR DELETE ON public.violation_evidence FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE FUNCTION public.brewsip_explain_violation(_record uuid,_text text,_expected_updated_at timestamptz) RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
BEGIN
 IF length(btrim(_text)) NOT BETWEEN 1 AND 4000 THEN RAISE EXCEPTION 'Explanation required'; END IF;
 UPDATE public.violation_records SET employee_explanation=_text WHERE id=_record AND status='pending' AND updated_at=_expected_updated_at AND private.is_own_employee(employee_id);
 IF NOT FOUND THEN RAISE EXCEPTION 'Own pending record required'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.brewsip_explain_violation(uuid,text,timestamptz) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_explain_violation(uuid,text,timestamptz) TO authenticated;
CREATE FUNCTION private.v1_performance_visible(_employee uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT EXISTS(SELECT 1 FROM public.employees e WHERE e.id=_employee AND private.v1_store_active(e.store_id) AND (private.has_store_role(e.store_id,ARRAY['partner','manager']::public.app_role[]) OR e.user_id=auth.uid()))
$$;
REVOKE ALL ON FUNCTION private.v1_performance_visible(uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION private.v1_performance_visible(uuid) TO authenticated;
-- Names/IDs only; shift leaders receive operational colleagues, never employee contact/compensation.
CREATE FUNCTION public.brewsip_performance_colleagues(_store uuid DEFAULT NULL) RETURNS TABLE(id uuid,full_name text,store_id uuid,own boolean) LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT e.id,e.full_name,e.store_id,coalesce(e.user_id=auth.uid(),false) FROM public.employees e WHERE (_store IS NULL OR e.store_id=_store) AND private.v1_store_active(e.store_id) AND (private.has_store_role(e.store_id,ARRAY['partner','manager','shift_leader']::public.app_role[]) OR e.user_id=auth.uid()) ORDER BY e.full_name,e.id LIMIT 501
$$;
REVOKE ALL ON FUNCTION public.brewsip_performance_colleagues(uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_performance_colleagues(uuid) TO authenticated;
-- Internal aggregation, no client execute grant. All entry points authorize first.
-- Checklist assignment is deliberately null: shared runs have no employee assignment model.
CREATE FUNCTION private.v1_employee_metrics(_employee uuid,_from date,_to date) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT jsonb_build_object('employee_id',e.id,'full_name',e.full_name,'store_id',e.store_id,
 'checklist_assigned',NULL,
 'checklist_contributions',(SELECT count(*) FROM public.checklist_item_responses i JOIN public.checklist_shift_runs r ON r.id=i.run_id WHERE i.performed_by=e.user_id AND r.store_id=e.store_id AND r.run_date BETWEEN _from AND _to),
 'checklist_completed_contributions',(SELECT count(*) FROM public.checklist_item_responses i JOIN public.checklist_shift_runs r ON r.id=i.run_id WHERE i.performed_by=e.user_id AND i.completed AND r.store_id=e.store_id AND r.run_date BETWEEN _from AND _to),
 'training_assigned',(SELECT count(*) FROM public.training_materials m WHERE m.store_id=e.store_id AND m.status='published' AND EXISTS(SELECT 1 FROM public.training_assignments a JOIN public.user_store_access u ON u.store_id=a.store_id AND u.role=a.role AND u.user_id=e.user_id WHERE a.material_id=m.id AND a.is_active)),
 'training_completed',(SELECT count(*) FROM public.training_materials m WHERE m.store_id=e.store_id AND m.status='published' AND EXISTS(SELECT 1 FROM public.training_assignments a JOIN public.user_store_access u ON u.store_id=a.store_id AND u.role=a.role AND u.user_id=e.user_id WHERE a.material_id=m.id AND a.is_active) AND EXISTS(SELECT 1 FROM public.training_completions c WHERE c.material_id=m.id AND c.material_revision=m.revision AND c.user_id=e.user_id)),
 'training_historical_completed',(SELECT count(*) FROM public.training_completions c WHERE c.store_id=e.store_id AND c.user_id=e.user_id AND (c.completed_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date BETWEEN _from AND _to),
 'pending',(SELECT count(*) FROM public.violation_records v WHERE v.employee_id=e.id AND v.store_id=e.store_id AND v.incident_date BETWEEN _from AND _to AND v.status='pending'),
 'approved',(SELECT count(*) FROM public.violation_records v WHERE v.employee_id=e.id AND v.store_id=e.store_id AND v.incident_date BETWEEN _from AND _to AND v.status='approved'),
 'points',(SELECT coalesce(sum((v.rule_snapshot->>'point_deduction')::integer),0) FROM public.violation_records v WHERE v.employee_id=e.id AND v.store_id=e.store_id AND v.incident_date BETWEEN _from AND _to AND v.status='approved'))
 FROM public.employees e WHERE e.id=_employee
$$;
REVOKE ALL ON FUNCTION private.v1_employee_metrics(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.brewsip_performance(_store uuid,_employee uuid,_from date,_to date,_page integer DEFAULT 1) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE result jsonb;
BEGIN
 IF NOT private.is_active_user() OR _from IS NULL OR _to IS NULL OR _from>_to OR _to-_from>366 OR _page NOT BETWEEN 1 AND 10000 THEN RAISE EXCEPTION 'Invalid KPI range or account'; END IF;
 IF _store IS NOT NULL AND NOT (private.v1_store_active(_store) AND private.has_store_access(_store)) THEN RAISE EXCEPTION 'Store access denied'; END IF;
 IF _employee IS NOT NULL AND NOT private.v1_performance_visible(_employee) THEN RAISE EXCEPTION 'Employee access denied'; END IF;
 WITH visible AS MATERIALIZED (SELECT e.id,e.full_name,e.store_id,e.status FROM public.employees e WHERE private.v1_performance_visible(e.id) AND (_store IS NULL OR e.store_id=_store) AND (_employee IS NULL OR e.id=_employee)),
 page_rows AS (SELECT e.id FROM visible e ORDER BY e.full_name,e.id LIMIT 25 OFFSET (_page-1)*25),
 store_scope AS (SELECT s.id FROM public.stores s WHERE private.v1_store_active(s.id) AND private.has_store_access(s.id) AND (_store IS NULL OR s.id=_store) AND (_employee IS NULL OR EXISTS(SELECT 1 FROM visible e WHERE e.store_id=s.id))),
 per_person AS MATERIALIZED (SELECT e.id,e.store_id,private.v1_employee_metrics(e.id,_from,_to) m FROM visible e)
 SELECT jsonb_build_object('count',(SELECT count(*) FROM visible),'rows',coalesce((SELECT jsonb_agg(private.v1_employee_metrics(p.id,_from,_to)) FROM page_rows p),'[]'::jsonb),
 'watchlist',coalesce((SELECT jsonb_agg(t.m) FROM (SELECT p.m FROM per_person p WHERE (p.m->>'pending')::int>0 OR (p.m->>'approved')::int>0 ORDER BY (p.m->>'pending')::int DESC,p.id LIMIT 20) t),'[]'::jsonb),
 'stores',coalesce((SELECT jsonb_agg(jsonb_build_object('store_id',s.id,
 'active_employees',(SELECT count(*) FROM visible e WHERE e.store_id=s.id AND e.status='active'),
 'runs',(SELECT count(*) FROM public.checklist_shift_runs r WHERE r.store_id=s.id AND r.run_date BETWEEN _from AND _to),
 'completed_runs',(SELECT count(*) FROM public.checklist_shift_runs r WHERE r.store_id=s.id AND r.run_date BETWEEN _from AND _to AND r.status='completed'),
 'today_runs',(SELECT count(*) FROM public.checklist_shift_runs r WHERE r.store_id=s.id AND r.run_date=(now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date),
 'today_done',(SELECT count(*) FROM public.checklist_shift_runs r WHERE r.store_id=s.id AND r.run_date=(now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AND r.status='completed'),
 'training_assigned',(SELECT coalesce(sum((p.m->>'training_assigned')::int),0) FROM per_person p WHERE p.store_id=s.id),
 'training_completed',(SELECT coalesce(sum((p.m->>'training_completed')::int),0) FROM per_person p WHERE p.store_id=s.id),
 'training_historical_completed',(SELECT count(*) FROM public.training_completions c WHERE c.store_id=s.id AND (c.completed_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date BETWEEN _from AND _to AND (_employee IS NULL OR EXISTS(SELECT 1 FROM public.employees e WHERE e.id=_employee AND e.user_id=c.user_id)) AND (private.has_store_role(s.id,ARRAY['partner','manager']::public.app_role[]) OR c.user_id=auth.uid())),
 'pending',(SELECT count(*) FROM public.violation_records v WHERE v.store_id=s.id AND v.incident_date BETWEEN _from AND _to AND (_employee IS NULL OR v.employee_id=_employee) AND (private.has_store_role(s.id,ARRAY['partner','manager']::public.app_role[]) OR private.is_own_employee(v.employee_id)) AND v.status='pending'),
 'approved',(SELECT count(*) FROM public.violation_records v WHERE v.store_id=s.id AND v.incident_date BETWEEN _from AND _to AND (_employee IS NULL OR v.employee_id=_employee) AND (private.has_store_role(s.id,ARRAY['partner','manager']::public.app_role[]) OR private.is_own_employee(v.employee_id)) AND v.status='approved'),
 'points',(SELECT coalesce(sum((v.rule_snapshot->>'point_deduction')::int),0) FROM public.violation_records v WHERE v.store_id=s.id AND v.incident_date BETWEEN _from AND _to AND (_employee IS NULL OR v.employee_id=_employee) AND (private.has_store_role(s.id,ARRAY['partner','manager']::public.app_role[]) OR private.is_own_employee(v.employee_id)) AND v.status='approved'))) FROM store_scope s),'[]'::jsonb)) INTO result;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.brewsip_performance(uuid,uuid,date,date,integer) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_performance(uuid,uuid,date,date,integer) TO authenticated;
CREATE TABLE public.performance_reviews (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
 store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT, employee_name text NOT NULL,
 month text NOT NULL CHECK(month ~ '^\d{4}-(0[1-9]|1[0-2])$'), revision integer NOT NULL CHECK(revision>0),
 supersedes uuid REFERENCES public.performance_reviews(id) ON DELETE RESTRICT, correction_reason text NOT NULL DEFAULT '',
 note text NOT NULL CHECK(length(btrim(note)) BETWEEN 1 AND 4000), metrics jsonb NOT NULL,
 reviewer_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT, created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(employee_id,month,revision), UNIQUE(supersedes)
);
REVOKE ALL ON public.performance_reviews FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.performance_reviews TO authenticated;
ALTER TABLE public.performance_reviews ENABLE ROW LEVEL SECURITY;
CREATE POLICY v1_reviews_read ON public.performance_reviews FOR SELECT TO authenticated USING(private.v1_store_active(store_id) AND (private.has_store_role(store_id,ARRAY['partner','manager']::public.app_role[]) OR private.is_own_employee(employee_id)));
CREATE INDEX v1_review_store ON public.performance_reviews(store_id,month);
CREATE INDEX v1_review_employee ON public.performance_reviews(employee_id);
CREATE INDEX v1_review_reviewer ON public.performance_reviews(reviewer_id);
CREATE TRIGGER v1_review_immutable BEFORE UPDATE OR DELETE ON public.performance_reviews FOR EACH ROW EXECUTE FUNCTION private.v1_no_history_change();
CREATE TRIGGER v1_review_audit AFTER INSERT ON public.performance_reviews FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE FUNCTION public.brewsip_save_review(_employee uuid,_month text,_note text,_supersedes uuid,_reason text) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE e public.employees%ROWTYPE; prior public.performance_reviews%ROWTYPE; id uuid; first_day date;
BEGIN
 IF _month IS NULL OR _month !~ '^\d{4}-(0[1-9]|1[0-2])$' OR length(btrim(coalesce(_note,''))) NOT BETWEEN 1 AND 4000 THEN RAISE EXCEPTION 'Month and note required'; END IF;
 SELECT * INTO e FROM public.employees WHERE employees.id=_employee FOR UPDATE;
 IF NOT FOUND OR NOT private.v1_store_active(e.store_id) OR NOT private.has_store_role(e.store_id,ARRAY['manager']::public.app_role[]) THEN RAISE EXCEPTION 'Employee management denied'; END IF;
 SELECT * INTO prior FROM public.performance_reviews WHERE employee_id=_employee AND month=_month ORDER BY revision DESC LIMIT 1;
 IF prior.id IS DISTINCT FROM _supersedes THEN RAISE EXCEPTION 'Latest review revision required'; END IF;
 IF prior.id IS NOT NULL AND length(btrim(coalesce(_reason,''))) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'Correction reason required'; END IF;
 first_day:=(_month||'-01')::date;
 INSERT INTO public.performance_reviews(employee_id,store_id,employee_name,month,revision,supersedes,correction_reason,note,metrics,reviewer_id)
 VALUES(e.id,e.store_id,e.full_name,_month,coalesce(prior.revision,0)+1,prior.id,coalesce(_reason,''),_note,private.v1_employee_metrics(e.id,first_day,(first_day+interval '1 month'-interval '1 day')::date),auth.uid()) RETURNING performance_reviews.id INTO id;
 RETURN id;
END $$;
REVOKE ALL ON FUNCTION public.brewsip_save_review(uuid,text,text,uuid,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_save_review(uuid,text,text,uuid,text) TO authenticated;
COMMIT;

-- Static review only; runtime acceptance includes all helper/RLS/grant/race paths in README.
