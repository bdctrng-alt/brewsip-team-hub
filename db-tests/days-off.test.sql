-- Notice about 3 days in a row without a shift, points for registering nothing (SQL 77). Clock: Wednesday 23/12/2026, so next week is 28/12.
-- People of their own: 41 staff at A, 42 staff at A and B, 43 Quản lý of A by role, 44 new, starts 01/01.
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(41,44) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(41,44) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(941),'OFF-A','OA'),(u(942),'OFF-B','OB');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type,start_date) select u(100+g),'E'||g,'N'||g,u(941),u(g),'full_time',case g when 44 then date '2027-01-01' end from generate_series(41,44) g;
insert into employee_store_links(employee_id,store_id,position,is_active,updated_by) values(u(142),u(942),'Barista',true,u(1));
insert into user_store_access(user_id,store_id,role) select u(g),u(941),case g when 43 then 'manager' else 'staff' end::app_role from generate_series(41,44) g;
insert into user_store_access(user_id,store_id,role) values(u(42),u(942),'staff');
insert into shift_types(id,store_id,name,start_time,end_time) values(u(841),u(941),'S','07:00','15:00'),(u(842),u(942),'S','07:00','15:00');
insert into shift_registrations(store_id,employee_id,work_date,shift_type_id,created_by) values(u(941),u(141),'2026-12-25',u(841),u(41));
set session_replication_role=origin;
create function pg_temp.ctx(who int, st int, emp int) returns jsonb language plpgsql as $$ begin perform act(who);
  return (select x from jsonb_array_elements(brewsip_schedule_week(u(st),'2026-12-28')->'off_context') x where x->>'employee_id'=u(emp)::text); end $$;
select t('Saturday and Sunday before count on into Monday', pg_temp.ctx(41,941,41+100)->>'from'='2026-12-26');
select t('without a shift the week before it starts on Monday', pg_temp.ctx(42,941,142)->>'from'='2026-12-28');
select t('never before the first working day', pg_temp.ctx(44,941,144)->>'from'='2027-01-01');
insert into shift_registrations(store_id,employee_id,work_date,shift_type_id,created_by) values(u(942),u(142),'2026-12-30',u(842),u(42));
select t('days at the other store count as registered', pg_temp.ctx(42,941,142)->'elsewhere'='["2026-12-30"]');
select t('staff get only their own line', (select act(42)) is null and jsonb_array_length(brewsip_schedule_week(u(941),'2026-12-28')->'off_context')=1);
select t('Quản lý get everyone but themselves', (select act(43)) is null and jsonb_array_length(brewsip_schedule_week(u(941),'2026-12-28')->'off_context')=3);
select t('saving with a gap is not stopped', (select act(41)) is null and err($q$select brewsip_registration_save(u(941),'2026-12-28',null,'[]')$q$)='NO ERROR');

-- No registration at all by the deadline costs points. The clock stays on Wednesday, so the deadline function is
-- moved: here next week closed yesterday evening.
select t('installed on Wednesday: this Friday counts', (select first_week from private.reg_miss_start)='2026-12-28');
select t('before the deadline nothing is filed', private.v1_reg_miss_run()=0);
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
insert into violation_rules(id,violation_code,violation_name,severity,point_deduction,store_id) values(u(641),'OFF1','Không đăng ký ca đúng hạn','V1',5,u(941));
update profiles set created_at='2026-12-01' where id in (select u(g) from generate_series(41,44) g);
delete from shift_registrations where work_date>='2026-12-28';
insert into shift_registrations(store_id,employee_id,work_date,shift_type_id,created_by) values(u(942),u(142),'2026-12-30',u(842),u(42));
insert into auth.users(id) values(u(45)),(u(46)); insert into profiles(id,full_name,created_at) values(u(45),'P45','2026-12-01'),(u(46),'P46',now()) on conflict (id) do update set created_at=excluded.created_at;
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) values(u(145),'E45','N45',u(941),u(45),'full_time'),(u(146),'E46','N46',u(941),u(46),'full_time');
insert into user_store_access(user_id,store_id,role) values(u(45),u(941),'staff'),(u(46),u(941),'staff');
insert into shift_registrations(store_id,employee_id,work_date,shift_type_id,created_by) values(u(941),u(145),'2026-12-28',u(841),u(45));
set session_replication_role=origin;
select t('staff are told the points before', (select act(41)) is null and brewsip_schedule_week(u(941),'2026-12-28')->'off_context'->0->>'miss_points'='5');
select set_config('request.jwt.claim.sub','',false);
create or replace function private.v1_reg_deadline(_week date) returns timestamptz language sql immutable set search_path to '' as $$ select ((_week-6)::timestamp at time zone 'Asia/Ho_Chi_Minh') - interval '1 second' $$;
select private.v1_reg_miss_run();
select t('only the one who registered nothing anywhere', (select string_agg(employee_id::text,',') from violation_records where violation_rule_id=u(641))=u(141)::text);
select t('approved, 5 points, dated the day of the deadline', exists(select 1 from violation_records where employee_id=u(141) and status='approved' and rule_snapshot->>'point_deduction'='5' and incident_date='2026-12-21' and description like 'Hệ thống tự ghi%'));
select t('running again does nothing', private.v1_reg_miss_run()=0);
-- SQL 123: asked before on Zalo = Quản lý cancels without an explanation, for these automatic reports only.
create function pg_temp.cancel(who int) returns text language plpgsql as $$ declare v violation_records; begin select * into v from violation_records where employee_id=u(141); perform act(who);
  return err(format('select brewsip_violation_cancel(%L,%L,%L)', v.id, 'Đã xin phép trước', v.updated_at)); end $$;
begin;
select t('the person cannot cancel their own', pg_temp.cancel(41)<>'NO ERROR');
select t('asked before: Quản lý cancels at once', pg_temp.cancel(43)='NO ERROR');
select t('… the points are gone, with the reason', exists(select 1 from violation_records where employee_id=u(141) and status='rejected' and decision_reason='Hủy trừ điểm: Đã xin phép trước'));
rollback;
begin;
delete from private.reg_miss_log;
select t('a report not filed by the app still needs the explanation', pg_temp.cancel(43) like '%chưa gửi giải trình%');
rollback;
select t('staff may explain it', (select act(41)) is null and err(format('select brewsip_explain_violation(%L,%L,%L)', id, 'Con ốm', updated_at))='NO ERROR') from violation_records where employee_id=u(141);
select t('Quản lý may cancel it', (select act(43)) is null and err(format('select brewsip_violation_cancel(%L,%L,%L)', id, 'ok', updated_at))='NO ERROR') from violation_records where employee_id=u(141);
select set_config('request.jwt.claim.sub','',false);
select t('a cancelled one does not come back', private.v1_reg_miss_run()=0);
delete from private.reg_miss_log; set session_replication_role=replica; update violation_rules set active=false where id=u(641); set session_replication_role=origin;
select t('rule switched off = no points', private.v1_reg_miss_run()=0);
select t('the app cannot start the run', not has_function_privilege('authenticated','private.v1_reg_miss_run(date)','execute'));
select 'done days-off.test';
