-- 104: lương thử việc cho những buổi làm đầu tiên (Owner 2026-12-29: "nhân viên thử việc trong 10 buổi. Mức lương sẽ là
-- 18.000 một giờ, hoặc … set theo 80% lương").
-- One row per person on trial: how many sessions, and either a fixed đồng/giờ or a percent of their own hourly pay.
-- 1 buổi = 1 day with paid hours (two back-to-back shifts on one day are one buổi), counted over all stores. The trial rate holds
-- up to and including the day of the last buổi; the next day the normal rate starts by itself.
-- Only the hourly part changes (lương cứng does not), and only where the person has an hourly rate.
-- Bảng lương, "Lương của bạn" and Ứng lương all read private.v1_pay_days, so changing that one function changes all three (v1_pay_calc only adds the note).
-- Nobody is on trial after running this: no pay changes until somebody is put on trial. The app before this keeps working.
-- Rollback: 104-trial-pay.rollback.draft.sql
BEGIN;
DO $do$ DECLARE f record; BEGIN
  FOR f IN SELECT * FROM (VALUES
    ('private.v1_pay_days(uuid,uuid,date,date)','8c1bfb979faabdf1cdb18d8a878f20b7'),
    ('private.v1_pay_calc(uuid,uuid,date,date)','13cc1631f9eb0c93dac6fb1e5c5dc68a'),
    ('public.brewsip_compensation(uuid)','2fffae322a2ce655487353f224160ae4')) v(fn,h) LOOP
    IF md5(pg_get_functiondef(f.fn::regprocedure)) <> f.h THEN RAISE EXCEPTION '104: % is not the expected version', f.fn; END IF;
  END LOOP;
END $do$;

CREATE TABLE private.employee_trials (
  employee_id uuid PRIMARY KEY REFERENCES public.employees(id) ON DELETE CASCADE,
  sessions integer NOT NULL DEFAULT 10 CHECK (sessions BETWEEN 1 AND 60),
  mode text NOT NULL CHECK (mode IN ('fixed','percent')),
  amount numeric(12,0) NOT NULL CHECK (amount > 0 AND (mode = 'fixed' OR amount <= 100)),
  -- NULL = from the first day ever worked.
  from_date date,
  -- Ended early: from this day the normal rate counts again.
  ended_on date,
  updated_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.employee_trials ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.employee_trials FROM PUBLIC, anon, authenticated;
CREATE TRIGGER trg_audit_employee_trials AFTER INSERT OR UPDATE OR DELETE ON private.employee_trials
  FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

-- The trial of one person: first and last day at the trial rate (infinity = the buổi are not used up), and buổi done.
CREATE FUNCTION private.v1_trial(_employee uuid)
RETURNS TABLE(d0 date, d1 date, mode text, amount numeric, sessions integer, done integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE t private.employee_trials; days date[]; f date;
BEGIN
  SELECT * INTO t FROM private.employee_trials x WHERE x.employee_id = _employee;
  IF NOT FOUND THEN RETURN; END IF;
  f := coalesce(t.from_date, '-infinity'::date);
  SELECT coalesce(array_agg(z.work_date ORDER BY z.work_date), '{}') INTO days FROM (
    SELECT DISTINCT r.work_date FROM public.attendance_records r
    WHERE r.employee_id = _employee AND r.work_date >= f AND (t.ended_on IS NULL OR r.work_date < t.ended_on)
      AND r.check_in_at IS NOT NULL AND private.v1_att_minutes(r) > 0
    ORDER BY r.work_date LIMIT t.sessions) z;
  RETURN QUERY SELECT f,
    least(CASE WHEN cardinality(days) >= t.sessions THEN days[t.sessions] ELSE 'infinity'::date END, coalesce(t.ended_on - 1, 'infinity'::date)),
    t.mode, t.amount, t.sessions, cardinality(days);
END $$;
REVOKE ALL ON FUNCTION private.v1_trial(uuid) FROM PUBLIC;

DO $do$ DECLARE d text; o text; BEGIN
  o := pg_get_functiondef('private.v1_pay_days(uuid,uuid,date,date)'::regprocedure);
  d := replace(o, $a$    coalesce(CASE WHEN NOT d.home AND EXISTS (SELECT 1 FROM ls) THEN l.hourly ELSE h.hourly END, 0),
$a$, $a$    -- 104: the first buổi of a person on trial are paid at the trial rate.
    CASE WHEN p.rate > 0 AND d.day BETWEEN tr.d0 AND tr.d1
      THEN CASE tr.mode WHEN 'fixed' THEN tr.amount ELSE round(p.rate * tr.amount / 100) END ELSE p.rate END,
$a$);
  d := replace(d, $a$ ORDER BY ls.from_date DESC LIMIT 1) l ON true
$a$, $a$ ORDER BY ls.from_date DESC LIMIT 1) l ON true
  CROSS JOIN LATERAL (SELECT coalesce(CASE WHEN NOT d.home AND EXISTS (SELECT 1 FROM ls) THEN l.hourly ELSE h.hourly END, 0) AS rate) p
  LEFT JOIN tr ON true
$a$);
  d := replace(d, $a$  d AS (
    SELECT g::date AS day$a$, $a$  tr AS MATERIALIZED (SELECT * FROM private.v1_trial(_employee)),
  d AS (
    SELECT g::date AS day$a$);
  EXECUTE d;

  -- Says so on Bảng lương and on the person's own pay.
  o := pg_get_functiondef('private.v1_pay_calc(uuid,uuid,date,date)'::regprocedure);
  d := replace(o, $a$    nullif(concat_ws('; ',
$a$, $a$    nullif(concat_ws('; ',
      (SELECT format('Thử việc %s buổi đầu: %s', x.sessions, CASE x.mode WHEN 'fixed' THEN private.v1_money(x.amount) || ' đ/giờ' ELSE x.amount || '% lương giờ' END)
       FROM private.v1_trial(_employee) x WHERE x.d0 <= _upto AND x.d1 >= _d0 AND b.hourly > 0),
$a$);
  EXECUTE d;

  o := pg_get_functiondef('public.brewsip_compensation(uuid)'::regprocedure);
  d := replace(o, $a$    'current', ($a$, $a$    'can_trial', private.can_edit_compensation(_employee),
    'trial', (SELECT jsonb_build_object('sessions', t.sessions, 'mode', t.mode, 'amount', t.amount, 'from_date', x.from_date,
        'ended_on', x.ended_on, 'done', t.done, 'last_day', CASE WHEN isfinite(t.d1) THEN t.d1 END,
        'active', t.d1 >= private.v1_now_vn()::date)
      FROM private.v1_trial(_employee) t JOIN private.employee_trials x ON x.employee_id=_employee),
    'current', ($a$);
  EXECUTE d;
END $do$;

-- Checks the values and writes the row. Who may do it is checked by the two functions below.
CREATE FUNCTION private.v1_trial_write(_employee uuid, _sessions integer, _mode text, _amount numeric, _from date) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE h numeric; e public.employees;
BEGIN
  SELECT * INTO e FROM public.employees WHERE id = _employee;
  IF e.status = 'resigned' THEN RAISE EXCEPTION 'Nhân viên đã nghỉ việc'; END IF;
  SELECT c.hourly_rate INTO h FROM public.employee_compensation c WHERE c.employee_id = _employee;
  IF coalesce(h, 0) <= 0 THEN RAISE EXCEPTION 'Cần nhập lương theo giờ chính thức trước, để hết thử việc app tự tính theo mức đó'; END IF;
  IF _sessions IS NULL OR _sessions NOT BETWEEN 1 AND 60 THEN RAISE EXCEPTION 'Số buổi thử việc từ 1 đến 60'; END IF;
  IF _mode IS NULL OR _mode NOT IN ('fixed','percent') OR _amount IS NULL OR _amount <= 0 THEN RAISE EXCEPTION 'Nhập mức lương thử việc'; END IF;
  IF _mode = 'percent' AND _amount > 100 THEN RAISE EXCEPTION 'Phần trăm lương thử việc từ 1 đến 100'; END IF;
  IF _mode = 'fixed' AND _amount > h THEN RAISE EXCEPTION 'Lương thử việc đang cao hơn lương chính thức'; END IF;
  -- A trial from the day they started (or before) covers everything, so no "đổi lương" note appears for the days before it.
  IF _from IS NOT NULL AND _from <= e.start_date THEN _from := NULL; END IF;
  INSERT INTO private.employee_trials(employee_id, sessions, mode, amount, from_date, updated_by)
  VALUES (_employee, _sessions, _mode, round(_amount), _from, auth.uid())
  ON CONFLICT (employee_id) DO UPDATE SET sessions=EXCLUDED.sessions, mode=EXCLUDED.mode, amount=EXCLUDED.amount,
    from_date=EXCLUDED.from_date, ended_on=NULL, updated_by=EXCLUDED.updated_by, updated_at=now();
END $$;
REVOKE ALL ON FUNCTION private.v1_trial_write(uuid,integer,text,numeric,date) FROM PUBLIC;

-- set = put on trial or change it, end = normal pay from today, remove = entered by mistake (also for the days already worked).
CREATE FUNCTION public.brewsip_trial_save(_employee uuid, _action text, _sessions integer, _mode text, _amount numeric, _from date) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(private.is_active_user() AND private.can_edit_compensation(_employee), false) THEN
    RAISE EXCEPTION 'Chỉ Owner, Operating Partner hoặc Partner của cửa hàng được sửa lương thử việc' USING ERRCODE='42501'; END IF;
  IF _action = 'set' THEN
    PERFORM private.v1_trial_write(_employee, _sessions, _mode, _amount, _from);
  ELSIF _action = 'end' THEN
    UPDATE private.employee_trials SET ended_on = private.v1_now_vn()::date, updated_by = auth.uid(), updated_at = now()
      WHERE employee_id = _employee AND ended_on IS NULL;
  ELSIF _action = 'remove' THEN
    DELETE FROM private.employee_trials WHERE employee_id = _employee;
  ELSE RAISE EXCEPTION 'Thao tác không hợp lệ'; END IF;
END $$;

-- First salary and trial in one go: a Quản lý may only enter the first salary (62), so afterwards would be too late for them.
CREATE FUNCTION public.brewsip_first_pay_with_trial(_employee uuid, _base numeric, _hourly numeric, _effective date, _note text,
  _sessions integer, _mode text, _amount numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.employee_compensation WHERE employee_id = _employee) THEN
    RAISE EXCEPTION 'Nhân viên này đã có lương, sửa lương thử việc ở mục riêng'; END IF;
  PERFORM public.brewsip_set_compensation(_employee, _base, _hourly, _effective, _note); -- checks who may
  PERFORM private.v1_trial_write(_employee, _sessions, _mode, _amount, NULL);
END $$;
REVOKE ALL ON FUNCTION public.brewsip_trial_save(uuid,text,integer,text,numeric,date),
  public.brewsip_first_pay_with_trial(uuid,numeric,numeric,date,text,integer,text,numeric) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_trial_save(uuid,text,integer,text,numeric,date),
  public.brewsip_first_pay_with_trial(uuid,numeric,numeric,date,text,integer,text,numeric) TO authenticated;

DO $end$ BEGIN
  IF position('v1_trial' IN (SELECT prosrc FROM pg_proc WHERE oid='private.v1_pay_days(uuid,uuid,date,date)'::regprocedure)) = 0
    OR position('LEFT JOIN tr' IN (SELECT prosrc FROM pg_proc WHERE oid='private.v1_pay_days(uuid,uuid,date,date)'::regprocedure)) = 0
    OR position('tr.mode' IN (SELECT prosrc FROM pg_proc WHERE oid='private.v1_pay_days(uuid,uuid,date,date)'::regprocedure)) = 0
    OR position('v1_trial' IN (SELECT prosrc FROM pg_proc WHERE oid='private.v1_pay_calc(uuid,uuid,date,date)'::regprocedure)) = 0
    OR position('v1_trial' IN (SELECT prosrc FROM pg_proc WHERE oid='public.brewsip_compensation(uuid)'::regprocedure)) = 0 THEN
    RAISE EXCEPTION '104: a function was not changed'; END IF;
END $end$;
NOTIFY pgrst, 'reload schema';
COMMIT;
