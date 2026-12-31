-- 106: lương ngày lễ (Owner 2026-12-31: "x3 vào ngày mùng 1 tháng 1", "tích mấy tao tự chọn và ngày nào tao tự chọn", "x 1,5 hoặc gì đó").
-- One row per store and day with the multiplier. On that day the hourly pay (normal hours and approved overtime) counts that many times;
-- lương cứng, phụ cấp ăn and thưởng do not change. Kept per store.
-- The extra is added on top inside private.v1_pay_calc, which Bảng lương, "Lương của bạn", Ứng lương and So sánh các cửa hàng all read,
-- so the shown đồng/giờ stays the normal one and the note says which day was multiplied.
-- Hours saved by hand (Nhập giờ làm) have no days: the holiday hours still come from the QR check-ins, never more than the saved hours.
-- No holiday exists after running this: no pay changes until the Owner adds one. The app before this keeps working.
-- Rollback: 106-holiday-pay.rollback.draft.sql
BEGIN;
DO $do$ BEGIN
  IF md5(pg_get_functiondef('private.v1_pay_calc(uuid,uuid,date,date)'::regprocedure)) <> 'ed6118c0fd3b40c790a4bf1012315a65' THEN
    RAISE EXCEPTION '106: private.v1_pay_calc is not the expected version'; END IF;
END $do$;

CREATE TABLE private.store_holidays (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id),
  day date NOT NULL,
  multiplier numeric(4,2) NOT NULL CHECK (multiplier > 1 AND multiplier <= 10),
  updated_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, day)
);
ALTER TABLE private.store_holidays ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.store_holidays FROM PUBLIC, anon, authenticated;
CREATE TRIGGER trg_audit_store_holidays AFTER INSERT OR UPDATE OR DELETE ON private.store_holidays
  FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

