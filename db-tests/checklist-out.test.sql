-- Ra ca and people who work across two shifts (Owner 2026-12-24), on their own store E (905). Clock = 23/12/2026 10:00 in Vietnam.
-- 12 = Quản lý, 6, 9, 13, 14 = Nhân viên, 11 = Trưởng ca. "Khung ca" is moved around 10:00, one test after the other, each rolled back.
set session_replication_role=replica;
insert into stores(id,store_code,store_name) values(u(905),'STORE-E','E');
insert into auth.users(id) select u(g) from unnest(array[13,14]) g; insert into profiles(id,full_name) select u(g),'P'||g from unnest(array[13,14]) g on conflict do nothing;
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(100+g),'E'||g,'N'||g,u(905),u(g),'full_time' from unnest(array[13,14]) g;
insert into user_store_access(user_id,store_id,role) select u(g),u(905),case g when 12 then 'manager' when 11 then 'shift_leader' else 'staff' end::app_role from unnest(array[6,9,11,12,13,14]) g;
insert into employee_store_links(employee_id,store_id,position,is_active,updated_by) select u(100+g),u(905),'Barista',true,u(1) from unnest(array[6,9,11,12]) g;
insert into schedule_weeks(id,store_id,week_start,status) values(u(90705),u(905),'2026-12-21','published');
insert into kiosk_devices(id,store_id,name,token_hash,code_key,created_by) values(u(99905),u(905),'quầy','e','key',u(1));
-- an earlier test left person 9 punched in elsewhere
delete from attendance_records where work_date='2026-12-23' and employee_id=u(109);
set session_replication_role=origin;
create or replace function item(n int,label text,more jsonb default '{}') returns jsonb language sql as $$ select jsonb_build_object('id',public.u(n),'label',label,'required',true,'evidence_required',false)||more $$;
create function hours_e(a time,b time,c time,d time) returns void language sql as $$
  insert into public.shift_types(id,store_id,name,start_time,end_time) values(public.u(8831),public.u(905),'Ca Sáng 7',a,b),(public.u(8832),public.u(905),'Ca Chiều 4',b,c),(public.u(8833),public.u(905),'Ca Tối 6',c,d)
  on conflict(id) do update set start_time=excluded.start_time,end_time=excluded.end_time $$;
-- on the schedule, and punched in at _in when given
create function plan_e(e int,a time,b time,_in time default null) returns void language plpgsql as $$ declare i uuid:=gen_random_uuid(); begin
  insert into public.schedule_assignments(id,week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by) values(i,public.u(90705),public.u(905),public.u(100+e),'2026-12-23',public.u(8831+(select count(*)::int from public.schedule_assignments where employee_id=public.u(100+e) and work_date='2026-12-23')),'ca '||a,a,b,public.u(12));
  if _in is not null then insert into public.attendance_records(store_id,employee_id,work_date,assignment_id,shift_name,sched_start,sched_end,check_in_at,in_source)
    values(public.u(905),public.u(100+e),'2026-12-23',i,'ca '||a,a,b,private.v1_vn_ts('2026-12-23',_in),'qr'); end if; end $$;
create function qr() returns text language sql as $$ select concat_ws('.',public.u(99905),w,private.v1_qr_sig('key',public.u(99905),w)) from private.v1_qr_window(now()) w $$;
create function te(l text) returns checklist_tasks language sql as $$ select * from public.checklist_tasks where store_id=public.u(905) and label=l and origin_date='2026-12-23' $$;
create function ge(p int,l text,a text,d jsonb default '{}') returns text language plpgsql as $$ begin perform public.act(p); perform public.brewsip_checklist_act((public.te(l)).id,a,d); return 'OK'; exception when others then return sqlerrm; end $$;
-- what the scan asks this person for: labels
create function asks(p int) returns text language plpgsql as $$ begin perform public.act(p); return (select coalesce(string_agg(x->>'label',', ' order by o),'-') from jsonb_array_elements(public.brewsip_attendance_scan(public.qr())->'leaving'->'tasks') with ordinality z(x,o)); end $$;
-- Ra ca with one reason for everything asked; null = no reasons
create function out_e(p int,r text) returns text language plpgsql as $$ declare j jsonb; begin perform public.act(p);
  j:=public.brewsip_attendance_scan(public.qr())->'leaving'->'tasks';
  j:=public.brewsip_attendance_punch(public.qr(),'out','về',case when r is null then '[]' else (select coalesce(jsonb_agg(jsonb_build_object('task',x->'id','reason',r)),'[]') from jsonb_array_elements(j) x) end);
  return 'OK '||coalesce(j->>'handed_over','0'); exception when others then return sqlerrm; end $$;
