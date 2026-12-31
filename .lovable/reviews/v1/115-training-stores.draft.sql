-- 115: chọn cửa hàng dùng bài đào tạo (Owner 2026-12-31). One lesson for one store, the other, or both; one text, one list of who has read it.
-- training_material_stores (06) already let another store read a lesson, but its people could not mark it as learned and were not counted.
-- The store a lesson was written in (training_materials.store_id) can now also be switched off. Changing the stores never makes anybody read again.
BEGIN;
CREATE TABLE private.training_home_off (
  material_id uuid PRIMARY KEY REFERENCES public.training_materials(id),
  set_by uuid NOT NULL REFERENCES public.profiles(id),
  set_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON private.training_home_off FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE private.training_home_off ENABLE ROW LEVEL SECURITY;

/* The stores that use a lesson. */
CREATE FUNCTION private.v1_material_stores(_material uuid) RETURNS uuid[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT coalesce(array_agg(x.store_id), '{}') FROM (
    SELECT m.store_id FROM public.training_materials m WHERE m.id = _material AND NOT EXISTS (SELECT 1 FROM private.training_home_off h WHERE h.material_id = m.id)
    UNION SELECT l.store_id FROM public.training_material_stores l WHERE l.material_id = _material) x $$;
/* Is it for the signed-in person, at _store or at any store that uses it? _also = roles that may read it without having to learn it. */
CREATE FUNCTION private.v1_material_for_me(_material uuid, _store uuid DEFAULT NULL, _also public.app_role[] DEFAULT '{}') RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT EXISTS (SELECT 1 FROM public.training_materials m CROSS JOIN LATERAL unnest(private.v1_material_stores(m.id)) s
    WHERE m.id = _material AND (_store IS NULL OR s = _store) AND private.v1_store_active(s) AND private.has_store_role(s, m.target_roles || _also)) $$;
/* A lesson used by several stores is changed by whoever manages all of them; the others make their own copy. */
CREATE FUNCTION private.v1_material_manages(_material uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.is_owner() OR EXISTS (SELECT 1 FROM public.training_materials m WHERE m.id = _material
    AND NOT EXISTS (SELECT 1 FROM unnest(private.v1_material_stores(m.id) || m.store_id) s WHERE NOT private.has_store_role(s, ARRAY['manager']::public.app_role[]))) $$;
CREATE FUNCTION private.v1_material_shared_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT private.v1_material_manages(OLD.id) THEN
    RAISE EXCEPTION 'Bài này cửa hàng khác cũng đang dùng nên bạn không sửa được. Bấm Sao chép để làm bản riêng cho cửa hàng mình.' USING ERRCODE='42501'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_aa_training_shared BEFORE UPDATE ON public.training_materials FOR EACH ROW EXECUTE FUNCTION private.v1_material_shared_guard();

/* The ticks in "Cửa hàng nào dùng bài này?". Owner only, at least one store. */
CREATE FUNCTION public.brewsip_training_set_stores(_material uuid, _stores uuid[]) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE home uuid; was uuid[]; want uuid[];
BEGIN
  PERFORM private.v1_require_owner();
  SELECT store_id INTO home FROM public.training_materials WHERE id = _material FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy tài liệu này'; END IF;
  was := private.v1_material_stores(_material);
  SELECT coalesce(array_agg(DISTINCT s), '{}') INTO want FROM unnest(_stores) s WHERE s IS NOT NULL;
  IF cardinality(want) = 0 THEN RAISE EXCEPTION 'Chọn ít nhất một cửa hàng dùng bài này. Không dùng nữa thì bấm Xóa.'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(want) s WHERE s <> ALL(was) AND NOT EXISTS (SELECT 1 FROM public.stores x WHERE x.id = s AND x.is_active)) THEN
    RAISE EXCEPTION 'Cửa hàng này không còn hoạt động'; END IF;
  IF want @> was AND was @> want THEN RETURN; END IF;
  DELETE FROM public.training_material_stores WHERE material_id = _material AND (store_id = home OR store_id <> ALL(want));
  INSERT INTO public.training_material_stores(material_id, store_id) SELECT _material, s FROM unnest(want) s WHERE s <> home ON CONFLICT DO NOTHING;
  IF home = ANY(want) THEN DELETE FROM private.training_home_off WHERE material_id = _material;
  ELSE INSERT INTO private.training_home_off(material_id, set_by) VALUES (_material, auth.uid()) ON CONFLICT DO NOTHING; END IF;
  IF (home = ANY(want)) <> (home = ANY(was)) THEN
    PERFORM private.v1_admin_audit(CASE WHEN home = ANY(want) THEN 'INSERT' ELSE 'DELETE' END, 'training_material_stores', _material, jsonb_build_object('material_id', _material, 'store_id', home), NULL); END IF;
END $$;
/* Cài đặt > Cửa hàng keeps its ticks; now for every lesson. */
CREATE OR REPLACE FUNCTION public.brewsip_admin_set_material_store(_material uuid, _store uuid, _applies boolean) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  PERFORM public.brewsip_training_set_stores(_material, CASE WHEN _applies THEN private.v1_material_stores(_material) || _store ELSE array_remove(private.v1_material_stores(_material), _store) END);
END $$;

/* For each lesson the signed-in person can open: which stores use it, must they learn it (at _store), may they change it. */
CREATE FUNCTION public.brewsip_training_uses(_store uuid DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('material_id', m.id,
    'stores', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.store_name) ORDER BY s.store_name), '[]'::jsonb) FROM public.stores s WHERE s.id = ANY(private.v1_material_stores(m.id))),
    'learn', m.status = 'published' AND NOT private.is_owner() AND private.v1_material_for_me(m.id, _store),
    'can_edit', private.v1_material_manages(m.id))), '[]'::jsonb)
  FROM public.training_materials m
  WHERE private.is_active_user() AND (private.has_store_role(m.store_id, ARRAY['manager','partner']::public.app_role[])
     OR (m.status = 'published' AND private.v1_material_for_me(m.id, NULL, ARRAY['manager','partner']::public.app_role[]))) $$;

