-- Lương thử việc (SQL 104). Runs in one transaction that is rolled back: the other tests see nothing of it.
\pset tuples_only on
\pset format unaligned
begin;
create temp view p6 as select * from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(106);
grant select on p6 to public;
-- Whatever ran before: person 6 has 25.000/giờ again and three days of 8 hours (9, 12 and 17 November).
set session_replication_role=replica;
delete from payroll_lines; delete from payroll_sheets; delete from monthly_timesheets; delete from private.employee_trials;
delete from employee_compensation_history where employee_id=u(106); update employee_compensation set hourly_rate=25000, base_salary=null where employee_id=u(106);
delete from employee_compensation_history where employee_id=u(111); delete from employee_compensation where employee_id in (u(111),u(112));
update employees set store_id=u(901), status='active' where id in (u(111),u(112));
set session_replication_role=origin;
select act(1);
select t('no trial: 24h x 25.000', base_pay=600000 and pay_note is null) from p6;
select brewsip_trial_save(u(106),'set',2,'fixed',18000,null);
select t('2 buổi at 18.000, then 25.000: '||base_pay||' '||pay_note, base_pay=16*18000+8*25000 and pay_note='Thử việc 2 buổi đầu: 18.000 đ/giờ; Lương giờ từ 13/11: 18.000 → 25.000 đ') from p6;
select t('profile shows it', c->'trial'->>'done'='2' and c->'trial'->>'last_day'='2026-11-12' and not (c->'trial'->>'active')::boolean and (c->>'can_trial')::boolean and c->'current'->>'hourly_rate'='25000') from (select brewsip_compensation(u(106)) c) z;
select brewsip_trial_save(u(106),'set',10,'percent',80,null);
select t('80%, buổi not used up: '||base_pay, base_pay=24*20000 and hourly_rate=20000 and pay_note='Thử việc 10 buổi đầu: 80% lương giờ') from p6;
select t('still active, 3 done', c->'trial'->>'done'='3' and (c->'trial'->>'active')::boolean and c->'trial'->>'last_day' is null) from (select brewsip_compensation(u(106)) c) z;
select brewsip_trial_save(u(106),'set',1,'percent',80,'2026-11-10');
select t('from 10/11: only the 12th is trial '||base_pay, base_pay=8*25000+8*20000+8*25000) from p6;
-- two shifts on one day are one buổi
set session_replication_role=replica;
insert into attendance_records(store_id,employee_id,work_date,shift_name,sched_start,sched_end,check_in_at,check_out_at)
  values(u(901),u(106),'2026-11-12','C','15:00','17:00','2026-11-12 15:00+07','2026-11-12 17:00+07'),(u(901),u(106),'2026-11-10','X',null,null,'2026-11-10 08:00+07','2026-11-10 12:00+07');
set session_replication_role=origin;
select t('two shifts one buổi, unapproved punch is none: '||base_pay, base_pay=8*25000+10*20000+8*25000) from p6;
select brewsip_trial_save(u(106),'set',10,'fixed',18000,null);
select act(6);
select t('own pay box uses it', (select (x->>'earned')::numeric from jsonb_array_elements(brewsip_my_pay_month('2026-11')) x where x->>'store_id'=u(901)::text)=26*18000);
select t('own trial is visible, not editable', c->'trial'->>'amount'='18000' and not (c->>'can_trial')::boolean) from (select brewsip_compensation(u(106)) c) z;
select t('own trial: '||e, e like 'Chỉ Owner%') from (select err($$select brewsip_trial_save(u(106),'remove',null,null,null,null)$$) e) z;
select act(4);
select t('manager cannot change it: '||e, e like 'Chỉ Owner%') from (select err($$select brewsip_trial_save(u(106),'end',null,null,null,null)$$) e) z;
-- a manager enters the first salary together with the trial
select brewsip_first_pay_with_trial(u(111),null,25000,null,'',10,'fixed',18000);
select t('manager: first salary + trial', (select hourly_rate=25000 from employee_compensation where employee_id=u(111)) and exists(select 1 from private.employee_trials where employee_id=u(111) and amount=18000 and sessions=10));
select t('only once: '||e, e like '%đã có lương%') from (select err($$select brewsip_first_pay_with_trial(u(111),null,25000,null,'',10,'fixed',10000)$$) e) z;
select act(5);
select t('manager without Xem lương: '||e, e<>'NO ERROR' and not exists(select 1 from employee_compensation where employee_id=u(112))) from (select err($$select brewsip_first_pay_with_trial(u(112),null,25000,null,'',10,'fixed',18000)$$) e) z;
select act(3); select t('operating partner may', err($$select brewsip_trial_save(u(106),'set',10,'percent',80,null)$$)='NO ERROR');
select act(1);
select t('wrong values '||n||': '||e, e<>'NO ERROR') from (values
 ('none',err($$select brewsip_trial_save(u(106),'set',10,'fixed',null,null)$$)),('0 buổi',err($$select brewsip_trial_save(u(106),'set',0,'fixed',18000,null)$$)),
 ('120%',err($$select brewsip_trial_save(u(106),'set',10,'percent',120,null)$$)),('above normal',err($$select brewsip_trial_save(u(106),'set',10,'fixed',26000,null)$$)),
 ('monthly pay only',err($$select brewsip_trial_save(u(107),'set',10,'fixed',18000,null)$$)),('action',err($$select brewsip_trial_save(u(106),'x',10,'fixed',18000,null)$$))) v(n,e);
select brewsip_trial_save(u(106),'end',null,null,null,null);
select t('ended today: worked days keep the trial rate, now normal', (select base_pay=26*20000 from p6) and (select c->'trial'->>'active'='false' and c->'trial'->>'ended_on'='2026-12-23' from (select brewsip_compensation(u(106)) c) z));
select brewsip_trial_save(u(106),'remove',null,null,null,null);
select t('removed: normal pay everywhere', (select base_pay=26*25000 from p6) and brewsip_compensation(u(106))->'trial'='null'::jsonb);
select t('changes are logged', (select count(*) from audit_logs where table_name='employee_trials' and record_id=u(106))>=6);
set local role authenticated;
select t('table is closed: '||e, e like 'permission denied%') from (select err($$select * from private.employee_trials$$) e) z;
select t('calculation is closed: '||e, e like 'permission denied%') from (select err($$select * from private.v1_trial(u(106))$$) e) z;
reset role;
rollback;
select 'done trial';
