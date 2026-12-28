-- Checklist theo ca (SQL 61). Clock = 23/12/2026 10:00 in Vietnam. Store C (903) starts empty.
-- 4 = Quản lý, 6 and 9 = Nhân viên, 11 = Trưởng ca, 2 = Partner; person 7 has no access to store C.
-- "Khung ca" is moved around 10:00 to let shifts end: hours(sáng, chiều, tối, end).
set session_replication_role=replica;
insert into stores(id,store_code,store_name) values(u(903),'STORE-C','C');
insert into user_store_access(user_id,store_id,role) values(u(4),u(903),'manager'),(u(6),u(903),'staff'),(u(9),u(903),'staff'),(u(11),u(903),'shift_leader'),(u(2),u(903),'partner');
insert into employee_store_links(employee_id,store_id,position,is_active,updated_by) select u(100+g),u(903),'Barista',true,u(1) from unnest(array[4,6,9,11]) g;
insert into schedule_weeks(id,store_id,week_start,status) values(u(90703),u(903),'2026-12-21','published');
set session_replication_role=origin;
create function hours(a time,b time,c time,d time) returns void language sql as $$
  insert into public.shift_types(id,store_id,name,start_time,end_time) values(public.u(8811),public.u(903),'Ca Sáng 7',a,b),(public.u(8812),public.u(903),'Ca Chiều 4',b,c),(public.u(8813),public.u(903),'Ca Tối 6',c,d)
  on conflict(id) do update set start_time=excluded.start_time,end_time=excluded.end_time $$;
create function works(e int,a time,b time) returns void language sql as $$
  insert into public.schedule_assignments(week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by) values(public.u(90703),public.u(903),public.u(100+e),'2026-12-23',public.u(8811),'x',a,b,public.u(4)) $$;
create function item(n int,label text,more jsonb default '{}') returns jsonb language sql as $$ select jsonb_build_object('id',public.u(n),'label',label,'required',true,'evidence_required',false)||more $$;
create function day(p int) returns jsonb language plpgsql as $$ begin perform public.act(p); return public.brewsip_checklist_day(public.u(903)); end $$;
create function task(l text) returns checklist_tasks language sql as $$ select * from public.checklist_tasks where store_id=public.u(903) and label=l order by origin_date desc limit 1 $$;
create function go(p int,l text,a text,d jsonb default '{}') returns text language plpgsql as $$ begin perform public.act(p); perform public.brewsip_checklist_act((public.task(l)).id,a,d); return 'OK'; exception when others then return sqlerrm; end $$;
grant execute on function day(int), task(text), go(int,text,text,jsonb), item(int,text,jsonb) to authenticated;
select hours('07:00','12:00','18:00','23:00');
select t('slot from name and kind', private.v1_cl_slot_of(null,'shift','QA CA CHIỀU')='afternoon' and private.v1_cl_slot_of(null,'opening','Ủ cà phê')='morning' and private.v1_cl_slot_of('evening','shift','Ca sáng')='evening' and private.v1_cl_slot_of(null,'closing','x')='evening');
select t('hours from Khung ca', private.v1_cl_hours(u(903))=array['07:00','12:00','18:00','23:00']::time[]);
select t('hours fall back', private.v1_cl_hours(u(901))=array['07:00','12:00','18:00','23:00']::time[]);

select act(4);
insert into checklist_templates(id,store_id,name,kind,slot,items) values
 (u(90951),u(903),'Ca sáng','shift','morning',jsonb_build_array(item(91001,'Lau quầy',jsonb_build_object('time','9h30','guide','Lau khô','category','Vệ sinh','priority','high','assignee',u(106))),item(91002,'Đếm két',jsonb_build_object('transferable',false)),item(91003,'Rửa máy'),item(91010,'Cân bột'))),
 (u(90952),u(903),'Ca chiều','shift','afternoon',jsonb_build_array(item(91004,'Bổ sung ly'))),
 (u(90953),u(903),'Buổi cuối','shift','evening',jsonb_build_array(item(91005,'Ủ phin',jsonb_build_object('food',true,'shelf_hours',10,'standard','200g')),item(91006,'Cold brew',jsonb_build_object('food',true,'shelf_hours',24)),item(91007,'Đóng cửa',jsonb_build_object('transferable',false)),item(91008,'Vệ sinh tủ mát'),item(91009,'Chỉ thứ 2',jsonb_build_object('weekdays',array[1]))));