DO $do$ DECLARE d text; BEGIN
  d := pg_get_functiondef('private.v1_pay_calc(uuid,uuid,date,date)'::regprocedure);
  d := replace(d, $a$coalesce(sum(z.ot * z.hourly), 0) AS ot_pay
    FROM (SELECT private.v1_att_minutes(r) AS mins, private.v1_att_ot(r) AS ot, d.hourly
          FROM public.attendance_records r JOIN d ON d.day = r.work_date
$a$, $a$coalesce(sum(z.ot * z.hourly), 0) AS ot_pay,
      -- 106: what a holiday adds on top of the normal pay, and the minutes it is for.
      coalesce(sum(z.mins * z.hourly * (z.mul - 1)), 0) AS hol_pay, coalesce(sum(z.mins) FILTER (WHERE z.mul > 1), 0) AS hol_mins,
      coalesce(sum(z.ot * z.hourly * (z.mul - 1)), 0) AS hol_ot_pay, coalesce(sum(z.ot) FILTER (WHERE z.mul > 1), 0) AS hol_ot
    FROM (SELECT private.v1_att_minutes(r) AS mins, private.v1_att_ot(r) AS ot, d.hourly, coalesce(hd.multiplier, 1) AS mul
          FROM public.attendance_records r JOIN d ON d.day = r.work_date
          LEFT JOIN private.store_holidays hd ON hd.store_id = _store AND hd.day = r.work_date
$a$);
  d := replace(d, $a$round(v.hours * v.avg_rate), v.ot_hours * v.avg_ot,
$a$, $a$
    round(v.hours * v.avg_rate) + CASE WHEN q.hol_mins > 0 THEN round(q.hol_pay / 60.0 * least(1, v.hours * 60 / q.hol_mins)) ELSE 0 END,
    v.ot_hours * v.avg_ot + CASE WHEN q.hol_ot > 0 THEN q.hol_ot_pay / 60.0 * least(1, v.ot_hours * 60 / q.hol_ot) ELSE 0 END,
$a$);
  d := replace(d, $a$    nullif(concat_ws('; ',
$a$, $a$    nullif(concat_ws('; ',
      (SELECT string_agg(format('Ngày lễ %s: %s giờ, lương giờ nhân %s', to_char(n.day, 'DD/MM'),
          replace(trim_scale(round(n.mins / 60.0, 2))::text, '.', ','), replace(trim_scale(n.mul)::text, '.', ',')), '; ' ORDER BY n.day)
       FROM (SELECT hd.day, hd.multiplier AS mul, sum(private.v1_att_minutes(r) + private.v1_att_ot(r)) AS mins
             FROM private.store_holidays hd JOIN d ON d.day = hd.day AND d.hourly > 0
             JOIN public.attendance_records r ON r.employee_id = _employee AND r.store_id = _store AND r.work_date = hd.day AND r.check_in_at IS NOT NULL
             WHERE hd.store_id = _store AND hd.day BETWEEN _d0 AND _upto GROUP BY hd.day, hd.multiplier) n WHERE n.mins > 0),
$a$);
  EXECUTE d;
END $do$;

-- A month whose Bảng lương is sent or closed keeps its numbers.
CREATE FUNCTION private.v1_holiday_open(_store uuid, _day date) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.payroll_sheets p WHERE p.store_id = _store AND p.month = to_char(_day, 'YYYY-MM') AND p.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng lương tháng % của % đã gửi duyệt hoặc đã chốt. Mở lại bảng đó trước khi sửa ngày lễ.', to_char(_day, 'MM/YYYY'),
      (SELECT s.store_name FROM public.stores s WHERE s.id = _store);
  END IF;
END $$;

-- The Owner's list, newest day first; NULL for everybody else.
CREATE FUNCTION public.brewsip_holidays() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'store_id', h.store_id, 'store_name', s.store_name, 'day', h.day, 'multiplier', h.multiplier)
    ORDER BY h.day DESC, s.store_name), '[]'::jsonb)
  FROM private.store_holidays h JOIN public.stores s ON s.id = h.store_id
  HAVING private.is_active_user() AND private.is_owner()
$$;

-- Same store and day again = change the multiplier.
CREATE FUNCTION public.brewsip_holiday_save(_stores uuid[], _day date, _multiplier numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE s uuid;
BEGIN
  PERFORM private.v1_require_owner();
  IF _day IS NULL THEN RAISE EXCEPTION 'Chọn ngày lễ'; END IF;
  IF coalesce(cardinality(_stores), 0) = 0 THEN RAISE EXCEPTION 'Chọn ít nhất một cửa hàng'; END IF;
  IF _multiplier IS NULL OR round(_multiplier, 2) <= 1 OR _multiplier > 10 THEN RAISE EXCEPTION 'Mức nhân phải lớn hơn 1 và không quá 10'; END IF;
  FOREACH s IN ARRAY _stores LOOP
    IF NOT coalesce(private.v1_store_active(s), false) THEN RAISE EXCEPTION 'Cửa hàng không còn hoạt động'; END IF;
    PERFORM private.v1_holiday_open(s, _day);
    INSERT INTO private.store_holidays(store_id, day, multiplier, updated_by) VALUES (s, _day, round(_multiplier, 2), auth.uid())
    ON CONFLICT (store_id, day) DO UPDATE SET multiplier = EXCLUDED.multiplier, updated_by = EXCLUDED.updated_by, updated_at = now();
  END LOOP;
END $$;

CREATE FUNCTION public.brewsip_holiday_remove(_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE h private.store_holidays;
BEGIN
  PERFORM private.v1_require_owner();
  SELECT * INTO h FROM private.store_holidays WHERE id = _id;
  IF NOT FOUND THEN RETURN; END IF;
  PERFORM private.v1_holiday_open(h.store_id, h.day);
  DELETE FROM private.store_holidays WHERE id = _id;
END $$;
REVOKE ALL ON FUNCTION private.v1_holiday_open(uuid,date) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.brewsip_holidays(), public.brewsip_holiday_save(uuid[],date,numeric), public.brewsip_holiday_remove(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_holidays(), public.brewsip_holiday_save(uuid[],date,numeric), public.brewsip_holiday_remove(uuid) TO authenticated;

DO $end$ DECLARE p text := (SELECT prosrc FROM pg_proc WHERE oid='private.v1_pay_calc(uuid,uuid,date,date)'::regprocedure); BEGIN
  IF position('AS hol_ot' IN p) = 0 OR position('q.hol_ot_pay / 60.0' IN p) = 0 OR position('Ngày lễ %s' IN p) = 0 THEN
    RAISE EXCEPTION '106: v1_pay_calc was not changed'; END IF;
END $end$;
NOTIFY pgrst, 'reload schema';
COMMIT;
