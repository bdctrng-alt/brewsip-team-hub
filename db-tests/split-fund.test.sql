-- 92: from 01/2027 the 1.000.000đ fund = 500.000 hiệu suất (no minimum) + 500.000 chuyên cần (from 100 h part-time /
-- 200 h full-time, all stores together), both hours × KPI coefficient. 2026 keeps 1.000.000 + old attendance fund.
update bonus_settings set performance_fund = 500000, attendance_fund = 500000 where true;
set session_replication_role=replica;
insert into stores(id,store_code,store_name) values(u(996),'SF','SF'),(u(997),'SG','SG');
insert into employees(id,employee_code,full_name,store_id,employment_type,user_id) values
  (u(196),'E196','A 208h',u(996),'full_time',null),(u(197),'E197','B 80h',u(996),'part_time',null),
  (u(198),'E198','C 120h',u(996),'part_time',null),(u(199),'E199','D 292h',u(996),'full_time',null);
insert into monthly_timesheets(store_id,employee_id,month,hours,ot_hours,entered_by) values
  (u(996),u(196),'2027-01',208,0,u(4)),(u(996),u(197),'2027-01',80,0,u(4)),(u(996),u(198),'2027-01',120,0,u(4)),(u(996),u(199),'2027-01',292,0,u(4)),
  (u(996),u(196),'2026-12',208,0,u(4)),(u(996),u(197),'2026-12',80,0,u(4)),(u(996),u(198),'2026-12',120,0,u(4)),(u(996),u(199),'2026-12',292,0,u(4));
-- C: 8 points off → 92 → coefficient 0,95.
insert into violation_records(store_id,employee_id,violation_rule_id,incident_date,status,rule_snapshot) values
  (u(996),u(198),u(601),'2027-01-10','approved','{"violation_name":"x","point_deduction":8}');
set session_replication_role=origin;
create function pg_temp.b(e int, k text, m text default '2027-01') returns numeric language sql as $$
  select (x->>k)::numeric from jsonb_array_elements(private.v1_bonus_compute(public.u(996),m)->'people') x where x->>'employee_id'=public.u(e)::text $$;
select t('92: 208 h at 1 gets both halves (297.143 ±1)', abs(pg_temp.b(196,'performance_bonus')+pg_temp.b(196,'attendance_bonus')-297143)<=1);
select t('92: 80 h part-time gets only hiệu suất (57.143)', pg_temp.b(197,'performance_bonus')=57143 and pg_temp.b(197,'attendance_bonus')=0);
select t('92: 120 h part-time at 0,95 = 162.857 ±1', abs(pg_temp.b(198,'performance_bonus')+pg_temp.b(198,'attendance_bonus')-162857)<=1);
select t('92: reason "Chưa đủ 100 giờ"', (select x->>'attendance_reason' from jsonb_array_elements(private.v1_bonus_compute(u(996),'2027-01')->'people') x where x->>'employee_id'=u(197)::text)='Chưa đủ 100 giờ');
select t('92: no half is paid over 500.000', (private.v1_bonus_compute(u(996),'2027-01')->>'performance_paid')::numeric<=500000 and (private.v1_bonus_compute(u(996),'2027-01')->>'attendance_paid')::numeric<=500000);
select t('92: December keeps 1.000.000 + old attendance fund', private.v1_bonus_compute(u(996),'2026-12')->'settings'->>'performance_fund'='1000000' and private.v1_bonus_compute(u(996),'2026-12')->'settings'->>'attendance_fund'='1000000' and pg_temp.b(197,'attendance_bonus','2026-12')=0 and pg_temp.b(196,'attendance_bonus','2026-12')>0);
-- Two stores: 30 h more at another store → 110 h together → chuyên cần at the first store.
set session_replication_role=replica;
insert into monthly_timesheets(store_id,employee_id,month,hours,ot_hours,entered_by) values(u(997),u(197),'2027-01',30,0,u(4));
set session_replication_role=origin;
select t('92: hours at both stores count together for the 100 h', pg_temp.b(197,'attendance_bonus')=57143);
-- A first no-show loses both halves.
set session_replication_role=replica;
insert into violation_records(store_id,employee_id,violation_rule_id,incident_date,status,rule_snapshot) values
  (u(996),u(199),u(601),'2027-01-12','approved','{"violation_name":"Tự ý bỏ ca (lần đầu)","point_deduction":0}');
set session_replication_role=origin;
select t('92: a no-show loses both halves', pg_temp.b(199,'performance_bonus')=0 and pg_temp.b(199,'attendance_bonus')=0 and pg_temp.b(196,'attendance_bonus')>0);
select 'done split-fund';
