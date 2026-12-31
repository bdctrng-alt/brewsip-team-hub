-- Rollback of 115. Refuses while a lesson is not used by the store it was written in: tick that store first.
BEGIN;
DO $$ BEGIN IF EXISTS (SELECT 1 FROM private.training_home_off) THEN RAISE EXCEPTION 'Some lessons are not used by the store they were written in'; END IF; END $$;
CREATE FUNCTION pg_temp.patch(_f regprocedure, _old text, _new text) RETURNS void LANGUAGE plpgsql AS $p$
DECLARE d text := pg_get_functiondef(_f);
BEGIN
  IF (length(d) - length(replace(d, _old, ''))) <> length(_old) THEN RAISE EXCEPTION '% is not the version this file expects: %', _f, left(_old, 80); END IF;
  EXECUTE replace(d, _old, _new);
END $p$;
SELECT pg_temp.patch('private.v1_push_handle(private.push_events)', $x$(s.id = ANY(private.v1_material_stores(m.id)))$x$,
  $x$(m.store_id IS NULL OR s.id = m.store_id OR EXISTS (SELECT 1 FROM public.training_material_stores z WHERE z.material_id = m.id AND z.store_id = s.id))$x$);
SELECT pg_temp.patch('public.brewsip_admin_store_scope(uuid)', $x$(_store=ANY(private.v1_material_stores(m.id)))$x$,
  $x$(m.store_id=_store OR EXISTS(SELECT 1 FROM public.training_material_stores l WHERE l.material_id=m.id AND l.store_id=_store))$x$);
SELECT pg_temp.patch('public.brewsip_operational_progress(uuid)', $x$'learned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND private.v1_material_for_me(m.id,_store) AND$x$,
  $x$'learned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND (_store IS NULL OR m.store_id=_store) AND$x$);
SELECT pg_temp.patch('public.brewsip_operational_progress(uuid)', $x$'assigned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND private.v1_material_for_me(m.id,_store)),$x$,
  $x$'assigned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND (_store IS NULL OR m.store_id=_store)),$x$);
SELECT pg_temp.patch('public.brewsip_training_answer(uuid,integer,integer[])', $x$OR NOT private.v1_material_for_me(m.id) THEN$x$,
  $x$OR NOT private.v1_store_active(m.store_id) OR NOT private.has_store_role(m.store_id, m.target_roles) THEN$x$);
SELECT pg_temp.patch('public.brewsip_training_quiz(uuid,boolean)', $x$'can_answer', m.status = 'published' AND private.v1_material_for_me(m.id))$x$,
  $x$'can_answer', m.status = 'published' AND private.has_store_role(m.store_id, m.target_roles))$x$);
SELECT pg_temp.patch('public.brewsip_training_quiz(uuid,boolean)', $x$AND NOT (m.status = 'published' AND private.v1_material_for_me(m.id, NULL, ARRAY['manager','partner']::public.app_role[])) THEN$x$,
  $x$AND NOT (m.status = 'published' AND private.has_store_role(m.store_id, m.target_roles)) THEN$x$);
SELECT pg_temp.patch('public.brewsip_training_quiz(uuid,boolean)', $x$IF NOT private.has_store_role(m.store_id, ARRAY['manager']::public.app_role[]) AND NOT EXISTS (SELECT 1 FROM unnest(private.v1_material_stores(m.id)) s WHERE m.status = 'published' AND private.has_store_role(s, ARRAY['manager']::public.app_role[])) THEN$x$,
  $x$IF NOT private.has_store_role(m.store_id, ARRAY['manager']::public.app_role[]) THEN$x$);
SELECT pg_temp.patch('public.brewsip_training_quiz(uuid,boolean)', $x$OR NOT private.is_active_user() THEN$x$,
  $x$OR NOT private.v1_store_active(m.store_id) THEN$x$);
SELECT pg_temp.patch('private.v1_quiz_editor(public.training_materials)', $x$private.v1_material_manages(_m.id)$x$,
  $x$private.has_store_role(_m.store_id, ARRAY['manager']::public.app_role[])$x$);
