-- Tasks that may not be done early (SQL 101). Clock: Wednesday 23/12/2026 10:00 (Vietnam), ca sáng. Store 6101: 611 Nhân viên, 613 Quản lý, 614 Owner.
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
insert into auth.users(id) select u(g) from unnest(array[611,613,614]) g; insert into profiles(id,full_name) select u(g),'P'||g from unnest(array[611,613,614]) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(6101),'NE','NE');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(100+g),'E'||g,'N'||g,u(6101),u(g),'full_time' from unnest(array[611,613]) g;
insert into user_store_access(user_id,store_id,role) values(u(611),u(6101),'staff'),(u(613),u(6101),'manager');
insert into user_roles(user_id,role) values(u(614),'owner');
insert into shift_types(id,store_id,name,start_time,end_time) values(u(61021),u(6101),'Ca Sáng','07:00','12:00'),(u(61022),u(6101),'Ca Chiều','12:00','18:00'),(u(61023),u(6101),'Ca Tối','18:00','23:00');
set session_replication_role=origin;
create function pg_temp.nk(l text) returns checklist_tasks language sql as $$ select * from public.checklist_tasks where store_id=public.u(6101) and label=l $$;
create function pg_temp.ngo(p int,l text,a text,d jsonb default '{}') returns text language plpgsql as $$ begin perform public.act(p); perform public.brewsip_checklist_act((pg_temp.nk(l)).id,a,d); return 'OK'; exception when others then return sqlerrm; end $$;
create function pg_temp.nopen(l text) returns text language sql as $$ select to_char((pg_temp.nk(l)).opens_at at time zone 'Asia/Ho_Chi_Minh','HH24:MI') $$;
create function pg_temp.ntpl(n int,s text,items jsonb) returns text language plpgsql as $$ begin perform public.act(613);
  insert into public.checklist_templates(id,store_id,name,kind,slot,items) select public.u(61000+n),public.u(6101),'NE '||s||n,'shift',s,
    (select jsonb_agg(jsonb_build_object('id',public.u(61100+n*20+o::int),'required',true,'evidence_required',false)||x order by o) from jsonb_array_elements(items) with ordinality z(x,o)); return 'OK'; exception when others then return sqlerrm; end $$;
select t('wrong values refused', bool_and(pg_temp.ntpl(9,'evening',jsonb_build_array('{"label":"x"}'::jsonb||v))='Thông tin việc trong mẫu checklist không hợp lệ'))
  from (values('{"no_early":"yes"}'::jsonb),('{"open_from":"25:00"}'),('{"open_from":"4:30"}'),('{"open_from":null}')) z(v);
select t('templates saved', pg_temp.ntpl(1,'morning','[{"label":"Sáng 9h","no_early":true,"open_from":"09:00"},{"label":"Sáng 11h","no_early":true,"open_from":"11:00"}]')='OK'
  and pg_temp.ntpl(2,'afternoon','[{"label":"Bật đèn","no_early":true,"open_from":"16:30"},{"label":"Lau quầy"}]')='OK'
  and pg_temp.ntpl(3,'evening','[{"label":"Kiểm két","no_early":true,"transferable":false},{"label":"Quá giờ","no_early":true,"open_from":"23:30"},{"label":"Giặt khăn","open_from":"20:00"},{"label":"Trước ca","no_early":true,"open_from":"09:30"}]')='OK');
select act(611); select t('the day says when each opens', (select string_agg(x->>'label'||' '||coalesce(to_char((x->>'opens_at')::timestamptz at time zone 'Asia/Ho_Chi_Minh','HH24:MI'),'-'),', ' order by x->>'label')
  from jsonb_array_elements(brewsip_checklist_day(u(6101))->'tasks') x where x->>'label' in ('Bật đèn','Lau quầy','Kiểm két'))='Bật đèn 16:30, Kiểm két 18:00, Lau quầy -');
select t('an hour after the shift falls back to its start', pg_temp.nopen('Quá giờ')='18:00');
select t('an hour alone does not close a task', pg_temp.nopen('Giặt khăn') is null);
select t('nobody ticks it before', pg_temp.ngo(611,'Bật đèn','done')='Việc này không làm trước được. Từ 16:30 mới làm.' and pg_temp.ngo(613,'Kiểm két','done')='Việc này không làm trước được. Từ 18:00 mới làm.'
  and pg_temp.ngo(614,'Kiểm két','done') like '%Từ 18:00 mới làm.' and pg_temp.ngo(611,'Sáng 11h','done') like '%Từ 11:00 mới làm.');
select t('still open afterwards', (pg_temp.nk('Bật đèn')).status='pending' and (pg_temp.nk('Kiểm két')).status='pending');
select t('others can be done early', pg_temp.ngo(611,'Lau quầy','done')='OK' and (pg_temp.nk('Lau quầy')).status='completed_early' and pg_temp.ngo(611,'Giặt khăn','done')='OK');
select t('after its hour it can be ticked', pg_temp.ngo(611,'Sáng 9h','done')='OK' and (pg_temp.nk('Sáng 9h')).status='completed');
select t('its own hour may be before its shift', pg_temp.nopen('Trước ca')='09:30' and pg_temp.ngo(611,'Trước ca','done')='OK' and (pg_temp.nk('Trước ca')).status='completed_early');
select 'done checklist-not-early';
