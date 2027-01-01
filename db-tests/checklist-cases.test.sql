-- The ten situations Owner asked to check (2026-12-24), start to end, on their own store D (904).
-- 12 = Quản lý of D only, 6 and 9 = Nhân viên, 11 = Trưởng ca. 4 = Quản lý of another store (C). Clock = 23/12/2026 10:00 in Vietnam.
set session_replication_role=replica;
insert into stores(id,store_code,store_name) values(u(904),'STORE-D','D');
insert into user_store_access(user_id,store_id,role) values(u(12),u(904),'manager'),(u(6),u(904),'staff'),(u(9),u(904),'staff'),(u(11),u(904),'shift_leader');
insert into employee_store_links(employee_id,store_id,position,is_active,updated_by) select u(100+g),u(904),'Barista',true,u(1) from unnest(array[6,9,11,12]) g;
insert into schedule_weeks(id,store_id,week_start,status) values(u(90704),u(904),'2026-12-21','published');
select always_manned(90704,904);
set session_replication_role=origin;
create function hours_d(a time,b time,c time,d time) returns void language sql as $$
  insert into public.shift_types(id,store_id,name,start_time,end_time) values(public.u(8821),public.u(904),'Ca Sáng 7',a,b),(public.u(8822),public.u(904),'Ca Chiều 4',b,c),(public.u(8823),public.u(904),'Ca Tối 6',c,d)
  on conflict(id) do update set start_time=excluded.start_time,end_time=excluded.end_time $$;
create function day_d(p int) returns jsonb language plpgsql as $$ begin perform public.act(p); return public.brewsip_checklist_day(public.u(904)); end $$;
create function td(l text) returns checklist_tasks language sql as $$ select * from public.checklist_tasks where store_id=public.u(904) and label=l order by origin_date limit 1 $$;
create function gd(p int,l text,a text,d jsonb default '{}') returns text language plpgsql as $$ begin perform public.act(p); perform public.brewsip_checklist_act((public.td(l)).id,a,d); return 'OK'; exception when others then return sqlerrm; end $$;
create function report_d() returns jsonb language sql as $$ select public.brewsip_checklist_report('2026-12-01','2026-12-31',public.u(904)) $$;
-- Every table must add up to the card on top.
create function adds_up(j jsonb) returns boolean language sql as $$
  select bool_and((x->>'assigned')::int=(x->>'on_time')::int+(x->>'early')::int+(x->>'forgot')::int+(x->>'objective')::int+(x->>'subjective')::int+(x->>'waiting')::int+(x->>'open')::int) from (
      select j->'total' x union all select jsonb_array_elements(j->'slots') union all select jsonb_array_elements(j->'stores') union all select jsonb_array_elements(j->'categories') union all select jsonb_array_elements(j->'people')) z
$$;
create function same_sum(j jsonb,part text,col text) returns boolean language sql as $$
  select coalesce((select sum((x->>col)::int) from jsonb_array_elements(j->part) x),0)=(j->'total'->>col)::int $$;

select hours_d('07:00','12:00','18:00','23:00');
select act(12);
insert into checklist_templates(id,store_id,name,kind,slot,items) values
 (u(90961),u(904),'Sáng D','shift','morning',jsonb_build_array(item(92001,'D nhiều ca','{"category":"Pha chế"}'),item(92002,'D khách đông'),item(92003,'D hết hàng','{"category":"Kho"}'),item(92004,'D chưa rõ lý do'),
   item(92005,'D quên tick'),item(92006,'D ca sau làm'),item(92007,'D chốt két','{"transferable":false}'),item(92008,'D đúng ca'),item(92009,'D chấm tay'))),
 (u(90962),u(904),'Chiều D','shift','afternoon',jsonb_build_array(item(92010,'D việc chiều')));
create temp table dids as select (x->>'id')::uuid id, x->>'label' label from jsonb_array_elements(day_d(6)->'tasks') x;

