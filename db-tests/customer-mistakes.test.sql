-- "Lỗi với khách" (SQL 87). Clock: Wednesday 23/12/2026 10:00. People of their own at store 971: 71, 72 Nhân viên, 73 Quản lý, 74 Trưởng ca, 75 Nhân viên elsewhere.
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(71,75) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(71,75) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(971),'CM','CM'),(u(972),'CN','CN');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(100+g),'E'||g,'N'||g,u(case g when 75 then 972 else 971 end),u(g),'full_time' from generate_series(71,75) g;
insert into user_store_access(user_id,store_id,role) select u(g),u(case g when 75 then 972 else 971 end),case g when 73 then 'manager' when 74 then 'shift_leader' else 'staff' end::app_role from generate_series(71,75) g;
insert into violation_rules(id,violation_code,violation_name,severity,point_deduction,store_id,customer_fault) values
  (u(671),'CM1','Lỗi với khách (quản lý phát hiện)','V2',5,u(971),'manager'),(u(672),'CM2','Lỗi với khách (khách phản ánh)','V3',10,u(971),'customer'),(u(673),'CM3','Khác','V1',1,u(971),null),(u(674),'CM4','Lỗi với khách (tự báo từ lần 3 trong tháng)','V1',3,u(971),'self');
insert into shift_types(id,store_id,name,start_time,end_time) values(u(871),u(971),'Ca Sáng','07:00','12:00'),(u(872),u(971),'Ca Chiều','12:00','18:00'),(u(873),u(971),'Ca Tối','18:00','23:00');
-- 05/01/2027 (shift bonus counts from 01/01/2027): 71 and 72 worked Sáng and Chiều, both over the target.
insert into checklist_shift_runs(id,store_id,kind,status,run_date,shift,template_snapshot,template_id,template_version_id,created_by)
  select u(570+g),u(971),'shift','completed','2027-01-05',case g when 1 then 'Ca Sáng' else 'Ca Chiều' end,'{"name":"T","items":[]}',gen_random_uuid(),gen_random_uuid(),u(73) from generate_series(1,2) g;
insert into shift_run_details(run_id,store_id,staff_ids,shift_revenue,entered_by) select u(570+g),u(971),array[u(171),u(172)],5000000,u(73) from generate_series(1,2) g;
select sync_rev();
set session_replication_role=origin;
create function pg_temp.f(who int, emp int, by_ text, d date default '2026-12-23', s text default 'morning', k text default 'missing', n text default '') returns text language plpgsql as $$ begin perform act(who);
  return err(format('select brewsip_customer_mistake_save(%L,%L,%L,%L,%L,%L,%L)', u(971), u(emp), d, s, k, by_, n)); end $$;
create function pg_temp.list(who int) returns jsonb language plpgsql as $$ begin perform act(who); return brewsip_customer_mistakes(u(971),'2026-12'); end $$;
create function pg_temp.vio(emp int) returns text language sql as $$ select coalesce(string_agg((rule_snapshot->>'point_deduction')||' '||status, ', ' order by created_at),'') from violation_records where employee_id=u(emp) $$;
create function pg_temp.pay(emp int) returns text language plpgsql as $$ begin perform act(1); return (select string_agg((s->>'amount'), ' ' order by s->>'shift' desc)
  from jsonb_array_elements(private.v1_bonus_compute(u(971),'2027-01')->'people') p, jsonb_array_elements(p->'shift_awards') s where p->>'employee_id'=u(emp)::text); end $$;

select t('own report: nothing off', pg_temp.f(71,171,'self')='NO ERROR' and pg_temp.vio(171)='');
select t('the same twice in a row is refused', pg_temp.f(71,171,'self') like '%vừa được ghi%');
select t('own report of an old day refused', pg_temp.f(71,171,'self','2026-12-21') like '%hôm nay và hôm qua%');
select t('a shift that has not started refused', pg_temp.f(71,171,'self','2026-12-23','evening') like '%chưa bắt đầu%');
select t('staff cannot report a colleague', pg_temp.f(71,172,'self') like '%chính mình%' and pg_temp.f(71,172,'customer') like '%chính mình%');
select t('another store refused', pg_temp.f(75,175,'self') like '%chính mình%' and pg_temp.f(73,175,'manager') like '%không thuộc%');
select t('manager finds it: 5, taken at once', pg_temp.f(73,172,'manager')='NO ERROR' and pg_temp.vio(172)='5 approved');
select t('too late to own up to the same mistake', pg_temp.f(72,172,'self') like '%đã bị phát hiện%');
select t('customer complains: 10', pg_temp.f(73,172,'customer','2026-12-22','evening','wrong')='NO ERROR' and pg_temp.vio(172)='5 approved, 10 approved');
select t('manager not about themselves', pg_temp.f(73,173,'manager') like '%chính mình%');
select t('manager may note an own report made in words', pg_temp.f(73,172,'self','2026-12-15','morning','other')='NO ERROR');
select t('Trưởng ca: waits for approval', pg_temp.f(74,171,'customer','2026-12-22')='NO ERROR' and pg_temp.vio(171)='10 pending');
select t('Trưởng ca not about Quản lý', pg_temp.f(74,173,'manager') like '%cấp trên%');
select t('no line without its violation', (select count(*) from customer_mistakes where employee_id=u(173))=0);
select t('staff see their own only', (select count(*)=2 and bool_and((x->>'mine')::boolean) from jsonb_array_elements(pg_temp.list(71)->'items') x) and pg_temp.list(71)->'people'='[]' and pg_temp.list(71)->>'me'=u(171)::text);
select t('manager sees all, points shown', jsonb_array_length(pg_temp.list(73)->'items')=5 and pg_temp.list(73)->'points'='{"self":3,"manager":5,"customer":10}');
select t('nobody from elsewhere', err($$select act(75), brewsip_customer_mistakes(u(971),'2026-12')$$) like '%Không có quyền%');
set role authenticated; select t('table closed', err('select * from customer_mistakes') like '%permission denied%'); reset role;
-- staff may not take a line away; the manager may, and the points come back
create function pg_temp.del(who int, emp int, by_ text) returns text language plpgsql as $$ declare i uuid; begin select id into i from customer_mistakes where employee_id=u(emp) and found_by=by_ and removed_at is null limit 1;
  perform act(who); return err(format('select brewsip_customer_mistake_remove(%L)', i)); end $$;
