-- Pay, schedule and locking rules (SQL 54, 55). November 2026: 30 days.
\pset tuples_only on
\pset format unaligned
select t('hourly: 3 shifts x 8h x 25.000 = '||base_pay, base_pay=600000) from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(106);
select t('monthly, whole month = '||base_pay, base_pay=6000000) from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(108);
select t('20 minutes late: 7,67h x 20.000 = '||base_pay, base_pay=153400) from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(109);
select t('both kinds: 3.000.000 + 8h x 10.000 = '||base_pay||', 5 minutes extra '||ot_pay, base_pay=3080000 and ot_pay=800) from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(110);
select t('start 16/11 → 15/30 of base '||base_pay||' '||pay_note, base_pay=1500000 and pay_note like '%15/30%') from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(107);
select act(1);
select brewsip_set_compensation(u(106),null,28000,'2026-11-10','x');
select t('rate by date '||base_pay||' '||coalesce(pay_note,'-'), base_pay=8*25000+16*28000) from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(106);
select brewsip_set_compensation(u(106),null,28000,'2026-11-15','move');
select t('moved date '||base_pay, base_pay=16*25000+8*28000) from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(106);
select brewsip_set_compensation(u(108),9000000,null,'2026-11-21','x');
select t('base by date '||base_pay||' '||pay_note, base_pay=6000000*20/30+9000000*10/30) from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(108);
-- move store on 'today' cannot be in Nov: write history directly
insert into private.employee_home_history(employee_id,old_store_id,store_id,from_date) values(u(110),u(901),u(902),'2026-11-11');
set session_replication_role=replica; update employees set store_id=u(902) where id=u(110); set session_replication_role=origin;
select t('moved: old store keeps 10 days + hours '||base_pay, base_pay=1000000+80000) from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(110);
select t('moved: new store 20 days '||base_pay, base_pay=2000000) from private.v1_payroll_rows(u(902),'2026-11') where employee_id=u(110);
-- second store
select brewsip_store_link_save_from(u(106),u(902),'Barista',3000000,0,true,'','2026-11-21');
select t('link from date '||base_pay, base_pay=1000000) from private.v1_payroll_rows(u(902),'2026-11') where employee_id=u(106);
select brewsip_store_link_save(u(109),u(902),'Barista',3000000,0,true,'');
select t('link no date = whole month '||base_pay, base_pay=3000000) from private.v1_payroll_rows(u(902),'2026-11') where employee_id=u(109);
select brewsip_store_link_save(u(109),u(902),'Barista',3000000,0,false,'');
select t('link off today → Nov unchanged', base_pay=3000000) from private.v1_payroll_rows(u(902),'2026-11') where employee_id=u(109);
-- my pay = payroll
select act(6);
select t('my pay = payroll', (select sum((x->>'earned')::numeric) from jsonb_array_elements(brewsip_my_pay_month('2026-11')) x where x->>'store_id'=u(901)::text)=(select base_pay+ot_pay from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(106)));
select t('quote runs '||private.v1_advance_quote(u(108),u(901))::text, true);
-- saved hours
select act(4);
select brewsip_timesheet_save(u(901),'2026-11','[{"employee_id":"00000000-0000-0000-0000-000000000106","hours":10}]');
select t('saved hours at average rate '||base_pay, base_pay=round(10*(16*25000+8*28000)/24.0)) from private.v1_payroll_rows(u(901),'2026-11') where employee_id=u(106);
-- fix → late re-marked
select brewsip_attendance_late(id,'unexcused','a')->>'late_status' from attendance_records where employee_id=u(109);
select t('late 20 → V2', exists(select 1 from violation_records where status='approved' and violation_rule_id=u(602)));
select brewsip_attendance_fix(id,null,u(901),null,null,'2026-11-10 07:12+07',check_out_at,'r') is not null from attendance_records where employee_id=u(109);
select t('fix 12 min → V1 only', (select string_agg(violation_rule_id::text,',') from violation_records where status='approved')=u(601)::text);
select brewsip_attendance_fix(id,null,u(901),null,null,'2026-11-10 07:05+07',check_out_at,'r') is not null from attendance_records where employee_id=u(109);
select t('fix 5 min → none', not exists(select 1 from violation_records where status='approved') and (select late_status is null from attendance_records where employee_id=u(109)));
-- schedule version
select t('stale save: '||err($$select brewsip_schedule_save_checked(u(901),'2026-11-09','[]','2020-01-01')$$), err($$select brewsip_schedule_save_checked(u(901),'2026-11-09','[]','2020-01-01')$$) like 'Lịch tuần này vừa%');
select t('remove punched: '||e, e like '%đã chấm công%') from (select err($$select brewsip_schedule_save_checked(u(901),'2026-11-09','[]',(select updated_at from schedule_weeks where id=u(701)))$$) e) z;
create temp table cur as select jsonb_agg(jsonb_build_object('employee_id',employee_id,'date',work_date,'shift_type_id',shift_type_id)) j from schedule_assignments where week_id=u(701);
select t('fresh save '||e, e='NO ERROR') from (select err($$select brewsip_schedule_save_checked(u(901),'2026-11-09',(select j from cur),(select updated_at from schedule_weeks where id=u(701)))$$) e) z;
-- decision 4
select t('manager hides OP pay', not private.v1_pay_visible_at(u(103),u(901)) and private.v1_pay_visible_at(u(106),u(901)) and private.v1_pay_visible_at(u(104),u(901)));
select act(2); select t('partner sees OP pay', private.v1_pay_visible_at(u(103),u(901))); select act(4);
-- payroll save, stale lines, none/negative
select brewsip_payroll_save(u(901),'2026-11','[]',false) is not null;
select t('pay_note stored', exists(select 1 from payroll_lines where pay_note is not null));
set session_replication_role=replica; update employees set store_id=u(902) where id=u(112); set session_replication_role=origin;
select brewsip_payroll_save(u(901),'2026-11','[]',false) is not null;
select t('stale line gone', not exists(select 1 from payroll_lines where employee_id=u(112)));
select t('negative: '||e, e like 'Thực nhận%') from (select err($$select brewsip_payroll_save(u(901),'2026-11','[{"employee_id":"00000000-0000-0000-0000-000000000109","adjust":-9000000,"reason":"x"}]',true)$$) e) z;
select brewsip_payroll_save(u(901),'2026-11','[]',true) is not null;
select t('sheet submitted', (select status='submitted' from payroll_sheets));
select t('locked '||n||': '||e, e like '%đã gửi duyệt hoặc đã chốt%') from (values
 ('fix',err($$select brewsip_attendance_fix(id,null,u(901),null,null,check_in_at,check_out_at,'r') from attendance_records where employee_id=u(109)$$)),
 ('ot',err($$select brewsip_attendance_ot(id,5,'r') from attendance_records where employee_id=u(109)$$)),
 ('hours',err($$select brewsip_timesheet_save(u(901),'2026-11','[]')$$)),
 ('schedule',err($$select brewsip_schedule_save(u(901),'2026-11-09',(select j||jsonb_build_object('employee_id',u(111),'date','2026-11-11','shift_type_id',u(801)) from cur))$$)),
 ('unpublish',err($$select brewsip_schedule_publish(u(901),'2026-11-09',false)$$)),
 ('leave',err($$select brewsip_attendance_leave(id,'x') from schedule_assignments where employee_id=u(109)$$))) v(n,e);
