-- 53: the Owner can save the settings on Bảng lương (meal allowance, overtime, salary advance).
-- Both saves always failed, for two reasons:
--   1. payroll_settings.id was a boolean, and write_audit_log (AFTER UPDATE) stores the row id as uuid.
--   2. the API role refuses an UPDATE without WHERE.
-- No setting changes value. Independent of 52.
BEGIN;

ALTER TABLE public.payroll_settings ALTER COLUMN id DROP DEFAULT;
ALTER TABLE public.payroll_settings DROP CONSTRAINT payroll_settings_id_check;
ALTER TABLE public.payroll_settings ALTER COLUMN id TYPE uuid USING gen_random_uuid();
ALTER TABLE public.payroll_settings ALTER COLUMN id SET DEFAULT gen_random_uuid();
CREATE UNIQUE INDEX payroll_settings_one_row ON public.payroll_settings ((true));  -- still one row, chain-wide

CREATE OR REPLACE FUNCTION public.brewsip_payroll_settings_save(_meal numeric, _min_hours numeric, _ot numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.payroll_settings SET meal_allowance=round(_meal), meal_min_hours=_min_hours, ot_multiplier=_ot,
    updated_by=auth.uid(), updated_at=now()
  WHERE id IS NOT NULL;
END $$;

CREATE OR REPLACE FUNCTION public.brewsip_advance_settings_save(_percent numeric, _from_day int, _per_month int) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.payroll_settings SET advance_percent=_percent, advance_from_day=_from_day, advance_per_month=_per_month,
    updated_by=auth.uid(), updated_at=now()
  WHERE id IS NOT NULL;
END $$;

COMMIT;
