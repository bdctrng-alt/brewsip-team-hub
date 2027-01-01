-- The checklist follows the schedule (SQL 121). Clock: Wednesday 23/12/2026 10:00 (Vietnam). Store 66201: 6621, 6622 Nhân viên, 6623 Quản lý.
-- "Khung ca" is moved around 10:00 to let shifts end: hrs(sáng, chiều, tối, end).
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
insert into auth.users(id) select u(g) from unnest(array[6621,6622,6623]) g; insert into profiles(id,full_name) select u(g),'P'||g from unnest(array[6621,6622,6623]) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(66201),'SC','SC');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(100+g),'SC'||g,'N'||g,u(66201),u(g),'full_time' from unnest(array[6621,6622,6623]) g;
insert into user_store_access(user_id,store_id,role) values(u(6621),u(66201),'staff'),(u(6622),u(66201),'staff'),(u(6623),u(66201),'manager');
set session_replication_role=origin;
create function pg_temp.hrs(a time,b time,c time,d time) returns void language sql as $$
  insert into public.shift_types(id,store_id,name,start_time,end_time) values(public.u(662021),public.u(66201),'Ca Sáng',a,b),(public.u(662022),public.u(66201),'Ca Chiều',b,c),(public.u(662023),public.u(66201),'Ca Tối',c,d)
  on conflict(id) do update set start_time=excluded.start_time,end_time=excluded.end_time $$;
create function pg_temp.opened(p int default 6621) returns text language plpgsql as $$ begin perform public.act(p); perform public.brewsip_checklist_day(public.u(66201));
  return (select coalesce(string_agg(x,' ' order by x),'-') from (select distinct to_char(origin_date,'DD')||origin_slot x from public.checklist_tasks where store_id=public.u(66201)) z); end $$;
create function pg_temp.put(e int,d date,a time,b time,lv text default null) returns void language sql as $$
  insert into public.schedule_assignments(week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by,leave_reason) values(public.u(662031),public.u(66201),public.u(100+e),d,public.u(662021),'x',a,b,public.u(6623),lv) $$;
create function pg_temp.punch(e int,d date,a time,b time) returns void language sql as $$
  insert into public.attendance_records(store_id,employee_id,work_date,check_in_at,check_out_at) values(public.u(66201),public.u(100+e),d,private.v1_vn_ts(d,a),case when b is not null then private.v1_vn_ts(d,b) end) $$;
create function pg_temp.sk(l text) returns checklist_tasks language sql as $$ select * from public.checklist_tasks where store_id=public.u(66201) and label=l order by origin_date limit 1 $$;
create function pg_temp.sgo(p int,l text,a text,d jsonb default '{}') returns text language plpgsql as $$ begin perform public.act(p); perform public.brewsip_checklist_act((pg_temp.sk(l)).id,a,d); return 'OK'; exception when others then return sqlerrm; end $$;
create function pg_temp.clean() returns void language plpgsql as $$ begin set local session_replication_role=replica;
  delete from public.checklist_task_events where store_id=public.u(66201); delete from public.checklist_task_transfers where store_id=public.u(66201); delete from public.checklist_task_results where store_id=public.u(66201);
  delete from public.checklist_tasks where store_id=public.u(66201); delete from public.checklist_item_responses where store_id=public.u(66201); delete from public.checklist_shift_runs where store_id=public.u(66201);
  delete from public.schedule_assignments where store_id=public.u(66201); delete from public.attendance_records where store_id=public.u(66201); set local session_replication_role=origin; end $$;
create function pg_temp.bell(k text) returns int language plpgsql as $$ begin perform public.act(6623); return coalesce((select (x->>'count')::int from jsonb_array_elements(public.brewsip_approval_inbox()->'items') x where x->>'kind'=k and x->>'store_id'=public.u(66201)::text),0); end $$;
select pg_temp.hrs('07:00','12:00','18:00','23:00');
select act(6623);
insert into checklist_templates(id,store_id,name,kind,slot,items) select u(662040+n),u(66201),'SC '||s,'shift',s,jsonb_build_array(
    jsonb_build_object('id',u(662100+n*10),'label',s||' 1','required',true,'evidence_required',false),jsonb_build_object('id',u(662101+n*10),'label',s||' 2','required',true,'evidence_required',false),
    jsonb_build_object('id',u(662102+n*10),'label',s||' két','required',true,'evidence_required',false,'transferable',false,'assignee',u(6721)))
  from (values(1,'morning'),(2,'afternoon'),(3,'evening')) v(n,s);