DROP POLICY tm_read ON public.training_materials;
DROP POLICY tm_read_linked ON public.training_materials;
CREATE POLICY tm_read ON public.training_materials FOR SELECT TO authenticated USING (
  (private.v1_store_readable(store_id) AND private.has_store_role(store_id, ARRAY['manager']::public.app_role[]))
  OR (status = 'published' AND private.v1_material_for_me(id, NULL, ARRAY['manager','partner']::public.app_role[])));
-- What somebody has learned stays readable to them, also when it was written in another store.
DROP POLICY tp_create ON public.training_completions;
CREATE POLICY tp_create ON public.training_completions FOR INSERT TO authenticated WITH CHECK (user_id = auth.uid() AND private.v1_material_for_me(material_id));
DROP POLICY tp_read ON public.training_completions;
CREATE POLICY tp_read ON public.training_completions FOR SELECT TO authenticated USING (private.v1_store_readable(store_id)
  AND (user_id = auth.uid() OR private.has_store_role(store_id, ARRAY['manager','partner']::public.app_role[])));

CREATE OR REPLACE FUNCTION public.brewsip_training_readers(_store uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('material_id', m.id, 'people', p.people)), '[]'::jsonb)
  FROM public.training_materials m
  CROSS JOIN LATERAL (SELECT array_agg(s) AS ids FROM unnest(private.v1_material_stores(m.id)) s
    WHERE (_store IS NULL OR s = _store) AND private.v1_sched_admin(s)) z
  CROSS JOIN LATERAL (
    SELECT coalesce(jsonb_agg(jsonb_build_object('user_id', a.user_id, 'name', private.v1_person_label(a.user_id), 'role', a.role,
        'done_at', c.at, 'tries', (SELECT count(*) FROM private.training_quiz_tries t WHERE t.material_id = m.id AND t.revision = m.revision AND t.user_id = a.user_id))
        ORDER BY c.at IS NOT NULL, private.v1_person_label(a.user_id)), '[]'::jsonb) AS people
    -- Somebody who works at two of the stores is one person who reads it once.
    FROM (SELECT DISTINCT ON (x.user_id) x.user_id, x.role FROM public.user_store_access x
          WHERE x.store_id = ANY(z.ids) AND (x.role = ANY(m.target_roles) OR (x.role = 'operating_partner' AND 'manager' = ANY(m.target_roles)))
          ORDER BY x.user_id, private.v1_role_rank(x.role::text) DESC) a
    JOIN public.profiles f ON f.id = a.user_id AND f.is_active
    LEFT JOIN LATERAL (SELECT min(x.completed_at) AS at FROM public.training_completions x WHERE x.material_id = m.id AND x.material_revision = m.revision AND x.user_id = a.user_id) c ON true
    WHERE NOT EXISTS (SELECT 1 FROM public.user_roles r WHERE r.user_id = a.user_id AND r.role = 'owner')
  ) p
  WHERE m.status = 'published' AND z.ids IS NOT NULL $$;

