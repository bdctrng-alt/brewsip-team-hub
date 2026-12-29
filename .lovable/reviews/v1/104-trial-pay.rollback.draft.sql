-- Rollback of 104: nobody is on trial pay any more. Months whose Bảng lương is already saved keep their numbers; an open month is
-- counted at the normal rate again, so read private.employee_trials before running this. Run it after the app is back to the version before.
BEGIN;
DO $do$ DECLARE d text; BEGIN
  d := pg_get_functiondef('private.v1_pay_days(uuid,uuid,date,date)'::regprocedure);
  d := replace(d, $a$    -- 104: the first buổi of a person on trial are paid at the trial rate.
    CASE WHEN p.rate > 0 AND d.day BETWEEN tr.d0 AND tr.d1
      THEN CASE tr.mode WHEN 'fixed' THEN tr.amount ELSE round(p.rate * tr.amount / 100) END ELSE p.rate END,
$a$, $a$    coalesce(CASE WHEN NOT d.home AND EXISTS (SELECT 1 FROM ls) THEN l.hourly ELSE h.hourly END, 0),
$a$);
  d := replace(d, $a$
  CROSS JOIN LATERAL (SELECT coalesce(CASE WHEN NOT d.home AND EXISTS (SELECT 1 FROM ls) THEN l.hourly ELSE h.hourly END, 0) AS rate) p
  LEFT JOIN tr ON true$a$, '');
  d := replace(d, $a$  tr AS MATERIALIZED (SELECT * FROM private.v1_trial(_employee)),
$a$, '');
  EXECUTE d;
  d := pg_get_functiondef('private.v1_pay_calc(uuid,uuid,date,date)'::regprocedure);
  d := replace(d, $a$      (SELECT format('Thử việc %s buổi đầu: %s', x.sessions, CASE x.mode WHEN 'fixed' THEN private.v1_money(x.amount) || ' đ/giờ' ELSE x.amount || '% lương giờ' END)
       FROM private.v1_trial(_employee) x WHERE x.d0 <= _upto AND x.d1 >= _d0 AND b.hourly > 0),
$a$, '');
  EXECUTE d;
  d := pg_get_functiondef('public.brewsip_compensation(uuid)'::regprocedure);
  d := left(d, position($a$    'can_trial',$a$ IN d) - 1) || substr(d, position($a$    'current', ($a$ IN d));
  EXECUTE d;
  IF md5(pg_get_functiondef('private.v1_pay_days(uuid,uuid,date,date)'::regprocedure)) <> '8c1bfb979faabdf1cdb18d8a878f20b7'
    OR md5(pg_get_functiondef('private.v1_pay_calc(uuid,uuid,date,date)'::regprocedure)) <> '13cc1631f9eb0c93dac6fb1e5c5dc68a'
    OR md5(pg_get_functiondef('public.brewsip_compensation(uuid)'::regprocedure)) <> '2fffae322a2ce655487353f224160ae4' THEN
    RAISE EXCEPTION '104 rollback: a function differs from before 104'; END IF;
END $do$;
DROP FUNCTION public.brewsip_first_pay_with_trial(uuid,numeric,numeric,date,text,integer,text,numeric);
DROP FUNCTION public.brewsip_trial_save(uuid,text,integer,text,numeric,date);
DROP FUNCTION private.v1_trial_write(uuid,integer,text,numeric,date);
DROP FUNCTION private.v1_trial(uuid);
DROP TABLE private.employee_trials;
NOTIFY pgrst, 'reload schema';
COMMIT;
