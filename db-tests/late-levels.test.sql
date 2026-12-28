-- Three levels for a late arrival (SQL 86). Clock: Wednesday 23/12/2026 10:00. People of their own at store 1971: 1071, 1072 staff, 1073 Quản lý.
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(1071,1073) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(1071,1073) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(1971),'LL','LL');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(100+g),'E'||g,'N'||g,u(1971),u(g),'full_time' from generate_series(1071,1073) g;
insert into user_store_access(user_id,store_id,role) select u(g),u(1971),case g when 1073 then 'manager' else 'staff' end::app_role from generate_series(1071,1073) g;
insert into shift_types(id,store_id,name,start_time,end_time) values(u(1871),u(1971),'S','07:00','12:00');
insert into violation_rules(id,violation_code,violation_name,severity,point_deduction,store_id) select u(1671+o),'LL'||o,n,'V1',p,u(1971) from (values
  (1,'Đi muộn 11–15 phút, xin gấp',2),(2,'Đi muộn 16–30 phút, xin gấp',3),(3,'Đi muộn 31–60 phút, xin gấp',4),(4,'Đi muộn trên 60 phút, xin gấp',8),
  (5,'Đi muộn 11–15 phút',3),(6,'Đi muộn 16–30 phút',5),(7,'Đi muộn 31–60 phút',8),(8,'Đi muộn trên 60 phút',15)) r(o,n,p);
insert into schedule_weeks(id,store_id,week_start,status) select u(271000+n), u(1971), date '2026-12-21'-7*n, 'published' from generate_series(0,5) n;
create function pg_temp.came(rid int, emp int, d date, late int) returns void language sql as $$
  insert into schedule_assignments(id,week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by)
  select u(rid+500), w.id, u(1971), u(emp), d, u(1871), 'S','07:00','12:00',u(1) from schedule_weeks w where w.store_id=u(1971) and w.week_start=date_trunc('week',d)::date;
  insert into attendance_records(id,store_id,employee_id,work_date,assignment_id,shift_name,sched_start,sched_end,check_in_at,check_out_at)
  values(u(rid),u(1971),u(emp),d,u(rid+500),'S','07:00','12:00',(d+time '07:00'+make_interval(mins=>late)) at time zone 'Asia/Ho_Chi_Minh',(d+time '12:00') at time zone 'Asia/Ho_Chi_Minh') $$;
select pg_temp.came(271000+g,1171,date '2026-12-01'+g,20) from generate_series(1,7) g;
select pg_temp.came(71020,1171,'2026-11-30',20), pg_temp.came(71021,1172,'2026-12-02',12), pg_temp.came(71022,1172,'2026-12-03',45), pg_temp.came(71023,1172,'2026-12-04',90), pg_temp.came(71024,1172,'2026-12-05',10), pg_temp.came(71025,1173,'2026-12-05',20);
set session_replication_role=origin;
create function pg_temp.lv(who int, id int, l text) returns text language plpgsql as $$ begin perform act(who); return err(format('select brewsip_attendance_late_level(%L,%L,%L)', u(id), l, '')); end $$;
create function pg_temp.pts(emp int) returns text language sql as $$ select string_agg(to_char(incident_date,'DD/MM')||' '||(rule_snapshot->>'point_deduction'), ', ' order by incident_date) from violation_records where employee_id=u(emp) and status='approved' $$;
create function pg_temp.rec(id int) returns jsonb language plpgsql as $$ begin perform act(1073); return (select private.v1_att_json(r) from attendance_records r where r.id=u($1)); end $$;

select t('the page shows what each level costs', pg_temp.rec(71001)->'late_choices'='{"used":0,"limit":5,"short":3,"none":5}');
select t('on time enough: no choices', pg_temp.rec(71024)->'late_choices'='null');
select t('staff may not pick', pg_temp.lv(1071,71001,'early') like 'Chỉ Quản lý%');
select t('Quản lý may not pick for themselves', pg_temp.lv(1073,71025,'early')<>'NO ERROR');
select t('unknown level refused', pg_temp.lv(1073,71001,'x')='Lựa chọn không hợp lệ');
select t('10 minutes is not late', pg_temp.lv(1073,71024,'none') like '%không đi muộn quá 10 phút');
select t('short notice costs the reduced points', pg_temp.lv(1073,71021,'short')='NO ERROR' and pg_temp.lv(1073,71022,'short')='NO ERROR' and pg_temp.lv(1073,71023,'short')='NO ERROR' and pg_temp.pts(1172)='02/12 2, 03/12 4, 04/12 8');
select t('no notice costs the full points', pg_temp.lv(1073,71021,'none')='NO ERROR' and pg_temp.lv(1073,71022,'none')='NO ERROR' and pg_temp.lv(1073,71023,'none')='NO ERROR' and pg_temp.pts(1172)='02/12 3, 03/12 8, 04/12 15');
select t('the record carries level and points', pg_temp.rec(71023) @> '{"late_asked":"none","late_status":"unexcused","late_points":15}');
select t('5 early ones are free', (select bool_and(pg_temp.lv(1073,271000+g,'early')='NO ERROR') from generate_series(1,5) g) and pg_temp.pts(1171) is null and pg_temp.rec(71005)->>'late_status'='excused');
select t('the 6th is counted', pg_temp.rec(71006)->'late_choices'->>'used'='5');
select t('… and costs the reduced points', pg_temp.lv(1073,71006,'early')='NO ERROR' and pg_temp.pts(1171)='07/12 3');
select t('… and says why', (select description like '%đã hết 5 lần%' from violation_records where employee_id=u(1171) and status='approved'));
select t('another month has its own 5', pg_temp.lv(1073,71020,'early')='NO ERROR' and pg_temp.rec(71020)->>'late_status'='excused');
select t('marking the same again changes nothing', pg_temp.lv(1073,71003,'early')='NO ERROR' and pg_temp.rec(71003)->>'late_status'='excused');
select t('changing one of the 5 frees a place', pg_temp.lv(1073,71001,'none')='NO ERROR' and pg_temp.lv(1073,71007,'early')='NO ERROR' and pg_temp.pts(1171)='02/12 5, 07/12 3');
select t('Bỏ chọn takes the points back', pg_temp.lv(1073,71001,'clear')='NO ERROR' and pg_temp.pts(1171)='07/12 3' and pg_temp.rec(71001)->>'late_asked' is null);
select t('times typed again keep the level, with the points for the new minutes', (select act(1073)) is null and err($q$select brewsip_attendance_fix(u(71006),null,u(1971),null,null,'2026-12-07 07:40+07','2026-12-07 12:00+07','Sửa')$q$)='NO ERROR' and pg_temp.pts(1171)='07/12 4' and pg_temp.rec(71006)->>'late_asked'='early');
select t('app before this: Không phép = full points', (select act(1073)) is null and err($q$select brewsip_attendance_late(u(71001),'unexcused','')$q$)='NO ERROR' and pg_temp.pts(1171)='02/12 5, 07/12 4' and pg_temp.rec(71001)->>'late_asked'='none');
select t('app before this: Có phép = no points, not one of the 5', err($q$select brewsip_attendance_late(u(71001),'excused','')$q$)='NO ERROR' and pg_temp.pts(1171)='07/12 4' and pg_temp.rec(71006)->'late_choices'->>'used'='5');
select act(1);
update violation_rules set active=false where id=u(1672);
select t('a rule switched off says so', pg_temp.lv(1073,71021,'short') like '%xin gấp%Quy định%');
select 'done late-levels.test';