-- The rest of these functions stays as it is; only the question "which store" changes.
CREATE FUNCTION pg_temp.patch(_f regprocedure, _old text, _new text) RETURNS void LANGUAGE plpgsql AS $p$
DECLARE d text := pg_get_functiondef(_f);
BEGIN
  IF (length(d) - length(replace(d, _old, ''))) <> length(_old) THEN RAISE EXCEPTION '% is not the version this file expects: %', _f, left(_old, 80); END IF;
  EXECUTE replace(d, _old, _new);
END $p$;
SELECT pg_temp.patch('private.v1_guard_history()', $x$OR NOT private.v1_store_active(m.store_id) OR NOT private.has_store_role(m.store_id,m.target_roles) THEN RAISE EXCEPTION 'Training acknowledgment$x$,
  $x$OR NOT private.v1_material_for_me(m.id) THEN RAISE EXCEPTION 'Training acknowledgment$x$);
SELECT pg_temp.patch('private.v1_asset_access(text,text,boolean)', $x$OR (private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.training_materials m WHERE m.id=record_id AND m.store_id=s AND _path=ANY(m.attachment_paths) AND m.status='published' AND private.has_store_role(s,m.target_roles)))$x$,
  $x$OR EXISTS(SELECT 1 FROM public.training_materials m WHERE m.id=record_id AND m.store_id=s AND _path=ANY(m.attachment_paths) AND m.status='published' AND private.v1_material_for_me(m.id,NULL,ARRAY['manager','partner']::public.app_role[]))$x$);
