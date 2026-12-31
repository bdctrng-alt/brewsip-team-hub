-- 114: a missing item that the person owned up to and shipped to the customer (Owner 2026-12-31: "Trừ tiền ship vào tiền thưởng của nhân viên đó",
-- then "Ok" to: no points, shift bonus kept, the month's bonus smaller by the shipping cost, at most 20.000đ each time; never from pay, never carried
-- over to another month, only the person who made the mistake).
-- * private.ship_fees: who, day, shipping cost, and the cut (cost, at most private.v1_ship_cap()) as it was when written.
-- * Written and removed by Quản lý and up, not about themselves, not after the month's sheets were sent. Only from 01/01/2027 (private.v1_ship_from()).
-- * v1_bonus_compute: every person gets ship_fees (the lines), ship_cut (what really comes off) and total minus ship_cut. ship_cut is never more than
--   hiệu suất + doanh thu + chuyên cần + thưởng ca of that store and month; the birthday money is not touched.
-- * No violation, no points, nothing in customer_mistakes, so Xét tăng lương does not count it either.
-- Runs after 113. Rollback: 114-ship-fee-cut.rollback.draft.sql
BEGIN;
CREATE TABLE private.ship_fees (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id),
  employee_id uuid NOT NULL REFERENCES public.employees(id),
  work_date date NOT NULL,
  fee integer NOT NULL CHECK (fee BETWEEN 1000 AND 1000000),
  cut integer NOT NULL CHECK (cut BETWEEN 0 AND fee),
  note text NOT NULL DEFAULT '' CHECK (length(note) <= 1000),
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  removed_by uuid,
  removed_at timestamptz
);
CREATE INDEX ship_fees_day ON private.ship_fees(store_id, work_date);
-- Read and written only by the functions below.
ALTER TABLE private.ship_fees ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.ship_fees FROM PUBLIC, anon, authenticated;

CREATE FUNCTION private.v1_ship_cap() RETURNS int LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$ SELECT 20000 $$;
CREATE FUNCTION private.v1_ship_from() RETURNS date LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$ SELECT DATE '2027-01-01' $$;