-- 2. Another shift does it early
select t('case 2: done early', gd(6,'D việc chiều','done')='OK');
select t('case 2: early work, as stored', k.status='completed_early' and k.origin_slot='afternoon' and k.done_slot='morning' and k.done_by=u(6) and k.review_status='none') from td('D việc chiều') k;
select t('case 2: the shift it belongs to does not do it again', gd(9,'D việc chiều','done') like '%đã được%làm xong%');
select t('case 2: no points by itself', not exists(select 1 from initiative_points where store_id=u(904)));
-- 3 and 4. Reasons
select t('no reason, no "chưa làm được"', gd(6,'D khách đông','block') like '%Chọn lý do%' and gd(6,'D khách đông','block','{"reason":"lazy"}') like '%Chọn lý do%' and gd(6,'D khách đông','block','{"reason":"other","note":"  "}') like '%Ghi rõ%');
select t('nor straight in the table', err($$update checklist_tasks set status='blocked' where store_id=u(904) and label='D khách đông'$$) like '%check constraint%'
  and err($$update checklist_tasks set status='blocked', block_reason='other', block_note=' ' where store_id=u(904) and label='D khách đông'$$) like '%other_note%');
select t('case 3: khách đông', gd(6,'D khách đông','block','{"reason":"busy"}')='OK');
select t('case 4: thiếu nguyên liệu', gd(6,'D hết hàng','block','{"reason":"no_stock","note":"Hết sữa"}')='OK');
select t('K1 a sent reason is final, for everybody', gd(6,'D hết hàng','block','{"reason":"busy"}') like '%không sửa được%' and gd(9,'D hết hàng','block','{"reason":"busy"}') like '%không sửa được%' and gd(12,'D hết hàng','block','{"reason":"busy"}') like '%không sửa được%');
select t('K1 ticking and unticking does not open it', gd(6,'D hết hàng','done')='OK' and gd(6,'D hết hàng','undo')='OK' and gd(6,'D hết hàng','block','{"reason":"busy"}') like '%không sửa được%');
select t('K1 still there', k.status='blocked' and k.block_reason='no_stock' and k.block_note='Hết sữa' and k.blocked_by=u(6)) from td('D hết hàng') k;
select t('K1 can be added to in the shift', gd(6,'D khách đông','explain','{"reason":"understaffed","note":"Nghỉ 1 người"}')='OK');
select t('K1 beside the first', k.block_reason='busy' and k.review_status='none' and private.v1_cl_json(k)->'extra_reasons'->0->>'reason'='understaffed') from td('D khách đông') k;
select t('K1 nothing to add to', gd(6,'D quên tick','explain','{"reason":"busy"}') like '%không cần ghi%' and gd(6,'D quên tick','explain','{"reason":"busy","seq":3}') like '%Chưa có lý do%');
select t('new reason: chưa được hướng dẫn', gd(9,'D nhiều ca','block','{"reason":"untrained"}')='OK');
select t('done in its own shift', gd(6,'D đúng ca','done')='OK' and gd(6,'D chấm tay','done')='OK');

-- Ca sáng is over: 10:00 is ca chiều now.
select hours_d('07:00','09:15','18:00','23:00'); select day_d(9) is not null;
select t('case 7: next shift takes it and does it, no extra step', gd(9,'D ca sau làm','done')='OK');
select t('case 7: origin, real doer and real shift are all kept', k.status='completed' and k.origin_slot='morning' and k.done_slot='afternoon' and k.done_by=u(9) and k.review_status='pending' and k.id=(select id from dids where label=k.label)) from td('D ca sau làm') k;
select t('case 7: first shift still explains', gd(6,'D ca sau làm','explain','{"reason":"understaffed"}')='OK');

select t('K2 after the shift too: added, not replaced', gd(6,'D ca sau làm','explain','{"reason":"busy"}')='OK' and (select reason='understaffed' from checklist_task_transfers where task_id=(td('D ca sau làm')).id and seq=1) and not (td('D ca sau làm')).review_again);
select t('K2 a reason of the first shift goes along', m.reason='busy' and jsonb_array_length(private.v1_cl_json(k)->'extra_reasons')=1) from td('D khách đông') k join checklist_task_transfers m on m.task_id=k.id and m.seq=1;

-- 1. The rest of the day passes
select hours_d('05:00','06:00','07:00','08:00'); select day_d(9) is not null;
select t('case 1: three moves, one task', k.carry_count=3 and k.holder_date='2026-12-24' and k.holder_slot='morning' and k.origin_date='2026-12-23' and k.origin_slot='morning' and k.id=(select id from dids where label=k.label)
  and (select count(*)=1 from checklist_tasks c where c.store_id=k.store_id and c.item_id=k.item_id)) from td('D nhiều ca') k;