set session_replication_role=replica; update checklist_templates set updated_at='2026-12-01' where store_id=u(66201); set session_replication_role=origin;
select t('no schedule ever made: opens as before', pg_temp.opened()='23afternoon 23evening 23morning');
select pg_temp.clean(); insert into schedule_weeks(id,store_id,week_start,status) values(u(662031),u(66201),'2026-12-21','published');
select t('nobody on the schedule: nothing opens', pg_temp.opened()='-');
select t('the page says so', (select bool_and(not (x->>'manned')::boolean) from (select act(6621)) a, jsonb_array_elements(brewsip_checklist_day(u(66201))->'slots') x));
begin; select pg_temp.put(6621,'2026-12-23','07:00','12:00'); select t('only ca sáng', pg_temp.opened()='23morning'); rollback;
begin; select pg_temp.put(6621,'2026-12-23','07:00','15:00'); select t('Full sáng opens sáng and chiều', pg_temp.opened()='23afternoon 23morning'); rollback;
begin; select pg_temp.put(6621,'2026-12-23','15:00','23:00'); select t('Full tối opens chiều and tối', pg_temp.opened()='23afternoon 23evening'); rollback;
begin; select pg_temp.put(6621,'2026-12-23','08:00','16:00'); select t('Hành chính opens sáng and chiều', pg_temp.opened()='23afternoon 23morning'); rollback;
begin; select pg_temp.put(6621,'2026-12-23','07:00','12:20'); select t('20 minutes into the next shift is not enough', pg_temp.opened()='23morning'); rollback;
begin; select pg_temp.put(6623,'2026-12-23','18:00','23:00'); select t('Quản lý alone in the shift counts', pg_temp.opened()='23evening'); rollback;
begin; select pg_temp.put(6621,'2026-12-23','07:00','12:00','ốm'); select t('the only one is on leave: closed', pg_temp.opened()='-'); rollback;
begin; update schedule_weeks set status='draft' where id=u(662031); select pg_temp.put(6621,'2026-12-23','07:00','12:00'); select t('draft schedule: closed until somebody comes', pg_temp.opened()='-');
  select pg_temp.punch(6621,'2026-12-23','07:00',null); select t('…then it opens', pg_temp.opened()='23morning'); rollback;
begin; select pg_temp.punch(6621,'2026-12-23','09:55',null); select t('not on the schedule, Vào ca opens the list', pg_temp.opened()='23morning'); rollback;
begin; select pg_temp.hrs('10:30','15:00','18:00','23:00'); select pg_temp.punch(6621,'2026-12-23','09:55',null); select t('…also half an hour early', pg_temp.opened()='23morning'); rollback;
begin; select pg_temp.punch(6621,'2026-12-23','07:00','07:10'); select t('in and out at once is nobody', pg_temp.opened()='-'); rollback;
-- Scheduled first, closed later
begin; select pg_temp.put(6621,'2026-12-23','07:00','23:00'); select t('all three open', pg_temp.opened()='23afternoon 23evening 23morning');
  set local session_replication_role=replica; delete from schedule_assignments where store_id=u(66201); set local session_replication_role=origin;
  select t('shifts taken off', pg_temp.opened()='-'); select t('…all closed, nothing kept', not exists(select 1 from checklist_shift_runs where store_id=u(66201)) and not exists(select 1 from checklist_task_results where store_id=u(66201)));
  select pg_temp.put(6621,'2026-12-23','07:00','12:00'); select t('put back: opens again', pg_temp.opened()='23morning' and (pg_temp.sk('morning 1')).status='pending'); rollback;
begin; select pg_temp.put(6621,'2026-12-23','07:00','12:00'); select t('opened', pg_temp.opened()='23morning'); select pg_temp.hrs('05:00','07:00','09:00','09:59');
  update schedule_assignments set start_time='05:00',end_time='07:00' where store_id=u(66201);
  select t('over, nobody came: waits for Quản lý', pg_temp.opened()='23morning' and pg_temp.bell('checklist_review')=3);
  update schedule_assignments set leave_reason='Quán nghỉ' where store_id=u(66201);
  select t('Nghỉ có phép afterwards: nothing left to conclude', pg_temp.opened()='-' and pg_temp.bell('checklist_review')=0); rollback;
