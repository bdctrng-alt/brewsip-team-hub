-- Rollback of 21: back to the 17/18 kiosk functions (no device lock).
BEGIN;
DROP FUNCTION public.brewsip_kiosk_unbind(uuid);
DROP FUNCTION public.brewsip_kiosk_code(text,text);
CREATE FUNCTION public.brewsip_kiosk_code(_token text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE k public.kiosk_devices; w bigint := private.v1_qr_window(now()); sname text;
BEGIN
  IF _token IS NULL OR length(_token) NOT BETWEEN 20 AND 100 THEN RAISE EXCEPTION 'Link máy quầy không đúng'; END IF;
  SELECT * INTO k FROM public.kiosk_devices WHERE token_hash = encode(extensions.digest(_token, 'sha256'), 'hex');
  IF NOT FOUND OR k.revoked_at IS NOT NULL THEN RAISE EXCEPTION 'Link máy quầy đã bị thu hồi hoặc không đúng'; END IF;
  SELECT store_name INTO sname FROM public.stores WHERE id=k.store_id AND is_active;
  IF sname IS NULL THEN RAISE EXCEPTION 'Cửa hàng đã ngừng hoạt động'; END IF;
  IF k.last_seen_at IS NULL OR k.last_seen_at < now() - interval '5 minutes' THEN
    UPDATE public.kiosk_devices SET last_seen_at=now() WHERE id=k.id;
  END IF;
  RETURN jsonb_build_object('store_name', sname, 'device_name', k.name,
    'code', k.id::text || '.' || w::text || '.' || private.v1_qr_sig(k.code_key, k.id, w),
    'seconds_left', 30 - (floor(extract(epoch FROM now()))::bigint % 30));
END $$;
REVOKE ALL ON FUNCTION public.brewsip_kiosk_code(text) FROM PUBLIC, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_kiosk_code(text) TO anon, authenticated;
CREATE OR REPLACE FUNCTION public.brewsip_kiosk_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',k.id,'store_id',k.store_id,'store_name',s.store_name,'name',k.name,
    'created_at',k.created_at,'revoked_at',k.revoked_at,'last_seen_at',k.last_seen_at) ORDER BY k.revoked_at NULLS FIRST, s.store_name, k.created_at)
    FROM public.kiosk_devices k JOIN public.stores s ON s.id=k.store_id), '[]'::jsonb);
END $$;
ALTER TABLE public.kiosk_devices DROP COLUMN bound_at, DROP COLUMN bound_hash;
CREATE OR REPLACE FUNCTION public.brewsip_schedule_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 18 $$;
COMMIT;