select t('case 1: every move on record, none skipped', (select array_agg(from_slot||'>'||to_slot order by seq)=array['morning>afternoon','afternoon>evening','evening>morning'] and bool_and(reason is not null)=false and (array_agg(reason order by seq))[1]='untrained' from checklist_task_transfers where task_id=(td('D nhiều ca')).id));
select t('later move can be explained too', gd(9,'D nhiều ca','explain','{"reason":"busy","seq":2}')='OK' and gd(9,'D nhiều ca','explain','{"reason":"equipment","seq":2}')='OK'
  and (td('D nhiều ca')).review_status='pending');
select t('later move, as stored', (select reason='busy' from checklist_task_transfers where task_id=(td('D nhiều ca')).id and seq=2));

-- 8. Not transferable
select t('case 8: stays in its shift, waits for the manager', k.carry_count=1 and k.stopped_at is not null and k.holder_slot='morning' and k.holder_date='2026-12-23' and k.review_status='pending' and private.v1_cl_stuck(k)
  and (select bool_and(to_slot is null) from checklist_task_transfers m where m.task_id=k.id)) from td('D chốt két') k;
update checklist_tasks set stopped_at=stopped_at-interval '2 hours' where id=(td('D chốt két')).id;
select t('case 8: cannot be ticked late', gd(6,'D chốt két','done') like '%đã kết thúc%');
select act(12); select t('case 8: told to the manager', jsonb_path_exists(brewsip_approval_inbox(),'$.items[*] ? (@.kind=="checklist_review" && @.store_name=="D" && @.count>=6)'));

-- 5. Still waiting the next day: the same tasks, seen from a day later
update checklist_tasks set origin_date=origin_date-1, holder_date=holder_date-1 where store_id=u(904) and label in ('D chưa rõ lý do','D nhiều ca');
update checklist_task_transfers set from_date=from_date-1, to_date=to_date-1, transferred_at=transferred_at-interval '1 day' where store_id=u(904) and task_id in ((td('D chưa rõ lý do')).id,(td('D nhiều ca')).id);
select t('case 5: next day, still on the staff page', jsonb_path_exists(day_d(6),'$.tasks[*] ? (@.label=="D chưa rõ lý do" && @.review_status=="pending" && @.origin_date=="2026-12-22")'));
select act(12);
select t('case 5: and on the manager''s list, even outside the dates picked', jsonb_path_exists(brewsip_checklist_backlog(u(904),'2026-12-23','2026-12-23'),'$.tasks[*] ? (@.label=="D chưa rõ lý do" && @.review_status=="pending")'));
update checklist_tasks set origin_date=origin_date-1, holder_date=holder_date-1 where id=(td('D chốt két')).id;
select t('case 8: next day the manager still counts it', jsonb_path_exists(day_d(12),'$.tasks[*] ? (@.label=="D chốt két" && @.review_status=="pending")'));
select t('case 5: waiting is not a fault', private.v1_cl_result(td('D chưa rõ lý do'))='pending');
select t('case 5: reported as "chưa ghi lý do"', jsonb_path_exists(report_d(),'$.reasons[*] ? (@.key=="none" && @.waiting==3)'));
select t('old unfinished work reaches Tổng quan', jsonb_path_exists(brewsip_approval_inbox(),'$.items[*] ? (@.kind=="checklist_stuck" && @.store_name=="D" && @.count==2)'));

-- After more than three days it is still there and can still be done
update checklist_tasks set origin_date=origin_date-6, holder_date=holder_date-6 where store_id=u(904) and label='D nhiều ca';
select t('case 1: too old, still on the staff page', jsonb_path_exists(day_d(9),'$.tasks[*] ? (@.label=="D nhiều ca" && @.stopped_at!=null)') and (td('D nhiều ca')).stopped_at is not null);
select t('case 1: and still can be done', gd(9,'D nhiều ca','done')='OK');
select t('case 1: done, moves kept', k.status='completed' and k.done_by=u(9) and k.origin_date='2026-12-16' and (select count(*)=k.carry_count from checklist_task_transfers m where m.task_id=k.id)) from td('D nhiều ca') k;

