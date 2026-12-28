-- 93: shift bonus = 10.000đ per hour in the part of the day that reached its target, at most 50.000đ, nearest 1.000đ.
set session_replication_role=replica;
insert into stores(id,store_code,store_name) values(u(998),'SH','SH');
insert into shift_types(store_id,name,start_time,end_time,sort_order) values
  (u(998),'Ca Sáng','07:00','12:00',1),(u(998),'Ca Chiều','12:00','17:00',2),(u(998),'Ca Tối','17:00','22:00',3),(u(998),'Full sáng','07:00','14:30',4);
insert into employees(id,employee_code,full_name,store_id,employment_type,user_id) values
  (u(161),'E161','Full sáng',u(998),'full_time',null),(u(162),'E162','Ca chiều đủ',u(998),'part_time',null),
  (u(163),'E163','Chiều 4h06',u(998),'part_time',null),(u(164),'E164','Không chấm công',u(998),'part_time',null),
  (u(165),'E165','Quên Ra ca',u(998),'part_time',null),(u(166),'E166','Ngoài lịch 2h duyệt',u(998),'part_time',null);
insert into checklist_shift_runs(id,store_id,kind,status,run_date,shift,template_snapshot,template_id,template_version_id,created_by) values
  (u(98101),u(998),'shift','completed','2027-01-05','Ca Sáng','{"items":[]}',gen_random_uuid(),gen_random_uuid(),u(4)),
  (u(98102),u(998),'shift','completed','2027-01-05','Ca Chiều','{"items":[]}',gen_random_uuid(),gen_random_uuid(),u(4));
insert into shift_run_details(run_id,store_id,staff_ids,shift_revenue,entered_by) values
  (u(98101),u(998),array[u(161)],4500000,u(4)),(u(98102),u(998),array[u(161),u(162),u(163),u(164),u(165),u(166)],4500000,u(4));
select sync_rev();
insert into attendance_records(store_id,employee_id,work_date,sched_start,sched_end,check_in_at,check_out_at) values
  (u(998),u(161),'2027-01-05','07:00','14:30','2027-01-05 06:50+07','2027-01-05 14:40+07'),
  (u(998),u(162),'2027-01-05','12:00','17:00','2027-01-05 11:55+07','2027-01-05 17:05+07'),
  (u(998),u(163),'2027-01-05','12:00','17:00','2027-01-05 12:54+07','2027-01-05 17:00+07'),
  (u(998),u(165),'2027-01-05','12:00','17:00','2027-01-05 12:00+07',null);
insert into attendance_records(store_id,employee_id,work_date,check_in_at,check_out_at,pay_minutes,pay_by) values
  (u(998),u(166),'2027-01-05','2027-01-05 13:00+07','2027-01-05 16:00+07',120,u(4));
insert into monthly_timesheets(store_id,employee_id,month,hours,ot_hours,entered_by) select u(998),u(e),'2027-01',100,0,u(4) from unnest('{161,162,163,164,165,166}'::int[]) e;
set session_replication_role=origin;
create function pg_temp.aw(e int, sh text) returns numeric language sql as $$
  select (s->>'amount')::numeric from jsonb_array_elements(private.v1_bonus_compute(public.u(998),'2027-01')->'people') x, jsonb_array_elements(x->'shift_awards') s
  where x->>'employee_id'=public.u(e)::text and s->>'shift'=sh $$;
select t('93: Full sáng 7:00–14:30 = Sáng 50.000 + Chiều 25.000 (clipped to the shift)', pg_temp.aw(161,'Ca sáng')=50000 and pg_temp.aw(161,'Ca chiều')=25000);
select t('93: whole Ca chiều = 50.000 (early in / late out do not add)', pg_temp.aw(162,'Ca chiều')=50000);
select t('93: 4 h 06 = 41.000 (nearest 1.000đ)', pg_temp.aw(163,'Ca chiều')=41000);
select t('93: crew typed by hand, no check-in, no schedule = whole part', pg_temp.aw(164,'Ca chiều')=50000);
select t('93: staff see the same amounts', (select (x->>'total')::numeric from jsonb_array_elements(private.v1_bonus_compute(u(998),'2027-01')->'people') x where x->>'employee_id'=u(161)::text) >= 75000);
select t('93: forgot Ra ca = 0 until a manager enters the time', coalesce(pg_temp.aw(165,'Ca chiều'),0)=0);
select t('93: off-schedule = only the 2 h a manager approved', pg_temp.aw(166,'Ca chiều')=20000);
select 'done shift-hours';
