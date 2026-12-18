-- Rollback of 20 → state after 19. Advance requests are lost (take a backup first). Payroll lines
-- lose the "Đã ứng" column; recompute any unapproved payroll sheet afterwards.
DROP FUNCTION IF EXISTS public.brewsip_advance_settings_save(numeric,int,int);
DROP FUNCTION IF EXISTS public.brewsip_advance_decide(uuid,boolean,text);
DROP FUNCTION IF EXISTS public.brewsip_advance_list(uuid,text);
DROP FUNCTION IF EXISTS public.brewsip_advance_cancel(uuid);
DROP FUNCTION IF EXISTS public.brewsip_advance_request(uuid,numeric,text);
DROP FUNCTION IF EXISTS public.brewsip_advance_mine(uuid);
DROP FUNCTION IF EXISTS private.v1_advance_json(public.salary_advances);
DROP FUNCTION IF EXISTS private.v1_advance_quote(uuid,uuid);
-- Then re-run from 19-monthly-payroll.draft.sql: v1_payroll_compute (DROP first), v1_pay_line_json,
-- brewsip_payroll_month, brewsip_payroll_save, brewsip_payroll_settings (CREATE OR REPLACE), and
-- brewsip_payroll_contract() back to 19.
DROP TABLE IF EXISTS public.salary_advances;
ALTER TABLE public.payroll_lines DROP COLUMN IF EXISTS advance;
ALTER TABLE public.payroll_settings DROP COLUMN IF EXISTS advance_per_month, DROP COLUMN IF EXISTS advance_from_day, DROP COLUMN IF EXISTS advance_percent;