-- Review, 6. and changing it
select t('tính lỗi, no staff reason: the manager must write why', gd(12,'D chưa rõ lý do','review','{"decision":"subjective"}') like '%Ghi lý do%');
select t('…and may', gd(12,'D chưa rõ lý do','review','{"decision":"subjective","note":"Camera: không ai làm"}')='OK');
select t('không tính lỗi needs no reason at all', gd(12,'D chưa rõ lý do','review','{"decision":"objective"}')='OK' and (select reason is null from checklist_task_transfers where task_id=(td('D chưa rõ lý do')).id and seq=1));
select t('the manager may write the missing cause', gd(12,'D chưa rõ lý do','review','{"decision":"objective","reason":"equipment"}')='OK');
select t('…marked as the manager''s words', (select reason='equipment' and reason_by_manager and reported_by=u(12) from checklist_task_transfers where task_id=(td('D chưa rõ lý do')).id and seq=1));
select t('changing the decision', gd(12,'D chưa rõ lý do','review','{"decision":"subjective","reason":"equipment","note":"Máy vẫn chạy"}')='OK' and gd(12,'D chưa rõ lý do','review','{"decision":"objective","reason":"equipment"}')='OK');
select t('…its note is not mixed into the cause', (select reason='equipment' and note='' from checklist_task_transfers where task_id=(td('D chưa rõ lý do')).id and seq=1));
select t('case 3, 4: khách quan', gd(12,'D khách đông','review','{"decision":"objective"}')='OK' and gd(12,'D hết hàng','review','{"decision":"objective"}')='OK');
select t('case 3, 4: costs nothing', private.v1_cl_result(td('D khách đông'))='exempt' and private.v1_cl_result(td('D hết hàng'))='exempt' and not exists(select 1 from violation_records where store_id=u(904)));
select t('a cause written by staff is not overwritten', gd(12,'D hết hàng','review','{"decision":"subjective","reason":"busy","note":"Có hàng trong kho"}')='OK');
select t('…still the staff reason', (select reason='no_stock' and reported_by=u(6) from checklist_task_transfers where task_id=(td('D hết hàng')).id and seq=1));
select t('case 6: khách quan to chủ quan', k.review_status='subjective' and private.v1_cl_result(k)='missed' and k.reviewed_by=u(12)) from td('D hết hàng') k;
select t('case 6: no violation by itself', not exists(select 1 from violation_records where store_id=u(904)));
select t('case 6: same answer twice is refused', gd(12,'D hết hàng','review','{"decision":"subjective","note":"Có hàng trong kho"}') like '%như vậy rồi%');
select t('case 6: both decisions in the history', (select array_agg(coalesce(e->'detail'->>'from','-')||'>'||(e->'detail'->>'decision') order by e->>'at')=array['->objective','objective>subjective'] from jsonb_array_elements(brewsip_checklist_task_history((td('D hết hàng')).id)->'events') e where e->>'action'='review'));
select t('forgot to tick', gd(12,'D quên tick','review','{"decision":"done"}')='OK');
select t('forgot to tick: finished in its own shift', k.status='completed' and k.done_slot='morning' and k.reviewed_by=u(12) and k.reviewed_at is not null and not private.v1_cl_stuck(k)) from td('D quên tick') k;
select t('case 6: "đã làm" can be taken back', gd(12,'D quên tick','review','{"decision":"subjective","note":"Kiểm tra lại: chưa làm"}')='OK');
select t('case 6: open again', k.status='transferred' and k.review_status='subjective' and private.v1_cl_stuck(k)) from td('D quên tick') k;
select t('and confirmed again', gd(12,'D quên tick','review','{"decision":"done"}')='OK');
select t('staff cannot decide', gd(6,'D chốt két','review','{"decision":"objective"}') like '%Quản lý%' and gd(11,'D chốt két','review','{"decision":"objective"}') like '%Quản lý%');

-- Owner 2026-12-24 14:46: three conclusions; a staff reason is never retyped, never replaced, and never decides
create function rv(l text,d jsonb,p int default 12) returns text language sql as $$ select public.gd(p,l,'review',d) $$;
select t('S1 thiếu nguyên liệu, không tính lỗi', rv('D hết hàng','{"decision":"objective"}')='OK');
select t('S1 as stored', k.review_note='' and k.reviewed_by=u(12) and private.v1_cl_result(k)='exempt') from td('D hết hàng') k;
select t('S3 tính lỗi: the manager writes why, also when staff gave a reason', rv('D hết hàng','{"decision":"subjective"}') like '%Ghi lý do%' and rv('D hết hàng','{"decision":"subjective","note":"Kho còn 5 hộp"}')='OK');
select t('S1-3 staff reason untouched', reason='no_stock' and note='Hết sữa' and reported_by=u(6) and not reason_by_manager and reported_at is not null) from checklist_task_transfers where task_id=(td('D hết hàng')).id and seq=1;
select t('S5 tính lỗi to không tính lỗi', rv('D hết hàng','{"decision":"objective"}')='OK' and private.v1_cl_result(td('D hết hàng'))='exempt');
select t('S5 every conclusion kept, in order', (select string_agg(x->>'decision'||'',',' order by n)='objective,subjective,objective,subjective,objective' and bool_and(x->>'by' is not null and x->>'at' is not null)
  from jsonb_array_elements(private.v1_cl_json(td('D hết hàng'))->'decisions') with ordinality z(x,n)));
