-- "Tự ý bỏ ca" (SQL 84). Clock: Wednesday 23/12/2026 10:00. People of their own at store 981: 81 staff, 82 staff, 83 Quản lý.
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(81,83) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(81,83) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(981),'NS','NS');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(100+g),'E'||g,'N'||g,u(981),u(g),'full_time' from generate_series(81,83) g;
insert into user_store_access(user_id,store_id,role) select u(g),u(981),case g when 83 then 'manager' else 'staff' end::app_role from generate_series(81,83) g;
insert into shift_types(id,store_id,name,start_time,end_time) values(u(881),u(981),'S','07:00','12:00'),(u(882),u(981),'C','12:00','18:00');
insert into violation_rules(id,violation_code,violation_name,severity,point_deduction,store_id) values
  (u(681),'NS1','Tự ý bỏ ca (lần đầu)','V3',15,u(981)),(u(682),'NS2','Tự ý bỏ ca (tái phạm)','V4',30,u(981));
insert into schedule_weeks(id,store_id,week_start,status) select u(70000+n), u(981), date '2026-12-21'-7*n, 'published' from generate_series(0,20) n;
create function pg_temp.sh(aid int, emp int, d date, st int) returns void language sql as $$
  insert into schedule_assignments(id,week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by)
  select u(aid), w.id, u(981), u(emp), d, t.id, t.name, t.start_time, t.end_time, u(1) from schedule_weeks w, shift_types t
  where w.store_id=u(981) and w.week_start=date_trunc('week',d)::date and t.id=u(st) $$;
select pg_temp.sh(81001,181,'2026-12-14',881), pg_temp.sh(81002,181,'2026-12-14',882), pg_temp.sh(81003,181,'2026-12-21',881), pg_temp.sh(81004,181,'2026-12-23',882),
  pg_temp.sh(81005,182,'2026-09-01',881), pg_temp.sh(81006,182,'2026-12-22',881), pg_temp.sh(81007,183,'2026-12-22',881);
set session_replication_role=origin;
create function pg_temp.mark(who int, id int, m boolean default true) returns text language plpgsql as $$ begin perform act(who);
  return err(format('select brewsip_attendance_no_show(%L,%L,%L)', u(id), m, '')); end $$;
create function pg_temp.day(d date, id int) returns jsonb language plpgsql as $$ begin perform act(83);
  return (select x->'no_show' from jsonb_array_elements(brewsip_attendance_day(u(981),d)->'shifts') x where x->>'assignment_id'=u(id)::text); end $$;
create function pg_temp.vio(emp int) returns text language sql as $$ select string_agg(to_char(incident_date,'DD/MM')||' '||(rule_snapshot->>'point_deduction')||' '||status, ', ' order by incident_date, created_at)
  from violation_records where employee_id=u(emp) $$;
create function pg_temp.sug(emp int) returns jsonb language sql as $$ select private.v1_raise_suggest(u(emp),'[]') $$;
create function pg_temp.inbox() returns int language plpgsql as $$ begin perform act(83);
  return (select (x->>'count')::int from jsonb_array_elements(brewsip_approval_inbox()->'items') x where x->>'kind'='attendance'); end $$;