create function open_e() returns void language plpgsql as $$ begin perform public.act(12); perform public.brewsip_checklist_day(public.u(905)); end $$;

select hours_e('07:00','12:00','18:00','23:00');
select act(12);
insert into checklist_templates(id,store_id,name,kind,slot,items) values
 (u(90971),u(905),'Sáng E','shift','morning',jsonb_build_array(item(93001,'E lau quầy'),item(93002,'E ủ trà'),item(93003,'E chốt két','{"transferable":false}'),item(93004,'E của N9',jsonb_build_object('assignee',u(109))))),
 (u(90972),u(905),'Chiều E','shift','afternoon',jsonb_build_array(item(93005,'E chiều')));

-- A. In the middle of ca sáng
begin;
select plan_e(6,'07:00','12:00','07:00'), plan_e(9,'07:00','12:00','07:00'); select open_e();
select t('A colleague still there: only own work asked', asks(6)='-' and asks(9)='E của N9');
select t('A reason first: '||e, e like 'Còn 1 việc%') from out_e(9,null) e;
select t('A …and still in', exists(select 1 from attendance_records where employee_id=u(109) and store_id=u(905) and check_out_at is null));
select t('A bad reason refused', out_e(9,'lazy') like '%Chọn lý do%' and out_e(9,'other') like '%Ghi rõ%');
select t('A out, nothing handed over: '||e, e='OK 0') from out_e(9,'busy') e;
select t('A kept with the reason, still ca sáng', k.block_reason='busy' and k.blocked_by=u(9) and k.carry_count=0 and k.status='blocked') from te('E của N9') k;
select t('A last one: all shared work, not N9''s: '||a, a='E lau quầy, E ủ trà, E chốt két') from asks(6) a;
create temp table before_e on commit drop as select id,label from checklist_tasks where store_id=u(905);
select t('A last one out: '||e, e='OK 3') from out_e(6,'understaffed') e;
select t('A handed to ca chiều at once, same task', k.holder_slot='afternoon' and k.carry_count=1 and k.status='transferred' and k.review_status='pending' and k.id=(select id from before_e where label=k.label)) from te('E lau quầy') k;
select t('A reasons went along', (select string_agg(m.reason||m.reported_by::text,',' order by k.sort_order)=concat_ws(',','understaffed'||u(6),'understaffed'||u(6),'understaffed'||u(6),'busy'||u(9)) from checklist_task_transfers m join checklist_tasks k on k.id=m.task_id where k.store_id=u(905) and m.seq=1));
select t('A chốt két stays for the manager', k.stopped_at is not null and k.holder_slot='morning' and k.review_status='pending') from te('E chốt két') k;
select t('A work of ca chiều untouched, no copies', (te('E chiều')).carry_count=0 and (select count(*)=5 from checklist_tasks where store_id=u(905)));
select open_e(); select t('A opened again: moved once', (select count(*)=4 from checklist_task_transfers where store_id=u(905)));
select t('A in the log', exists(select 1 from checklist_task_events where task_id=(te('E ủ trà')).id and action='block' and detail->>'at_out'='true'));
select plan_e(14,'09:30','12:00','09:50');
select t('A somebody of ca sáng comes and does it: in time', ge(14,'E lau quầy','done')='OK' and (te('E lau quầy')).review_status='none' and (te('E lau quầy')).done_slot='morning');
rollback;

-- B. Somebody still to come, absent, forgot Ra ca, manager
begin;
select plan_e(6,'07:00','12:00','07:00'), plan_e(9,'10:30','14:00'); select open_e();
select t('B colleague comes at 10:30: not the last', asks(6)='-' and out_e(6,null)='OK 0' and (te('E ủ trà')).carry_count=0);
rollback;
begin;
select plan_e(6,'07:00','12:00','07:00'), plan_e(13,'07:00','12:00'), plan_e(14,'05:00','08:30','05:00'), plan_e(12,'07:00','15:00','07:00'); select open_e();
select t('B absent, forgot Ra ca, manager do not count', asks(6)='E lau quầy, E ủ trà, E chốt két');
select t('B Quản lý is not asked', asks(12)='-' and out_e(12,null)='OK 0');
rollback;
begin;
select plan_e(6,'07:00','12:00','09:45'); select open_e();
select t('B in for 15 minutes: not their shift', asks(6)='-' and out_e(6,null)='OK 0');
rollback;
begin;
select plan_e(6,'07:00','09:30','07:00'), plan_e(6,'10:30','12:00'); select open_e();
select t('B gãy: back at 10:30, so not the last', asks(6)='-');
rollback;