select t('bad item refused '||e, e like '%không hợp lệ%') from err($$update checklist_templates set items=jsonb_build_array(item(91001,'x','{"priority":"now"}')) where id=u(90951)$$) e;
create temp table d as select day(6) as j;
select t('day opens once: 9 tasks', jsonb_array_length((select j from d)->'tasks')=9 and jsonb_array_length(day(9)->'tasks')=9 and (select count(*)=3 from checklist_shift_runs where store_id=u(903)));
select t('evening list name keeps "tối"', exists(select 1 from checklist_shift_runs where template_id=u(90953) and shift like '%tối%'));
select t('now sáng, staff sees no revenue and no staff list', j->>'now_slot'='morning' and j->'staff'='[]' and j->'slots'->0->'revenue'='null' and not (j->>'can_assign')::boolean) from d;
select t('task fields', due_at='2026-12-23 09:30+07' and guide='Lau khô' and priority='high' and category='Vệ sinh' and (select assigned_to=u(106) from checklist_task_results where item_id=u(91001))) from task('Lau quầy');
select t('outsider refused '||e, e like '%không có quyền%') from (select act(7)) a, err($$select brewsip_checklist_day(u(903))$$) e;
select t('outsider cannot act', go(7,'Rửa máy','done') like '%không có quyền%');
select t('partner only looks', go(2,'Rửa máy','done') like '%chỉ xem%');

-- An edit applies today while nobody has touched the list; a used task can be removed.
select act(4); update checklist_templates set items=items||jsonb_build_array(item(91011,'Thêm sau')) where id=u(90952);
select t('untouched list follows the edit', jsonb_path_exists(day(6),'$.tasks[*] ? (@.label=="Thêm sau")') and (select count(*)=1 from checklist_shift_runs where template_id=u(90952)));
select t('done afternoon task early', go(6,'Bổ sung ly','done')='OK' and (task('Bổ sung ly')).status='completed_early' and (task('Bổ sung ly')).done_slot='morning' and (task('Bổ sung ly')).origin_slot='afternoon');
select act(4); select t('used task can be removed '||e, e='NO ERROR') from err($$update checklist_templates set items=jsonb_build_array(item(91004,'Bổ sung ly')) where id=u(90952)$$) e;
select t('touched list keeps its tasks', jsonb_path_exists(day(6),'$.tasks[*] ? (@.label=="Thêm sau")') and jsonb_path_exists(day(6),'$.tasks[*] ? (@.label=="Bổ sung ly" && @.status=="completed_early")'));

