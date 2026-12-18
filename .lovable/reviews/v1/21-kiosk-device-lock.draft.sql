-- 21 — Khóa link máy quầy vào máy đầu tiên mở nó (Owner 2026-12-18). Runs after 20.
-- Each counter screen keeps a random device key in its browser. The first device that opens a
-- kiosk link binds the link to that key (only its sha256 is stored); any other device opening
-- the same link gets an error and no QR code. The Owner can "Mở khóa máy" (clear the binding)
-- when the counter device is replaced or its browser data was cleared; the next device that
-- opens the link binds it again. Revoke + new link still works as before.
-- The old one-argument brewsip_kiosk_code(text) is dropped so no caller can skip the check.
-- No change to RLS policies, roles or salary tables.
BEGIN;
DO $$ BEGIN
  IF to_regprocedure('public.brewsip_kiosk_code(text)') IS NULL THEN RAISE EXCEPTION 'V1 17 is required before 21'; END IF;
  IF public.brewsip_schedule_contract() <> 18 THEN RAISE EXCEPTION 'Expected schedule contract 18 before 21'; END IF;
END $$;

ALTER TABLE public.kiosk_devices
  ADD COLUMN bound_hash text CHECK (bound_hash IS NULL OR bound_hash ~ '^[0-9a-f]{64}$'),
  ADD COLUMN bound_at timestamptz;

DROP FUNCTION public.brewsip_kiosk_code(text);
-- The counter screen (no login): link secret + this device's key → store name + current QR code.
CREATE FUNCTION public.brewsip_kiosk_code(_token text, _device text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE k public.kiosk_devices; w bigint := private.v1_qr_window(now()); sname text; dh text;
BEGIN
  IF _token IS NULL OR length(_token) NOT BETWEEN 20 AND 100 THEN RAISE EXCEPTION 'Link máy quầy không đúng'; END IF;
  IF _device IS NULL OR _device !~ '^[A-Za-z0-9_-]{32,100}$' THEN RAISE EXCEPTION 'Trình duyệt này không lưu được khóa máy. Tắt chế độ ẩn danh rồi mở lại link.'; END IF;
  SELECT * INTO k FROM public.kiosk_devices WHERE token_hash = encode(extensions.digest(_token, 'sha256'), 'hex') FOR UPDATE;
  IF NOT FOUND OR k.revoked_at IS NOT NULL THEN RAISE EXCEPTION 'Link máy quầy đã bị thu hồi hoặc không đúng'; END IF;
  SELECT store_name INTO sname FROM public.stores WHERE id=k.store_id AND is_active;
  IF sname IS NULL THEN RAISE EXCEPTION 'Cửa hàng đã ngừng hoạt động'; END IF;
  dh := encode(extensions.digest(_device, 'sha256'), 'hex');
  IF k.bound_hash IS NULL THEN
    UPDATE public.kiosk_devices SET bound_hash=dh, bound_at=now(), last_seen_at=now() WHERE id=k.id;
  ELSIF k.bound_hash <> dh THEN
    RAISE EXCEPTION 'Link này đã gắn với một máy quầy khác nên không hiện mã ở máy này. Nếu đã đổi máy quầy, Owner vào Cài đặt → Máy chấm công → bấm "Mở khóa máy" rồi mở lại link trên máy mới.';
  ELSIF k.last_seen_at IS NULL OR k.last_seen_at < now() - interval '5 minutes' THEN
    UPDATE public.kiosk_devices SET last_seen_at=now() WHERE id=k.id;
  END IF;
  RETURN jsonb_build_object('store_name', sname, 'device_name', k.name,
    'code', k.id::text || '.' || w::text || '.' || private.v1_qr_sig(k.code_key, k.id, w),
    'seconds_left', 30 - (floor(extract(epoch FROM now()))::bigint % 30));
END $$;

-- Owner: clear the binding so the next device that opens the link becomes the counter device.
CREATE FUNCTION public.brewsip_kiosk_unbind(_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.kiosk_devices SET bound_hash=NULL, bound_at=NULL WHERE id=_id AND revoked_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy máy quầy đang dùng'; END IF;
END $$;

CREATE OR REPLACE FUNCTION public.brewsip_kiosk_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',k.id,'store_id',k.store_id,'store_name',s.store_name,'name',k.name,
    'created_at',k.created_at,'revoked_at',k.revoked_at,'last_seen_at',k.last_seen_at,'bound_at',k.bound_at)
    ORDER BY k.revoked_at NULLS FIRST, s.store_name, k.created_at)
    FROM public.kiosk_devices k JOIN public.stores s ON s.id=k.store_id), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.brewsip_schedule_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 19 $$;

REVOKE ALL ON FUNCTION public.brewsip_kiosk_code(text,text) FROM PUBLIC, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_kiosk_code(text,text) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.brewsip_kiosk_unbind(uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_kiosk_unbind(uuid) TO authenticated;
COMMIT;