-- C. The shift is over
begin;
select plan_e(6,'07:00','09:45','07:00'), plan_e(9,'07:00','14:30','07:00'), plan_e(13,'09:45','18:00','09:45'); select open_e();
select hours_e('07:00','09:45','18:00','23:00'); select open_e();
select t('C over: moved by itself, no reason yet', k.carry_count=1 and k.holder_slot='afternoon') from te('E lau quầy') k;
select t('C ca chiều is not asked for ca sáng', asks(13)='-');
select t('C ca sáng is not asked while Full sáng is in', asks(6)='-' and out_e(6,null)='OK 0');
select t('C Full sáng answers for it: '||a, a='E lau quầy, E ủ trà, E chốt két, E của N9') from asks(9) a;
select t('C Full sáng finishes it', ge(9,'E lau quầy','done')='OK');
select t('C …ca sáng did it in time', k.review_status='none' and k.done_slot='morning' and k.done_by=u(9)) from te('E lau quầy') k;
select t('C ca chiều helps while Full sáng is in', ge(13,'E ủ trà','done')='OK');
select t('C …nothing to explain, the doer is kept', k.review_status='none' and k.done_slot='afternoon' and k.done_by=u(13) and k.carry_count=1) from te('E ủ trà') k;
select t('C …not asked at Ra ca', asks(9)='E chốt két, E của N9');
select t('C …counts as done, for ca chiều to be thanked', private.v1_cl_result(te('E ủ trà'))='done' and exists(select 1 from private.v1_cl_helped(u(905),'2026-12-23','2026-12-23') where task_id=(te('E ủ trà')).id and employee_id=u(113)));
select t('C …tick taken back: open and waiting again', ge(13,'E ủ trà','undo')='OK' and asks(9)='E ủ trà, E chốt két, E của N9');
select t('C ca sáng may write it without being asked', ge(6,'E ủ trà','explain','{"reason":"busy"}')='OK' and asks(9)='E chốt két, E của N9');
select t('C own work left: reason, no hand-over (ca chiều is there)', out_e(9,'equipment')='OK 0' and (te('E chiều')).carry_count=0);
rollback;
-- no Full sáng: two of ca sáng leave one after the other, the first is asked, nobody twice
begin;
select plan_e(6,'07:00','09:45','07:00'), plan_e(14,'07:00','09:45','07:00'), plan_e(13,'09:45','18:00','09:45'); select open_e(); select hours_e('07:00','09:45','18:00','23:00');
select t('C ca sáng only: asked', asks(6)='E lau quầy, E ủ trà, E chốt két' and out_e(6,'busy')='OK 0');
select t('C reason on ca sáng', m.reason='busy' and m.reported_by=u(6)) from checklist_task_transfers m where task_id=(te('E lau quầy')).id;
select t('C not asked twice', asks(14)='-' and out_e(14,null)='OK 0');
select t('C no Full sáng: ca chiều does it, still a miss of ca sáng', ge(13,'E ủ trà','done')='OK'); select t('C …as stored', k.review_status='pending' and k.done_slot='afternoon') from te('E ủ trà') k;
rollback;
-- Full sáng already left, or never came
begin;
select plan_e(6,'07:00','09:45','07:00'), plan_e(9,'07:00','14:30'); select open_e(); select hours_e('07:00','09:45','18:00','23:00');
select t('C Full sáng not in: ca sáng is asked', asks(6)='E lau quầy, E ủ trà, E chốt két');
rollback;
-- given to one person who left: the Full sáng colleague does not cover for it
begin;
select plan_e(9,'07:00','09:45','07:00'), plan_e(6,'07:00','14:30','07:00'), plan_e(13,'09:45','18:00','09:45'); select open_e(); select hours_e('07:00','09:45','18:00','23:00');
select t('C own work of somebody who left, done by ca chiều', ge(13,'E của N9','done')='OK'); select t('C …as stored: '||(te('E của N9')).review_status||' '||a, (te('E của N9')).review_status='pending' and a='E của N9') from asks(9) a;
rollback;
-- Full sáng an hour and more after the end; a ca sáng person at that time does not count
begin;
select plan_e(6,'05:00','08:00','05:00'), plan_e(9,'05:00','12:00','05:00'); select hours_e('05:00','08:00','18:00','23:00');
insert into checklist_shift_runs(store_id,template_id,run_date,shift,kind,template_snapshot,created_by) select u(905),id,'2026-12-23',name,kind,'{}',u(12) from checklist_templates where id=u(90971);
select open_e();
select t('C 2 hours later', ge(9,'E lau quầy','done')='OK');
select t('C …Full sáng', k.review_status='none' and k.done_slot='morning') from te('E lau quầy') k;
select t('C …chốt két too', ge(9,'E chốt két','done')='OK'); select t('C …as stored', (te('E chốt két')).review_status='none');
rollback;
-- back to back shifts count as one stretch
begin;
select plan_e(9,'05:00','08:00'), plan_e(9,'08:00','12:00','08:00'), plan_e(14,'05:00','08:00'), plan_e(14,'09:30','12:00','09:30'); select hours_e('05:00','08:00','18:00','23:00');
insert into checklist_shift_runs(store_id,template_id,run_date,shift,kind,template_snapshot,created_by) select u(905),id,'2026-12-23',name,kind,'{}',u(12) from checklist_templates where id=u(90971);
select open_e();
select t('C sáng + chiều in a row', ge(9,'E lau quầy','done')='OK'); select t('C …as stored', (te('E lau quầy')).review_status='none');
update attendance_records set check_out_at=now() where employee_id=u(109) and store_id=u(905);
select t('C gap in between: ended', ge(14,'E ủ trà','done')='OK'); select t('C …as stored', (te('E ủ trà')).review_status='pending');
rollback;

