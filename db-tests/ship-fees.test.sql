-- 114: shipping a missing item comes off the month's bonus, at most 20.000đ each time, never below 0. Clock: 23/12/2026 10:00.
-- Store 1961: 1941-1943 Nhân viên, 1944 Quản lý, 1945 Trưởng ca, 1946 Partner; 1947 Nhân viên of store 1962.
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(1941,1947) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(1941,1947) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(1961),'SHF1','SHF1'),(u(1962),'SHF2','SHF2');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(100+g),'E'||g||'x','N'||g,u(case g when 1947 then 1962 else 1961 end),u(g),'part_time' from generate_series(1941,1947) g;
insert into user_store_access(user_id,store_id,role) select u(g),u(case g when 1947 then 1962 else 1961 end),case g when 1944 then 'manager' when 1945 then 'shift_leader' when 1946 then 'partner' else 'staff' end::app_role from generate_series(1941,1947) g;
insert into monthly_timesheets(store_id,employee_id,month,hours,ot_hours,entered_by) select u(1961),u(100+g),'2026-12',80,0,u(1944) from generate_series(1941,1943) g;
-- 1943 has lost so many points that there is no bonus.
insert into violation_records(store_id,employee_id,violation_rule_id,incident_date,status,rule_snapshot) values(u(1961),u(2043),u(601),'2026-12-10','approved','{"violation_name":"x","point_deduction":70}');
update employees set date_of_birth='2000-12-05' where id=u(2043);
set session_replication_role=origin;
create function pg_temp.s(who int, emp int, fee int, d date default '2026-12-20', n text default '') returns text language plpgsql as $$ begin perform act(who);
  return err(format('select brewsip_ship_fee_save(%L,%L,%L,%L,%L)', u(1961), u(emp), d, fee, n)); end $$;
create function pg_temp.p(emp int, k text) returns text language sql as $$ select x->>k from jsonb_array_elements(private.v1_bonus_compute(u(1961),'2026-12')->'people') x where x->>'employee_id'=u(emp)::text $$;
create function pg_temp.l(who int, st int default 1961) returns jsonb language plpgsql as $$ begin perform act(who); return brewsip_ship_fees('2026-12', u(st)); end $$;
create temp table before as select pg_temp.p(2041,'total')::numeric a, pg_temp.p(2042,'total')::numeric b, pg_temp.p(2043,'total')::numeric c;

select t('114: the rule starts on 01/01/2027', pg_temp.s(1944,2041,18000) like '%01/01/2027%');
create or replace function private.v1_ship_from() returns date language sql immutable set search_path to '' as $$ select date '2026-12-01' $$;
select t('114: staff, Trưởng ca, Partner may not write', pg_temp.s(1942,2041,18000) like '%Quản lý%' and pg_temp.s(1945,2041,18000) like '%Quản lý%' and pg_temp.s(1946,2041,18000) like '%Quản lý%');
select t('114: not about oneself, not elsewhere, not tomorrow', pg_temp.s(1944,2044,18000) like '%chính mình%' and pg_temp.s(1944,2047,18000) like '%không thuộc%' and pg_temp.s(1944,2041,18000,'2030-12-24') like '%chưa đến%');
select t('114: cost has to be 1.000 to 1.000.000', pg_temp.s(1944,2041,0) like '%từ 1.000đ%' and pg_temp.s(1944,2041,2000000) like '%từ 1.000đ%');
select t('114: 18.000 ship = 18.000 off', pg_temp.s(1944,2041,18000)='NO ERROR' and pg_temp.p(2041,'ship_cut')='18000' and (select a from before)-18000 = pg_temp.p(2041,'total')::numeric and (select a from before) > 100000);
select t('114: double tap refused', pg_temp.s(1944,2041,18000) like '%vừa được ghi%');
select t('114: 32.000 ship = 20.000 off', pg_temp.s(1944,2042,32000)='NO ERROR' and pg_temp.p(2042,'ship_cut')='20000' and (select b from before)-20000 = pg_temp.p(2042,'total')::numeric);
select t('114: a second time adds up', pg_temp.s(1944,2041,15000,'2026-12-21')='NO ERROR' and pg_temp.p(2041,'ship_cut')='33000' and jsonb_array_length(pg_temp.p(2041,'ship_fees')::jsonb)=2);
select t('114: no bonus = nothing off, birthday money stays', pg_temp.s(1944,2043,18000)='NO ERROR' and pg_temp.p(2043,'ship_cut')='0' and pg_temp.p(2043,'total')::numeric=(select c from before) and (select c from before)=100000);
select t('114: no points, no violation', pg_temp.p(2041,'violation_points')='0' and not exists(select 1 from violation_records where employee_id=u(2041)));
select t('114: staff and Trưởng ca see only their own', jsonb_array_length(pg_temp.l(1941))=2 and pg_temp.l(1941)->0->>'mine'='true' and pg_temp.l(1941)->0->>'can_remove'='false' and pg_temp.l(1945)='[]');
select t('114: Quản lý and Partner see all, only Quản lý removes', jsonb_array_length(pg_temp.l(1944))=4 and pg_temp.l(1944)->0->>'can_remove'='true' and jsonb_array_length(pg_temp.l(1946))=4 and pg_temp.l(1946)->0->>'can_remove'='false');
select t('114: nobody from elsewhere', pg_temp.l(1947)='[]');
create function pg_temp.del(who int, emp int) returns text language plpgsql as $$ begin perform act(who); return err(format('select brewsip_ship_fee_remove(%L)', (select id from private.ship_fees where employee_id=u(emp) and removed_at is null limit 1))); end $$;
select t('114: staff cannot remove', pg_temp.del(1942,2042) like '%Quản lý%');
select t('114: removed = bonus back', pg_temp.del(1944,2042)='NO ERROR' and pg_temp.p(2042,'total')::numeric=(select b from before));
select act(1944); select t('114: the sheet can be saved with the cut', err($$select brewsip_bonus_sheet_save(u(1961),'2026-12',true)$$)='NO ERROR');
select t('114: and keeps the cut', (select total=(select a from before)-33000 from monthly_bonus_lines where employee_id=u(2041)));
select t('114: after the sheet was sent nothing changes', pg_temp.s(1944,2042,10000) like '%gửi duyệt%' and pg_temp.del(1944,2041) like '%gửi duyệt%');
create or replace function private.v1_ship_from() returns date language sql immutable set search_path to '' as $$ select date '2027-01-01' $$;
\echo done ship-fees
