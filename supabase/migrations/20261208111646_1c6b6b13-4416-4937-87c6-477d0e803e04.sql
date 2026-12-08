DROP POLICY vrules_select ON public.violation_rules;
CREATE POLICY vrules_select ON public.violation_rules FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid()));