select t('S5 history cannot be edited', err($$update checklist_task_events set detail='{}' where action='review'$$)<>'NO ERROR' and err($$delete from checklist_task_events where action='review'$$)<>'NO ERROR');
select t('waiting = not concluded yet, no fault', k.review_status='pending' and k.reviewed_at is null and private.v1_cl_result(k)='pending') from td('D chốt két') k;
select t('S6 set up', rv('D hết hàng','{"decision":"subjective","note":"Kho còn 5 hộp"}')='OK');
select t('S6 staff add a reason after the conclusion', gd(6,'D hết hàng','explain','{"reason":"equipment","note":"Tủ hỏng"}')='OK');
select t('S6 conclusion stands, first reason stands, manager looks again', k.review_status='subjective' and k.review_again and private.v1_cl_result(k)='missed' and m.reason='no_stock'
  and private.v1_cl_json(k)->'extra_reasons'->0->>'reason'='equipment' and k.block_reason is null) from td('D hết hàng') k join checklist_task_transfers m on m.task_id=k.id and m.seq=1;
select act(12); select t('S6 on the manager''s list', jsonb_path_exists(brewsip_checklist_backlog(u(904),'2026-12-23','2026-12-23'),'$.tasks[*] ? (@.label=="D hết hàng" && @.review_again==true)'));
select t('S6 the same conclusion can be confirmed again', rv('D hết hàng','{"decision":"subjective","note":"Kho còn 5 hộp"}')='OK' and not (td('D hết hàng')).review_again);
select t('S6 reason missing at the time: filled in, conclusion stands', rv('D chốt két','{"decision":"subjective","note":"Quên"}')='OK' and gd(6,'D chốt két','explain','{"reason":"busy"}')='OK');
select t('…as stored', k.review_status='subjective' and k.review_again and m.reason='busy' and m.reported_by=u(6)) from td('D chốt két') k join checklist_task_transfers m on m.task_id=k.id and m.seq=1;
select t('only Quản lý of the store concludes', rv('D hết hàng','{"decision":"objective"}',6) like '%Quản lý%' and rv('D hết hàng','{"decision":"objective"}',11) like '%Quản lý%' and rv('D hết hàng','{"decision":"objective"}',4) like '%quyền%');

-- Back to unexplained and waiting, for the figures below.
update checklist_tasks set review_status='pending', reviewed_at=null, reviewed_by=null, review_note='', review_again=false where id=(td('D chốt két')).id;
update checklist_task_transfers set reason=null, note='', reported_by=null, reported_at=null where task_id=(td('D chốt két')).id and seq=1;

-- One place decides: "Chấm điểm ca" cannot say something else, KPI follows the decision
select act(12);
select t('grading window sends you to the list '||e, e like '%Việc tồn đọng%') from err($$select brewsip_task_result_save((td('D hết hàng')).run_id,u(92003),null,'done',null)$$) e;
select t('giving a person still works there '||e, e='NO ERROR') from err($$select brewsip_task_result_save((td('D hết hàng')).run_id,u(92003),u(106),null,null)$$) e;
update checklist_task_results set result='done' where store_id=u(904) and item_id=u(92003);
insert into shift_run_details(run_id,store_id,staff_ids,shift_revenue,entered_by) values((td('D đúng ca')).run_id,u(904),array[u(109)],1000000,u(12));
select sync_rev();
select t('KPI: an old mark does not hide chủ quan', jsonb_path_exists(x,'$.tasks[*] ? (@.label=="D hết hàng" && @.result=="missed")') or (x->>'tasks_assigned')::int-(x->>'tasks_done')::int=1) from jsonb_array_elements(private.v1_kpi_people(u(904),'2026-12')) x where x->>'employee_id'=u(106)::text;
update checklist_task_results set result=null where store_id=u(904) and item_id=u(92003);
select t('failed needs a reason '||e, e like '%Ghi lý do%') from err($$select brewsip_task_result_save((td('D chấm tay')).run_id,u(92009),null,'failed',null)$$) e;
select t('failed with a reason '||e, e='NO ERROR') from err($$select brewsip_task_result_save((td('D chấm tay')).run_id,u(92009),null,'failed','Làm ẩu')$$) e;