-- not on the schedule, only punched in
begin;
insert into attendance_records(store_id,employee_id,work_date,check_in_at,in_source) values(u(905),u(109),'2026-12-23','2026-12-23 07:00+07','qr');
select plan_e(6,'07:00','09:15','07:00'), plan_e(13,'09:15','18:00','09:15'); select open_e(); select hours_e('07:00','09:15','18:00','23:00');
select t('C off-schedule colleague since 07:00 still in: ca sáng not asked', asks(6)='-');
select t('C …helped by ca chiều meanwhile', ge(13,'E ủ trà','done')='OK'); select t('C …as stored', (te('E ủ trà')).review_status='none');
select t('C …finishes it: in time', ge(9,'E lau quầy','done')='OK'); select t('C …as stored', (te('E lau quầy')).review_status='none' and (te('E lau quầy')).done_slot='morning');
select t('C …asked at own Ra ca', asks(9)='E chốt két, E của N9');
update attendance_records set check_in_at='2026-12-22 23:30+07' where employee_id=u(109) and store_id=u(905);
select t('C forgot Ra ca: does not count as in', asks(6)='E chốt két');
rollback;

-- D. Nothing breaks without a checklist, for the app before 61, or when the checklist fails
begin;
select plan_e(6,'07:00','12:00','07:00'); select open_e();
select act(6); select t('D previous app version: out without being asked', brewsip_attendance_punch(qr(),'out','về')->>'check_out' is not null);
select t('D …work handed over, no reason guessed', k.carry_count=1 and m.reason is null) from te('E ủ trà') k join checklist_task_transfers m on m.task_id=k.id;
rollback;
begin;
select plan_e(6,'07:00','12:00','07:00'); select open_e(); update checklist_tasks set status='completed',done_by=u(6),done_at=now(),done_date=origin_date,done_slot=origin_slot where store_id=u(905);
select t('D all done: nothing asked', asks(6)='-' and out_e(6,null)='OK 0');
rollback;
begin;
select plan_e(6,'07:00','12:00','07:00');
create or replace function private.v1_cl_worked(o attendance_records) returns text[] language plpgsql as $$ begin raise exception 'broken'; end $$;
select t('D checklist broken: Ra ca still works', asks(6)='-' and out_e(6,null)='OK 0');
rollback;
begin;
select act(6); select t('D Vào ca', brewsip_attendance_punch(qr(),'in',null,'[]')->>'check_in' is not null);
select act(7); select t('D stranger refused', err(format('select brewsip_attendance_punch(%L,''out'',null,''[]'')',qr())) like '%không thuộc%');
rollback;
-- short on time: early reason is still asked for
begin;
select plan_e(6,'07:00','12:00','07:00'), plan_e(9,'07:00','12:00','07:00'); select open_e(); select act(6);
select t('D về sớm still needs its own reason', err(format('select brewsip_attendance_punch(%L,''out'',null,''[]'')',qr())) like '%về sớm%');
rollback;
select t('D anon cannot call', not has_function_privilege('anon','public.brewsip_attendance_punch(text,text,text,jsonb)','execute') and not has_function_privilege('authenticated','private.v1_cl_punch(text,text,text,jsonb,boolean)','execute') and has_function_privilege('authenticated','public.brewsip_attendance_punch(text,text,text,jsonb)','execute'));
select 'done checklist-out';
