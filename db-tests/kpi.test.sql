-- KPI with the crew taken from attendance (SQL 63) and with điểm chủ động (SQL 64), on its own store F (906).
-- 4 = Quản lý, 11 = Trưởng ca, 6, 9 and 10 = Nhân viên. Clock = 23/12/2026 10:00 in Vietnam. Shifts 7-12-18-23.
set session_replication_role=replica;
insert into stores(id,store_code,store_name) values(u(906),'STORE-F','F');
insert into user_store_access(user_id,store_id,role) values(u(4),u(906),'manager'),(u(6),u(906),'staff'),(u(9),u(906),'staff'),(u(10),u(906),'staff'),(u(11),u(906),'shift_leader');
insert into employee_store_links(employee_id,store_id,position,is_active,updated_by) select u(100+g),u(906),'Barista',true,u(1) from unnest(array[4,6,9,10,11]) g;
insert into shift_types(id,store_id,name,start_time,end_time) values(u(8861),u(906),'Ca Sáng','07:00','12:00'),(u(8862),u(906),'Ca Chiều','12:00','18:00'),(u(8863),u(906),'Ca Tối','18:00','23:00');
insert into schedule_weeks(id,store_id,week_start,status) values(u(90761),u(906),'2026-12-07','published'),(u(90762),u(906),'2026-12-14','draft'),(u(90763),u(906),'2026-12-21','published');
select always_manned(90761,906);
-- A list of one shift, all its tasks missed and concluded "Tính lỗi" (Đ = done by p).
create function mk(r int,d date,sl text,labels text[],p int default null) returns void language sql as $$
  insert into public.checklist_shift_runs(id,store_id,kind,status,run_date,shift,template_snapshot,template_id,template_version_id,created_by)
    select public.u(r),public.u(906),'shift','open',d,sl,jsonb_build_object('name',sl,'items',(select jsonb_agg(jsonb_build_object('id',public.u(r*10+i::int),'label',l,'required',true,'evidence_required',false)) from unnest(labels) with ordinality x(l,i))),x.template_id,x.template_version_id,public.u(4)
    from (select * from public.checklist_shift_runs where store_id=public.u(904) limit 1) x;
  insert into public.checklist_tasks(store_id,run_id,template_id,item_id,sort_order,label,required,evidence_required,transferable,origin_date,origin_slot,due_at,holder_date,holder_slot,status,review_status,done_by,done_at,done_date,done_slot,created_by)
    select public.u(906),public.u(r),q.template_id,public.u(r*10+i::int),i,l,true,false,true,d,sl,now(),d,sl,
      case when l like 'Đ%' then 'completed' else 'pending' end,case when l like 'Đ%' then 'none' else 'subjective' end,case when l like 'Đ%' then public.u(p) end,case when l like 'Đ%' then now() end,case when l like 'Đ%' then d end,case when l like 'Đ%' then sl end,public.u(4)
    from public.checklist_shift_runs q, unnest(labels) with ordinality x(l,i) where q.id=public.u(r) $$;
create function att(e int,d date,i text,o text,s_end time default null) returns void language sql as $$
  insert into public.attendance_records(id,store_id,employee_id,work_date,shift_name,sched_end,check_in_at,check_out_at) values(gen_random_uuid(),public.u(906),public.u(100+e),d,'x',s_end,(d+i::time) at time zone 'Asia/Ho_Chi_Minh',(d+o::time) at time zone 'Asia/Ho_Chi_Minh') $$;
create function rost(e int,d date,w int,a time,b time) returns void language sql as $$
  insert into public.schedule_assignments(id,week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by) values(gen_random_uuid(),public.u(w),public.u(906),public.u(100+e),d,public.u(8861),'x',a,b,public.u(4)) $$;
create function crew_of(r int) returns uuid[] language sql as $$ select array(select unnest(people) order by 1) from private.v1_cl_crew(public.u(906),'2026-12-01','2026-12-31') where run_id=public.u(r) $$;
create function kpi(e int,k text) returns numeric language sql as $$ select (x->>k)::numeric from jsonb_array_elements(private.v1_kpi_people(public.u(906),'2026-12')) x where x->>'employee_id'=public.u(100+e)::text $$;

-- 63. Who worked the shift
select mk(96001,'2026-12-08','morning',array['Đ lau quầy','Rửa máy'],6), mk(96002,'2026-12-08','afternoon',array['Pha trà']), mk(96003,'2026-12-09','morning',array['Đ mở cửa'],9), mk(96004,'2026-12-10','afternoon',array['Kiểm kho']),
  mk(96005,'2026-12-15','morning',array['Đ xếp ly','Lau sàn'],9), mk(96006,'2026-12-11','evening',array['Đ đóng cửa'],10), mk(96007,'2026-12-11','morning',array['Rửa sàn']), mk(96008,'2026-12-11','afternoon',array['Lau tủ']);
