-- Back to a reason only when leaving more than 10 minutes early (51). Reasons already written stay.
BEGIN;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_att_punch(text,text,text,boolean)', $a$n IS NULL AND early > 0$a$, $a$n IS NULL AND early > private.v1_ot_auto_max()$a$, 1),
    ('private.v1_att_punch(text,text,text,boolean)', $a$(early = 0 OR outside$a$, $a$(early <= private.v1_ot_auto_max() OR outside$a$, 2),
    ('private.v1_att_punch(text,text,text,boolean)', $a$n IS NOT NULL AND early > 0$a$, $a$n IS NOT NULL AND early > private.v1_ot_auto_max()$a$, 2),
    ('private.v1_att_punch(text,text,text,boolean)', $a$-- 110: leaving before the shift end needs the reason, from 1 minute on.$a$, $a$-- 51: leaving more than 10 minutes before the shift end needs the reason too.$a$, 1),
    ('public.brewsip_attendance_scan(text)', $a$ 'early_after', 0,$a$, '', 1)) v(f, a, b, n) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> r.n * length(r.a) THEN RAISE EXCEPTION '110: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
COMMIT;