SELECT pg_temp.patch('private.v1_asset_access(text,text,boolean)', $x$OR (private.has_store_access(s) AND EXISTS(SELECT 1 FROM public.training_completions c$x$,
  $x$OR (private.is_active_user() AND EXISTS(SELECT 1 FROM public.training_completions c$x$);
SELECT pg_temp.patch('private.v1_employee_metrics(uuid,date,date)', $x$'training_assigned',(SELECT count(*) FROM public.training_materials m WHERE m.store_id=e.store_id AND m.status='published' AND EXISTS(SELECT 1 FROM public.training_assignments a JOIN public.user_store_access u ON u.store_id=a.store_id AND u.role=a.role AND u.user_id=e.user_id WHERE a.material_id=m.id AND a.is_active))$x$,
  $x$'training_assigned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND e.store_id=ANY(private.v1_material_stores(m.id)) AND EXISTS(SELECT 1 FROM public.user_store_access u WHERE u.store_id=e.store_id AND u.user_id=e.user_id AND u.role=ANY(m.target_roles)))$x$);
SELECT pg_temp.patch('private.v1_employee_metrics(uuid,date,date)', $x$'training_completed',(SELECT count(*) FROM public.training_materials m WHERE m.store_id=e.store_id AND m.status='published' AND EXISTS(SELECT 1 FROM public.training_assignments a JOIN public.user_store_access u ON u.store_id=a.store_id AND u.role=a.role AND u.user_id=e.user_id WHERE a.material_id=m.id AND a.is_active)$x$,
  $x$'training_completed',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND e.store_id=ANY(private.v1_material_stores(m.id)) AND EXISTS(SELECT 1 FROM public.user_store_access u WHERE u.store_id=e.store_id AND u.user_id=e.user_id AND u.role=ANY(m.target_roles))$x$);
SELECT pg_temp.patch('private.v1_quiz_editor(public.training_materials)', $x$private.has_store_role(_m.store_id, ARRAY['manager']::public.app_role[])$x$,
  $x$private.v1_material_manages(_m.id)$x$);
SELECT pg_temp.patch('public.brewsip_training_quiz(uuid,boolean)', $x$OR NOT private.v1_store_active(m.store_id) THEN$x$,
  $x$OR NOT private.is_active_user() THEN$x$);
SELECT pg_temp.patch('public.brewsip_training_quiz(uuid,boolean)', $x$IF NOT private.has_store_role(m.store_id, ARRAY['manager']::public.app_role[]) THEN$x$,
  $x$IF NOT private.has_store_role(m.store_id, ARRAY['manager']::public.app_role[]) AND NOT EXISTS (SELECT 1 FROM unnest(private.v1_material_stores(m.id)) s WHERE m.status = 'published' AND private.has_store_role(s, ARRAY['manager']::public.app_role[])) THEN$x$);
SELECT pg_temp.patch('public.brewsip_training_quiz(uuid,boolean)', $x$AND NOT (m.status = 'published' AND private.has_store_role(m.store_id, m.target_roles)) THEN$x$,
  $x$AND NOT (m.status = 'published' AND private.v1_material_for_me(m.id, NULL, ARRAY['manager','partner']::public.app_role[])) THEN$x$);
SELECT pg_temp.patch('public.brewsip_training_quiz(uuid,boolean)', $x$'can_answer', m.status = 'published' AND private.has_store_role(m.store_id, m.target_roles))$x$,
  $x$'can_answer', m.status = 'published' AND private.v1_material_for_me(m.id))$x$);
SELECT pg_temp.patch('public.brewsip_training_answer(uuid,integer,integer[])', $x$OR NOT private.v1_store_active(m.store_id) OR NOT private.has_store_role(m.store_id, m.target_roles) THEN$x$,
  $x$OR NOT private.v1_material_for_me(m.id) THEN$x$);
SELECT pg_temp.patch('public.brewsip_operational_progress(uuid)', $x$'assigned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND (_store IS NULL OR m.store_id=_store)),$x$,
  $x$'assigned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND private.v1_material_for_me(m.id,_store)),$x$);
SELECT pg_temp.patch('public.brewsip_operational_progress(uuid)', $x$'learned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND (_store IS NULL OR m.store_id=_store) AND$x$,
  $x$'learned',(SELECT count(*) FROM public.training_materials m WHERE m.status='published' AND private.v1_material_for_me(m.id,_store) AND$x$);
SELECT pg_temp.patch('public.brewsip_admin_store_scope(uuid)', $x$(m.store_id=_store OR EXISTS(SELECT 1 FROM public.training_material_stores l WHERE l.material_id=m.id AND l.store_id=_store))$x$,
  $x$(_store=ANY(private.v1_material_stores(m.id)))$x$);
SELECT pg_temp.patch('private.v1_push_handle(private.push_events)', $x$(m.store_id IS NULL OR s.id = m.store_id OR EXISTS (SELECT 1 FROM public.training_material_stores z WHERE z.material_id = m.id AND z.store_id = s.id))$x$,
  $x$(s.id = ANY(private.v1_material_stores(m.id)))$x$);

REVOKE ALL ON FUNCTION private.v1_material_stores(uuid), private.v1_material_for_me(uuid,uuid,public.app_role[]), private.v1_material_manages(uuid), private.v1_material_shared_guard(),
  public.brewsip_training_set_stores(uuid,uuid[]), public.brewsip_training_uses(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.v1_material_for_me(uuid,uuid,public.app_role[]), public.brewsip_training_set_stores(uuid,uuid[]), public.brewsip_training_uses(uuid) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
