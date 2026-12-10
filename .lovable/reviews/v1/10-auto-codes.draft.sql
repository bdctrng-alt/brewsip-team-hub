-- V1 DRAFT 10 — MÃ TỰ ĐỘNG, KHÔNG SỬA ĐƯỢC. Order: … → 09 → 10. Staging first.
-- Owner feedback (2026-12-10): staff codes and violation rule codes are generated automatically
-- and can never be edited afterwards.
BEGIN;
DO $$ BEGIN
  IF to_regprocedure('private.assign_employee_code()') IS NULL THEN RAISE EXCEPTION 'V1 08 is required before 10'; END IF;
  IF to_regprocedure('private.assign_rule_code()') IS NOT NULL THEN RAISE EXCEPTION '10 already applied'; END IF;
END $$;

CREATE SEQUENCE private.rule_code_seq START 1;
REVOKE ALL ON SEQUENCE private.rule_code_seq FROM PUBLIC, anon, authenticated;

-- Blank rule code on insert -> next free "VP001"-style code.
CREATE FUNCTION private.assign_rule_code() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE candidate text;
BEGIN
  IF NEW.violation_code IS NOT NULL AND btrim(NEW.violation_code) <> '' THEN RETURN NEW; END IF;
  LOOP
    candidate := 'VP' || lpad(nextval('private.rule_code_seq')::text, 3, '0');
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.violation_rules r WHERE r.violation_code = candidate);
  END LOOP;
  NEW.violation_code := candidate;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.assign_rule_code() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER trg_aa_rule_code BEFORE INSERT ON public.violation_rules
  FOR EACH ROW EXECUTE FUNCTION private.assign_rule_code();

-- Codes are identifiers: once created they never change.
CREATE FUNCTION private.lock_employee_code() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF NEW.employee_code IS DISTINCT FROM OLD.employee_code THEN RAISE EXCEPTION 'Mã nhân viên không được sửa'; END IF;
  RETURN NEW;
END $$;
CREATE FUNCTION private.lock_rule_code() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF NEW.violation_code IS DISTINCT FROM OLD.violation_code THEN RAISE EXCEPTION 'Mã quy tắc không được sửa'; END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.lock_employee_code() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.lock_rule_code() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER trg_lock_employee_code BEFORE UPDATE ON public.employees
  FOR EACH ROW EXECUTE FUNCTION private.lock_employee_code();
CREATE TRIGGER trg_lock_rule_code BEFORE UPDATE ON public.violation_rules
  FOR EACH ROW EXECUTE FUNCTION private.lock_rule_code();

DO $$ BEGIN
  IF (SELECT count(*) FROM pg_trigger WHERE tgname IN ('trg_aa_rule_code','trg_lock_employee_code','trg_lock_rule_code')) <> 3 THEN
    RAISE EXCEPTION '10 self-check failed';
  END IF;
END $$;
COMMIT;
