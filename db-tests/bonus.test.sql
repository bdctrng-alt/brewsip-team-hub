-- Bonus, KPI, meals, checklists, profiles, logins (SQL 56). Goes on from pay.test.sql.
set session_replication_role=replica;
delete from monthly_bonus_sheets;
alter table auth.users add recovery_token text, add instance_id uuid, add aud text, add role text, add confirmation_token text, add email_change_token_new text, add email_change text, add email_change_token_current text, add phone_change text, add phone_change_token text, add reauthentication_token text; alter table auth.identities add created_at timestamptz, add updated_at timestamptz, add last_sign_in_at timestamptz;
-- employee 112 works at B as home, linked to A; 107 linked to B; runs in store A with items
update employees set store_id=u(902) where id=u(112); delete from user_store_access where user_id=u(12);
insert into user_store_access(user_id,store_id,role) values(u(12),u(902),'staff') on conflict do nothing;
insert into employee_store_links(employee_id,store_id,position,is_active,updated_by) values(u(112),u(901),'Barista',true,u(1));
insert into checklist_shift_runs(id,store_id,kind,status,run_date,shift,template_snapshot,template_id,template_version_id,created_by) select u(500+g),u(901),'shift',case when g<3 then 'completed' else 'open' end::text,case g when 1 then date '2026-10-05' when 2 then '2026-11-09' else '2026-12-10' end,'Ca Sáng',
 jsonb_build_object('name','T','items',jsonb_build_array(jsonb_build_object('id',u(401),'label','a','weight',2,'required',true,'evidence_required',false),jsonb_build_object('id',u(402),'label','b','weight',1,'required',false,'evidence_required',false))),gen_random_uuid(),gen_random_uuid(),u(4) from generate_series(1,3) g;
