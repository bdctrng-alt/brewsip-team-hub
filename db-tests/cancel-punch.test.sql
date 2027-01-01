-- 118: "Hủy, chấm nhầm" on an off-schedule punch. The clock is 23/12/2026 10:00 in Vietnam.
set session_replication_role=replica;
insert into stores(id,store_code,store_name) values(u(948),'CANP','CANP');
insert into auth.users(id) values(u(94801)),(u(94802)); insert into profiles(id,full_name) values(u(94801),'NV'),(u(94802),'QL') on conflict do nothing;
insert into user_store_access(user_id,store_id,role) values(u(94801),u(948),'staff'),(u(94802),u(948),'manager');
insert into employees(id,employee_code,full_name,store_id,employment_type,user_id) values
  (u(94811),'E94811','Chấm nhầm',u(948),'part_time',u(94801)),(u(94812),'E94812','Quản lý',u(948),'part_time',u(94802));
insert into attendance_records(id,store_id,employee_id,work_date,check_in_at,check_out_at,in_source,out_source,pay_minutes,pay_by) values
  (u(94821),u(948),u(94811),'2026-12-23','2026-12-23 09:00+07',null,'qr',null,null,null),
  (u(94822),u(948),u(94811),'2026-12-20','2026-12-20 08:00+07','2026-12-20 10:00+07','qr','qr',120,u(1)),
  (u(94823),u(948),u(94812),'2026-12-20','2026-12-20 08:00+07','2026-12-20 10:00+07','qr','qr',null,null);
insert into attendance_records(id,store_id,employee_id,work_date,assignment_id,sched_start,sched_end,check_in_at) values
  (u(94824),u(948),u(94811),'2026-12-19',u(94830),'07:00','12:00','2026-12-19 07:00+07');
set session_replication_role=origin;
create function pg_temp.v(r int, b boolean) returns text language sql as $$ select err(format('select public.brewsip_attendance_void(%L,%L)', u(r), b)) $$;
create function pg_temp.d(k text, d date) returns int language sql as $$ select jsonb_array_length(public.brewsip_attendance_day(u(948), d)->k) $$;
create function pg_temp.mins(r int) returns int language sql as $$ select private.v1_att_minutes(x) from public.attendance_records x where id=u(r) $$;
select act(94801);
select t('118: staff cannot cancel', pg_temp.v(94821,true) like 'Chỉ Quản lý%');
select act(94802);
select t('118: not one''s own punch', pg_temp.v(94823,true) like 'Không tự sửa%');
select t('118: not a punch on a shift', pg_temp.v(94824,true) like '%đã gắn vào ca%');
select t('118: cancel an open punch and a paid one', pg_temp.v(94821,true)='NO ERROR' and pg_temp.v(94822,true)='NO ERROR');
select t('118: a second tap changes nothing', pg_temp.v(94822,true)='NO ERROR' and (select count(*)=1 from attendance_corrections where record_id=u(94822)));
select t('118: gone from the day, kept under cancelled', pg_temp.d('unscheduled','2026-12-23')=0 and pg_temp.d('voided','2026-12-23')=1 and pg_temp.d('unscheduled','2026-12-20')=1);
select t('118: 0 hours, nothing waits for a manager', pg_temp.mins(94822)=0 and not exists(select 1 from attendance_records r where r.id in (u(94821),u(94822)) and private.v1_att_pending(r)));
select t('118: the old times are kept in the row and in the history', (select voided_in='2026-12-23 09:00+07' and voided_by=u(94802) from attendance_records where id=u(94821))
  and (select old_in='2026-12-20 08:00+07' and old_out='2026-12-20 10:00+07' and new_in is null from attendance_corrections where record_id=u(94822)));
select t('118: an old screen cannot type hours on it', err(format('select public.brewsip_attendance_fix(%L,null,%L,null,null,%L,null,''x'')',u(94821),u(948),'2026-12-23 08:00+07')) like '%đã hủy%');
select act(94801);
select t('118: gone from the person''s own list', jsonb_array_length(brewsip_my_attendance('2026-12-20','2026-12-23'))=0);
select act(94802);
insert into attendance_records(id,store_id,employee_id,work_date,check_in_at,in_source) values(u(94825),u(948),u(94811),'2026-12-23','2026-12-23 09:30+07','manual');
select t('118: an open punch does not come back while another is open', pg_temp.v(94821,false) like '%đang trong một ca khác%');
select t('118: restore goes through', pg_temp.v(94822,false)='NO ERROR');
select t('118: restore brings back the times and the approved hours', pg_temp.mins(94822)=120
  and (select voided_at is null and check_in_at='2026-12-20 08:00+07' from attendance_records where id=u(94822)) and pg_temp.d('voided','2026-12-20')=0);
set session_replication_role=replica;
insert into payroll_sheets(store_id,month,status,settings_snapshot,prepared_by) values(u(948),'2026-12','submitted','{}',u(1));
set session_replication_role=origin;
select t('118: not in a month that was sent', pg_temp.v(94822,true) like '%đã gửi duyệt%');
select 'done cancel-punch';