-- 8/12: 6 sáng, 11 Full sáng (7-14:30), 9 twenty minutes only, 4 is a manager; the schedule names 10, who did not come.
select att(6,'2026-12-08','06:55','12:05'), att(11,'2026-12-08','06:58','14:30'), att(9,'2026-12-08','11:40','12:00'), att(4,'2026-12-08','07:00','18:00'), rost(10,'2026-12-08',90761,'07:00','12:00');
-- 9/12: nobody punched, 6 and 9 are on the published schedule. 10/12: nobody known. 15/12: only a draft schedule.
select rost(6,'2026-12-09',90761,'07:00','12:00'), rost(9,'2026-12-09',90761,'07:00','14:30'), rost(6,'2026-12-15',90762,'07:00','12:00');
-- 11/12: 9 came in for sáng off the schedule and forgot Ra ca; 10 punched tối but a manager recorded 6.
select att(9,'2026-12-11','07:00',null), att(10,'2026-12-11','18:00','23:00');
insert into shift_run_details(run_id,store_id,staff_ids,entered_by) values(u(96006),u(906),array[u(106)],u(4));
set session_replication_role=origin;
select t('crew = who punched in, not the schedule, no manager, no short visit', crew_of(96001)=array[u(106),u(111)]);
select t('Full sáng also belongs to chiều', crew_of(96002)=array[u(111)]);
select t('no punch: the published schedule', crew_of(96003)=array[u(106),u(109)]);
select t('nobody known, draft schedule does not count', crew_of(96004)='{}' and crew_of(96005)='{}');
select t('a recorded crew wins', crew_of(96006)=array[u(106)]);
select t('forgotten Ra ca: only the shift they came in', crew_of(96007)=array[u(109)] and crew_of(96008)='{}');
select t('KPI counts without anybody picking names: N6 3 of 4, N9 2 of 3 + own tick', kpi(6,'tasks_assigned')=4 and kpi(6,'tasks_done')=3 and kpi(9,'tasks_assigned')=3 and kpi(9,'tasks_done')=2 and kpi(11,'tasks_assigned')=3 and kpi(11,'tasks_done')=1);
select t('nobody worked: no score', kpi(10,'tasks_assigned')=0);
select act(4);
select t('Báo cáo names the same people', (select bool_and((x->>'assigned')::int=kpi(right(x->>'id',3)::int-100,'tasks_assigned')) and count(*)=3 from jsonb_array_elements(brewsip_checklist_report('2026-12-01','2026-12-31',u(906))->'people') x));
select t('missed work of an unknown crew is listed to fill in', jsonb_path_exists(brewsip_checklist_report('2026-12-01','2026-12-31',u(906)),'$.no_crew[*] ? (@.slot=="afternoon" && @.date=="2026-12-10")'));
select act(11);
select t('Trưởng ca does not grade shared work of their own shift '||e, e<>'NO ERROR' and e not like '%Việc tồn đọng%') from err(format($$select brewsip_task_result_save(u(96001),u(960011),null,'done',null)$$)) e;
-- Shift bonus: a row with only the revenue is enough.
set session_replication_role=replica;
insert into shift_run_details(run_id,store_id,shift_revenue,entered_by) values(u(96003),u(906),5000000,u(4)),(u(96001),u(906),5000000,u(4));
select sync_rev();
insert into monthly_timesheets(store_id,employee_id,month,hours,ot_hours,entered_by) values(u(906),u(106),'2026-12',100,0,u(4)),(u(906),u(109),'2026-12',100,0,u(4)),(u(906),u(111),'2026-12',100,0,u(4));
insert into violation_records(store_id,employee_id,violation_rule_id,incident_date,description,status,reported_by,rule_snapshot) values(u(906),u(106),u(601),'2026-12-20','x','approved',u(4),'{"violation_name":"x","point_deduction":5}');
set session_replication_role=origin;
-- 85: the shift bonus counts from 01/01/2027 (checked in checklist.test); move that date back so these December shifts still test its rules (test only).
do $$ begin execute replace(pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure), $q$DATE '2027-01-01'$q$, $q$DATE '2026-12-01'$q$); end $$;
create function pay(e int,k text) returns numeric language sql as $$ select (x->>k)::numeric from jsonb_array_elements(private.v1_bonus_compute(public.u(906),'2026-12')->'people') x where x->>'employee_id'=public.u(100+e)::text $$;
select t('shift bonus kept, crew by itself', pay(6,'shift_bonus')=50000 and pay(9,'shift_bonus')=50000 and pay(11,'shift_bonus')=0);
-- 89: a repeat no-show that month = no fund share and no shift bonus; the birthday stays.
begin;
set local session_replication_role=replica;
insert into violation_records(store_id,employee_id,violation_rule_id,incident_date,description,status,reported_by,rule_snapshot) values(u(906),u(109),u(601),'2026-12-05','x','approved',u(4),'{"violation_name":"Tự ý bỏ ca (tái phạm)","point_deduction":30}');
select t('89: repeat no-show loses the shift bonus, the others keep theirs', pay(9,'shift_bonus')=0 and pay(6,'shift_bonus')=50000 and pay(9,'revenue_bonus')=0 and pay(9,'performance_bonus')=0
  and (select bool_and(s->>'reason'='Tái phạm tự ý bỏ ca trong tháng') from jsonb_array_elements(private.v1_bonus_compute(u(906),'2026-12')->'people') x, jsonb_array_elements(x->'shift_awards') s where x->>'employee_id'=u(109)::text));
