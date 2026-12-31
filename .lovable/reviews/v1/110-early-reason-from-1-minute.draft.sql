-- 110: Ra ca even 1 minute before the shift end needs the staff member's reason (Owner 2026-12-31; it was more than 10 minutes, 51). Needs 51, 55, 73.
-- Only the reason: up to 10 minutes early still costs no points and does not wait for Cho phép / Không cho phép. Extra time outside the shift keeps its 10 minutes.
BEGIN;
DO $do$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.v1_att_punch(text,text,text,boolean)', $a$n IS NULL AND early > private.v1_ot_auto_max()$a$, $a$n IS NULL AND early > 0$a$, 1),
    ('private.v1_att_punch(text,text,text,boolean)', $a$(early <= private.v1_ot_auto_max() OR outside$a$, $a$(early = 0 OR outside$a$, 2),
    ('private.v1_att_punch(text,text,text,boolean)', $a$n IS NOT NULL AND early > private.v1_ot_auto_max()$a$, $a$n IS NOT NULL AND early > 0$a$, 2),
    ('private.v1_att_punch(text,text,text,boolean)', $a$-- 51: leaving more than 10 minutes before the shift end needs the reason too.$a$, $a$-- 110: leaving before the shift end needs the reason, from 1 minute on.$a$, 1),
    ('public.brewsip_attendance_scan(text)', $a$'note_after', private.v1_ot_auto_max(),$a$, $a$'note_after', private.v1_ot_auto_max(), 'early_after', 0,$a$, 1)) v(f, a, b, n) LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    IF length(d) - length(replace(d, r.a, '')) <> r.n * length(r.a) THEN RAISE EXCEPTION '110: % is not the expected version', r.f; END IF;
    EXECUTE replace(d, r.a, r.b);
  END LOOP;
END $do$;
COMMIT;
