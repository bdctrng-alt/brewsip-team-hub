-- Meals for off-schedule hours and make-up shifts (SQL 59). October 2026, person 111, runs last.
\pset tuples_only on
\pset format unaligned
reset role;
set session_replication_role=replica;
insert into shift_types(id,store_id,name,start_time,end_time,sort_order) values
 (u(811),u(901),'Sáng','07:00','12:00',11),(u(812),u(901),'Chiều','12:00','18:00',12),(u(813),u(901),'Tối','18:00','23:00',13);
insert into schedule_weeks(id,store_id,week_start,status) values(u(711),u(901),'2026-10-12','published');
-- off(day, in, out, approved minutes; null = not decided)
create function off(d date,i text,o text,m int,e int default 111) returns uuid language sql as $$
 insert into public.attendance_records(store_id,employee_id,work_date,check_in_at,check_out_at,in_source,out_source,pay_minutes,pay_by,pay_at)
 values(u(901),u(e),d,(d+i::time) at time zone 'Asia/Ho_Chi_Minh',(d+o::time) at time zone 'Asia/Ho_Chi_Minh','qr','qr',m,case when m is not null then u(4) end,case when m is not null then now() end) returning id$$;
create function meals(d date,e int default 111) returns int language sql as $$select coalesce(sum(meals),0)::int from private.v1_meal_blocks(u(901),d,d,u(e))$$;
create function saveweek(items jsonb) returns text language sql as $$select public.err(format('select public.brewsip_schedule_save(u(901),%L,%L)','2026-10-12',
 coalesce((select jsonb_agg(jsonb_build_object('employee_id',employee_id,'date',work_date,'shift_type_id',shift_type_id)) from public.schedule_assignments where week_id=u(711)),'[]')||items))$$;
create function item(d text,s int,e int default 111) returns jsonb language sql as $$select jsonb_build_array(jsonb_build_object('employee_id',u(e),'date',d,'shift_type_id',u(s)))$$;
select off('2026-10-12','06:51:53','21:58:30',906), off('2026-10-13','08:15','15:00',405), off('2026-10-13','18:10','22:01',231),
 off('2026-10-14','06:51','21:58',null), off('2026-10-15','06:51','21:58',400), off('2026-10-16','06:51','21:58',0),
 off('2026-10-17','07:00','14:00',420), off('2026-10-18','07:00','11:00',240), off('2026-10-18','11:10','14:20',190);
set session_replication_role=origin;
select t('15 hours in a row, approved = 2 meals', meals('2026-10-12')=2);
select t('6h45 + 3h51 with a break = 0', meals('2026-10-13')=0);
select t('not approved = 0', meals('2026-10-14')=0);
select t('only 6h40 approved = 0', meals('2026-10-15')=0);
select t('refused = 0', meals('2026-10-16')=0);
select t('exactly 7 hours = 1', meals('2026-10-17')=1);
select t('4h + 3h10, 10 minutes apart = 1', meals('2026-10-18')=1);
select t('payroll: 4 meals = '||meal_pay, meal_count=4 and meal_pay=100000) from private.v1_payroll_rows(u(901),'2026-10') where employee_id=u(111);
-- 103: the days behind the payroll number
create function days(e int, s int default 901) returns jsonb language sql as $$select public.brewsip_payroll_meals(u(s),'2026-10',u(e))$$;
select act(1);
select t('the days add up to the payroll: '||(select string_agg((x->>'date')||'='||(x->>'meals'),' ') from jsonb_array_elements(days(111)) x),
 (select sum((x->>'meals')::int) from jsonb_array_elements(days(111)) x)=4 and jsonb_array_length(days(111))=3);
select act(11); select t('own days', jsonb_array_length(days(111))=3);
select act(9); select t('staff cannot see a colleague: '||e, e like '%Không có quyền%') from err('select days(111)') e;
select act(5); select t('manager without Xem lương cannot: '||e, e like '%Không có quyền%') from err('select days(111)') e;
select act(4); select t('manager with Xem lương can', jsonb_array_length(days(111))=3);
select act(1);
select t('day list says 2 meals', (select (x->>'meals')::int from jsonb_array_elements(brewsip_attendance_day(u(901),'2026-10-12')->'unscheduled') x)=2);
select t('day list: not approved says 0', (select (x->>'meals')::int from jsonb_array_elements(brewsip_attendance_day(u(901),'2026-10-14')->'unscheduled') x)=0);
-- make-up schedule for the long day
create temp table before59 as select sum(private.v1_att_minutes(r)) m from attendance_records r where employee_id=u(111) and work_date='2026-10-12';
select t('make-up shifts save: '||e, e='NO ERROR') from (select saveweek(item('2026-10-12',811)||item('2026-10-12',812)||item('2026-10-12',813)) e) z;
select t('punch split over the 3 shifts: '||string_agg(to_char(check_in_at at time zone 'Asia/Ho_Chi_Minh','HH24:MI')||'-'||to_char(check_out_at at time zone 'Asia/Ho_Chi_Minh','HH24:MI'),' ' order by check_in_at),
 string_agg(shift_name||to_char(check_in_at at time zone 'Asia/Ho_Chi_Minh','HH24:MI')||to_char(check_out_at at time zone 'Asia/Ho_Chi_Minh','HH24:MI'),' ' order by check_in_at)='Sáng06:5112:00 Chiều12:0018:00 Tối18:0021:58')
 from attendance_records where employee_id=u(111) and work_date='2026-10-12';
