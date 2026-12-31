-- Báo ngày lễ (SQL 113). People of their own, 7071 to 7074: 71 staff at A, 72 staff at B, 73 staff at A who also works at B (no access row there), 74 no store yet.
begin;
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(7071,7074) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(7071,7074) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(7971),'HD-A','HA'),(u(7972),'HD-B','HB');
insert into employees(id,employee_code,full_name,store_id,user_id,status) values
 (u(7171),'HD71','N71',u(7971),u(7071),'active'),(u(7172),'HD72','N72',u(7972),u(7072),'active'),(u(7173),'HD73','N73',u(7971),u(7073),'active');
insert into user_store_access(user_id,store_id,role) values(u(7071),u(7971),'staff'),(u(7072),u(7972),'staff'),(u(7073),u(7971),'staff');
insert into employee_store_links(employee_id,store_id,position,is_active,updated_by) values(u(7173),u(7972),'Barista',true,u(1));
delete from private.store_holidays;
insert into private.store_holidays(store_id,day,multiplier) values(u(7971),'2027-01-01',3),(u(7972),'2027-01-02',1.5);
set session_replication_role=origin;
create function pg_temp.days(f date, l date) returns text language sql as $$select coalesce(string_agg((x->>'store_name')||' '||(x->>'day')||' x'||(x->>'multiplier')::numeric::real,','),'-') from jsonb_array_elements(public.brewsip_holiday_days(f,l)) x$$;
grant execute on function pg_temp.days(date,date) to authenticated;
select act(7071); set role authenticated;
select t('own store only: '||pg_temp.days('2026-12-31','2027-01-13'), pg_temp.days('2026-12-31','2027-01-13')='HA 2027-01-01 x3');
select t('other days: nothing', pg_temp.days('2027-01-02','2027-01-13')='-' and pg_temp.days('2026-12-01','2026-12-31')='-');
select t('too long a period or no date: nothing', pg_temp.days('2026-12-01','2027-03-01')='-' and pg_temp.days(null,'2027-01-02')='-');
select act(7072); select t('staff of B: '||pg_temp.days('2026-12-31','2027-01-13'), pg_temp.days('2026-12-31','2027-01-13')='HB 2027-01-02 x1.5');
select act(7073); select t('works at both: '||pg_temp.days('2026-12-31','2027-01-13'), pg_temp.days('2026-12-31','2027-01-13')='HA 2027-01-01 x3,HB 2027-01-02 x1.5');
select act(1); select t('Owner sees both', pg_temp.days('2026-12-31','2027-01-13')='HA 2027-01-01 x3,HB 2027-01-02 x1.5');
select act(7074); select t('account without a store sees nothing', pg_temp.days('2026-12-31','2027-01-13')='-');
reset role;
select t('not for people who are not signed in', not has_function_privilege('anon','public.brewsip_holiday_days(date,date)','execute'));
rollback;
select 'done holiday-days';
