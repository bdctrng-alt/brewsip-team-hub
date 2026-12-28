-- 90: ready-made common faults, so that a biên bản takes a moment to file (Owner 2026-12-28: "cho tao một cái vài lỗi mà nhân viên hay gặp
-- để khi nào phạm lỗi thì lập biên bản cho nhanh"). Nine rules per active store in the groups Đồng phục, Chuẩn bị ca, Vệ sinh, Thái độ.
-- * No uniform and no apron are one fault (Owner 2026-12-28: "gọi là một thôi, gộp vào một").
-- * Points are suggestions, changed in Vi phạm → Danh sách lỗi và điểm trừ.
-- * Not here, because they have their own place: late, leaving early, no-show (Chấm công) and wrong or missing items (87, Lỗi với khách).
-- * A store that already has a rule of the same name keeps its own. No function, table or existing row is changed; order with 84–89 does not matter.
-- Rollback: 90-common-faults.rollback.draft.sql
BEGIN;
-- Rules keep who made them: the Owner.
DO $seed$ DECLARE s record; own uuid; BEGIN
  SELECT u.user_id INTO own FROM public.user_roles u JOIN public.profiles p ON p.id=u.user_id AND p.is_active WHERE u.role='owner' ORDER BY p.created_at LIMIT 1;
  IF own IS NULL THEN RETURN; END IF;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',own,'role','authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', own::text, true);
  FOR s IN SELECT st.id, r.* FROM public.stores st CROSS JOIN (VALUES
        (1, 'Đồng phục', 'Không mặc đồng phục hoặc không đeo tạp dề', 3, 'V1', 'Vào ca mà không mặc đồng phục của quán hoặc không đeo tạp dề. Thiếu cả hai vẫn là một lỗi.'),
        (2, 'Chuẩn bị ca', 'Không chuẩn bị dụng cụ, đồ dùng', 3, 'V1', 'Đến giờ bán mà chưa chuẩn bị dụng cụ, đồ dùng của ca mình.'),
        (3, 'Chuẩn bị ca', 'Không chuẩn bị nguyên liệu', 3, 'V1', 'Đến giờ bán mà chưa chuẩn bị nguyên liệu của ca mình.'),
        (4, 'Chuẩn bị ca', 'Không bàn giao cho ca sau', 3, 'V1', 'Hết ca mà không báo ca sau việc còn dở hoặc đồ sắp hết.'),
        (5, 'Vệ sinh', 'Khu vực làm việc không sạch', 3, 'V1', 'Quầy, sàn, bàn ghế bẩn. Đã mất điểm checklist rồi thì chỉ lập biên bản khi nặng hoặc lặp lại.'),
        (6, 'Vệ sinh', 'Không vệ sinh máy móc, dụng cụ pha chế', 5, 'V2', 'Đã mất điểm checklist rồi thì chỉ lập biên bản khi nặng hoặc lặp lại.'),
        (7, 'Vệ sinh', 'Dùng nguyên liệu hết hạn', 10, 'V3', 'Dùng nguyên liệu đã quá hạn hoặc đã hỏng để làm đồ cho khách.'),
        (8, 'Thái độ', 'Dùng điện thoại riêng khi đang có khách', 3, 'V1', 'Dùng điện thoại vào việc riêng khi đang có khách chờ.'),
        (9, 'Thái độ', 'Thái độ không tốt với khách', 10, 'V3', 'Nói trống không, cãi nhau hoặc khó chịu với khách. Khách đã phản ánh thì ghi ở Lỗi với khách, không ghi cả hai.')
      ) AS r(ord, cat, name, pts, sev, des)
      WHERE private.v1_store_active(st.id)
      AND NOT EXISTS (SELECT 1 FROM public.violation_rules v WHERE (v.store_id=st.id OR v.store_id IS NULL) AND lower(btrim(v.violation_name))=lower(r.name))
      ORDER BY st.store_code, r.ord LOOP
    INSERT INTO public.violation_rules(violation_name, description, category, severity, point_deduction, store_id, active)
    VALUES (s.name, s.des, s.cat, s.sev::public.violation_severity, s.pts, s.id, true);
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
END $seed$;
COMMIT;