select t('the page says what it would cost', pg_temp.day('2026-12-14',81001) @> '{"marked":false,"repeat":false,"points":15}');
select t('nothing offered before the shift is over', pg_temp.day('2026-12-23',81004)='null');
select t('staff may not mark', pg_temp.mark(81,81006) like 'Chỉ Quản lý%');
select t('Quản lý may not mark themselves', pg_temp.mark(83,81007)<>'NO ERROR');
select t('a shift that is not over is refused', pg_temp.mark(83,81004)='Ca này chưa kết thúc');
create temp table n0 as select pg_temp.inbox() n;
select t('marked', pg_temp.mark(83,81001)='NO ERROR');
select t('first time 15 points, approved at once', pg_temp.vio(181)='14/12 15 approved');
select t('gone from the to-do list', pg_temp.inbox()=(select n-1 from n0));
select t('second shift of that day is the same violation', pg_temp.mark(83,81002)='NO ERROR' and pg_temp.vio(181)='14/12 15 approved');
select t('taking one of the two back keeps the points', pg_temp.mark(83,81002,false)='NO ERROR' and pg_temp.vio(181)='14/12 15 approved');
select t('once does not block the raise suggestion', pg_temp.sug(181)->'no_show' is null);
select t('again within 3 months is offered as 30', pg_temp.day('2026-12-21',81003) @> '{"marked":false,"repeat":true,"points":30}');
select t('and costs 30', pg_temp.mark(83,81003)='NO ERROR' and pg_temp.vio(181)='14/12 15 approved, 21/12 30 approved');
select t('blocks the suggestion for 3 months, with the reason', pg_temp.sug(181)->>'level'='none' and pg_temp.sug(181)->'no_show'->>'until'='2027-03-21' and pg_temp.sug(181)->'missing'->>0 like 'Tự ý bỏ ca 2 lần%14/12/2026%21/12/2026%21/03/2027');
select t('a marked shift cannot be dropped from the schedule', (select act(83)) is null and err($q$select brewsip_schedule_save(u(981),'2026-12-21','[]')$q$) like '%Tự ý bỏ ca%');
update raise_settings set no_show_months=0 where true;
select t('0 months = no block', pg_temp.sug(181)->'no_show' is null);
update raise_settings set no_show_months=3 where true;
select t('Nghỉ có phép afterwards takes the points back', (select act(83)) is null and err($q$select brewsip_attendance_leave(u(81003),'Ốm, có giấy')$q$)='NO ERROR');
select t('… points and block are gone', pg_temp.vio(181)='14/12 15 approved, 21/12 30 rejected' and pg_temp.sug(181)->'no_show' is null);
select t('typing the hours takes them back too', (select act(83)) is null and err($q$select brewsip_attendance_fix(null,u(81001),u(981),null,null,'2026-12-14 07:00+07','2026-12-14 12:00+07','Quên quét')$q$)='NO ERROR');
select t('… and the mark is gone', pg_temp.vio(181)='14/12 15 rejected, 21/12 30 rejected' and (select no_show_violation_id is null from schedule_assignments where id=u(81001)));
select t('a worked shift is refused', pg_temp.mark(83,81001) like 'Ca này đã có giờ vào ca%');
select t('more than 3 months apart: first time again', pg_temp.mark(83,81005)='NO ERROR' and pg_temp.mark(83,81006)='NO ERROR' and pg_temp.vio(182)='01/09 15 approved, 22/12 15 approved');
select t('no block either', pg_temp.sug(182)->'no_show' is null);
select t('staff explain', (select act(82)) is null and err(format('select brewsip_explain_violation(%L,%L,%L)', id, 'Ngủ quên, điện thoại hết pin', updated_at))='NO ERROR') from violation_records where employee_id=u(182) and incident_date='2026-12-22';
set session_replication_role=replica; update violation_records set reported_by=u(1) where employee_id=u(182); set session_replication_role=origin;
select t('Quản lý accepts: no points, absence excused', (select act(83)) is null and err(format('select brewsip_violation_cancel(%L,%L,%L)', id, 'ok', updated_at))='NO ERROR') from violation_records where employee_id=u(182) and incident_date='2026-12-22';
select t('the shift shows it as excused', (select leave_reason like 'Chấp nhận giải trình%' and no_show_violation_id is null from schedule_assignments where id=u(81006)));
update raise_settings set levels='[{"key":"excellent","months":2,"avg_min":98,"month_min":98,"max_violations":0,"hourly_add":3000,"base_pct":12},{"key":"very_good","months":3,"avg_min":95,"month_min":90,"max_violations":null,"hourly_add":2000,"base_pct":8},{"key":"good","months":4,"avg_min":92,"month_min":85,"max_violations":null,"hourly_add":1000,"base_pct":4}]' where true;
select t('Owner changes the months', (select act(1)) is null and err($q$select brewsip_raise_settings_save((select to_jsonb(s)||'{"no_show_months":6}' from raise_settings s))$q$)='NO ERROR');
select t('… saved', (select no_show_months from raise_settings)=6);
select t('the app before this keeps the months', err($q$select brewsip_raise_settings_save((select to_jsonb(s)-'no_show_months' from raise_settings s))$q$)='NO ERROR');
select t('… saved', (select no_show_months from raise_settings)=6);
select 'done no-show.test';
