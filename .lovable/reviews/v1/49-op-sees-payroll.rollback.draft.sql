-- Rollback of 49: OP needs the "Xem lương" tick again (definition as after 23).
CREATE OR REPLACE FUNCTION private.v1_pay_admin(_store uuid)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT private.is_owner() OR (private.v1_store_active(_store) AND (
    private.v1_role_exact(_store, ARRAY['partner']::public.app_role[])
    OR (private.is_active_user() AND EXISTS (SELECT 1 FROM public.user_store_access u
         WHERE u.user_id=auth.uid() AND u.store_id=_store AND u.role IN ('manager','operating_partner') AND u.can_view_compensation))))
$function$;
