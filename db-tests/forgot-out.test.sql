-- 116: "Quên Ra ca" starts 10 minutes after the shift end. The clock is 23/12/2026 10:00 in Vietnam.
set session_replication_role=replica;
insert into stores(id,store_code,store_name) values(u(947),'FO','FO');
insert into employees(id,employee_code,full_name,store_id,employment_type,user_id) values
  (u(94711),'E94711','Hết ca 5 phút',u(947),'part_time',null),(u(94712),'E94712','Hết ca 11 phút',u(947),'part_time',null),(u(94713),'E94713','Đã ra ca',u(947),'part_time',null);
insert into attendance_records(store_id,employee_id,work_date,sched_start,sched_end,check_in_at,check_out_at) values
  (u(947),u(94711),'2026-12-23','07:00','09:55','2026-12-23 07:00+07',null),
  (u(947),u(94712),'2026-12-23','07:00','09:49','2026-12-23 07:00+07',null),
  (u(947),u(94713),'2026-12-23','07:00','09:49','2026-12-23 07:00+07','2026-12-23 09:49+07');
set session_replication_role=origin;
create function pg_temp.fo(e int) returns text language sql as $$
  select (private.v1_att_json(r)->>'forgot_out')||' '||private.v1_att_pending(r)||' '||coalesce(private.v1_att_json(r)->>'pay_status','-')||' '||private.v1_att_minutes(r) from public.attendance_records r where r.employee_id=public.u(e) $$;
select t('116: 5 minutes after the end = still working, nothing to confirm, no hours yet', pg_temp.fo(94711)='false false - 0');
select t('116: 11 minutes after the end = forgot Ra ca', pg_temp.fo(94712)='true true pending 0');
select t('116: left on time = nothing', pg_temp.fo(94713)='false false - 169');
select 'done forgot-out';
