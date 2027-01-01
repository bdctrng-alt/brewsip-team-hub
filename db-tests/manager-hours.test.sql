-- 119: nobody decides overtime or late arrivals of a Quản lý. Clock: 23/12/2026 10:00 in Vietnam.
-- Store 1981: 1081 staff, 1082 Quản lý (staff at store 1982), 1083 Partner. Everybody came 30 minutes late and left 40 minutes after the end on 21/12.
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(1081,1083) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(1081,1083) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(1981),'MH','MH'),(u(1982),'MI','MI');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(100+g),'E'||g,'N'||g,u(1981),u(g),'full_time' from generate_series(1081,1083) g;
insert into user_store_access(user_id,store_id,role) values(u(1081),u(1981),'staff'),(u(1082),u(1981),'manager'),(u(1082),u(1982),'staff'),(u(1083),u(1981),'partner'),(u(1083),u(1982),'partner');
insert into shift_types(id,store_id,name,start_time,end_time) values(u(1881),u(1981),'S','07:00','12:00'),(u(1882),u(1982),'T','17:00','22:00');
insert into schedule_weeks(id,store_id,week_start,status) values(u(281001),u(1981),'2026-12-21','published'),(u(281002),u(1982),'2026-12-21','published');
create function pg_temp.came(rid int, emp int, st int, a time, b time) returns void language sql as $$
  insert into schedule_assignments(id,week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by)
  values(u(rid+500),u(279020+st),u(st),u(emp),'2026-12-21',u(st-100),'S',a,b,u(1));
  insert into attendance_records(id,store_id,employee_id,work_date,assignment_id,shift_name,sched_start,sched_end,check_in_at,check_out_at)
  values(u(rid),u(st),u(emp),'2026-12-21',u(rid+500),'S',a,b,('2026-12-21'::date+a+interval '30 min') at time zone 'Asia/Ho_Chi_Minh',('2026-12-21'::date+b+interval '40 min') at time zone 'Asia/Ho_Chi_Minh') $$;
select pg_temp.came(81001,1181,1981,'07:00','12:00'), pg_temp.came(81002,1182,1981,'07:00','12:00'), pg_temp.came(81003,1182,1982,'17:00','22:00');
set session_replication_role=origin;
create function pg_temp.inbox(st int) returns int language plpgsql as $$ begin perform act(1083);
  return coalesce((select (x->>'count')::int from jsonb_array_elements(brewsip_approval_inbox()->'items') x where x->>'kind'='attendance' and x->>'store_id'=u(st)::text),0); end $$;
create function pg_temp.sheet(emp int, st int) returns text language plpgsql as $$ begin perform act(1083);
  return (select (x->>'late_count')||' '||(x->>'hours')||' '||(x->>'ot_hours') from jsonb_array_elements(brewsip_timesheet_from_attendance(u(st),'2026-12')) x where x->>'employee_id'=u(emp)::text); end $$;
create function pg_temp.late(emp int) returns text language sql as $$ select m->>'late' from private.v1_raise_months(u(1981),u(emp)) z, jsonb_array_elements(z.months) m where m->>'month'='2026-12' $$;
create function pg_temp.own(id int) returns text language sql as $$ select private.v1_att_json(r)->>'own_hours' from attendance_records r where r.id=u($1) $$;
create function pg_temp.out_at(id int) returns int language sql as $$ select private.v1_att_outside_at(r, r.check_out_at) from attendance_records r where r.id=u($1) $$;

select t('119: the role counts at the store of the punch', pg_temp.own(81001)||pg_temp.own(81002)||pg_temp.own(81003)='falsetruefalse');
select t('119: only the staff member waits for a decision', pg_temp.inbox(1981)=1);
select t('119: Quản lý here, staff there = decided there', pg_temp.inbox(1982)=1);
select t('119: hours: late only for staff, pay the same rule (in the shift only)', pg_temp.sheet(1181,1981)='1 4.50 0.00' and pg_temp.sheet(1182,1981)='0 4.50 0.00' and pg_temp.sheet(1182,1982)='1 4.50 0.00');
select t('119: raise suggestion: the late at the other store still counts, the own one not', pg_temp.late(1181)='1' and pg_temp.late(1182)='1');
select t('119: no reason asked at Ra ca', pg_temp.out_at(81001)=70-30 and pg_temp.out_at(81002)=0 and pg_temp.out_at(81003)=40);
select t('119: a mark made before stays and counts', (select act(1083)) is null and err($q$select brewsip_attendance_late(u(81002),'excused','')$q$)='NO ERROR' and pg_temp.sheet(1182,1981)='0 4.50 0.00');
update attendance_records set late_status='unexcused' where id=u(81002);
select t('119: … also Không phép', pg_temp.sheet(1182,1981)='1 4.50 0.00');
update attendance_records set ot_minutes=40, ot_reason='ok' where id=u(81002);
select t('119: overtime approved before is still paid', pg_temp.sheet(1182,1981)='1 4.50 0.67');
select 'done manager-hours';
