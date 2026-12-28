-- Rollback of 89: puts back the v1_bonus_compute text of 85 + 87 and drops the helper.
BEGIN;
DO $do$
DECLARE d text := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure); p text[]; i int;
BEGIN
  p := ARRAY[
    $a$private.v1_no_show_month((p->>'employee_id')::uuid, d0, d1), 'no_show_repeat', private.v1_no_show_repeat_month((p->>'employee_id')::uuid, d0, d1))) FROM$a$,
    $a$private.v1_no_show_month((p->>'employee_id')::uuid, d0, d1))) FROM$a$,
    $a$'coef', p->'coef', 'eligible', (p->>'eligible')::boolean AND NOT (p->>'no_show_repeat')::boolean)) FROM$a$,
    $a$'coef', p->'coef', 'eligible', p->'eligible')) FROM$a$,
    $a$'eligible', coalesce((p->>'attendance_ok')::boolean, false) AND NOT (p->>'no_show_repeat')::boolean)) FROM$a$,
    $a$'eligible', p->'attendance_ok')) FROM$a$,
    $a$      WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(people) p WHERE p->>'employee_id'=per.who::text AND (p->>'no_show_repeat')::boolean) THEN 'Tái phạm tự ý bỏ ca trong tháng'
$a$,
    ''];
  FOR i IN 1..array_length(p, 1) BY 2 LOOP
    IF length(d) - length(replace(d, p[i], '')) <> length(p[i]) THEN RAISE EXCEPTION '89 rollback: patch % not found', (i + 1) / 2; END IF;
    d := replace(d, p[i], p[i + 1]);
  END LOOP;
  EXECUTE d;
END $do$;
DROP FUNCTION private.v1_no_show_repeat_month(uuid, date, date);
COMMIT;
