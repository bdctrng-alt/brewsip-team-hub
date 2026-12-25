-- Số người cần and the hours behind Gợi ý lịch (SQL 79, 80). Clock: Wednesday 23/12/2026 10:00, so the week planned is 28/12 (December and January).
-- People of their own: 51 Quản lý of A, 52 staff at A and B, 53 staff at A.
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(51,53) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(51,53) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(951),'NEED-A','NA'),(u(952),'NEED-B','NB');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type,start_date) select u(100+g),'E'||g,'N'||g,u(951),u(g),'full_time',case g when 53 then date '2026-12-15' end from generate_series(51,53) g;
insert into employee_store_links(employee_id,store_id,position,is_active,updated_by) values(u(152),u(952),'Barista',true,u(1));
insert into user_store_access(user_id,store_id,role) values(u(51),u(951),'manager'),(u(52),u(951),'staff'),(u(52),u(952),'staff'),(u(53),u(951),'staff');
insert into shift_types(id,store_id,name,start_time,end_time) values(u(851),u(951),'S','07:00','15:00'),(u(852),u(952),'C','15:00','20:00');
insert into schedule_weeks(id,store_id,week_start,status) values(u(751),u(951),'2026-12-21','published'),(u(752),u(951),'2026-12-28','draft'),(u(753),u(952),'2026-12-28','draft'),(u(754),u(951),'2027-01-04','draft');
create function pg_temp.asg(id int, wk int, st int, e int, d date, a time, b time, leave text default null) returns void language sql as $$
  insert into public.schedule_assignments(id,week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by,leave_reason)
  values(u(id),u(wk),u(st),u(100+e),d,u(st-100),'x',a,b,u(51),leave) $$;
create function pg_temp.att(asg int, e int, d date, a time, b time, i time, o time) returns void language sql as $$
  insert into public.attendance_records(store_id,employee_id,work_date,assignment_id,shift_name,sched_start,sched_end,check_in_at,check_out_at)
  values(u(951),u(100+e),d,u(asg),'x',a,b,(d+i) at time zone 'Asia/Ho_Chi_Minh',(d+o) at time zone 'Asia/Ho_Chi_Minh') $$;
-- 52: worked 8h on Monday, on shift right now (counts 8h), missed Tuesday (0), 8h on Friday to come, leave on Saturday (0).
select pg_temp.asg(5001,751,951,52,'2026-12-21','07:00','15:00'), pg_temp.att(5001,52,'2026-12-21','07:00','15:00','07:00','15:00');
select pg_temp.asg(5002,751,951,52,'2026-12-22','07:00','15:00');
select pg_temp.asg(5003,751,951,52,'2026-12-23','07:00','15:00'), pg_temp.att(5003,52,'2026-12-23','07:00','15:00','07:00',null);
select pg_temp.asg(5004,751,951,52,'2026-12-25','07:00','15:00');
select pg_temp.asg(5005,751,951,52,'2026-12-26','07:00','15:00','Nghỉ');
-- In the week planned: own store is left out (the app counts its ticks), the other store is listed. January: one day after that week.
select pg_temp.asg(5006,752,951,52,'2026-12-28','07:00','15:00');
select pg_temp.asg(5007,753,952,52,'2026-12-29','15:00','20:00');
select pg_temp.asg(5008,754,951,52,'2027-01-05','07:00','12:00');
set session_replication_role=origin;
create function pg_temp.person(e int) returns jsonb language sql as $$
  select x from jsonb_array_elements(brewsip_schedule_plan(u(951),'2026-12-28')->'people') x where x->>'employee_id'=u(100+e)::text $$;