-- A reason given after "chủ quan" is a new matter: the old decision must not stand beside it (Owner 2026-12-24)
select hours_d('07:00','12:00','18:00','23:00');
select t('reason after a rejected tick', gd(6,'D chấm tay','undo')='OK' and gd(6,'D chấm tay','done')='OK' and gd(12,'D chấm tay','reject','{"note":"Ảnh mờ"}')='OK');
select t('…rejected = chủ quan', (td('D chấm tay')).review_status='subjective');
select t('…then the machine breaks', gd(6,'D chấm tay','block','{"reason":"equipment"}')='OK');
select t('…the conclusion stays, the manager is asked to look again', k.review_status='subjective' and k.review_again and k.block_reason='equipment' and private.v1_cl_result(k)='missed') from td('D chấm tay') k;
select act(12); select t('…reported under its own reason', jsonb_path_exists(report_d(),'$.reasons[*] ? (@.key=="equipment" && @.subjective==1)'));
select t('…chủ quan with a staff reason: say why', gd(12,'D chấm tay','review','{"decision":"subjective"}') like '%Ghi lý do%');
select t('…khách quan needs nothing more', gd(12,'D chấm tay','review','{"decision":"objective"}')='OK');
select t('…reason and decision both kept', k.review_status='objective' and k.block_reason='equipment') from td('D chấm tay') k;
select t('…ticking afterwards does not wipe a decision', gd(6,'D chấm tay','done')='OK');
select t('…still there', k.review_status='objective' and k.status='completed') from td('D chấm tay') k;
select t('back to a plain "không đạt"', gd(6,'D chấm tay','undo')='OK' and gd(6,'D chấm tay','done')='OK' and gd(12,'D chấm tay','review','{"decision":"subjective","note":"Làm ẩu"}')='OK');
select hours_d('05:00','06:00','07:00','08:00');