-- Working
select t('start', go(6,'Rửa máy','start')='OK' and (task('Rửa máy')).status='in_progress');
select t('someone else is on it', go(9,'Rửa máy','start') like '%đang làm%');
select t('done in shift', go(6,'Rửa máy','done')='OK' and (task('Rửa máy')).status='completed' and (task('Rửa máy')).done_by=u(6));
select t('not twice', go(9,'Rửa máy','done') like '%đã được N6 làm xong%');
select t('old tick kept in step', (select completed and performed_by=u(6) from checklist_item_responses where item_id=u(91003)));
select t('others cannot undo', go(9,'Rửa máy','undo') like '%chính bạn%');
select t('undo own', go(6,'Rửa máy','undo')='OK' and (task('Rửa máy')).status='pending' and (task('Rửa máy')).done_by is null);
select t('old tick undone too', (select not completed from checklist_item_responses where item_id=u(91003)));
select t('blocked needs a reason', go(6,'Rửa máy','block','{}') like '%Chọn lý do%' and go(6,'Rửa máy','block','{"reason":"other"}') like '%Ghi rõ%');
select t('blocked', go(6,'Rửa máy','block','{"reason":"busy","note":"Khách đông"}')='OK' and (task('Rửa máy')).status='blocked');
select t('food needs the check', go(6,'Cold brew','done') like '%định mức%');
select t('too early for its shelf life', go(6,'Ủ phin','done','{"sop_ok":true}') like '%hết hạn%');
select t('food early', go(6,'Cold brew','done','{"sop_ok":true}')='OK' and (task('Cold brew')).status='completed_early' and (task('Cold brew')).expires_at > now()+interval '23 hours');
select t('staff cannot assign, cancel or review', go(6,'Cân bột','assign') like '%Trưởng ca%' and go(6,'Cân bột','cancel') like '%Quản lý%' and go(11,'Cân bột','review') like '%Quản lý%');
select t('Trưởng ca assigns', go(11,'Cân bột','assign',jsonb_build_object('employee',u(109)))='OK' and day(6)#>>'{tasks}' like '%N9%');
select t('outsider not assignable', go(11,'Cân bột','assign',jsonb_build_object('employee',u(107))) like '%cửa hàng này%');
select t('no tables for the app', not has_table_privilege('authenticated','checklist_tasks','select') and not has_table_privilege('authenticated','initiative_points','select') and not has_function_privilege('authenticated','private.v1_cl_sync(uuid)','execute') and not has_function_privilege('anon','brewsip_checklist_day(uuid,date)','execute'));

-- Ca sáng ends at 09:15: it is 10:00, ca chiều.
create temp table ids as select id,label from checklist_tasks where store_id=u(903);
select hours('07:00','09:15','18:00','23:00');
select day(9) is not null;
select t('moved to chiều with the same id', k.status='transferred' and k.holder_slot='afternoon' and k.origin_slot='morning' and k.carry_count=1 and k.review_status='pending' and k.id=(select id from ids where label=k.label)) from task('Rửa máy') k;
select t('reason kept with the move', reason='busy' and note='Khách đông' and reported_by=u(6) and from_slot='morning' and to_slot='afternoon' and transferred_at='2026-12-23 09:15+07') from checklist_task_transfers where task_id=(task('Rửa máy')).id;
select t('not transferable stays', k.stopped_at is not null and k.holder_slot='morning' and k.status='pending' and k.review_status='pending' and exists(select 1 from checklist_task_transfers m where m.task_id=k.id and m.to_slot is null)) from task('Đếm két') k;
select t('no copies', (select count(*) from checklist_tasks where store_id=u(903))=(select count(*) from ids) and day(9) is not null and (select count(*)=1 from checklist_task_transfers where task_id=(task('Rửa máy')).id));
select t('unfinished costs nothing by itself', (select bool_and(private.v1_cl_result(k)='pending') from checklist_tasks k where store_id=u(903) and carry_count>0));
select t('a handed-over task given to somebody: allowed', go(11,'Lau quầy','assign',jsonb_build_object('employee',u(109)))='OK');
select t('…the person it belonged to stays responsible', k.helper_id=u(109) and (select q.assigned_to=u(106) from checklist_task_results q where q.run_id=k.run_id and q.item_id=k.item_id)
  and (select x->>'assigned_to'=u(109)::text and not x ? 'helper_id' from jsonb_array_elements(day(9)->'tasks') x where x->>'label'='Lau quầy')) from task('Lau quầy') k;
select t('explain later; a second one is added, the first stays', go(6,'Lau quầy','explain','{"reason":"understaffed"}')='OK' and go(6,'Lau quầy','explain','{"reason":"busy"}') ='OK');
select t('explanation stored', (select reason='understaffed' and reported_by=u(6) from checklist_task_transfers where task_id=(task('Lau quầy')).id and seq=1));
select t('next shift finishes the original: allowed', go(9,'Lau quầy','done')='OK');
select t('next shift finishes the original', k.status='completed' and k.done_slot='afternoon' and k.done_by=u(9) and k.review_status='pending') from task('Lau quầy') k;
select t('stopped long ago cannot be ticked', go(6,'Đếm két','done')='OK');
select t('…ticked within the hour = done in shift', k.status='completed' and k.done_slot='morning' and k.review_status='none') from task('Đếm két') k;
select works(6,'07:00','09:15');
select t('own shift working on late = still a miss: allowed', go(6,'Cân bột','done')='OK');
select t('own shift working on late = still a miss', k.review_status='pending' and k.done_by=u(6)) from task('Cân bột') k;

-- Review
select t('reviewer needs a note for chủ quan', go(4,'Cân bột','review','{"decision":"subjective"}') like '%Ghi lý do%');
select t('chủ quan', go(4,'Cân bột','review','{"decision":"subjective","note":"Có thời gian"}')='OK' and private.v1_cl_result(task('Cân bột'))='missed');
select t('khách quan', go(4,'Rửa máy','review','{"decision":"objective"}')='OK' and private.v1_cl_result(task('Rửa máy'))='exempt');
insert into shift_run_details(run_id,store_id,staff_ids,shift_revenue,entered_by) select run_id,u(903),array[u(106),u(109)],5000000,u(4) from task('Rửa máy') r;
select sync_rev();
create temp table kp as select x->>'employee_id' who, x from jsonb_array_elements(private.v1_kpi_people(u(903),'2026-12')) x;
select t('KPI N9: done 1 (cả ca), missed 1 (được giao)', (x->>'tasks_assigned')::int=2 and (x->>'tasks_done')::int=1) from kp where who=u(109)::text;
select t('KPI N6: khách quan and waiting are left out', (x->>'tasks_assigned')::int=1 and (x->>'tasks_done')::int=1) from kp where who=u(106)::text;
-- 85: the shift bonus counts from 01/01/2027. These December cases check its rules with that date moved back (test only).
select t('85: no shift bonus before 01/01/2027', (select bool_and(s->>'reason'='Thưởng ca tính từ 01/01/2027') and count(*)>0 from jsonb_array_elements(private.v1_bonus_compute(u(903),'2026-12')->'people') p, jsonb_array_elements(p->'shift_awards') s));
do $$ begin execute replace(pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure), $q$DATE '2027-01-01'$q$, $q$DATE '2026-12-01'$q$); end $$;
select t('bonus: chủ quan loses the shift bonus, waiting does not', (select count(*) filter (where s->>'reason' like 'Chưa hoàn thành%')=1 from jsonb_array_elements(private.v1_bonus_compute(u(903),'2026-12')->'people') p, jsonb_array_elements(p->'shift_awards') s));
select t('reject own-shift tick = chủ quan: allowed', go(4,'Đếm két','reject','{"note":"Két chưa đếm"}')='OK');
select t('reject own-shift tick = chủ quan', k.review_status='subjective' and k.status='pending' and k.done_at is null) from task('Đếm két') k;
select t('reject early tick blames nobody of tối: allowed', go(4,'Cold brew','reject','{"note":"Chưa ủ"}')='OK');
select t('reject early tick blames nobody of tối', k.review_status='none' and k.status='pending') from task('Cold brew') k;
select t('manager confirms done but not ticked', go(4,'Lau quầy','undo')='OK' and go(4,'Lau quầy','review','{"decision":"done"}')='OK' and private.v1_cl_result(task('Lau quầy'))='done');

