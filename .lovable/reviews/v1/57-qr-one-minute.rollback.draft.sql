-- Rollback of 57: codes last 10 minutes again (SQL 48), no tickets. Publish the previous app or keep the new one:
-- the new app falls back to the plain code when there is no ticket function.
BEGIN;
DO $patch$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.brewsip_attendance_scan(text)'::regprocedure), $q$ 'ticket', public.brewsip_attendance_open(_code),$q$, '');
END $patch$;
DROP FUNCTION public.brewsip_attendance_open(text);
CREATE OR REPLACE FUNCTION private.v1_qr_max_age_windows() RETURNS int LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$ SELECT 20 $$;

CREATE OR REPLACE FUNCTION private.v1_qr_check(_code text)
 RETURNS kiosk_devices
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE p text[]; k public.kiosk_devices; w bigint; now_w bigint := private.v1_qr_window(now());
BEGIN
  p := string_to_array(coalesce(_code,''), '.');
  IF cardinality(p) <> 3 OR p[1] !~ '^[0-9a-f-]{36}$' OR p[2] !~ '^\d{1,12}$' OR p[3] !~ '^[0-9a-f]{16}$' THEN
    RAISE EXCEPTION 'Mã QR không đúng. Quét lại mã ở quầy.';
  END IF;
  SELECT * INTO k FROM public.kiosk_devices WHERE id = p[1]::uuid;
  IF NOT FOUND OR k.revoked_at IS NOT NULL THEN RAISE EXCEPTION 'Mã QR này không còn dùng được. Báo Quản lý.'; END IF;
  w := p[2]::bigint;
  IF w > now_w OR w < now_w - private.v1_qr_max_age_windows() THEN RAISE EXCEPTION 'Mã QR đã quá 10 phút. Quét lại mã mới ở quầy.'; END IF;
  IF private.v1_qr_sig(k.code_key, k.id, w) <> p[3] THEN RAISE EXCEPTION 'Mã QR không đúng. Quét lại mã ở quầy.'; END IF;
  RETURN k;
END $function$;
COMMIT;
