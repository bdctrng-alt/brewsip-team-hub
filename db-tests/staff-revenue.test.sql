-- 112: who types the revenue of a part of the day. Clock 23/12/2026 10:00. Store 958: morning ends 10:00 unless said otherwise.
-- 3081-3086 staff, 3087 Quản lý.
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(3081,3087) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(3081,3087) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(958),'RV','RV');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(8100+g),'RV'||g,'N'||g,u(958),u(g),'full_time' from generate_series(3081,3087) g;
insert into user_store_access(user_id,store_id,role) select u(g),u(958),case g when 3087 then 'manager' else 'staff' end::app_role from generate_series(3081,3087) g;
insert into shift_types(id,store_id,name,start_time,end_time,sort_order) values(u(8911),u(958),'Ca Sáng','05:00','10:00',1),(u(8912),u(958),'Ca Chiều','10:00','15:00',2),(u(8913),u(958),'Ca Tối','15:00','20:00',3);
insert into schedule_weeks(id,store_id,week_start,status) values(u(90958),u(958),'2026-12-21','published');
set session_replication_role=origin;
-- on the schedule and punched in / out
create function rv(g int,a time,b time,i time default null,o time default null) returns void language plpgsql as $$ declare x uuid:=gen_random_uuid(); begin
  set local session_replication_role=replica;
  insert into public.schedule_assignments(id,week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by)
    values(x,public.u(90958),public.u(958),public.u(8100+g),'2026-12-23',public.u(8911+(select count(*)::int from public.schedule_assignments where employee_id=public.u(8100+g))),'ca',a,b,public.u(3087));
  if i is not null then insert into public.attendance_records(store_id,employee_id,work_date,assignment_id,shift_name,sched_start,sched_end,check_in_at,check_out_at,in_source)
    values(public.u(958),public.u(8100+g),'2026-12-23',x,'ca',a,b,private.v1_vn_ts('2026-12-23',i),private.v1_vn_ts('2026-12-23',o),'qr'); end if;
  set local session_replication_role=origin; end $$;
create function clean() returns void language plpgsql as $$ begin set local session_replication_role=replica;
  delete from public.attendance_records where store_id=public.u(958); delete from public.schedule_assignments where store_id=public.u(958);
  delete from public.store_shift_revenue where store_id=public.u(958); delete from private.push_queue; set local session_replication_role=origin; end $$;
create function due(g int,leaving boolean default true) returns text language plpgsql as $$ begin perform public.act(g);
  return (select coalesce(string_agg(x->>'slot',','),'-') from jsonb_array_elements(public.brewsip_my_revenue_due(leaving)) x); end $$;
create function put(g int,s text,v numeric) returns text language plpgsql as $$ begin perform public.act(g); return public.brewsip_my_revenue_save(public.u(958),'2026-12-23',s,v)::text; exception when others then return sqlerrm; end $$;

-- Ca sáng 5-10 (3081) + Full sáng 5-13 (3082) + ca chiều (3083)
select rv(3081,'05:00','10:00','05:00'), rv(3082,'05:00','13:00','05:00'), rv(3083,'10:00','15:00','09:55');
select t('Ca sáng ends at the handover: asked at Ra ca', due(3081)='morning');
select t('…and in the app from the handover on', due(3081,false)='morning');
select t('Full sáng beside a Ca sáng is not asked', due(3082)='-' and due(3082,false)='-');
select t('the next shift is not asked', due(3083)='-');
select t('Full sáng may not type it either', put(3082,'morning',4000000) like 'Bạn không phải nhập%');
select t('only the part that ended', put(3081,'afternoon',4000000) like 'Bạn không phải nhập%');
select t('no empty or zero figure', put(3081,'morning',null) like 'Nhập doanh thu%' and put(3081,'morning',0) like 'Nhập doanh thu%');
select t('Ca sáng types', put(3081,'morning',4000000)::jsonb->>'saved'='true');
select t('…it waits', (select status||' '||revenue from store_shift_revenue where store_id=u(958))='pending 4000000');
select t('asked once', due(3081)='-');
select put(3081,'morning',4200000);
select t('own slip corrected while waiting', (select revenue from store_shift_revenue where store_id=u(958))=4200000);
select t('a second person: told who typed it, nothing changes', put(3082,'morning',1000)::jsonb->>'by'='N3081' and (select revenue from store_shift_revenue where store_id=u(958))=4200000);
select t('staff still cannot open or approve Doanh thu ca', (select act(3081)) is null and err($$select brewsip_shift_revenue_day(u(958),'2026-12-23')$$) like 'Chỉ Trưởng ca%'
  and err($$select brewsip_shift_revenue_approve_many(u(958),'[{"date":"2026-12-23","slot":"morning","revenue":4200000}]')$$) like 'Chỉ Quản lý%');