-- Whole day over, then the next days.
select hours('05:00','06:00','07:00','08:00');
select day(9) is not null;
select t('after tối: next day''s backlog', k.holder_date='2026-12-24' and k.holder_slot='morning' and k.carry_count=1 and k.origin_slot='evening') from task('Vệ sinh tủ mát') k;
select t('later moves are on record', (select array_agg(to_slot order by seq)=array['afternoon','evening','morning'] from checklist_task_transfers where task_id=(task('Rửa máy')).id) and (task('Rửa máy')).review_status='objective');
select t('đóng cửa does not move', (task('Đóng cửa')).stopped_at is not null and (task('Đóng cửa')).holder_date='2026-12-23');
select t('too late to tick', go(6,'Đóng cửa','done') like '%đã kết thúc%');
select t('cancel needs a note', go(4,'Vệ sinh tủ mát','cancel') like '%Ghi lý do%' and go(4,'Vệ sinh tủ mát','cancel','{"note":"Trùng"}')='OK');
update checklist_tasks set origin_date=origin_date-6, holder_date=holder_date-6 where label='Ủ phin';
select day(9) is not null;
select t('stops after 3 days', k.stopped_at is not null and k.holder_date=k.origin_date+3 and k.carry_count=10) from (select * from checklist_tasks where label='Ủ phin' order by origin_date limit 1) k;
select t('history cannot be changed', err($$update checklist_task_events set action='x'$$) like '%append-only%');

