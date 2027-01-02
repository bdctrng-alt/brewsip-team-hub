-- 123: button "Đã xin phép, không trừ điểm" (Owner 2027-01-02: "các bạn đã nhắn qua Zalo xin rồi để quản lý ấn hủy trừ điểm luôn").
-- A report the app filed by itself for registering no shift (77) can be cancelled without an explanation of the staff member.
-- Every other check stays: who may cancel, not one's own, only approved ones, not once the bonus sheet of the month is sent.
-- All other violations still need the explanation first (42). No data is changed; the previous app keeps working.
-- Rollback: 123-cancel-asked-before.rollback.draft.sql
BEGIN;
DO $do$ DECLARE o text := pg_get_functiondef('public.brewsip_violation_cancel(uuid,text,timestamptz)'::regprocedure); d text; BEGIN
  IF md5(o) <> '0fd3596a746666f515e040cdba6c578a' THEN RAISE EXCEPTION '123: brewsip_violation_cancel is not the expected version'; END IF;
  d := replace(o, $a$ IF v.employee_explanation IS NULL THEN$a$,
    $a$ IF v.employee_explanation IS NULL AND NOT EXISTS (SELECT 1 FROM private.reg_miss_log l WHERE l.violation_id=v.id) THEN$a$);
  IF d = o THEN RAISE EXCEPTION '123: not patched'; END IF;
  EXECUTE d;
END $do$;
COMMIT;