set session_replication_role=replica; update attendance_records set check_out_at=private.v1_vn_ts('2026-12-23','09:59') where store_id=u(958) and employee_id=u(11182); set session_replication_role=origin;
select t('waiting parts I worked in', (select act(3082)) is null and brewsip_my_revenue_waiting('2026-12')=1);
select t('…not for who did not work it', (select act(3084)) is null and brewsip_my_revenue_waiting('2026-12')=0);
select act(3087);
select t('month: approve what was seen, not a changed figure', err($$select brewsip_shift_revenue_approve_many(u(958),'[{"date":"2026-12-23","slot":"morning","revenue":4000000}]')$$) like 'Ca sáng ngày 23/12 vừa được sửa%');
set session_replication_role=replica; update attendance_records set check_out_at=private.v1_vn_ts('2026-12-23','10:00'), sched_end='10:00' where store_id=u(958) and check_in_at is not null; set session_replication_role=origin;
select t('bonus sheet waits for the figures '||err($$select brewsip_bonus_sheet_save(u(958),'2026-12',true)$$), err($$select brewsip_bonus_sheet_save(u(958),'2026-12',true)$$) like 'Tháng này còn doanh thu ca chờ duyệt%');
set session_replication_role=replica; insert into store_shift_revenue(store_id,work_date,slot,revenue,status,entered_by) values(u(958),'2026-12-22','evening',3000000,'pending',u(3081)); set session_replication_role=origin;
select t('all at once', n=2) from (select brewsip_shift_revenue_approve_many(u(958),'[{"date":"2026-12-23","slot":"morning","revenue":4200000},{"date":"2026-12-22","slot":"evening","revenue":3000000}]') n) z;
select t('…nothing waits', not exists (select 1 from store_shift_revenue where store_id=u(958) and status='pending'));
-- a day with revenue and no checklist of that part (run_id is empty)
select t('…then the sheet can be sent, also without a checklist that day '||err($$select brewsip_bonus_sheet_save(u(958),'2026-12',true)$$), err($$select brewsip_bonus_sheet_save(u(958),'2026-12',true)$$)='NO ERROR');
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica; delete from monthly_bonus_lines where sheet_id in (select id from monthly_bonus_sheets where store_id=u(958)); delete from monthly_bonus_sheets where store_id=u(958); set session_replication_role=origin;
set session_replication_role=replica; update attendance_records set check_out_at=null where store_id=u(958); set session_replication_role=origin;
select t('an approved figure is closed to staff', put(3081,'morning',1)::jsonb->>'saved'='false' and (select revenue from store_shift_revenue where store_id=u(958) and slot='morning')=4200000);
select clean();
-- 2 Full sáng + 2 Full tối: nobody ends at the handover
select rv(3081,'05:00','13:00','05:00'), rv(3082,'05:00','13:00','05:10'), rv(3083,'13:00','20:00'), rv(3084,'13:00','20:00');
select t('only long shifts: both Full sáng are asked while they work', due(3081,false)='morning' and due(3082,false)='morning');
select t('…one figure is enough', put(3082,'morning',3900000)::jsonb->>'saved'='true' and due(3081,false)='-');
select clean();
-- the same person does Ca sáng and then Ca chiều
select rv(3081,'05:00','10:00','05:00'), rv(3081,'10:00','15:00'), rv(3082,'05:00','13:00','05:00');
select t('Ca sáng + Ca chiều in a row counts as working through', due(3081,false)='morning' and due(3082,false)='morning');
select clean();
select rv(3081,'05:00','10:00','05:00'), rv(3081,'10:00','15:00'), rv(3082,'05:00','10:00','05:00');
select t('…beside a plain Ca sáng only that one is asked', due(3082)='morning' and due(3081)='-');
select clean();
-- a Ca sáng that never came does not count
select rv(3081,'05:00','10:00'), rv(3082,'05:00','13:00','05:00');
select t('Ca sáng did not come: the Full sáng is asked', due(3082,false)='morning');
select clean();
-- everybody of the morning left early, afternoon is there
select rv(3081,'05:00','09:00','05:00','09:00'), rv(3083,'10:00','15:00','09:50');
select t('nobody left from the morning: whoever is on shift', due(3083,false)='morning');
select clean();
-- not yet the handover: 10:20
update shift_types set end_time='10:20' where id=u(8911); update shift_types set start_time='10:20' where id=u(8912);
select rv(3081,'05:00','10:20','05:00'), rv(3082,'05:00','13:00','05:00');
select t('20 minutes before: at Ra ca yes, in the app not yet', due(3081)='morning' and due(3081,false)='-' and due(3082)='-');
select clean();
update shift_types set end_time='11:00' where id=u(8911); update shift_types set start_time='11:00' where id=u(8912);
select rv(3081,'05:00','11:00','05:00');
select t('an hour before: not asked', due(3081)='-' and put(3081,'morning',1) like 'Bạn không phải nhập%');
select clean();
update shift_types set end_time='10:00' where id=u(8911); update shift_types set start_time='10:00' where id=u(8912);
-- after Ra ca nothing more
select rv(3081,'05:00','10:00','05:00','09:58');
select t('after Ra ca it is closed', due(3081)='-' and put(3081,'morning',1) like 'Chỉ nhập được%');
select clean();
select rv(3087,'05:00','10:00','05:00');
select put(3087,'morning',2000000);
select t('a Quản lý on shift: counts at once', (select status from store_shift_revenue where store_id=u(958))='approved');
select clean();
-- notices
select act(3081); select brewsip_push_save('https://fcm.googleapis.com/fcm/send/rv81',repeat('A',87),repeat('B',22),'') is not null as x \gset
select act(3082); select brewsip_push_save('https://fcm.googleapis.com/fcm/send/rv82',repeat('A',87),repeat('B',22),'') is not null as x \gset
select set_config('request.jwt.claim.sub','',false);
select rv(3081,'05:00','13:00','05:00');
select private.v1_push_tick();
select t('long shift is told on the phone', (select count(*) from private.push_queue where payload->>'title'='Hết ca sáng: nhập doanh thu')=1);
select private.v1_push_tick();
select t('…once', (select count(*) from private.push_queue where key like 'rev-%')=1);
select clean();
select rv(3081,'05:00','13:00','05:00'), rv(3082,'05:00','10:00','05:00');
select private.v1_push_tick();
select t('Ca sáng is asked at Ra ca, no notice; Full sáng neither', (select count(*) from private.push_queue where key like 'rev-%')=0);
select clean();
select set_config('request.jwt.claim.sub','',false);
select t('signed out: nothing', brewsip_my_revenue_due(true)='[]'::jsonb and not has_function_privilege('anon','public.brewsip_my_revenue_save(uuid,date,text,numeric)','execute'));
select 'done staff-revenue';
