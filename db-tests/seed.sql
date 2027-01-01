-- Made-up people. u(n) = fixed id, act(n) = sign in as person n, t() = one check, err() = the error text of a statement.
-- 1 Owner, 2 Partner, 3 Operating Partner, 4 manager (sees pay, also store B), 5 manager without Xem lương, 6-12 staff; all store A.
create function auth.role() returns text language sql stable as $$select current_user::text$$; grant execute on function auth.role() to anon, authenticated;
set session_replication_role=replica;
create function u(n int) returns uuid language sql immutable as $$select ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid$$;
create function act(n int) returns void language sql as $$select set_config('request.jwt.claim.sub',u(n)::text,false)$$;
insert into stores(id,store_code,store_name) values(u(901),'STORE-A','A'),(u(902),'STORE-B','B');
insert into auth.users(id) select u(g) from generate_series(1,12) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(1,12) g on conflict do nothing;
-- 1 owner 2 partner 3 op 4 mgr 5 mgr2 6.. staff
insert into user_roles(user_id,role) values(u(1),'owner');
insert into user_store_access(user_id,store_id,role,can_view_compensation) values(u(2),u(901),'partner',false),(u(3),u(901),'operating_partner',false),(u(4),u(901),'manager',true),(u(5),u(901),'manager',false),(u(4),u(902),'manager',true);
insert into user_store_access(user_id,store_id,role) select u(g),u(901),'staff' from generate_series(6,12) g;
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type,start_date) select u(100+g),'E'||g,'N'||g,u(901),u(g),'full_time',case g when 7 then date '2026-11-16' end from generate_series(2,12) g;
insert into employee_compensation(employee_id,base_salary,hourly_rate) values(u(106),null,25000),(u(107),3000000,null),(u(108),6000000,null),(u(109),null,20000),(u(110),3000000,10000),(u(103),9000000,null),(u(104),5000000,null);
insert into payroll_settings(meal_allowance,meal_min_hours,ot_multiplier,advance_percent,advance_from_day,advance_per_month) values(25000,7,1,50,1,1);
insert into shift_types(id,store_id,name,start_time,end_time,sort_order) values(u(801),u(901),'S','07:00','15:00',1),(u(802),u(901),'C','15:00','23:00',2);
insert into schedule_weeks(id,store_id,week_start,status) values(u(701),u(901),'2026-11-09','published'),(u(702),u(901),'2026-11-16','published');
create function sh(e int,d date,i text,o text,w int default 701) returns uuid language plpgsql as $$declare a uuid:=gen_random_uuid(); r uuid:=gen_random_uuid(); begin
insert into public.schedule_assignments(id,week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by) values(a,u(w),u(901),u(100+e),d,u(801),'S','07:00','15:00',u(4));
if i is not null then insert into public.attendance_records(id,store_id,employee_id,work_date,assignment_id,shift_name,sched_start,sched_end,check_in_at,check_out_at) values(r,u(901),u(100+e),d,a,'S','07:00','15:00',(d+i::time) at time zone 'Asia/Ho_Chi_Minh',(d+o::time) at time zone 'Asia/Ho_Chi_Minh'); end if; return r; end$$;
select sh(6,'2026-11-09','07:00','15:00'),sh(6,'2026-11-12','07:00','15:00'),sh(9,'2026-11-10','07:20','15:00'),sh(10,'2026-11-09','07:00','15:05'),sh(6,'2026-11-17','07:00','15:00',702);
insert into violation_rules(id,violation_code,violation_name,severity,point_deduction) values(u(601),'VP001','Đi muộn 11–15 phút','V1',3),(u(602),'VP002','Đi muộn 16–30 phút','V1',5);
insert into bonus_settings(performance_fund,revenue_fund,revenue_target,shift_bonus,shift_target,shift_target_evening,coef_bands,full_time_hours,part_time_min_hours,attendance_fund,attendance_late_step,attendance_zero_on_absence) values(1000000,2000000,300000000,50000,4000000,2000000,'[{"min":95,"coef":1},{"min":60,"coef":0.5}]',200,100,1000000,0.1,true);
set session_replication_role=origin;
create function t(n text,ok boolean) returns text language sql as $$select case when ok then 'ok   ' else 'FAIL ' end||n$$;
create function err(q text) returns text language plpgsql as $$begin execute q; return 'NO ERROR'; exception when others then return sqlerrm; end$$;
grant execute on function u(int), act(int), t(text,boolean), err(text) to anon, authenticated;
-- 96: shift revenue lives per store, day and part; tests that type it per checklist run copy it over with this.
create function public.sync_rev() returns void language sql as $$
  insert into public.store_shift_revenue(store_id,work_date,slot,revenue,status)
  select distinct on (r.store_id, r.run_date, private.v1_cl_slot_of(null,r.kind,r.shift)) r.store_id, r.run_date, private.v1_cl_slot_of(null,r.kind,r.shift), sd.shift_revenue, 'approved'
  from public.shift_run_details sd join public.checklist_shift_runs r on r.id=sd.run_id where sd.shift_revenue is not null
  order by r.store_id, r.run_date, private.v1_cl_slot_of(null,r.kind,r.shift), sd.shift_revenue desc
  on conflict (store_id,work_date,slot) do update set revenue=excluded.revenue $$;
set session_replication_role=replica;
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) values(u(99199),'OWNER-ALL','Owner',u(902),u(1),'full_time');
set session_replication_role=origin;
-- 121: a checklist opens only when somebody is in the shift. This puts the Owner (never counted as crew) in every shift of the store, for tests about something else.
create function public.always_manned(week int, store int) returns void language sql as $$
  insert into public.schedule_assignments(week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by)
  select public.u(week),public.u(store),public.u(99199),g::date,public.u(store),'x','00:00','23:59',public.u(1) from generate_series(date '2026-12-01','2026-12-31','1 day') g $$;
