-- Who may see or change what, as the app connects: role "authenticated" with row-level security, or "anon" before login.
-- Goes on from bonus.test.sql. Person 11 becomes Trưởng ca of store A; person 12 works at store B only.
set session_replication_role=replica;
update user_store_access set role='shift_leader' where user_id=u(11);
update employee_store_links set is_active=false where employee_id=u(112);
update user_store_access set can_view_compensation=false where user_id=u(4) and store_id=u(902);
delete from monthly_bonus_lines; delete from monthly_bonus_sheets; delete from payroll_lines; delete from payroll_sheets;
insert into employees(id,employee_code,full_name,store_id,employment_type) values(u(120),'E20','N20',u(902),'part_time');
insert into employee_compensation(employee_id,hourly_rate) values(u(120),30000);
set session_replication_role=origin;
create temp table sees(who int, tab text, n int);
grant all on sees to authenticated;
create function pg_temp.look(who int) returns void language plpgsql as $$ declare x text; begin
  perform public.act(who); set local role authenticated;
  foreach x in array array['employees','employee_compensation','violation_records','audit_logs','user_roles'] loop
    execute format('insert into sees select %s, %L, count(*) from public.%I', who, x, x); end loop;
  reset role; end $$;
select pg_temp.look(g) from generate_series(1,12) g where g <> 8;
create function pg_temp.n(p int, x text) returns int language sql as $$ select n from sees where who=p and tab=x $$;

-- Reading
select t('Owner sees every salary', pg_temp.n(1,'employee_compensation')=(select count(*) from employee_compensation));
select t('Trưởng ca sees no salary but their own', pg_temp.n(11,'employee_compensation')=(select count(*) from employee_compensation where employee_id=u(111)));
select t('staff '||g||' sees only their own salary and profile', pg_temp.n(g,'employee_compensation')<=1 and pg_temp.n(g,'employees')=1) from unnest(array[6,7,9]) g;
select t('manager without Xem lương sees only their own salary', pg_temp.n(5,'employee_compensation')=(select count(*) from employee_compensation where employee_id=u(105)));
select t('store B staff sees nothing of store A', pg_temp.n(12,'employees')=1 and pg_temp.n(12,'violation_records')=(select count(*) from violation_records where employee_id=u(112)));
select t('only the Owner reads the change log', pg_temp.n(1,'audit_logs')>0 and not exists(select 1 from sees where tab='audit_logs' and who<>1 and n>0));
select t('nobody but the Owner reads other people''s roles', not exists(select 1 from sees where tab='user_roles' and who<>1 and n>1));

-- Pay, bonus and overview calls
set role authenticated;
create function pg_temp.try(who int, q text) returns text language plpgsql as $$ begin perform public.act(who); return public.err(q); end $$;
select public.t(who||' refused: '||q||' → '||left(e,60), e<>'NO ERROR') from (select who, q, pg_temp.try(who,q) e from (values
  (6),(11),(5),(12)) p(who) cross join (values ($$select public.brewsip_payroll_save(public.u(901),'2026-11','[]',false)$$),
  ($$select public.brewsip_set_compensation(public.u(109),null,99000,'2026-12-01','x')$$),
  ($$select public.brewsip_store_overview('2026-11')$$)) c(q)) z;
select public.t(who||' gets an empty payroll page', (select public.act(who)) is null or jsonb_array_length(public.brewsip_payroll_month(public.u(901),'2026-11')->'lines')=0) from unnest(array[5,6,11]) who;
select public.t(who||' may not open the store comparison', pg_temp.try(who,$$select public.brewsip_store_overview('2026-11')$$) like 'Chỉ Owner%') from unnest(array[2,3,4]) who;
select public.t('Owner opens the store comparison', pg_temp.try(1,$$select public.brewsip_store_overview('2026-11')$$)='NO ERROR');
select public.t('Partner opens the payroll of their store', pg_temp.try(2,$$select public.brewsip_payroll_month(public.u(901),'2026-11')$$)='NO ERROR');
select public.t('Partner may not open another store: '||left(e,60), e<>'NO ERROR') from pg_temp.try(2,$$select public.brewsip_payroll_month(public.u(902),'2026-11')$$) e;

