-- Fixed points per task (SQL 98). Runs after checklist-reports. Clock: Wednesday 23/12/2026. Store 5991: 291, 292 Nhân viên, 293 Quản lý, 294 Owner.
-- The clock cannot reach 2027 here, so January is made by moving the finished December tasks one month on.
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(291,294) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(291,294) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(5991),'CP','CP');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(100+g),'E'||g,'N'||g,u(5991),u(g),'full_time' from generate_series(291,293) g;
insert into user_store_access(user_id,store_id,role) select u(g),u(5991),case g when 293 then 'manager' else 'staff' end::app_role from generate_series(291,293) g;
insert into user_roles(user_id,role) values(u(294),'owner');
insert into violation_rules(id,violation_code,violation_name,severity,point_deduction,store_id,checklist_fault) values
  (u(5691),'CP1','Tick xong nhưng chưa làm','V2',5,u(5991),'ticked'),(u(5692),'CP2','Không làm xong việc trong checklist','V1',3,u(5991),'undone');
insert into shift_types(id,store_id,name,start_time,end_time) values(u(5891),u(5991),'Ca Sáng','07:00','12:00'),(u(5892),u(5991),'Ca Chiều','12:00','18:00'),(u(5893),u(5991),'Ca Tối','18:00','23:00');
insert into schedule_weeks(id,store_id,week_start,status) values(u(98203),u(5991),'2026-12-21','published');
select always_manned(98203,5991);
insert into schedule_assignments(week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by) select u(98203),u(5991),u(100+g),'2026-12-23',u(5891),'x','07:00','12:00',u(293) from unnest(array[291,292]) g;
set session_replication_role=origin;
create function pg_temp.pk(l text) returns checklist_tasks language sql as $$ select * from public.checklist_tasks where store_id=public.u(5991) and label=l order by origin_date desc limit 1 $$;
create function pg_temp.pgo(p int,l text,a text,d jsonb default '{}') returns text language plpgsql as $$ begin perform public.act(p); perform public.brewsip_checklist_act((pg_temp.pk(l)).id,a,d); return 'OK'; exception when others then return sqlerrm; end $$;
create function pg_temp.pp(emp int,m text) returns jsonb language sql as $$ select x from jsonb_array_elements(private.v1_kpi_people(u(5991),m)) x where x->>'employee_id'=u(100+emp)::text $$;
create function pg_temp.pkpi(emp int,m text) returns text language sql as $$ select concat_ws(' ',(x->>'checklist_score')::float,coalesce(x->>'checklist_lost','%'),x->>'violation_points',(x->>'kpi_score')::float) from pg_temp.pp(emp,m) x $$;
create function pg_temp.pcfg(m jsonb) returns text language plpgsql as $$ begin perform public.act(294); perform public.brewsip_bonus_settings_save(private.v1_bonus_settings(u(5991))||m); return 'OK'; exception when others then return sqlerrm; end $$;
select act(293);
insert into checklist_templates(id,store_id,name,kind,slot,items) select u(98251),u(5991),'Ca sáng','shift','morning',
  jsonb_agg(jsonb_build_object('id',u(98200+n),'label',l,'required',true,'evidence_required',false)||case when w is null then '{}'::jsonb else jsonb_build_object('weight',w) end order by n)
  from (values(1,'P nhẹ',1),(2,'P thường',null::int),(3,'P nặng',3),(4,'P xong',2),(5,'P gian',3)) v(n,l,w);