SELECT pg_temp.patch('private.v1_employee_metrics(uuid,date,date)', $x$'training_completed',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND e.store_id=ANY(private.v1_material_stores(m.id)) AND EXISTS(SELECT 1 FROM public.user_store_access u WHERE u.store_id=e.store_id AND u.user_id=e.user_id AND u.role=ANY(m.target_roles))$x$,
  $x$'training_completed',(SELECT count(*) FROM public.training_materials m WHERE m.store_id=e.store_id AND m.status='published' AND EXISTS(SELECT 1 FROM public.training_assignments a JOIN public.user_store_access u ON u.store_id=a.store_id AND u.role=a.role AND u.user_id=e.user_id WHERE a.material_id=m.id AND a.is_active)$x$);
SELECT pg_temp.patch('private.v1_employee_metrics(uuid,date,date)', $x$'training_assigned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND e.store_id=ANY(private.v1_material_stores(m.id)) AND EXISTS(SELECT 1 FROM public.user_store_access u WHERE u.store_id=e.store_id AND u.user_id=e.user_id AND u.role=ANY(m.target_roles)))$x$,
  $x$'training_assigned',(SELECT count(*) FROM public.training_materials m WHERE m.store_id=e.store_id AND m.status='published' AND EXISTS(SELECT 1 FROM public.training_assignments a JOIN public.user_store_access u ON u.store_id=a.store_id AND u.role=a.role AND u.user_id=e.user_id WHERE a.material_id=m.id AND a.is_active))$x$);
SELECT pg_temp.patch('private.v1_asset_access(text,text,boolean)', $x$OR (private.is_active_user() AND EXISTS(SELECT 1 FROM public.training_completions c$x$,
  $x$OR (private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.training_completions c$x$);
SELECT pg_temp.patch('private.v1_asset_access(text,text,boolean)', $x$OR EXISTS(SELECT 1 FROM public.training_materials m WHERE m.id=record_id AND m.store_id=s AND _path=ANY(m.attachment_paths) AND m.status='published' AND private.v1_material_for_me(m.id,NULL,ARRAY['manager','partner']::public.app_role[]))$x$,
  $x$OR (private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.training_materials m WHERE m.id=record_id AND m.store_id=s AND _path=ANY(m.attachment_paths) AND m.status='published' AND private.has_store_role(s,m.target_roles)))$x$);
SELECT pg_temp.patch('private.v1_guard_history()', $x$OR NOT private.v1_material_for_me(m.id) THEN RAISE EXCEPTION 'Training acknowledgment$x$,
  $x$OR NOT private.v1_store_active(m.store_id) OR NOT private.has_store_role(m.store_id,m.target_roles) THEN RAISE EXCEPTION 'Training acknowledgment$x$);
CREATE OR REPLACE FUNCTION public.brewsip_training_readers(_store uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('material_id', m.id, 'people', p.people)), '[]'::jsonb)
  FROM public.training_materials m
  CROSS JOIN LATERAL (
    SELECT coalesce(jsonb_agg(jsonb_build_object('user_id', a.user_id, 'name', private.v1_person_label(a.user_id), 'role', a.role,
        'done_at', c.at, 'tries', (SELECT count(*) FROM private.training_quiz_tries t WHERE t.material_id = m.id AND t.revision = m.revision AND t.user_id = a.user_id))
        ORDER BY c.at IS NOT NULL, private.v1_person_label(a.user_id)), '[]'::jsonb) AS people
    FROM public.user_store_access a
    JOIN public.profiles f ON f.id = a.user_id AND f.is_active
    LEFT JOIN LATERAL (SELECT min(x.completed_at) AS at FROM public.training_completions x WHERE x.material_id = m.id AND x.material_revision = m.revision AND x.user_id = a.user_id) c ON true
    WHERE a.store_id = m.store_id AND (a.role = ANY(m.target_roles) OR (a.role = 'operating_partner' AND 'manager' = ANY(m.target_roles)))
      AND NOT EXISTS (SELECT 1 FROM public.user_roles r WHERE r.user_id = a.user_id AND r.role = 'owner')
  ) p
  WHERE m.status = 'published' AND (_store IS NULL OR m.store_id = _store) AND private.v1_sched_admin(m.store_id) $$;
CREATE OR REPLACE FUNCTION public.brewsip_admin_set_material_store(_material uuid, _store uuid, _applies boolean) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF EXISTS (SELECT 1 FROM public.training_materials WHERE id=_material AND store_id=_store) THEN
    RAISE EXCEPTION 'Cửa hàng sở hữu tài liệu luôn được áp dụng.' USING ERRCODE='P0001';
  END IF;
  IF _applies THEN INSERT INTO public.training_material_stores(material_id, store_id) VALUES (_material,_store) ON CONFLICT DO NOTHING;
  ELSE DELETE FROM public.training_material_stores WHERE material_id=_material AND store_id=_store; END IF;
END $$;
DROP POLICY tm_read ON public.training_materials;
CREATE POLICY tm_read ON public.training_materials FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND (private.has_store_role(store_id, ARRAY['manager'::public.app_role]) OR ((status = 'published'::text) AND (EXISTS ( SELECT 1
   FROM public.training_assignments a
  WHERE ((a.material_id = training_materials.id) AND a.is_active AND private.has_store_role(a.store_id, ARRAY[a.role]))))))));
CREATE POLICY tm_read_linked ON public.training_materials FOR SELECT TO authenticated USING (
  status='published' AND EXISTS (SELECT 1 FROM public.training_material_stores l
    WHERE l.material_id=training_materials.id AND private.v1_store_readable(l.store_id) AND private.has_store_role(l.store_id, training_materials.target_roles)));
DROP POLICY tp_create ON public.training_completions;
CREATE POLICY tp_create ON public.training_completions FOR INSERT TO authenticated WITH CHECK ((private.v1_store_active(store_id) AND (user_id = auth.uid()) AND private.has_store_access(store_id)));
DROP POLICY tp_read ON public.training_completions;
CREATE POLICY tp_read ON public.training_completions FOR SELECT TO authenticated USING ((private.v1_store_readable(store_id) AND (((user_id = auth.uid()) AND private.has_store_access(store_id)) OR private.has_store_role(store_id, ARRAY['manager'::public.app_role, 'partner'::public.app_role]))));
DROP TRIGGER trg_aa_training_shared ON public.training_materials;
DROP FUNCTION public.brewsip_training_uses(uuid), public.brewsip_training_set_stores(uuid,uuid[]), private.v1_material_shared_guard(),
  private.v1_material_manages(uuid), private.v1_material_for_me(uuid,uuid,public.app_role[]), private.v1_material_stores(uuid);
DROP TABLE private.training_home_off;
NOTIFY pgrst, 'reload schema';
COMMIT;
