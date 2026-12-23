-- 57: a counter QR code can be opened for 1 minute only (Owner 2026-12-23: 10 minutes, then "2-3 phút vẫn nhiều").
--   The limit is on OPENING the code. The first time the page opens a valid code, the server signs a "ticket"
--   for it, and Vào ca / Ra ca accepts the ticket until 10 minutes after the code was shown. So logging in first
--   (SQL 48) or typing the reason for a late/early Ra ca (SQL 50, 51) still works and keeps the scan time.
--   The app keeps the ticket in the phone's tab, never in the link, so forwarding the link or a photo gives 1 minute.
-- Ticket = the code + "." + signature of the negated window (a code never has a negative window).
-- Works with the previous app too: it sends plain codes, which now last 1 minute.
-- Rollback: 57-qr-one-minute.rollback.draft.sql
BEGIN;
DO $chk$ BEGIN
  IF md5(pg_get_functiondef('private.v1_qr_check(text)'::regprocedure)) <> '162a9742f4be22147bff3b6d680b3630'
    OR md5(pg_get_functiondef('public.brewsip_attendance_scan(text)'::regprocedure)) <> 'f5c0bde562ae628b794a2293a2052cd6' THEN
    RAISE EXCEPTION '57: the QR functions are not the expected version'; END IF;
END $chk$;

-- Codes change every 30 seconds: the one on the screen and the one before it.
CREATE OR REPLACE FUNCTION private.v1_qr_max_age_windows() RETURNS int LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$ SELECT 1 $$;

CREATE OR REPLACE FUNCTION private.v1_qr_check(_code text)
 RETURNS kiosk_devices
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE p text[]; k public.kiosk_devices; w bigint; now_w bigint := private.v1_qr_window(now());
BEGIN
  p := string_to_array(coalesce(_code,''), '.');
  IF cardinality(p) NOT IN (3, 4) OR p[1] !~ '^[0-9a-f-]{36}$' OR p[2] !~ '^\d{1,12}$' OR p[3] !~ '^[0-9a-f]{16}$'
    OR coalesce(p[4], '0000000000000000') !~ '^[0-9a-f]{16}$' THEN
    RAISE EXCEPTION 'Mã QR không đúng. Quét lại mã ở quầy.';
  END IF;
  SELECT * INTO k FROM public.kiosk_devices WHERE id = p[1]::uuid;
  IF NOT FOUND OR k.revoked_at IS NOT NULL THEN RAISE EXCEPTION 'Mã QR này không còn dùng được. Báo Quản lý.'; END IF;
  w := p[2]::bigint;
  IF private.v1_qr_sig(k.code_key, k.id, w) <> p[3]
    OR (cardinality(p) = 4 AND private.v1_qr_sig(k.code_key, k.id, -w) <> p[4]) THEN
    RAISE EXCEPTION 'Mã QR không đúng. Quét lại mã ở quầy.';
  END IF;
  IF cardinality(p) = 4 THEN
    IF w > now_w OR w < now_w - 20 THEN RAISE EXCEPTION 'Đã quá 10 phút từ lúc quét. Quét lại mã mới ở quầy.'; END IF;
  ELSIF w > now_w OR w < now_w - private.v1_qr_max_age_windows() THEN
    RAISE EXCEPTION 'Mã QR đã hết hạn (mỗi mã chỉ dùng được 1 phút). Quét lại mã đang hiện ở quầy.';
  END IF;
  RETURN k;
END $function$;

-- Before login too: a valid code in, its ticket out. Says nothing else, writes nothing.
CREATE FUNCTION public.brewsip_attendance_open(_code text) RETURNS text
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE k public.kiosk_devices := private.v1_qr_check(_code);
BEGIN
  IF cardinality(string_to_array(_code, '.')) = 4 THEN RETURN _code; END IF;
  RETURN _code || '.' || private.v1_qr_sig(k.code_key, k.id, -split_part(_code, '.', 2)::bigint);
END $function$;
REVOKE ALL ON FUNCTION public.brewsip_attendance_open(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.brewsip_attendance_open(text) TO anon, authenticated;

DO $patch$
DECLARE d text := pg_get_functiondef('public.brewsip_attendance_scan(text)'::regprocedure); a text := $q$    'code_at', private.v1_qr_time(_code),$q$;
BEGIN
  IF strpos(d, a) = 0 THEN RAISE EXCEPTION '57: brewsip_attendance_scan is not the expected version'; END IF;
  EXECUTE replace(d, a, a || $q$ 'ticket', public.brewsip_attendance_open(_code),$q$);
END $patch$;
COMMIT;
