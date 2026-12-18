-- Rollback of 19 → state after 18. Drops payroll tables (saved payroll sheets are lost; take a backup first).
DROP FUNCTION IF EXISTS public.brewsip_payroll_contract();
DROP FUNCTION IF EXISTS public.brewsip_my_payslips();
DROP FUNCTION IF EXISTS public.brewsip_payroll_reopen(uuid,text);
DROP FUNCTION IF EXISTS public.brewsip_payroll_decide(uuid,text,text);
DROP FUNCTION IF EXISTS public.brewsip_payroll_save(uuid,text,jsonb,boolean);
DROP FUNCTION IF EXISTS public.brewsip_payroll_month(uuid,text);
DROP FUNCTION IF EXISTS public.brewsip_payroll_settings_save(numeric,numeric,numeric);
DROP FUNCTION IF EXISTS public.brewsip_payroll_settings();
DROP TABLE IF EXISTS public.payroll_lines;
DROP TABLE IF EXISTS public.payroll_sheets;
DROP TABLE IF EXISTS public.payroll_settings;
DROP FUNCTION IF EXISTS private.v1_pay_line_json(public.payroll_lines);
DROP FUNCTION IF EXISTS private.v1_payroll_compute(uuid,text);
DROP FUNCTION IF EXISTS private.v1_pay_visible(uuid);
DROP FUNCTION IF EXISTS private.v1_pay_approver(uuid);
DROP FUNCTION IF EXISTS private.v1_pay_admin(uuid);
DROP FUNCTION IF EXISTS private.v1_payroll_lock_guard();
