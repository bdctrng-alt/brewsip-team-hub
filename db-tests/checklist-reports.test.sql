-- Checklist and biên bản (SQL 97). Clock: Wednesday 23/12/2026 10:00. Store 5981: 281, 282 Nhân viên, 283 Quản lý, 284 Trưởng ca, 285 Nhân viên elsewhere.
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(281,285) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(281,285) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(5981),'CR','CR'),(u(5982),'CS','CS');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(100+g),'E'||g,'N'||g,u(case g when 285 then 5982 else 5981 end),u(g),'full_time' from generate_series(281,285) g;
insert into user_store_access(user_id,store_id,role) select u(g),u(case g when 285 then 5982 else 5981 end),case g when 283 then 'manager' when 284 then 'shift_leader' else 'staff' end::app_role from generate_series(281,285) g;
insert into violation_rules(id,violation_code,violation_name,severity,point_deduction,store_id,checklist_fault) values
  (u(5681),'CR1','Tick xong nhưng chưa làm','V2',5,u(5981),'ticked'),(u(5682),'CR2','Không làm xong việc trong checklist','V1',3,u(5981),'undone');
insert into shift_types(id,store_id,name,start_time,end_time) values(u(5881),u(5981),'Ca Sáng','07:00','12:00'),(u(5882),u(5981),'Ca Chiều','12:00','18:00'),(u(5883),u(5981),'Ca Tối','18:00','23:00');
insert into schedule_weeks(id,store_id,week_start,status) values(u(98103),u(5981),'2026-12-21','published');
select always_manned(98103,5981);
insert into schedule_assignments(week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by) select u(98103),u(5981),u(100+g),'2026-12-23',u(5881),'x','07:00','18:00',u(283) from unnest(array[281,282]) g;
set session_replication_role=origin;
create function pg_temp.k(l text) returns checklist_tasks language sql as $$ select * from public.checklist_tasks where store_id=public.u(5981) and label=l limit 1 $$;
create function pg_temp.go(p int,l text,a text,d jsonb default '{}') returns text language plpgsql as $$ begin perform public.act(p); perform public.brewsip_checklist_act((pg_temp.k(l)).id,a,d); return 'OK'; exception when others then return sqlerrm; end $$;
create function pg_temp.vio(emp int) returns text language sql as $$ select coalesce(string_agg((rule_snapshot->>'point_deduction')||' '||status, ', ' order by created_at, id),'') from violation_records where employee_id=u(emp) $$;
-- "checklist score / violation points / KPI"
create function pg_temp.kpi(emp int) returns text language sql as $$ select coalesce(x->>'checklist_score','-')||' '||(x->>'violation_points')||' '||(x->>'kpi_score') from jsonb_array_elements(private.v1_kpi_people(u(5981),'2026-12')) x where x->>'employee_id'=u(100+emp)::text $$;
create function pg_temp.log(who int) returns jsonb language plpgsql as $$ begin perform act(who); return brewsip_checklist_backlog(u(5981),'2026-12-01','2026-12-31'); end $$;
create function pg_temp.line(l text) returns jsonb language sql as $$ select x from jsonb_array_elements(pg_temp.log(283)->'tasks') x where x->>'label'=l $$;
create function pg_temp.i(n int,l text,m jsonb default '{}') returns jsonb language sql as $$ select jsonb_build_object('id',u(n),'label',l,'required',true,'evidence_required',false)||m $$;
select act(283);
insert into checklist_templates(id,store_id,name,kind,slot,items) values
 (u(98151),u(5981),'Ca sáng','shift','morning',jsonb_build_array(pg_temp.i(98101,'Xả đá'),pg_temp.i(98102,'Lau quầy'),pg_temp.i(98103,'Đếm két'),pg_temp.i(98104,'Rửa máy'),pg_temp.i(98105,'Cân bột'))),
 (u(98152),u(5981),'Ca chiều','shift','afternoon',jsonb_build_array(pg_temp.i(98106,'Bổ sung ly')));