select t('levels for a manager', (select brewsip_checklist_day(u(5991))->'report_rules')='{"ticked":5,"undone":3,"levels":[1,2,3],"levels_from":"2027-01-01"}');
select act(291); select t('…not for staff', brewsip_checklist_day(u(5991))->'report_rules'='null' and brewsip_checklist_day(u(5991))::text not like '%levels%');
select t('all ticked', bool_and(pg_temp.pgo(291,l,'done')='OK')) from unnest(array['P nhẹ','P thường','P nặng','P xong','P gian']) l;
select t('three not done', bool_and(pg_temp.pgo(293,l,'reject','{"note":"Chưa đạt"}')='OK')) from unnest(array['P nhẹ','P thường','P nặng']) l;
select t('December keeps the percentage', pg_temp.pkpi(291,'2026-12')='45.45 % 0 45.45');
select t('December: a report takes the points of its rule', private.v1_cl_task_cost(pg_temp.pk('P nặng')) is null);
-- one month on
set session_replication_role=replica;
update checklist_shift_runs set run_date='2027-01-06' where store_id=u(5991); update checklist_tasks set origin_date='2027-01-06',done_date=case when done_date is null then null else date '2027-01-06' end where store_id=u(5991);
update schedule_weeks set week_start='2027-01-04' where store_id=u(5991); delete from schedule_assignments where employee_id=u(99199) and store_id=u(5991) and work_date<>'2026-12-23'; update schedule_assignments set work_date='2027-01-06' where store_id=u(5991);
set session_replication_role=origin;
select t('January: 100 − (1 + 2 + 3) = 94, each of the shift', pg_temp.pkpi(291,'2027-01')='94 6 0 94' and pg_temp.pkpi(292,'2027-01')='94 6 0 94');
select t('each task says what it took', (select string_agg((x->>'label')||(x->>'lost'),',' order by x->>'label')='P nhẹ1,P nặng3,P thường2' from jsonb_array_elements(pg_temp.pp(291,'2027-01')->'tasks') x where x->>'lost' is not null));
select t('cost of a task', private.v1_cl_task_cost(pg_temp.pk('P nhẹ'))=1 and private.v1_cl_task_cost(pg_temp.pk('P thường'))=2 and private.v1_cl_task_cost(pg_temp.pk('P nặng'))=3);
select t('no fault after all: points back', pg_temp.pgo(293,'P nặng','review','{"decision":"objective"}')='OK' and pg_temp.pkpi(291,'2027-01')='97 3 0 97');
-- a report instead of the task: 5 only, colleague nothing
select t('ticked but not done: 5, not 5 + 3', pg_temp.pgo(293,'P gian','reject','{"note":"Chưa làm","report":true}')='OK' and pg_temp.pkpi(291,'2027-01')='97 3 5 92' and pg_temp.pkpi(292,'2027-01')='97 3 0 97');
select t('the list says why it took nothing', (select x->>'result'='exempt' and x->>'reason'='đã tính ở biên bản' from jsonb_array_elements(pg_temp.pp(291,'2027-01')->'tasks') x where x->>'label'='P gian'));
-- the Owner changes the points
select t('bad points refused', pg_temp.pcfg('{"checklist_points":[1,2]}') like '%từ 0 đến 20%' and pg_temp.pcfg('{"checklist_points":[1,2,21]}') like '%từ 0 đến 20%' and pg_temp.pcfg('{"checklist_points":[1,2,2.5]}') like '%từ 0 đến 20%');
select t('Owner changes the points', pg_temp.pcfg('{"checklist_points":[1,2,8]}')='OK');
create function pg_temp.pold() returns void language plpgsql as $$ begin perform public.act(294); perform public.brewsip_bonus_settings_save(private.v1_bonus_settings(u(5991))-'checklist_points'); end $$;
select pg_temp.pold(); select t('an app from before 98 keeps them', private.v1_bonus_settings(u(5991))->'checklist_points'='[1,2,8]');
select t('a report never costs less than the task: 8 instead of 3', pg_temp.pgo(293,'P nặng','review',jsonb_build_object('decision','subjective','note','Bỏ về','report_employee',u(392)))='OK'
  and pg_temp.pkpi(292,'2027-01')='97 3 8 89' and pg_temp.pkpi(291,'2027-01')='97 3 5 92');
select t('an ordinary report is not touched', coalesce(current_setting('brewsip.min_points',true),'')='');
select act(291); select t('own KPI shows the points taken', (select x->>'checklist_lost'='3' from jsonb_array_elements(brewsip_my_kpi_month('2027-01')) x));
select t('December still by percentage', private.v1_bonus_settings(u(5991),'2026-12')->'checklist_points'='null');
select t('back to 1, 2, 3', pg_temp.pcfg('{"checklist_points":[1,2,3]}')='OK');
select 'done checklist-points';