-- 9. The month
create temp table rd as select report_d() j;
select t('case 9: ten tasks, each counted once', (j#>>'{total,assigned}')::int=10 and (select count(*)=10 from dids)) from rd;
select t('case 9: moved many times counts one', (j#>>'{total,moved}')::int=(select count(distinct m.task_id) from checklist_task_transfers m join checklist_tasks c on c.id=m.task_id where c.store_id=u(904) and m.to_slot is not null and c.review_status<>'done')) from rd;
select t('case 9: each kind on its own', (j#>>'{total,on_time}')::int=1 and (j#>>'{total,early}')::int=1 and (j#>>'{total,forgot}')::int=1 and (j#>>'{total,objective}')::int=2 and (j#>>'{total,subjective}')::int=2 and (j#>>'{total,waiting}')::int=3 and (j#>>'{total,open}')::int=0) from rd;
select t('case 9: kinds add up everywhere', adds_up(j)) from rd;
select t('case 9: shift, store, category = card', bool_and(same_sum(j,p,c))) from rd, unnest(array['slots','stores','categories']) p, unnest(array['assigned','on_time','early','forgot','objective','subjective','waiting','moved','undone','missed']) c;
select t('case 9: reasons = card', bool_and(same_sum(j,'reasons',c))) from rd, unnest(array['objective','subjective','waiting','missed']) c;
select t('no reason is shown, not dropped', (select sum((x->>'missed')::int) from jsonb_array_elements(j->'reasons') x where x->>'key'='none')=1 and jsonb_path_exists(j,'$.reasons[*] ? (@.key=="equipment" && @.subjective==1)')) from rd;
select t('case 9: người làm hộ', jsonb_path_exists(j,'$.people[*] ? (@.name=="N9" && @.rescued==2)') and jsonb_path_exists(j,'$.people[*] ? (@.name=="N6" && @.ahead==1)')) from rd;
select t('còn tồn: list = card', (j#>>'{total,undone}')::int=(select count(*) from checklist_tasks c where c.store_id=u(904) and private.v1_cl_stuck(c))) from rd;

-- Work nobody is known for (Owner 2026-12-24): apart from the people, and a manager can fill it in
update shift_run_details set staff_ids='{}' where store_id=u(904);
create temp table nc as select report_d() j;
select t('people table holds only people', not jsonb_path_exists(j,'$.people[*] ? (@.id==null)') and (j->>'nobody')::int>0) from nc;
select t('listed by shift, adds up', (select sum((x->>'tasks')::int) from jsonb_array_elements(j->'no_crew') x)=(j->>'nobody')::int and jsonb_path_exists(j,'$.no_crew[*] ? (@.slot=="morning" && @.can_fill==true)')) from nc;
select t('done in its own shift: the doer is known, a missed one is not guessed', not exists(select 1 from jsonb_array_elements(j->'people') x where x->>'name'='N6' and (x->>'waiting')::int>0)) from nc;
create temp table ncd as select (x->>'date')::date d, x->>'slot' s, (x->>'tasks')::int n from nc, jsonb_array_elements(j->'no_crew') x where x->>'slot'='afternoon';
create function crew(p int, who uuid[]) returns text language plpgsql as $$ begin perform public.act(p); perform public.brewsip_checklist_crew_save(public.u(904),(select d from pg_temp.ncd),(select s from pg_temp.ncd),who); return 'OK'; exception when others then return sqlerrm; end $$;
select t('staff, trưởng ca, other store cannot fill', crew(6,array[u(106)]) like '%Quản lý%' and crew(11,array[u(106)]) like '%Quản lý%' and crew(4,array[u(106)]) like '%quyền%');
select t('needs somebody, of this store', crew(12,'{}') like '%ít nhất%' and crew(12,array[u(107)]) like '%của cửa hàng này%' and crew(12,array[u(112)]) like '%của cửa hàng này%');
select t('future shift refused', (select e like '%chưa kết thúc%' from (select act(12)) a, err($$select brewsip_checklist_crew_save(u(904),'2026-12-30','morning',array[u(106)])$$) e));
insert into shift_run_details(run_id,store_id,shift_revenue,entered_by) select distinct c.run_id,u(904),1234000,u(12) from checklist_tasks c, ncd where c.store_id=u(904) and c.origin_date=ncd.d and c.origin_slot=ncd.s;
select sync_rev();
select t('filled '||e, e='OK') from crew(12,array[u(106),u(109)]) e;
select act(12); select t('…now on both people, off the list', (report_d()->>'nobody')::int=(select (j->>'nobody')::int from nc)-(select n from ncd) and not exists(select 1 from ncd, jsonb_array_elements(report_d()->'no_crew') x where x->>'date'=d::text and x->>'slot'=s));
select t('…revenue kept', (select shift_revenue=1234000 and staff_ids=array[u(106),u(109)] from shift_run_details where run_id=(td('D việc chiều')).run_id));
select t('…not twice', crew(12,array[u(106)]) like '%đã có người%');
select act(12); select t('…total unchanged', report_d()->'total'=(select j->'total' from nc));

-- 10. Two stores
create temp table seen as select (td('D chốt két')).id;
select t('case 10: manager of C cannot open D '||a||' / '||b||' / '||c, a like '%quyền%' and b like '%quyền%' and c like '%Quản lý%') from (select act(4)) x, err($$select brewsip_checklist_day(u(904))$$) a, err($$select brewsip_checklist_backlog(u(904),'2026-12-01','2026-12-31')$$) b, err($$select brewsip_checklist_report('2026-12-01','2026-12-31',u(904))$$) c;
select t('case 10: nor change it', gd(4,'D chốt két','review','{"decision":"objective"}') like '%quyền%' and gd(4,'D chốt két','done') like '%quyền%' and err($$select brewsip_checklist_task_history((select id from seen))$$) like '%quyền%');
-- go() puts the signed-in person back after a refusal, so sign in first.
select act(12);
select t('case 10: the other way round', go(12,'Rửa máy','review','{"decision":"done"}') like '%quyền%' and err($$select brewsip_checklist_day(u(903))$$) like '%quyền%');
select act(12);
select t('case 10: "tất cả" shows only own stores', not jsonb_path_exists(brewsip_checklist_report('2026-12-01','2026-12-31'),'$.stores[*] ? (@.name!="D")'));
select 'done checklist-cases';