select t('staff cannot remove', pg_temp.del(72,172,'manager') like '%Quản lý trở lên%' and pg_temp.del(74,172,'manager') like '%Quản lý trở lên%');
select t('manager removes: points back', pg_temp.del(73,172,'manager')='NO ERROR' and pg_temp.vio(172)='5 rejected, 10 approved');
select t('waiting report is refused in Biên bản', pg_temp.del(73,171,'customer') like '%chờ duyệt%');
-- rule switched off
update violation_rules set active=false where id=u(671); select t('rule off: says where', pg_temp.f(73,171,'manager') like '%Danh sách lỗi%'); update violation_rules set active=true where id=u(671);
-- own reports: 2 free in a month, then 3 points each. 171 has one so far.
create function pg_temp.n(emp int, m text default '2026-12') returns text language sql as $$ select self||' '||found from private.v1_mistakes_month(u(emp),m) $$;
select t('second own report free', pg_temp.f(71,171,'self','2026-12-22','evening','wrong')='NO ERROR' and pg_temp.vio(171)='10 pending' and pg_temp.n(171)='2 0');
select t('third: 3 points, by staff themselves', pg_temp.f(71,171,'self','2026-12-22','morning','quality')='NO ERROR' and pg_temp.vio(171)='10 pending, 3 approved');
select t('still signed in as the staff member', auth.uid()=u(71) and (select created_by=u(71) from customer_mistakes where violation_id=(select id from violation_records where employee_id=u(171) and status='approved')));
select t('filed by the Owner, says why', (select reported_by=u(1) and description like '%quá 2 lần%' from violation_records where employee_id=u(171) and status='approved'));
select t('the page tells how many', pg_temp.list(71)->>'my_self'='3' and pg_temp.list(71)->>'self_free'='2');
select t('another month starts again', pg_temp.f(73,171,'self','2026-11-10')='NO ERROR' and pg_temp.n(171,'2026-11')='1 0' and pg_temp.vio(171)='10 pending, 3 approved');
select act(73); update violation_rules set active=false where id=u(674); select t('rule off: always free', pg_temp.f(71,171,'self','2026-12-22','morning','other')='NO ERROR' and pg_temp.vio(171)='10 pending, 3 approved'); select act(73); update violation_rules set active=true where id=u(674);
select t('one more of the same kind that shift may be owned up to', pg_temp.f(71,171,'self','2026-12-22','morning','quality','another cup')='NO ERROR' and pg_temp.vio(171)='10 pending, 3 approved, 3 approved');
select t('found ones counted apart, removed and waiting not', pg_temp.n(172)='1 1' and pg_temp.n(171)='5 0');
-- the 50.000đ
select t('both shifts paid', pg_temp.pay(171)='50000 50000' and pg_temp.pay(172)='50000 50000');
set session_replication_role=replica;
insert into violation_records(id,store_id,employee_id,violation_rule_id,incident_date,description,status,reported_by,rule_snapshot) values
  (u(6711),u(971),u(172),u(671),'2027-01-05','x','approved',u(73),'{"violation_name":"x","point_deduction":5}');
insert into customer_mistakes(store_id,employee_id,work_date,slot,kind,found_by,violation_id,created_by) values(u(971),u(172),'2027-01-05','morning','missing','manager',u(6711),u(73));
insert into customer_mistakes(store_id,employee_id,work_date,slot,kind,found_by,created_by) values(u(971),u(171),'2027-01-05','morning','missing','self',u(71));
set session_replication_role=origin;
select t('only the person at fault, only that shift', pg_temp.pay(172)='0 50000');
select t('colleague and own report keep it', pg_temp.pay(171)='50000 50000');
set session_replication_role=replica; update violation_records set status='rejected' where id=u(6711); set session_replication_role=origin;
set session_replication_role=replica;
insert into violation_records(id,store_id,employee_id,violation_rule_id,incident_date,description,status,reported_by,rule_snapshot) values
  (u(6713),u(971),u(171),u(674),'2027-01-05','x','approved',u(1),'{"violation_name":"x","point_deduction":3}');
update customer_mistakes set violation_id=u(6713) where employee_id=u(171) and work_date='2027-01-05'; set session_replication_role=origin;
select t('own report that cost points keeps the bonus', pg_temp.pay(171)='50000 50000');
select t('violation cancelled: bonus back', pg_temp.pay(172)='50000 50000');
set session_replication_role=replica;
insert into violation_records(id,store_id,employee_id,violation_rule_id,incident_date,description,status,reported_by,rule_snapshot) values
  (u(6712),u(971),u(172),u(673),'2027-01-05','x','approved',u(73),'{"violation_name":"Khác","point_deduction":1}');
set session_replication_role=origin;
select t('any other violation: the whole day, as before', pg_temp.pay(172)='0 0');
\echo done customer-mistakes