CREATE FUNCTION public.brewsip_ship_fee_save(_store uuid, _employee uuid, _date date, _fee integer, _note text DEFAULT '')
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE why text := btrim(coalesce(_note,'')); out uuid;
BEGIN
  IF NOT private.v1_kpi_can(_store, ARRAY['manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được ghi tiền ship bù' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_not_self(_employee);
  IF _date IS NULL OR _date > private.v1_now_vn()::date THEN RAISE EXCEPTION 'Ngày chưa đến'; END IF;
  IF _date < private.v1_ship_from() THEN RAISE EXCEPTION 'Giảm thưởng khi ship bù chỉ tính từ ngày %', to_char(private.v1_ship_from(), 'DD/MM/YYYY'); END IF;
  IF _fee IS NULL OR _fee < 1000 OR _fee > 1000000 THEN RAISE EXCEPTION 'Tiền ship phải từ 1.000đ đến 1.000.000đ'; END IF;
  IF length(why) > 1000 THEN RAISE EXCEPTION 'Ghi chú tối đa 1000 ký tự'; END IF;
  IF NOT private.v1_works_at(_employee, _store) THEN RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này'; END IF;
  PERFORM private.v1_require_open(_store, _date);
  -- One at a time per person, so a double tap cannot count twice.
  PERFORM 1 FROM public.employees WHERE id = _employee FOR UPDATE;
  IF EXISTS (SELECT 1 FROM private.ship_fees f WHERE f.employee_id = _employee AND f.store_id = _store AND f.work_date = _date AND f.fee = _fee
      AND f.note = why AND f.removed_at IS NULL AND f.created_at > now() - interval '5 minutes') THEN
    RAISE EXCEPTION 'Lần ship bù này vừa được ghi rồi'; END IF;
  INSERT INTO private.ship_fees(store_id, employee_id, work_date, fee, cut, note, created_by)
  VALUES (_store, _employee, _date, _fee, least(_fee, private.v1_ship_cap()), why, auth.uid()) RETURNING id INTO out;
  RETURN out;
END $$;

CREATE FUNCTION public.brewsip_ship_fee_remove(_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE f private.ship_fees;
BEGIN
  SELECT * INTO f FROM private.ship_fees WHERE id = _id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_kpi_can(f.store_id, ARRAY['manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được xóa' USING ERRCODE='42501'; END IF;
  IF f.removed_at IS NOT NULL THEN RETURN; END IF;
  PERFORM private.v1_not_self(f.employee_id);
  PERFORM private.v1_require_open(f.store_id, f.work_date);
  UPDATE private.ship_fees SET removed_by = auth.uid(), removed_at = now() WHERE id = f.id;
END $$;

-- One month, one store or (null) every store of the caller. Quản lý, Partner and up see everybody; Trưởng ca and Nhân viên only themselves.
CREATE FUNCTION public.brewsip_ship_fees(_month text, _store uuid DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE d0 date;
BEGIN
  IF _month IS NULL OR _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF NOT coalesce(private.is_active_user(), false) THEN RETURN '[]'::jsonb; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD');
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', f.id, 'store_id', f.store_id, 'store_name', s.store_name, 'employee_id', f.employee_id,
      'name', e.full_name, 'date', f.work_date, 'fee', f.fee, 'cut', f.cut, 'note', f.note, 'by_name', private.v1_person_label(f.created_by),
      'mine', coalesce(e.user_id = auth.uid(), false),
      'can_remove', private.v1_kpi_can(f.store_id, ARRAY['manager']::public.app_role[]) AND NOT private.v1_is_self(f.employee_id)
        AND NOT private.v1_month_locked(f.store_id, f.work_date)) ORDER BY f.work_date DESC, f.created_at DESC)
    FROM private.ship_fees f JOIN public.employees e ON e.id = f.employee_id JOIN public.stores s ON s.id = f.store_id
    WHERE f.removed_at IS NULL AND f.work_date >= d0 AND f.work_date < (d0 + interval '1 month')::date AND (_store IS NULL OR f.store_id = _store)
      AND (e.user_id = auth.uid() OR private.v1_kpi_can(f.store_id, ARRAY['partner','manager']::public.app_role[]))), '[]'::jsonb);
END $$;

REVOKE ALL ON FUNCTION private.v1_ship_cap(), private.v1_ship_from(), public.brewsip_ship_fee_save(uuid,uuid,date,integer,text),
  public.brewsip_ship_fee_remove(uuid), public.brewsip_ship_fees(text,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_ship_fee_save(uuid,uuid,date,integer,text), public.brewsip_ship_fee_remove(uuid),
  public.brewsip_ship_fees(text,uuid) TO authenticated;

-- The monthly bonus, by exact text; stops if the function is not the expected version.
DO $do$ DECLARE d text;
  a text := $a$  people := coalesce((SELECT jsonb_agg(p || jsonb_build_object('total',$a$;
  b text := $b$(p->>'shift_bonus')::numeric + (p->>'birthday_bonus')::numeric)) FROM$b$;
BEGIN
  d := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure);
  IF length(d) - length(replace(d, a, '')) <> length(a) OR length(d) - length(replace(d, b, '')) <> length(b) THEN
    RAISE EXCEPTION '114: v1_bonus_compute is not the expected version'; END IF;
  d := replace(d, a, $n$  -- 114: shipping a missing item to the customer: off the bonus, never below 0, the birthday money stays.
  people := coalesce((SELECT jsonb_agg(p || jsonb_build_object('ship_fees', f.lines, 'ship_cut', least(f.cut,
      (p->>'performance_bonus')::numeric + (p->>'revenue_bonus')::numeric + (p->>'attendance_bonus')::numeric + (p->>'shift_bonus')::numeric)))
    FROM jsonb_array_elements(people) p CROSS JOIN LATERAL (SELECT coalesce(sum(x.cut), 0) AS cut,
      coalesce(jsonb_agg(jsonb_build_object('date', x.work_date, 'fee', x.fee, 'cut', x.cut, 'note', x.note) ORDER BY x.work_date, x.created_at), '[]'::jsonb) AS lines
      FROM private.ship_fees x WHERE x.store_id = _store AND x.employee_id = (p->>'employee_id')::uuid AND x.removed_at IS NULL
        AND x.work_date >= d0 AND x.work_date < d1) f), '[]'::jsonb);
$n$ || a);
  d := replace(d, b, $n$(p->>'shift_bonus')::numeric + (p->>'birthday_bonus')::numeric - (p->>'ship_cut')::numeric)) FROM$n$);
  EXECUTE d;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