select act(51);
set role authenticated;
select t('Quản lý saves the numbers', err($q$select brewsip_staffing_save(u(951),'[{"days":[4,1,2,3],"start":"08:00","end":"16:00","want":2,"min":2},{"days":[1,2,3,4],"start":"07:00","end":"08:00","want":2,"min":1},{"days":[5,7],"start":"07:00","end":"16:00","want":3,"min":2}]')$q$)='NO ERROR');
select t('and reads them back in order', (select jsonb_agg(x-'day_kind') from jsonb_array_elements(brewsip_schedule_plan(u(951),'2026-12-28')->'needs') x)='[{"days":[1,2,3,4],"start":"07:00","end":"08:00","want":2,"min":1},{"days":[1,2,3,4],"start":"08:00","end":"16:00","want":2,"min":2},{"days":[5,7],"start":"07:00","end":"16:00","want":3,"min":2}]');
select t('one day in two groups with the same hours is refused', err($q$select brewsip_staffing_save(u(951),'[{"days":[1,2],"start":"07:00","end":"12:00","want":2,"min":1},{"days":[2,3],"start":"11:00","end":"16:00","want":2,"min":2}]')$q$)='Có hai khung giờ trùng nhau');
select t('no day or a day that does not exist is refused', err($q$select brewsip_staffing_save(u(951),'[{"days":[],"start":"07:00","end":"12:00","want":2,"min":1}]')$q$) like '%violates check constraint%' and err($q$select brewsip_staffing_save(u(951),'[{"days":[8],"start":"07:00","end":"12:00","want":2,"min":1}]')$q$) like '%violates check constraint%');
select t('overlapping hours are refused', err($q$select brewsip_staffing_save(u(951),'[{"day_kind":"weekday","start":"07:00","end":"12:00","want":2,"min":1},{"day_kind":"weekday","start":"11:00","end":"16:00","want":2,"min":2}]')$q$)='Có hai khung giờ trùng nhau');
select t('min above want is refused', err($q$select brewsip_staffing_save(u(951),'[{"day_kind":"weekday","start":"07:00","end":"12:00","want":1,"min":2}]')$q$) like '%violates check constraint%');
select t('a refused save leaves the old numbers', jsonb_array_length(brewsip_schedule_plan(u(951),'2026-12-28')->'needs')=3);
select t('the app of 79: weekday alone', err($q$select brewsip_staffing_save(u(951),'[{"day_kind":"weekday","start":"07:00","end":"12:00","want":2,"min":1}]')$q$)='NO ERROR');
select t('and reads back as the whole week', brewsip_schedule_plan(u(951),'2026-12-28')->'needs'->0->'days'='[1,2,3,4,5,6,7]');
select t('the app of 79: weekday and weekend', err($q$select brewsip_staffing_save(u(951),'[{"day_kind":"weekday","start":"07:00","end":"12:00","want":2,"min":1},{"day_kind":"weekend","start":"07:00","end":"12:00","want":3,"min":1}]')$q$)='NO ERROR');
select t('and reads back as Thứ 2 to Thứ 6 and the weekend', (select jsonb_agg(jsonb_build_array(x->'days',x->'day_kind')) from jsonb_array_elements(brewsip_schedule_plan(u(951),'2026-12-28')->'needs') x)='[[[1,2,3,4,5],"weekday"],[[6,7],"weekend"]]');
select t('not for another store', err($q$select brewsip_staffing_save(u(952),'[]')$q$) like 'Chỉ Quản lý%' and err($q$select brewsip_schedule_plan(u(952),'2026-12-28')$q$) like 'Chỉ Quản lý%');
select t('no direct access to the table', err('select * from public.staffing_needs') like 'permission denied%');
reset role;
select t('December: worked, on shift now, still to come; not missed, not on leave, not the week itself', (pg_temp.person(52)->'hours'->>'2026-12')::numeric=24);
select t('January apart', (pg_temp.person(52)->'hours'->>'2027-01')::numeric=5);
select t('shifts at the other store that week', pg_temp.person(52)->'busy'='[{"date":"2026-12-29","start":"15:00","end":"20:00"}]');
select t('nothing worked = no hours, with the first working day', pg_temp.person(53)->'hours'='{}' and pg_temp.person(53)->>'start_date'='2026-12-15');
select act(52);
set role authenticated;
select t('staff can neither read nor change it', err($q$select brewsip_schedule_plan(u(951),'2026-12-28')$q$) like 'Chỉ Quản lý%' and err($q$select brewsip_staffing_save(u(951),'[]')$q$) like 'Chỉ Quản lý%');
reset role;
select 'done staffing.test';
