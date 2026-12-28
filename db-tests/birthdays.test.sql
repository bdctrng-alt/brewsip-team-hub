-- Sinh nhật hôm nay (SQL 81). Clock: 23/12/2026 10:00 in Vietnam. People of their own, 7061 to 7065: 61 staff at A, 62 staff at B, 63 resigned, 64 no store yet, 65 no login.
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(7061,7064) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(7061,7064) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(7961),'BD-A','BA'),(u(7962),'BD-B','BB');
insert into employees(id,employee_code,full_name,store_id,user_id,status,date_of_birth) values
 (u(7161),'BD61','N61',u(7961),u(7061),'active','2001-12-23'),(u(7162),'BD62','N62',u(7962),u(7062),'active','1999-12-24'),
 (u(7163),'BD63','N63',u(7961),u(7063),(select x from unnest(enum_range(null::employee_status)) x where x<>'active' limit 1),'1999-12-23'),
 (u(7165),'BD65','N65',u(7962),null,'active','1990-12-23');
insert into user_store_access(user_id,store_id,role) values(u(7061),u(7961),'staff'),(u(7062),u(7962),'staff');
set session_replication_role=origin;
create function pg_temp.names() returns text language sql as $$select coalesce(string_agg(x->>'full_name'||'@'||(x->>'store_name')||case when (x->>'is_me')::boolean then '*' else '' end,','),'-') from jsonb_array_elements(public.brewsip_birthdays_today()) x$$;
grant execute on function pg_temp.names() to authenticated;
select act(7061); set role authenticated;
select t('own birthday marked, other store too, resigned and tomorrow left out: '||pg_temp.names(), pg_temp.names()='N61@BA*,N65@BB');
select t('no date of birth is given away', not public.brewsip_birthdays_today()::text ~ '1990|2001|birth|12-23');
select act(7062); select t('staff of the other store sees the same '||pg_temp.names(), pg_temp.names()='N61@BA,N65@BB');
select act(1); select t('Owner '||pg_temp.names(), pg_temp.names()='N61@BA,N65@BB');
select act(7064); select t('account without a store sees nobody', pg_temp.names()='-');
reset role;
select t('not for people who are not signed in', not has_function_privilege('anon','public.brewsip_birthdays_today()','execute'));
-- 29/02: on 28/02 in a common year, on the day itself in a leap year.
set session_replication_role=replica; update employees set date_of_birth='2000-02-29' where id=u(7165); update employees set date_of_birth='2001-02-28' where id=u(7161); set session_replication_role=origin;
create or replace function private.v1_now_vn() returns timestamp language sql stable as $$select timestamp '2027-02-28 09:00'$$;
select act(7062); select t('28/02/2027 '||pg_temp.names(), pg_temp.names()='N61@BA,N65@BB');
create or replace function private.v1_now_vn() returns timestamp language sql stable as $$select timestamp '2028-02-28 09:00'$$;
select t('28/02/2028 '||pg_temp.names(), pg_temp.names()='N61@BA');
create or replace function private.v1_now_vn() returns timestamp language sql stable as $$select timestamp '2028-02-29 09:00'$$;
select t('29/02/2028 '||pg_temp.names(), pg_temp.names()='N65@BB');
select 'done birthdays';