begin; select pg_temp.put(6621,'2026-12-23','07:00','12:00'); select pg_temp.opened(); select t('done one', pg_temp.sgo(6621,'morning 1','done')='OK');
  set local session_replication_role=replica; delete from schedule_assignments where store_id=u(66201); set local session_replication_role=origin;
  select t('work somebody did: the running list stays whole', pg_temp.opened()='23morning' and (select count(*)=3 from checklist_tasks where store_id=u(66201)));
  select pg_temp.hrs('05:00','07:00','09:00','09:59'); select pg_temp.opened();
  select t('…when over, only the done task is kept', (select string_agg(label,',')='morning 1' from checklist_tasks where store_id=u(66201)) and pg_temp.bell('checklist_review')=0); rollback;
-- Work left from the day before, over a closed day
begin; select pg_temp.hrs('05:00','07:00','09:00','09:59'); update schedule_weeks set week_start='2026-12-14' where id=u(662031);
  select pg_temp.put(6621,'2026-12-20','09:00','09:59'); select pg_temp.punch(6621,'2026-12-20','09:00','09:59');
  insert into checklist_shift_runs(store_id,template_id,run_date,shift,kind,template_snapshot,created_by) values(u(66201),u(662043),'2026-12-20','SC evening · Ca tối','shift','{}',u(6623));
  select t('left from 20/12, closed 21-23: still there', pg_temp.opened()='20evening' and (pg_temp.sk('evening 1')).stopped_at is null and (pg_temp.sk('evening 1')).holder_date='2026-12-24');
  select t('one hand-over on record, none for the closed days', (select count(*)=1 from checklist_task_transfers m where m.task_id=(pg_temp.sk('evening 1')).id) and (pg_temp.sk('evening 1')).carry_count=1);
  select t('not "quá 1 ngày" while closed', pg_temp.bell('checklist_stuck')=0 and pg_temp.bell('checklist_review')=3);
  select t('the page gets the closed days', (select (x->>'closed_days')::int=3 from (select act(6623)) a, jsonb_array_elements(brewsip_checklist_backlog(u(66201),'2026-12-20','2026-12-23')->'tasks') x where x->>'label'='evening 1'));
  select pg_temp.punch(6622,d::date,'05:00','07:00') from generate_series(date '2026-12-21','2026-12-22','1 day') d;
  select t('with people there it is late', pg_temp.bell('checklist_stuck')=2); rollback;
-- Hủy, one and many
begin; select pg_temp.put(6621,'2026-12-23','05:00','09:59'); select pg_temp.hrs('05:00','07:00','09:00','09:59'); select t('nine wait', pg_temp.opened()='23afternoon 23evening 23morning' and pg_temp.bell('checklist_review')=9);
  select t('staff cannot cancel', pg_temp.sgo(6621,'morning 1','cancel') like 'Chỉ Quản lý%');
  select t('Hủy without a reason', pg_temp.sgo(6623,'morning 1','cancel')='OK' and (pg_temp.sk('morning 1')).status='cancelled' and (pg_temp.sk('morning 1')).review_status='none' and pg_temp.bell('checklist_review')=8);
  select act(6621); select t('staff cannot do many: '||e, e like 'Chỉ Quản lý%') from err($$select brewsip_checklist_act_many(array(select id from checklist_tasks where store_id=u(66201)),'cancel')$$) e;
  select act(6623); select t('wrong action refused', err($$select brewsip_checklist_act_many(array[u(1)],'subjective')$$) like 'Chọn từ 1%' and err($$select brewsip_checklist_act_many('{}','cancel')$$) like 'Chọn từ 1%');
  select t('many cancelled, the one before is counted as left', j->>'done'='2' and j->>'left'='1' and j->>'why'='Việc này không còn mở') from (select brewsip_checklist_act_many(array(select id from checklist_tasks where store_id=u(66201) and origin_slot='morning'),'cancel') j) z;
  select t('many without fault', (brewsip_checklist_act_many(array(select id from checklist_tasks where store_id=u(66201) and origin_slot='afternoon'),'objective')->>'done')='3'); select t('…all of them', (select bool_and(review_status='objective') from checklist_tasks where store_id=u(66201) and origin_slot='afternoon'));
  select t('many done but not ticked', (brewsip_checklist_act_many(array(select id from checklist_tasks where store_id=u(66201) and origin_slot='evening'),'done')->>'done')='3'); select t('…all of them', (select bool_and(status='completed') from checklist_tasks where store_id=u(66201) and origin_slot='evening'));
  select t('the bell is empty', pg_temp.bell('checklist_review')=0); rollback;
select 'done checklist-schedule';