select t('points only for a manager', (select brewsip_checklist_day(u(5981))->'report_rules') @> '{"ticked":5,"undone":3}'); select act(281); select t('…not for staff', brewsip_checklist_day(u(5981))->'report_rules'='null');
select t('ticks', pg_temp.go(281,'Xả đá','done')='OK' and pg_temp.go(282,'Lau quầy','done')='OK' and pg_temp.go(281,'Bổ sung ly','done')='OK' and pg_temp.go(283,'Rửa máy','done')='OK');
select t('all done = 100', pg_temp.kpi(281)='100.00 0 100.00');
select t('staff and Trưởng ca cannot report', pg_temp.go(282,'Xả đá','reject','{"note":"x","report":true}') like '%Quản lý%' and pg_temp.go(284,'Xả đá','reject','{"note":"x","report":true}') like '%Quản lý%' and pg_temp.vio(381)='');
select t('needs a note', pg_temp.go(283,'Xả đá','reject','{"report":true}') like '%Ghi lý do%');
select t('not about oneself', pg_temp.go(283,'Rửa máy','reject','{"note":"x","report":true}') like '%chính mình%');
-- without a report: as before, the whole shift
select t('không đạt without a report', pg_temp.go(283,'Lau quầy','reject','{"note":"Chưa sạch"}')='OK' and pg_temp.vio(382)='' and pg_temp.kpi(281)=pg_temp.kpi(282) and pg_temp.kpi(281) not like '100.00%');
select t('done again and accepted', pg_temp.go(282,'Lau quầy','done')='OK' and pg_temp.go(283,'Lau quầy','review','{"decision":"objective"}')='OK' and pg_temp.kpi(281)='100.00 0 100.00');
-- Owner: 100 − 5 = 95
select t('ticked but not done: filed', pg_temp.go(283,'Xả đá','reject','{"note":"Thùng còn nước","report":true}')='OK' and pg_temp.vio(381)='5 approved');
select t('exactly 95, colleague untouched', pg_temp.kpi(281)='100.00 5 95.00' and pg_temp.kpi(282)='100.00 0 100.00');
select t('says what happened', (select description like 'Đã tick xong việc "Xả đá" lúc 10:0% 23/12%Thùng còn nước' and incident_date='2026-12-23' and reported_by=u(283) from violation_records where employee_id=u(381)));
select t('open again, a fault of the person who ticked', k.status='pending' and k.review_status='subjective' and k.done_by is null and (select assigned_to=u(381) from checklist_task_results where run_id=k.run_id and item_id=k.item_id)) from pg_temp.k('Xả đá') k;
select t('manager sees the report on the card', pg_temp.line('Xả đá')->'reports'='[{"name":"N281","points":5,"status":"approved"}]' and pg_temp.line('Xả đá')->'crew' @> to_jsonb(array[u(381),u(382)]));
select act(282); select t('staff history has no points', brewsip_checklist_task_history((pg_temp.k('Xả đá')).id)::text not like '%biên bản%');
select t('people to choose: not oneself, not elsewhere', (select array_agg(x->>'name' order by x->>'name')=array['N281','N282','N284'] from jsonb_array_elements(pg_temp.log(283)->'people') x));
-- report cancelled some other way = the ordinary fault, only for the person who ticked
begin; set local session_replication_role=replica; update violation_records set status='rejected' where employee_id=u(381); set local session_replication_role=origin;
select t('report cancelled: the ordinary fault again, not for the colleague', split_part(pg_temp.kpi(281),' ',1)::numeric<100 and split_part(pg_temp.kpi(281),' ',2)='0' and pg_temp.kpi(282)='100.00 0 100.00'); rollback;
select t('no fault after all: points back', pg_temp.go(283,'Xả đá','review','{"decision":"objective"}')='OK' and pg_temp.vio(381)='5 rejected' and pg_temp.kpi(281)='100.00 0 100.00');
-- ticked early for another shift: that shift is not to blame, the person is
select t('early tick reported', pg_temp.go(283,'Bổ sung ly','reject','{"note":"Kệ trống","report":true}')='OK' and pg_temp.vio(381)='5 rejected, 5 approved' and (pg_temp.k('Bổ sung ly')).review_status='none');
select t('…for the shift it was ticked in', (select slot='morning' from checklist_task_reports where task_id=(pg_temp.k('Bổ sung ly')).id));
-- "Tính lỗi" with a report; the shift ends
update shift_types set start_time='06:00',end_time='07:00' where id=u(5881); update shift_types set start_time='07:00' where id=u(5882);
select act(283); select brewsip_checklist_day(u(5981)) is not null;
select t('waiting', (pg_temp.k('Đếm két')).review_status='pending');
select t('without a report: as before', pg_temp.go(283,'Cân bột','review','{"decision":"subjective","note":"Có thời gian"}')='OK' and pg_temp.vio(382)='');
create temp table before as select pg_temp.kpi(282) k;
select t('somebody from elsewhere refused', pg_temp.go(283,'Đếm két','review',jsonb_build_object('decision','subjective','note','x','report_employee',u(385))) like '%cửa hàng này%' and (pg_temp.k('Đếm két')).review_status='pending');
select t('manager not about themselves', pg_temp.go(283,'Đếm két','review',jsonb_build_object('decision','subjective','note','x','report_employee',u(383))) like '%chính mình%');
select t('tính lỗi with a report: 3 points', pg_temp.go(283,'Đếm két','review',jsonb_build_object('decision','subjective','note','Bỏ về','report_employee',u(382)))='OK' and pg_temp.vio(382)='3 approved');
select t('only the points of the report', split_part(pg_temp.kpi(282),' ',1)=split_part(k,' ',1) and split_part(pg_temp.kpi(282),' ',2)='3') from before;
select t('not twice for one person', pg_temp.go(283,'Đếm két','review',jsonb_build_object('decision','subjective','note','Bỏ về','report_employee',u(382))) like '%Đã có biên bản%' and pg_temp.vio(382)='3 approved');
select t('a second person is possible', pg_temp.go(283,'Đếm két','review',jsonb_build_object('decision','subjective','note','Bỏ về','report_employee',u(381)))='OK' and pg_temp.vio(381) like '%3 approved');
select t('ignored with "không tính lỗi", which cancels both', pg_temp.go(283,'Đếm két','review',jsonb_build_object('decision','objective','report_employee',u(381)))='OK' and pg_temp.vio(382)='3 rejected' and pg_temp.vio(381)='5 rejected, 5 approved, 3 rejected');
-- shift bonus: that shift only
select t('hits its own shift only', private.v1_violation_hits_slot(r.violation_id,u(5981),'morning') and not private.v1_violation_hits_slot(r.violation_id,u(5981),'evening')) from checklist_task_reports r where r.kind='ticked' limit 1;
-- rule off, month closed
select act(283); update violation_rules set active=false where id=u(5682);
select t('rule off: says where, nothing saved', pg_temp.go(283,'Đếm két','review',jsonb_build_object('decision','subjective','note','x','report_employee',u(382))) like '%Danh sách lỗi%' and (pg_temp.k('Đếm két')).review_status='objective' and brewsip_checklist_day(u(5981))->'report_rules'->'undone'='null');
set role authenticated; select t('table closed', err('select * from checklist_task_reports') like '%permission denied%'); reset role;
select 'done checklist-reports';
