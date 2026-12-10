-- V1 DRAFT 08 — HỒ SƠ NHÂN VIÊN. Order: … → 07 → 08. Staging first.
-- Owner feedback (2026-12-10): staff code is generated automatically, and the profile records the
-- date of birth. Phone is required by the app form (not by the database, so older rows stay valid).
BEGIN;
DO $$ BEGIN
  IF to_regclass('public.raise_proposals') IS NULL THEN RAISE EXCEPTION 'V1 07 is required before 08'; END IF;
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='employees' AND column_name='date_of_birth') THEN
    RAISE EXCEPTION '08 already applied';
  END IF;
END $$;

ALTER TABLE public.employees ADD COLUMN date_of_birth date
  CHECK (date_of_birth IS NULL OR date_of_birth BETWEEN DATE '1940-01-01' AND DATE '2015-12-31');

CREATE SEQUENCE private.employee_code_seq START 1;
REVOKE ALL ON SEQUENCE private.employee_code_seq FROM PUBLIC, anon, authenticated;

-- Blank code on insert -> next free "NV0001"-style code. A code typed by hand is kept as is.
CREATE FUNCTION private.assign_employee_code() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE candidate text;
BEGIN
  IF NEW.employee_code IS NOT NULL AND btrim(NEW.employee_code) <> '' THEN RETURN NEW; END IF;
  LOOP
    candidate := 'NV' || lpad(nextval('private.employee_code_seq')::text, 4, '0');
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.employee_code = candidate);
  END LOOP;
  NEW.employee_code := candidate;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.assign_employee_code() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER trg_aa_employee_code BEFORE INSERT ON public.employees
  FOR EACH ROW EXECUTE FUNCTION private.assign_employee_code();

DO $$ BEGIN
  IF (SELECT count(*) FROM pg_trigger WHERE tgname='trg_aa_employee_code') <> 1 THEN RAISE EXCEPTION '08 self-check failed'; END IF;
END $$;
COMMIT;
