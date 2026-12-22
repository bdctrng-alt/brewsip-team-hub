-- Inverse of 53. Keeps the saved values, but the two saves fail again as they did before 53.
BEGIN;

DROP INDEX public.payroll_settings_one_row;
ALTER TABLE public.payroll_settings ALTER COLUMN id DROP DEFAULT;
ALTER TABLE public.payroll_settings ALTER COLUMN id TYPE boolean USING true;
ALTER TABLE public.payroll_settings ALTER COLUMN id SET DEFAULT true;
ALTER TABLE public.payroll_settings ADD CONSTRAINT payroll_settings_id_check CHECK (id);

CREATE OR REPLACE FUNCTION public.brewsip_payroll_settings_save(_meal numeric, _min_hours numeric, _ot numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.payroll_settings SET meal_allowance=round(_meal), meal_min_hours=_min_hours, ot_multiplier=_ot,
    updated_by=auth.uid(), updated_at=now();
END $$;

CREATE OR REPLACE FUNCTION public.brewsip_advance_settings_save(_percent numeric, _from_day int, _per_month int) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.payroll_settings SET advance_percent=_percent, advance_from_day=_from_day, advance_per_month=_per_month,
    updated_by=auth.uid(), updated_at=now();
END $$;

COMMIT;
