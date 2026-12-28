-- Rollback for 90. The nine common faults are switched off, not deleted: reports already filed point to them.
BEGIN;
DO $off$ DECLARE own uuid; BEGIN
  SELECT u.user_id INTO own FROM public.user_roles u JOIN public.profiles p ON p.id=u.user_id AND p.is_active WHERE u.role='owner' ORDER BY p.created_at LIMIT 1;
  IF own IS NULL THEN RETURN; END IF;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',own,'role','authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', own::text, true);
  UPDATE public.violation_rules SET active=false WHERE active AND store_id IS NOT NULL AND violation_name IN (
    'Không mặc đồng phục hoặc không đeo tạp dề', 'Không chuẩn bị dụng cụ, đồ dùng', 'Không chuẩn bị nguyên liệu', 'Không bàn giao cho ca sau',
    'Khu vực làm việc không sạch', 'Không vệ sinh máy móc, dụng cụ pha chế', 'Dùng nguyên liệu hết hạn',
    'Dùng điện thoại riêng khi đang có khách', 'Thái độ không tốt với khách');
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
END $off$;
COMMIT;