rollback;

-- 64. KPI = checklist - violations + điểm chủ động
create function give(p int,n int,e int,pts int) returns text language plpgsql as $$ begin perform public.act(p); perform public.brewsip_initiative_award(public.u(n),public.u(906),public.u(100+e),'2026-12-22','morning','extra_cleaning','Lau kho',pts); return 'OK'; exception when others then return sqlerrm; end $$;
select t('before: 75 - 5', kpi(6,'kpi_score')=70);
select t('points given', give(4,96101,6,8)='OK' and give(4,96102,6,2)='OK' and kpi(6,'initiative_points')=10 and kpi(6,'kpi_score')=80);
select act(4); select t('taken back '||e, e='NO ERROR' and kpi(6,'kpi_score')=78) from err($$select brewsip_initiative_revoke(u(96102))$$) e;
set session_replication_role=replica; update checklist_tasks set review_status='objective' where store_id=u(906) and review_status='subjective'; set session_replication_role=origin;
select t('over 100', give(4,96103,9,10)='OK' and kpi(9,'checklist_score')=100 and kpi(9,'kpi_score')=110 and kpi(6,'kpi_score')=103);
select t('band 105 is in new settings', (select column_default from information_schema.columns where table_name='bonus_settings' and column_name='coef_bands') like '%105%1.1%');
select t('without the band the coefficient stays 1', private.v1_kpi_coef(110,'[{"min":95,"coef":1},{"min":60,"coef":0.5}]')=1);
update bonus_settings set coef_bands='[{"min":105,"coef":1.1},{"min":95,"coef":1},{"min":60,"coef":0.5}]' where store_id is null;
select t('105 and more = 1.1, 103 = 1', kpi(9,'coef')=1.1 and kpi(6,'coef')=1);
select t('fund full: shared in proportion 1 : 1.1 : 1, never above the fund', pay(9,'performance_bonus')=354839 and pay(6,'performance_bonus')=322580 and pay(11,'performance_bonus')=322581 and (private.v1_bonus_compute(u(906),'2026-12')->>'performance_paid')::int=1000000);
select t('money left over pays the extra, others keep theirs', private.v1_split_fund(1000000,'[{"id":"a","hours":100,"coef":1.1,"eligible":true},{"id":"b","hours":100,"coef":0.5,"eligible":true}]')='{"a":550000,"b":250000}');
select t('coefficient 1 as before', private.v1_split_fund(1000000,'[{"id":"a","hours":100,"coef":1,"eligible":true},{"id":"b","hours":300,"coef":0.5,"eligible":true},{"id":"c","hours":100,"coef":1,"eligible":false}]')='{"a":200000,"b":300000,"c":0}');
-- What the staff member gets
set session_replication_role=replica; update attendance_records set pay_by=u(4),check_out_at=coalesce(check_out_at,check_in_at+interval '5 hours') where store_id=u(906); set session_replication_role=origin;
select act(9);
create temp table my as select x from jsonb_array_elements(brewsip_my_kpi_month('2026-12')) x where x->>'store_id'=u(906)::text;
select t('staff: 100, coefficient 1, no band over 100, no word', (x->>'kpi_score')::numeric=100 and (x->>'coef')::numeric=1 and x::text !~* 'initiative|chủ động|105|1\.1|110') from my;
select t('staff: settings without the band', brewsip_bonus_settings(u(906))::text !~ '105' and brewsip_bonus_settings()::text !~ '105');
select act(4); select t('manager: settings with the band', brewsip_bonus_settings(u(906))::text ~ '105');
select t('sheet saved with 1.1 '||e, e='NO ERROR') from err($$select brewsip_bonus_sheet_save(u(906),'2026-12',true)$$) e;
select t('month sent: no points in or out', give(4,96104,9,1) like '%đã gửi duyệt%' and err($$select brewsip_initiative_revoke(u(96103))$$) like '%đã gửi duyệt%');
set session_replication_role=replica; update monthly_bonus_sheets set status='approved' where store_id=u(906); set session_replication_role=origin;
select act(9); select t('staff: approved sheet has no word either, money is the real one', s->>'view'='self' and s->'sheet'->'lines'->0->>'performance_bonus'='354839' and (s->'sheet'->'lines'->0->>'kpi_score')::numeric=100
  -- Random ids and times left out: they hold a 105 of their own now and then.
  and regexp_replace(s::text,'[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|\d{4}-\d\d-\d\dT[0-9:.]+','','g') !~* 'initiative|chủ động|105|"coef": 1\.1')
  from jsonb_array_elements(brewsip_bonus_month('2026-12',u(906))) s;
select act(1); select t('Owner may save 1.1, not 2 '||a, a='NO ERROR' and b like '%1,5%') from err($$select brewsip_bonus_settings_save((select to_jsonb(s) from bonus_settings s where store_id is null))$$) a, err($$select brewsip_bonus_settings_save((select to_jsonb(s)||'{"coef_bands":[{"min":105,"coef":2}]}' from bonus_settings s where store_id is null))$$) b;
select 'done kpi';