-- Initiative points
select hours('07:00','12:00','18:00','23:00');
create function award(p int,n int,pts int,l text default null,e int default null) returns text language plpgsql as $$ begin perform public.act(p);
  perform public.brewsip_initiative_award(public.u(n),public.u(903),public.u(e),'2026-12-23','morning','early_work','x',pts,'{}',(public.task(l)).id); return 'OK'; exception when others then return sqlerrm; end $$;
select t('staff and trưởng ca give no points', award(6,91101,3,'Bổ sung ly') like '%Quản lý%' and award(11,91101,3,null,106) like '%Quản lý%');
select act(6); select t('staff cannot open the points page '||e, e like '%Quản lý%') from err($$select brewsip_initiative_list(u(903),'2026-12')$$) e;
select act(11); select t('nor trưởng ca '||e, e like '%Quản lý%') from err($$select brewsip_initiative_list(u(903),'2026-12')$$) e;
select t('no word about points in the staff data', day(6)::text !~* 'initiative|chủ động|points' and day(11)::text !~* 'initiative|chủ động|points');
select act(4); create temp table il as select brewsip_initiative_list(u(903),'2026-12') j;
select t('a tick alone gives no points', j->'items'='[]' and j->'totals'='[]' and jsonb_path_exists(j,'$.waiting[*] ? (@.label=="Bổ sung ly" && @.name=="N6" && @.early==true)')) from il;
select t('own duty is not offered', not jsonb_path_exists(j,'$.waiting[*] ? (@.label=="Cân bột")')) from il;
select t('staff to pick: no manager', jsonb_path_exists(j,'$.staff[*] ? (@.name=="N6")') and not jsonb_path_exists(j,'$.staff[*] ? (@.name=="N4")')) from il;
select t('inbox counts what waits', jsonb_path_exists(j,'$.items[*] ? (@.kind=="initiative" && @.count==$n)',jsonb_build_object('n',(select jsonb_array_length(il.j->'waiting') from il))) and jsonb_path_exists(j,'$.items[*] ? (@.kind=="checklist_review")')) from brewsip_approval_inbox() j;
select t('duty earns nothing', award(4,91102,3,'Cân bột') like '%trong ca%');
select t('no points for a manager', award(4,91102,3,null,104) like '%Chọn Nhân viên%');
select t('1 to 10 only', award(4,91102,11,'Bổ sung ly') like '%1 đến 10%');
select t('look, no points', award(4,91102,null,'Bổ sung ly')='OK');
select t('look, no points: kept', (select status='skipped' and employee_id=u(106) from initiative_points where id=u(91102)));
select t('reopened and done again: waits again', go(4,'Bổ sung ly','undo')='OK' and go(6,'Bổ sung ly','done')='OK' and award(4,91102,null,'Bổ sung ly')='OK');
select t('points after all', award(4,91103,2,'Bổ sung ly')='OK' and award(4,91104,2,'Bổ sung ly') like '%đã được xem%');
select t('staff undo: refused without naming points', go(6,'Bổ sung ly','undo') like '%nhờ Quản lý mở lại%');
select t('manager undo: take the points back first', go(4,'Bổ sung ly','undo') like '%thu hồi điểm%');
select act(6); select t('staff cannot take back '||e, e like '%Quản lý%') from err($$select brewsip_initiative_revoke(u(91103))$$) e;
select act(4); select t('take back '||e, e='NO ERROR') from err($$select brewsip_initiative_revoke(u(91103))$$) e;
select t('waits again, then given again', jsonb_path_exists(brewsip_initiative_list(u(903),'2026-12'),'$.waiting[*] ? (@.label=="Bổ sung ly")') and award(2,91105,2,'Bổ sung ly')='OK');