insert into shift_run_details(run_id,store_id,staff_ids,shift_revenue,entered_by) select u(500+g),u(901),array[u(106),u(108),u(112)],5000000,u(4) from generate_series(1,3) g;
select sync_rev();
insert into checklist_item_responses(run_id,store_id,item_id,completed,performed_by,performed_at,created_by) values(u(501),u(901),u(401),true,u(6),now(),u(6)),(u(502),u(901),u(401),true,u(6),now(),u(6)),(u(502),u(901),u(402),true,u(6),now(),u(6));
insert into violation_records(store_id,employee_id,violation_rule_id,incident_date,description,status,reported_by,rule_snapshot) values(u(901),u(106),u(601),'2026-11-09','x','approved',u(4),'{"violation_name":"x","point_deduction":3}');
insert into monthly_timesheets(store_id,employee_id,month,hours,ot_hours,entered_by) values(u(901),u(106),'2026-10',100,0,u(4)),(u(901),u(108),'2026-11',120,0,u(4)) on conflict do nothing;
-- meals: 111: 9/11 7:09-14:52 ok; 10/11 7:20-15:00 (7h40 → ok); 11/11 7:00-13:30 none; 12/11 no ra
select sh(11,'2026-11-09','07:09','14:52'),sh(11,'2026-11-10','07:20','15:00'),sh(11,'2026-11-11','07:00','13:30'),sh(11,'2026-11-12','07:00',null);
update auth.users set encrypted_password='h'||id, raw_app_meta_data='{}' ;
update auth.users set raw_app_meta_data='{"must_change_password":true}' where id=u(8);
insert into private.login_temp_marks(user_id,mark) select id,md5(encrypted_password) from auth.users where id=u(8);
update employees set phone='0912345678',user_id=null where id=u(110);
set session_replication_role=origin;
create function mkp() returns trigger language plpgsql as $$begin insert into public.profiles(id,full_name) values(new.id,'x') on conflict do nothing; return new; end$$; create trigger mkp after insert on auth.users for each row execute function mkp();
\pset tuples_only on
\pset format unaligned
select t('raise one person = all',(select months from private.v1_raise_months(u(901),u(106)))=(select months from private.v1_raise_months(u(901),null) where employee_id=u(106)));
-- re-tick
select act(4); alter table checklist_item_responses disable trigger v1_on_shift;
insert into checklist_item_responses(run_id,store_id,item_id,completed,note) values(u(503),u(901),u(401),true,'');
select act(5); update checklist_item_responses set note='n',completed=true where run_id=u(503);
select t('re-tick keeps first',performed_by=u(4) and note='n') from checklist_item_responses where run_id=u(503);
update checklist_item_responses set completed=false where run_id=u(503);update checklist_item_responses set completed=true where run_id=u(503);
select t('untick+tick = new person',performed_by=u(5)) from checklist_item_responses where run_id=u(503);
-- profile rank
select act(4);
select t('mgr edits partner: '||e,e like 'Chỉ sửa được%') from (select err($$update employees set phone='1' where id=u(102)$$) e) z;
select t('mgr edits other mgr: '||e,e like 'Chỉ sửa được%') from (select err($$update employees set phone='1' where id=u(105)$$) e) z;
select t('mgr edits staff '||e,e='NO ERROR') from (select err($$update employees set phone='1' where id=u(106)$$) e) z;
select t('mgr edits self '||e,e='NO ERROR') from (select err($$update employees set phone='1' where id=u(104)$$) e) z;
select act(2); select t('partner edits mgr '||e,e='NO ERROR') from (select err($$update employees set phone='1' where id=u(104)$$) e) z;
select act(1); select t('owner edits partner '||e,e='NO ERROR') from (select err($$update employees set phone='1' where id=u(102)$$) e) z;
-- second store
select act(4);
select t('colleagues incl. link',exists(select 1 from brewsip_performance_colleagues(u(901)) where id=u(112) and store_id=u(901)));
select t('colleagues all: once each',(select count(*)=count(distinct id) from brewsip_performance_colleagues(null)));
select t('reportable incl link',u(112) in (select brewsip_reportable_employees(u(901))));
select t('run staff incl link',(brewsip_run_kpi(u(503))->'staff')::text like '%'||u(112)||'%');
select t('assign link '||e,e='NO ERROR') from (select err($$select brewsip_task_result_save(u(503),u(401),u(112),null,null)$$) e) z;
select t('shift staff link '||e,e='NO ERROR') from (select err($$select brewsip_shift_detail_save(u(503),array[u(112)],1)$$) e) z;
select act(5);
select t('outsider refused '||e,e like '%phải thuộc%') from (select err($$select brewsip_shift_detail_save(u(503),array[u(113)],1)$$) e) z;
select t('violation on link '||e,e='NO ERROR') from (select err($$insert into violation_records(store_id,employee_id,violation_rule_id,incident_date,description,reported_by) values(u(901),u(112),u(601),'2026-12-01','abc',u(5))$$) e) z;
select act(7); select t('staff sees only self',(select array_agg(id)=array[u(107)] from brewsip_performance_colleagues(u(901))));
-- password
select act(8); select brewsip_password_changed(); select t('unchanged keeps mark',raw_app_meta_data ? 'must_change_password') from auth.users where id=u(8);
update auth.users set encrypted_password='new' where id=u(8); select brewsip_password_changed(); select t('changed clears',not raw_app_meta_data ? 'must_change_password') from auth.users where id=u(8);
select act(4); select brewsip_reset_login_password(u(109)) is not null; select act(9); select brewsip_password_changed();
select t('reset marks',raw_app_meta_data ? 'must_change_password') from auth.users where id=u(9);
select act(4); select t('create login '||e,e='NO ERROR') from (select err($$select brewsip_create_phone_login(u(110),'staff')$$) e) z;
select t('temp mark for new login',exists(select 1 from private.login_temp_marks m join employees e on e.user_id=m.user_id where e.id=u(110)));
-- approved sheet used
insert into raise_settings(levels,full_time_hours,part_time_hours) select '[]',1,1 where not exists(select 1 from raise_settings); select t('raise settings insert logged',exists(select 1 from audit_logs where table_name='raise_settings' and action='INSERT'));
select act(1); select brewsip_bonus_sheet_save(u(901),'2026-11',false) is not null; update monthly_bonus_sheets set status='approved' where month='2026-11';
set session_replication_role=replica; update monthly_bonus_lines set detail=detail||'{"kpi_score":55}' where employee_id=u(106);
select t('approved lines are used',(select months::text from private.v1_raise_months(u(901),u(106))) like '%"kpi": 55%');
-- 1.000.000 đ shared by hours x coefficient: 10h and 120h, both coefficient 1; one approved violation takes 3 points.
select t('bonus shares '||string_agg(x->>'performance_bonus',' + ' order by x->>'employee_id'), string_agg(x->>'performance_bonus','+' order by x->>'employee_id')='76923+923077')
  from jsonb_array_elements(private.v1_bonus_compute(u(901),'2026-11')->'people') x where (x->>'performance_bonus')::numeric > 0;
select t('KPI 100 - 3 = '||(x->>'kpi_score'), (x->>'kpi_score')::numeric=97) from jsonb_array_elements(private.v1_bonus_compute(u(901),'2026-11')->'people') x where x->>'employee_id'=u(106)::text;
select t('meals: 7h43 and 7h40 count, 6h30 and no Ra ca do not = '||meal_count, meal_count=2 and meal_pay=50000) from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(111);
select 'done bonus';