-- Writing straight into tables, past the app
select public.t(who||' cannot write '||q, e like '%permission denied%' or e like '%row-level security%' or e ~ '[À-ỹ]') from (select who, q, pg_temp.try(who,q) e from (values (6),(11),(5)) p(who) cross join (values
  ($$insert into public.attendance_records(store_id,employee_id,work_date) values(public.u(901),public.u(106),'2026-12-01')$$),
  ($$update public.payroll_settings set meal_allowance=1$$),
  ($$delete from public.audit_logs$$),
  ($$select * from public.attendance_records$$),
  ($$select code_key from public.kiosk_devices$$),
  ($$insert into public.user_roles(user_id,role) values(public.u(6),'owner')$$),
  ($$insert into public.employee_compensation(employee_id,hourly_rate) values(public.u(111),99000)$$)) c(q)) z;
with x as (update public.employee_compensation set hourly_rate=1 returning 1) select public.t('5 changes no salary by hand', count(*)=0) from x, public.act(5);
reset role;

-- First salary (62): 4 = Quản lý of store A with "Xem lương" (and of store B without it), 5 = Quản lý without it. 111 = Trưởng ca.
set session_replication_role=replica;
delete from employee_compensation where employee_id in (u(111),u(105),u(102));
insert into employees(id,employee_code,full_name,store_id,employment_type,position) values
  (u(121),'E21','N21',u(901),'part_time','Barista'),(u(122),'E22','N22',u(901),'full_time','Quản lý cửa hàng'),(u(123),'E23','N23',u(902),'part_time','Barista'),
  (u(124),'E24','N24',u(901),'part_time','Barista');
set session_replication_role=origin;
set role authenticated;
create function pg_temp.pay(p int, h numeric) returns text language sql as $$ select format('select public.brewsip_set_compensation(public.u(%s),null,%s,''2026-12-01'',''x'')', p, h) $$;
create function pg_temp.box(who int, p int, k text) returns text language plpgsql as $$ begin perform public.act(who); return public.brewsip_compensation(public.u(p))->>k; end $$;
select public.t('first salary: button for '||p, pg_temp.box(4,p,'can_edit')='true' and pg_temp.box(4,p,'first_only')='true') from unnest(array[111,121]) p;
select public.t('first salary: '||who||' refused for '||p||' → '||left(e,50), e<>'NO ERROR') from (select who, p, pg_temp.try(who,pg_temp.pay(p,26000)) e from (values
  (4,104),(4,105),(4,102),(4,122),(4,123),(5,121),(11,121),(6,121),(12,121)) v(who,p)) z;
select public.t('first salary: 0 is refused', pg_temp.try(4,pg_temp.pay(121,0)) like '%lớn hơn 0%');
select public.t('first salary: not by hand past the app', pg_temp.try(4,$$insert into public.employee_compensation(employee_id,hourly_rate) values(public.u(121),26000)$$) like '%row-level security%');
select public.t('first salary: Quản lý enters it for '||p, pg_temp.try(4,pg_temp.pay(p,26000))='NO ERROR') from unnest(array[111,121]) p;
select public.t('first salary: no button afterwards, only a proposal', pg_temp.box(4,121,'can_edit')='false' and pg_temp.box(4,121,'by_proposal')='true');
select public.t('first salary: Quản lý cannot change it afterwards', pg_temp.try(4,pg_temp.pay(121,30000)) like '%Xét tăng lương%');
select public.t('first salary: nor move its date', pg_temp.try(4,pg_temp.pay(121,26000)) like '%Xét tăng lương%');
select public.t('first salary: nor change one entered by others', pg_temp.try(4,pg_temp.pay(106,30000)) like '%Xét tăng lương%');
select public.t('own box offers nothing', pg_temp.box(6,106,'can_edit')='false' and pg_temp.box(6,106,'by_proposal')='false');
select public.t('Partner still enters and changes pay', pg_temp.box(2,124,'first_only')='false' and pg_temp.try(2,pg_temp.pay(124,25000))='NO ERROR' and pg_temp.try(2,pg_temp.pay(124,27000))='NO ERROR');
reset role;
select t('first salary: in the history, by the Quản lý', count(*)=1 and bool_and(source='initial' and changed_by=u(4) and changed_by_role='manager' and hourly_rate=26000 and effective_date='2026-12-01')) from employee_compensation_history where employee_id=u(121);