-- Report and backlog
select act(4);
create temp table rp as select brewsip_checklist_report('2026-12-23','2026-12-23',u(903)) j;
-- Vệ sinh tủ mát was cancelled after its shift missed it: it still counts as waiting.
select t('report totals', (j#>>'{total,assigned}')::int=9 and (j#>>'{total,early}')::int=1 and (j#>>'{total,forgot}')::int=1 and (j#>>'{total,objective}')::int=1 and (j#>>'{total,subjective}')::int=2 and (j#>>'{total,waiting}')::int=4 and (j#>>'{total,points}')::int=2) from rp;
select t('report parts add up', (select sum((x->>'assigned')::int) from jsonb_array_elements(j->'slots') x)=9 and jsonb_array_length(j->'stores')=1) from rp;
select t('report by reason', (brewsip_checklist_report('2026-12-23','2026-12-23',u(903),null,null,null,'busy')#>>'{total,assigned}')::int=1);
select t('report by person', (brewsip_checklist_report('2026-12-23','2026-12-23',u(903),u(109))#>>'{people,0,name}')='N9');
select t('backlog lists moved tasks', jsonb_path_exists(brewsip_checklist_backlog(u(903),'2026-12-23','2026-12-23'),'$.tasks[*] ? (@.label=="Rửa máy").moves[2]'));
select act(9); select t('staff no report '||e, e like '%Quản lý%') from err($$select brewsip_checklist_report('2026-12-23','2026-12-23',u(903))$$) e;
select t('staff no backlog '||e, e like '%Quản lý%') from err($$select brewsip_checklist_backlog(u(903),'2026-12-23','2026-12-23')$$) e;
select t('history readable', jsonb_array_length(brewsip_checklist_task_history((task('Rửa máy')).id)->'events')>=5);

-- As the app connects, through the old per-list tick, with a kiosk in use.
set session_replication_role=replica; insert into kiosk_devices(store_id,name,token_hash,code_key,created_by) values(u(903),'q','x','x',u(1)); set session_replication_role=origin;
select t('must punch in first', go(9,'Đóng cửa','start') like '%quét QR%');
set session_replication_role=replica; insert into attendance_records(id,store_id,employee_id,work_date,check_in_at) values(u(98701),u(903),u(109),'2026-12-23','2026-12-23 07:00+07'); set session_replication_role=origin;
select act(9); set role authenticated;
select t('app role: day and act', jsonb_array_length(brewsip_checklist_day(u(903))->'tasks')>0);
select t('old tick '||e, e='NO ERROR') from err($$insert into checklist_item_responses(store_id,run_id,item_id,completed,performed_by) select store_id,id,u(91011),true,auth.uid() from checklist_shift_runs where template_id=u(90952) and run_date='2026-12-23'$$) e;
select t('progress readable', (brewsip_operational_progress(u(903))->>'today_runs')::int=3);
reset role;
select t('old tick reaches the task', (task('Thêm sau')).status='completed_early' and (task('Thêm sau')).done_by=u(9));
select 'done checklist';