select t('hours stay the same (within 2 min): '||(select m from before59)||' → '||sum(private.v1_att_minutes(r)+private.v1_att_ot(r)), abs((select m from before59)-sum(private.v1_att_minutes(r)+private.v1_att_ot(r)))<=2)
 from attendance_records r where employee_id=u(111) and work_date='2026-10-12';
select t('still 2 meals, not 4', meals('2026-10-12')=2);
select t('no longer listed as off-schedule', jsonb_array_length(brewsip_attendance_day(u(901),'2026-10-12')->'unscheduled')=0);
select t('split is in the history', (select count(*) from attendance_corrections c join attendance_records r on r.id=c.record_id where r.employee_id=u(111) and r.work_date='2026-10-12')=4);
select t('saving again changes nothing: '||e, e='NO ERROR' and (select count(*) from attendance_records where employee_id=u(111) and work_date='2026-10-12')=3) from (select saveweek('[]') e) z;
-- shifts added in two steps
select saveweek(item('2026-10-17',811)) is not null;
select t('only Sáng added: later time waits as overtime', (select private.v1_att_minutes(r)=300 and private.v1_att_ot(r)=0 from attendance_records r where employee_id=u(111) and work_date='2026-10-17'));
select saveweek(item('2026-10-17',812)) is not null;
select t('Chiều added later: carried on, 1 meal', (select count(*)=2 and sum(private.v1_att_minutes(r))=420 from attendance_records r where employee_id=u(111) and work_date='2026-10-17') and meals('2026-10-17')=1);
-- two punches, two shifts: nothing to split
select saveweek(item('2026-10-13',811)||item('2026-10-13',813)) is not null;
select t('two punches keep their own shift', (select string_agg(shift_name,',' order by check_in_at)='Sáng,Tối' from attendance_records where employee_id=u(111) and work_date='2026-10-13'));
-- off-schedule next to, and overlapping, a scheduled shift
set session_replication_role=replica;
select sh(12,'2026-10-19','07:00','15:00',711), off('2026-10-19','15:05','21:10',365,112), sh(12,'2026-10-20','07:00','15:00',711), off('2026-10-20','10:00','20:00',600,112);
set session_replication_role=origin;
select t('8h shift + 6h05 right after = 2 meals', meals('2026-10-19',112)=2);
select t('overlap counts once: 13 hours = 1 meal', meals('2026-10-20',112)=1);
-- reminder on Tổng quan (SQL 60): December, today is 23/12. The month is closed first, then open.
set session_replication_role=replica;
select off('2026-12-20','06:51:53','21:58:30',906), off('2026-12-19','08:00','12:00',240), off('2026-12-18','06:51','21:58',null);
insert into monthly_bonus_sheets(store_id,month,status,settings_snapshot) values(u(901),'2026-12','approved','{}');
set session_replication_role=origin;
create function makeup() returns jsonb language sql as $$select jsonb_path_query_first(public.brewsip_approval_inbox(),'$.items[*] ? (@.kind == "make_up")')$$;
select act(1);
select t('closed month: no reminder', private.v1_month_locked(u(901),'2026-12-20') and makeup() is null);
set session_replication_role=replica; delete from monthly_bonus_sheets where month='2026-12'; delete from payroll_sheets where month='2026-12'; set session_replication_role=origin;
select t('reminder: only the day with a meal '||coalesce(makeup()::text,'-'), (makeup()->>'count')::int=1 and makeup()->>'note'='N11 20/12' and makeup()->>'store_id'=u(901)::text);
select act(4); select t('manager of the store sees it', makeup() is not null);
select act(9); select t('staff does not', makeup() is null);
select act(1);
insert into schedule_weeks(id,store_id,week_start,status,updated_by) values(u(712),u(901),'2026-12-14','published',u(1));
select t('make-up shifts save: '||e, e='NO ERROR') from (select err(format('select brewsip_schedule_save(u(901),%L,%L)','2026-12-14',item('2026-12-20',811)||item('2026-12-20',812)||item('2026-12-20',813))) e) z;
select t('reminder gone after scheduling', makeup() is null);
select 'done meals';