select t('same schedule still saves', err($$select brewsip_schedule_save(u(901),'2026-11-09',(select j from cur))$$)='NO ERROR');
-- violation about self
select act(5);
insert into violation_records(id,employee_id,store_id,violation_rule_id,incident_date) values(u(501),u(104),u(901),u(601),'2026-12-01');
select act(4);
select t('self decide: '||e, e like '%về chính mình%') from (select err($$update violation_records set status='rejected',decision_reason='x' where id=u(501)$$) e) z;
select act(2); insert into monthly_bonus_sheets(store_id,month,status,settings_snapshot) values(u(901),'2026-12','approved','{}');
select act(1);
select t('bonus locked violation: '||e, e like '%Mở lại bảng thưởng%') from (select err($$update violation_records set status='approved',decision_reason='x' where id=u(501)$$) e) z;
-- raise stale
insert into raise_proposals(id,employee_id,store_id,employee_name,proposed_by,current_hourly_rate,proposed_hourly_rate,reason,facts,status) values(u(401),u(109),u(901),'N9',u(4),18000,22000,'r','{}','pending');
select t('stale raise: '||e, e like '%đã đổi sau khi%') from (select err($$select brewsip_decide_raise(u(401),'approve','',null)$$) e) z;
-- resigned
update employees set status='resigned' where id=u(108);
select t('locked user inactive', (select banned_until>now() from auth.users where id=u(8)));
select act(8); select t('banned = not active', not private.is_active_user()), t('no pay box', brewsip_my_pay_month('2026-12')='[]'), t('cancel refused', err($$select brewsip_advance_cancel(u(1))$$) like '%khóa%');
select act(1);
select t('left today: Dec base '||base_pay||' '||coalesce(pay_note,''), base_pay=round(9000000*extract(day from private.v1_now_vn())/31)) from private.v1_payroll_rows(u(901),'2026-12') where employee_id=u(108);
select t('audit detail '||left(brewsip_admin_audit_changes(id)::text,120), jsonb_array_length(brewsip_admin_audit_changes(id))>0) from audit_logs where table_name='employees' and new_data->>'status'='resigned' limit 1;
select t('range', jsonb_array_length(brewsip_attendance_range(u(901),'2026-11-01','2026-11-30'))=30);
select t('inbox', brewsip_approval_inbox() is not null);
select 'done pay';
