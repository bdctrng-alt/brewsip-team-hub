-- 108: câu hỏi kiểm tra cho tài liệu đào tạo + ai đã đọc hiểu (Owner 2026-12-31).
-- A material with questions counts as learned only after every answer is right; tries are kept.
-- The right answers never reach the browser of the person answering.
BEGIN;
CREATE TABLE private.training_quizzes (
  material_id uuid PRIMARY KEY REFERENCES public.training_materials(id),
  -- [{"q": text, "options": [text, …], "right": index from 0, "hint": which part to read again}]
  questions jsonb NOT NULL,
  updated_by uuid NOT NULL REFERENCES public.profiles(id),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE private.training_quiz_tries (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  material_id uuid NOT NULL REFERENCES public.training_materials(id),
  revision integer NOT NULL,
  user_id uuid NOT NULL REFERENCES public.profiles(id),
  passed boolean NOT NULL,
  wrong integer[] NOT NULL DEFAULT '{}',
  at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX training_quiz_tries_idx ON private.training_quiz_tries(material_id, revision, user_id);
REVOKE ALL ON private.training_quizzes, private.training_quiz_tries FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE private.training_quizzes ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.training_quiz_tries ENABLE ROW LEVEL SECURITY;

/* Who writes the questions: whoever may change the material; once it is in use, whoever may approve it. */
CREATE FUNCTION private.v1_quiz_editor(_m public.training_materials) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.v1_store_active(_m.store_id) AND private.has_store_role(_m.store_id, ARRAY['manager']::public.app_role[])
     AND (_m.status <> 'published' OR private.v1_can_approve(_m.store_id)) $$;

/* Questions to answer (no right answers), or everything for the editor. */
CREATE FUNCTION public.brewsip_training_quiz(_material uuid, _edit boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE m public.training_materials%ROWTYPE; qs jsonb;
BEGIN
  SELECT * INTO m FROM public.training_materials WHERE id = _material;
  IF auth.uid() IS NULL OR NOT FOUND OR NOT private.v1_store_active(m.store_id) THEN RAISE EXCEPTION 'Không xem được tài liệu này' USING ERRCODE='42501'; END IF;
  SELECT z.questions INTO qs FROM private.training_quizzes z WHERE z.material_id = _material;
  IF _edit THEN
    IF NOT private.has_store_role(m.store_id, ARRAY['manager']::public.app_role[]) THEN RAISE EXCEPTION 'Không có quyền sửa câu hỏi' USING ERRCODE='42501'; END IF;
    RETURN jsonb_build_object('questions', coalesce(qs, '[]'::jsonb), 'can_edit', private.v1_quiz_editor(m));
  END IF;
  IF NOT private.has_store_role(m.store_id, ARRAY['manager','partner']::public.app_role[])
     AND NOT (m.status = 'published' AND private.has_store_role(m.store_id, m.target_roles)) THEN
    RAISE EXCEPTION 'Không xem được tài liệu này' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object(
    'questions', coalesce((SELECT jsonb_agg(x - 'right' - 'hint' ORDER BY o) FROM jsonb_array_elements(qs) WITH ORDINALITY i(x, o)), '[]'::jsonb),
    'can_answer', m.status = 'published' AND private.has_store_role(m.store_id, m.target_roles));
END $$;

CREATE FUNCTION public.brewsip_training_quiz_save(_material uuid, _questions jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m public.training_materials%ROWTYPE; clean jsonb;
BEGIN
  SELECT * INTO m FROM public.training_materials WHERE id = _material FOR UPDATE;
  IF auth.uid() IS NULL OR NOT FOUND OR NOT private.v1_quiz_editor(m) THEN
    RAISE EXCEPTION 'Tài liệu đang áp dụng: chỉ người duyệt tài liệu được sửa câu hỏi' USING ERRCODE='42501'; END IF;
  IF _questions IS NULL OR jsonb_typeof(_questions) <> 'array' OR jsonb_array_length(_questions) > 30 THEN RAISE EXCEPTION 'Tối đa 30 câu hỏi'; END IF;
  IF jsonb_array_length(_questions) = 0 THEN DELETE FROM private.training_quizzes WHERE material_id = _material; RETURN; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(_questions) x
      WHERE coalesce(btrim(x->>'q'), '') = '' OR length(x->>'q') > 500 OR length(coalesce(x->>'hint', '')) > 300
         OR jsonb_typeof(x->'options') IS DISTINCT FROM 'array' OR jsonb_typeof(x->'right') IS DISTINCT FROM 'number') THEN
    RAISE EXCEPTION 'Mỗi câu hỏi cần có nội dung, các câu trả lời và một câu đúng'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(_questions) x
      WHERE jsonb_array_length(x->'options') NOT BETWEEN 2 AND 5
         OR (x->>'right')::numeric NOT IN (SELECT generate_series(0, jsonb_array_length(x->'options') - 1))
         OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(x->'options') o WHERE coalesce(btrim(o), '') = '' OR length(o) > 300)) THEN
    RAISE EXCEPTION 'Mỗi câu hỏi cần 2 đến 5 câu trả lời, không để trống, và chọn một câu đúng'; END IF;
  SELECT jsonb_agg(jsonb_build_object('q', btrim(x->>'q'), 'options', x->'options', 'right', (x->>'right')::int, 'hint', btrim(coalesce(x->>'hint', ''))) ORDER BY o)
    INTO clean FROM jsonb_array_elements(_questions) WITH ORDINALITY i(x, o);
  INSERT INTO private.training_quizzes(material_id, questions, updated_by) VALUES (_material, clean, auth.uid())
    ON CONFLICT (material_id) DO UPDATE SET questions = EXCLUDED.questions, updated_by = EXCLUDED.updated_by, updated_at = now();
END $$;

/* Marks the answers. All right = the material is learned; else which questions to look at again, never the right answer. */
CREATE FUNCTION public.brewsip_training_answer(_material uuid, _revision integer, _answers integer[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE m public.training_materials%ROWTYPE; qs jsonb; bad jsonb; ids integer[];
BEGIN
  SELECT * INTO m FROM public.training_materials WHERE id = _material FOR SHARE;
  IF auth.uid() IS NULL OR NOT FOUND OR m.status <> 'published' OR NOT private.v1_store_active(m.store_id) OR NOT private.has_store_role(m.store_id, m.target_roles) THEN
    RAISE EXCEPTION 'Tài liệu này không còn dành cho bạn' USING ERRCODE='42501'; END IF;
  IF m.revision IS DISTINCT FROM _revision THEN RAISE EXCEPTION 'Tài liệu vừa được sửa. Tải lại trang rồi đọc lại giúp.'; END IF;
  SELECT z.questions INTO qs FROM private.training_quizzes z WHERE z.material_id = _material FOR SHARE;
  IF qs IS NULL THEN RAISE EXCEPTION 'Tài liệu này không có câu hỏi'; END IF;
  IF coalesce(cardinality(_answers), 0) <> jsonb_array_length(qs) OR array_position(_answers, NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'Trả lời hết các câu hỏi rồi mới gửi'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('i', o - 1, 'hint', x->>'hint') ORDER BY o), '[]'::jsonb), coalesce(array_agg((o - 1)::int ORDER BY o), '{}')
    INTO bad, ids FROM jsonb_array_elements(qs) WITH ORDINALITY i(x, o) WHERE (x->>'right')::int <> _answers[o::int];
  INSERT INTO private.training_quiz_tries(material_id, revision, user_id, passed, wrong) VALUES (_material, _revision, auth.uid(), ids = '{}', ids);
  IF ids = '{}' AND NOT EXISTS (SELECT 1 FROM public.training_completions c WHERE c.material_id = _material AND c.material_revision = _revision AND c.user_id = auth.uid()) THEN
    INSERT INTO public.training_completions(material_id, store_id, user_id, material_revision, material_snapshot) VALUES (_material, m.store_id, auth.uid(), _revision, '{}'::jsonb);
  END IF;
  RETURN jsonb_build_object('passed', ids = '{}', 'wrong', bad);
END $$;

/* "Tôi đã học xong" without answering is refused, also when it is sent around the screen. */
CREATE FUNCTION private.v1_quiz_gate() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM private.training_quizzes z WHERE z.material_id = NEW.material_id)
     AND NOT EXISTS (SELECT 1 FROM private.training_quiz_tries t WHERE t.material_id = NEW.material_id AND t.revision = NEW.material_revision AND t.user_id = NEW.user_id AND t.passed) THEN
    RAISE EXCEPTION 'Trả lời đúng hết các câu hỏi ở cuối bài thì mới tính là đã học xong'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER v1_quiz_gate BEFORE INSERT ON public.training_completions FOR EACH ROW EXECUTE FUNCTION private.v1_quiz_gate();

/* Who has to learn each material in use, who has and when. Quản lý and above, own stores. */
CREATE FUNCTION public.brewsip_training_readers(_store uuid DEFAULT NULL) RETURNS jsonb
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

REVOKE ALL ON FUNCTION private.v1_quiz_editor(public.training_materials), private.v1_quiz_gate(),
  public.brewsip_training_quiz(uuid, boolean), public.brewsip_training_quiz_save(uuid, jsonb),
  public.brewsip_training_answer(uuid, integer, integer[]), public.brewsip_training_readers(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_training_quiz(uuid, boolean), public.brewsip_training_quiz_save(uuid, jsonb),
  public.brewsip_training_answer(uuid, integer, integer[]), public.brewsip_training_readers(uuid) TO authenticated;
COMMIT;
