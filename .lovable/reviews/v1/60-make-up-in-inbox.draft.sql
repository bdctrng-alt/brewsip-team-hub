-- 60: "Cần xếp lịch bù" also in the approval box on Tổng quan (Owner 2026-12-23: "sao ko hiện thông báo ở trang tổng quát").
-- brewsip_approval_inbox gets one more kind, make_up: approved off-schedule punches of the last 31 days that earned a
-- meal but have no shift (same days as the list on Chấm công), for people who may schedule that store. "note" says who
-- and when. Months already submitted or closed are left out: their schedule cannot be changed.
-- Read-only function; no table and no data is changed. The previous app ignores the new kind.
-- Rollback: 60-make-up-in-inbox.rollback.draft.sql
BEGIN;
DO $do$ DECLARE d text; BEGIN
  d := pg_get_functiondef('public.brewsip_approval_inbox()'::regprocedure);
  IF md5(d) <> '741051c12e053342af8496d36486cda3' THEN RAISE EXCEPTION '60: brewsip_approval_inbox is not the expected version'; END IF;
  d := replace(d, E'  add_row jsonb;\n', E'  add_row jsonb;\n  who text;\n');
  d := replace(d, $a$jsonb_build_object('kind','attendance','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
$a$, $a$jsonb_build_object('kind','attendance','store_id',s.id,'store_name',s.store_name,'count',n); END IF;
      -- 60: đã cộng tiền ăn cho giờ ngoài lịch, chưa có ca trong lịch
      SELECT count(*), string_agg(z.txt, ', ' ORDER BY z.o) FILTER (WHERE z.o <= 3) || CASE WHEN count(*) > 3 THEN '…' ELSE '' END INTO n, who
      FROM (SELECT e.full_name || ' ' || to_char(r.work_date, 'DD/MM') AS txt, row_number() OVER (ORDER BY r.work_date DESC, r.check_in_at DESC) AS o
        FROM public.attendance_records r JOIN public.employees e ON e.id = r.employee_id
        WHERE r.store_id = s.id AND r.work_date BETWEEN (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date - 30
                                                    AND (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date
          AND r.assignment_id IS NULL AND private.v1_att_pay_status(r) = 'approved' AND NOT private.v1_month_locked(s.id, r.work_date)
          AND EXISTS (SELECT 1 FROM private.v1_meal_blocks(s.id, r.work_date, r.work_date, r.employee_id) b
            WHERE b.meals > 0 AND r.check_in_at BETWEEN b.starts AND b.ends)) z;
      IF n > 0 THEN out := out || jsonb_build_object('kind','make_up','store_id',s.id,'store_name',s.store_name,'count',n,'note',who); END IF;
$a$);
  EXECUTE d;
  IF md5(pg_get_functiondef('public.brewsip_approval_inbox()'::regprocedure)) <> '1b1696225e541cf6111f758d7fe7491d' THEN RAISE EXCEPTION '60: result differs from the tested copy'; END IF;
END $do$;
NOTIFY pgrst, 'reload schema';
COMMIT;
