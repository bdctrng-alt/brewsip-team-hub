-- Undo 108. What people learned stays in training_completions; questions and tries are kept aside.
BEGIN;
DROP TRIGGER IF EXISTS v1_quiz_gate ON public.training_completions;
DROP FUNCTION IF EXISTS public.brewsip_training_readers(uuid), public.brewsip_training_answer(uuid, integer, integer[]),
  public.brewsip_training_quiz_save(uuid, jsonb), public.brewsip_training_quiz(uuid, boolean), private.v1_quiz_gate(), private.v1_quiz_editor(public.training_materials);
ALTER TABLE private.training_quizzes RENAME TO training_quizzes_108_kept;
ALTER TABLE private.training_quiz_tries RENAME TO training_quiz_tries_108_kept;
COMMIT;
