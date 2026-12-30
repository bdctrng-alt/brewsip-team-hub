-- Lương ngày lễ (SQL 106). Runs in one transaction that is rolled back: the other tests see nothing of it.
\pset tuples_only on
\pset format unaligned
begin;
create temp view p6 as select * from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(106);
grant select on p6 to public;
-- Person 6 has 25.000/giờ and three days of 8 hours (9, 12 and 17 November); person 8 has lương cứng only.
set session_replication_role=replica;
delete from payroll_lines; delete from payroll_sheets; delete from monthly_timesheets; delete from private.employee_trials;
delete from employee_compensation_history where employee_id=u(106); update employee_compensation set hourly_rate=25000, base_salary=null where employee_id=u(106);
set session_replication_role=origin;
create temp table before8 as select * from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(108);
create temp table meal6 as select meal_pay from p6;
select act(1);
select t('no holiday: 24h x 25.000', base_pay=600000 and pay_note is null) from p6;
select brewsip_holiday_save(array[u(901)],'2026-11-12',3);
select t('x3 on the 12th: '||base_pay||' '||pay_note, base_pay=16*25000+8*75000 and hourly_rate=25000 and hours=24 and pay_note='Ngày lễ 12/11: 8 giờ, lương giờ nhân 3') from p6;
select t('meal unchanged', p6.meal_pay=meal6.meal_pay) from p6, meal6;
select brewsip_holiday_save(array[u(901)],'2026-11-12',1.5);
select t('changed to 1,5: '||base_pay||' '||pay_note, base_pay=16*25000+8*37500 and pay_note like '%nhân 1,5') from p6;
select t('one row per day', jsonb_array_length(brewsip_holidays())=1 and (brewsip_holidays()->0->>'multiplier')::numeric=1.5);
select brewsip_holiday_save(array[u(901),u(902)],'2026-11-12',3);
select t('two stores at once', jsonb_array_length(brewsip_holidays())=2);
select t('lương cứng does not change', (select r.base_pay from private.v1_payroll_rows(u(901),'2026-11') r where r.employee_id=u(108))=(select base_pay from before8));
-- the other store only
select brewsip_holiday_remove((select (x->>'id')::uuid from jsonb_array_elements(brewsip_holidays()) x where x->>'store_id'=u(901)::text));
select t('only the other store: normal here '||base_pay, base_pay=600000 and pay_note is null) from p6;
select brewsip_holiday_save(array[u(901)],'2026-11-13',3);
select t('nobody worked that day: nothing added', base_pay=600000 and pay_note is null) from p6;
select brewsip_holiday_save(array[u(901)],'2026-11-12',3);
-- approved overtime that day
create temp table keep as select id from attendance_records where employee_id=u(106) and work_date='2026-11-12';
set session_replication_role=replica;
update attendance_records set check_out_at=check_out_at+interval '1 hour', ot_minutes=60, ot_by=u(1), ot_at=now(), ot_reason='x' where id=(select id from keep);
set session_replication_role=origin;
select t('overtime is multiplied too: '||ot_hours||' '||ot_pay||' '||pay_note, ot_hours=1 and ot_pay=75000 and base_pay=1000000 and pay_note like '%9 giờ%') from p6;
set session_replication_role=replica;
update attendance_records set check_out_at=check_out_at-interval '1 hour', ot_minutes=0 where id=(select id from keep);
-- hours typed by hand
insert into monthly_timesheets(store_id,employee_id,month,hours,ot_hours,entered_by) values(u(901),u(106),'2026-11',30,0,u(1));
select t('typed 30h: 30 normal + 8h extra '||base_pay, base_pay=30*25000+8*50000) from p6;
update monthly_timesheets set hours=4 where employee_id=u(106);
select t('typed 4h: never more holiday hours than that '||base_pay, base_pay=4*75000) from p6;
delete from monthly_timesheets where employee_id=u(106);
set session_replication_role=origin;
-- trial rate is the one multiplied
select brewsip_trial_save(u(106),'set',10,'fixed',18000,null);
select t('trial pay x3: '||base_pay, base_pay=16*18000+8*54000) from p6;
select brewsip_trial_save(u(106),'remove',null,null,null,null);
select act(6);
select t('own pay box agrees', (select (x->>'earned')::numeric from jsonb_array_elements(brewsip_my_pay_month('2026-11')) x where x->>'store_id'=u(901)::text)=(select base_pay+ot_pay from p6));
select t('staff see no list', brewsip_holidays() is null);
select act(1);
select t('overview agrees with payroll', (select (s->>'pay')::numeric from jsonb_array_elements(brewsip_store_overview('2026-11')->'stores') s where s->>'store_id'=u(901)::text)
  =(select sum(base_pay+ot_pay) from private.v1_payroll_rows(u(901),'2026-11')));
select t('refused '||n||': '||e, e<>'NO ERROR') from (values
 ('x1',err($$select brewsip_holiday_save(array[u(901)],'2026-11-12',1)$$)),('x11',err($$select brewsip_holiday_save(array[u(901)],'2026-11-12',11)$$)),
 ('no store',err($$select brewsip_holiday_save('{}','2026-11-12',3)$$)),('no day',err($$select brewsip_holiday_save(array[u(901)],null,3)$$)),
 ('no number',err($$select brewsip_holiday_save(array[u(901)],'2026-11-12',null)$$)),('unknown store',err($$select brewsip_holiday_save(array[u(999)],'2026-11-12',3)$$))) v(n,e);
select t('changes are logged', (select count(*) from audit_logs where table_name='store_holidays')>=6);
-- a sent sheet keeps its numbers
set session_replication_role=replica;
insert into payroll_sheets(store_id,month,status,settings_snapshot,prepared_by) values(u(901),'2026-11','approved','{}',u(1));
set session_replication_role=origin;
select t('locked save: '||e, e like '%đã gửi duyệt hoặc đã chốt%') from (select err($$select brewsip_holiday_save(array[u(901)],'2026-11-20',3)$$) e) z;
select t('locked remove: '||e, e like '%đã gửi duyệt hoặc đã chốt%') from (select err($$select brewsip_holiday_remove((select id from private.store_holidays where store_id=u(901) and day='2026-11-12'))$$) e) z;
select t('other month is open', err($$select brewsip_holiday_save(array[u(901)],'2027-01-01',3)$$)='NO ERROR');
select t('person '||w||' cannot: '||e, e<>'NO ERROR') from (select w, (select act(w))::text a, err($$select brewsip_holiday_save(array[u(902)],'2027-01-02',3)$$) e from unnest(array[2,3,4,5,6]) w) z;
set local role authenticated;
select t('table is closed: '||e, e like 'permission denied%') from (select err($$select * from private.store_holidays$$) e) z;
reset role;
rollback;
select 'done holiday';