-- Hours: managers and above, never one's own
insert into attendance_records(id,store_id,employee_id,work_date,check_in_at,check_out_at) values
  (u(301),u(901),u(109),'2026-12-20','2026-12-20 08:00+07','2026-12-20 12:00+07'),(u(302),u(901),u(104),'2026-12-20','2026-12-20 08:00+07','2026-12-20 12:00+07');
select t('off-schedule: 0 minutes before approval', private.v1_att_minutes(r)=0) from attendance_records r where id=u(301);
set role authenticated;
select public.t(who||' cannot approve hours', pg_temp.try(who,$$select public.brewsip_attendance_approve(public.u(301),240,'')$$) like 'Chỉ Quản lý%') from unnest(array[6,9,11,12]) who;
select public.t('nobody approves their own hours: '||left(e,60), e<>'NO ERROR') from pg_temp.try(4,$$select public.brewsip_attendance_approve(public.u(302),240,'')$$) e;
select public.t('not more than was worked: '||left(e,60), e like 'Số phút duyệt%') from pg_temp.try(4,$$select public.brewsip_attendance_approve(public.u(301),241,'')$$) e;
select public.t('manager approves', pg_temp.try(4,$$select public.brewsip_attendance_approve(public.u(301),240,'')$$)='NO ERROR');
reset role;
select t('off-schedule: 240 minutes after approval', private.v1_att_minutes(r)=240) from attendance_records r where id=u(301);

-- Counter QR code: opens for 1 minute, its ticket lasts 10 minutes
select act(1);
create temp table k as select brewsip_kiosk_create(u(901),'q') is not null as ok;
create function pg_temp.code(ago int, ticket boolean default false) returns text language sql as $$
  select d.id||'.'||w||'.'||private.v1_qr_sig(d.code_key,d.id,w)||case when ticket then '.'||private.v1_qr_sig(d.code_key,d.id,-w) else '' end
  from public.kiosk_devices d, lateral (select private.v1_qr_window(now())-ago w) x $$;
create temp table c as select pg_temp.code(0) now, pg_temp.code(1) prev, pg_temp.code(3) old, pg_temp.code(3,true) ticket, pg_temp.code(22,true) late;
grant select on c to anon;
set role anon;
create function pg_temp.open(c text) returns text language plpgsql as $$ begin return public.brewsip_attendance_open(c); exception when others then return sqlerrm; end $$;
select public.t('code opens before login', pg_temp.open(now) like now||'.%' and pg_temp.open(prev) like prev||'.%') from c;
select public.t('90 seconds old refused', pg_temp.open(old) like '%hết hạn%') from c;
select public.t('its ticket still works', pg_temp.open(ticket)=ticket) from c;
select public.t('ticket ends after 10 minutes', pg_temp.open(late) like 'Đã quá 10 phút%') from c;
select public.t('made-up ticket refused', pg_temp.open(old||'.0123456789abcdef') like '%không đúng%') from c;
select public.t('before login nothing else is open: '||q, public.err(q) like 'permission denied%') from (values
  ('select * from public.employees'),('select public.brewsip_my_pay_month(''2026-11'')'),('select public.brewsip_approval_inbox()'),('select private.is_owner()')) v(q);
reset role;
select 'done access';
