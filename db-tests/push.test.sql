-- Notices on the phone (SQL 95). Clock: Wednesday 23/12/2026 10:00. Store 955: 91 staff, 92 staff, 93 Quản lý, 94 Quản lý, 95 Trưởng ca; Owner = 1.
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
truncate private.push_events, private.push_schedule;
insert into auth.users(id) select u(g) from generate_series(91,95) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(91,95) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(955),'PU','PU');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(9500+g),'PE'||g,'N'||g,u(955),u(g),'full_time' from generate_series(91,95) g;
insert into user_store_access(user_id,store_id,role) select u(g),u(955),case when g in (93,94) then 'manager' when g=95 then 'shift_leader' else 'staff' end::app_role from generate_series(91,95) g;
insert into shift_types(id,store_id,name,start_time,end_time) values(u(891),u(955),'Sáng','07:00','12:00'),(u(892),u(955),'Chiều','12:00','18:00');
insert into violation_rules(id,violation_code,violation_name,severity,point_deduction,store_id) values(u(691),'PU1','Không đồng phục','V1',3,u(955));
insert into kiosk_devices(id,store_id,name,token_hash,code_key,created_by) values(u(591),u(955),'K','push',decode(repeat('ab',32),'hex'),u(1));
set session_replication_role=origin;
create function pg_temp.dev(who int, n int default 0) returns text language plpgsql as $$ begin perform act(who);
  return err(format('select brewsip_push_save(%L,%L,%L,%L)', 'https://fcm.googleapis.com/fcm/send/d'||who||'-'||n, repeat('A',87), repeat('B',22), 'test')); end $$;
create function pg_temp.tick() returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub','',false);
  update private.push_events set run_at=now() where done_at is null; perform private.v1_push_tick(); end $$;
-- Everything not yet looked at, one line per person: "93 title"; looking marks it as sent.
-- The inbox is only looked at when the minute ends in 0 or 5, so its messages count only when asked for (box).
create function pg_temp.got(what text default 'title', box boolean default false) returns text language plpgsql as $$ declare r text; begin
  select string_agg(z.t,' | ' order by z.t) into r from (select right(d.user_id::text,2)||' '||(q.payload->>what) as t from private.push_queue q join private.push_devices d on d.id=q.device_id where q.sent_at is null and (box or q.key not like 'box-%')) z;
  update private.push_queue set sent_at=now() where sent_at is null; return coalesce(r,''); end $$;
create function pg_temp.errors() returns text language sql as $$ select string_agg(kind||': '||error,'; ') from private.push_events where error is not null $$;

select t('signed out may not register a phone', (select set_config('request.jwt.claim.sub','',false)) is not null and err($q$select brewsip_push_save('https://fcm.googleapis.com/x','a','b','c')$q$) like 'Tài khoản không%');
select t('phones on: '||g, pg_temp.dev(g)='NO ERROR') from unnest(array[91,92,93,94,95,1]) g;
select t('only addresses of push services', (select act(91)) is null and err(format('select brewsip_push_save(%L,%L,%L,%L)', x, repeat('A',87), repeat('B',22), '')) like 'Máy này%') from unnest(array['https://evil.example/fcm.googleapis.com/','http://fcm.googleapis.com/x','https://fcm.googleapis.com.evil.com/x','https://evilpush.apple.com/x']) x;
select t('iPhone address accepted', (select act(91)) is null and err(format('select brewsip_push_save(%L,%L,%L,%L)', 'https://web.push.apple.com/abc', repeat('A',87), repeat('B',22), ''))='NO ERROR' and err($q$select brewsip_push_remove('https://web.push.apple.com/abc')$q$)='NO ERROR');
select t('staff have 2 kinds, managers 7', (select act(91)) is null and jsonb_array_length(brewsip_push_state()->'groups')=2) ;
select t('… managers', (select act(93)) is null and jsonb_array_length(brewsip_push_state('https://fcm.googleapis.com/fcm/send/d93-0')->'groups')=7 and (brewsip_push_state('https://fcm.googleapis.com/fcm/send/d93-0')->>'on')::boolean);
select t('somebody else''s phone is not mine', (select act(91)) is null and not (brewsip_push_state('https://fcm.googleapis.com/fcm/send/d93-0')->>'on')::boolean);
set role authenticated;
select t('the app cannot read messages or keys', err('select brewsip_push_claim(''x'')') like 'permission denied%' and err('select * from private.push_config') like 'permission denied%' and err('select private.v1_push_tick()') like 'permission denied%');
reset role;
select private.v1_push_inbox_run(); select t('first look at the inbox says nothing', pg_temp.got('title',true)='');

-- schedule
select act(93);
select brewsip_schedule_save(u(955),'2026-12-21',jsonb_build_array(jsonb_build_object('employee_id',u(9591),'date','2026-12-24','shift_type_id',u(891)),jsonb_build_object('employee_id',u(9592),'date','2026-12-24','shift_type_id',u(892))));
select pg_temp.tick(); select t('a draft says nothing', pg_temp.got()='');
select act(93); select brewsip_schedule_publish(u(955),'2026-12-21',true);
select pg_temp.tick();
select t('published: who has shifts is told', pg_temp.got()='91 Có lịch làm tuần 21/12–27/12 | 92 Có lịch làm tuần 21/12–27/12');
select t('… with the first shift', (select payload->>'body' from private.push_queue order by id limit 1)='PU: bạn có 1 ca. Ca đầu: Sáng Thứ 5 24/12 lúc 07:00.');
select act(93);
select brewsip_schedule_save(u(955),'2026-12-21',jsonb_build_array(jsonb_build_object('employee_id',u(9591),'date','2026-12-25','shift_type_id',u(891)),jsonb_build_object('employee_id',u(9592),'date','2026-12-24','shift_type_id',u(892))));
select pg_temp.tick();
select t('only the person whose shifts changed', pg_temp.got('body')='91 PU: Thêm Sáng Thứ 6 25/12. Bỏ Sáng Thứ 5 24/12.');
select act(93); select brewsip_schedule_publish(u(955),'2026-12-21',true); select pg_temp.tick();
select t('publishing the same again says nothing', pg_temp.got()='');

-- swap
select act(91); select brewsip_shift_request_create((select id from schedule_assignments where employee_id=u(9591)),'swap',u(9592),'Bận',(select id from schedule_assignments where employee_id=u(9592)));
select pg_temp.tick(); select t('colleague is asked', pg_temp.got()='92 N91 muốn đổi ca với bạn');
select act(92); select brewsip_shift_request_answer((select id from shift_requests where requester_id=u(9591)),true);
select pg_temp.tick(); select t('managers and Owner decide', pg_temp.got()='01 N91 và N92 xin đổi ca | 93 N91 và N92 xin đổi ca | 94 N91 và N92 xin đổi ca');
select act(93); select brewsip_shift_request_decide((select id from shift_requests where requester_id=u(9591)),true);
select pg_temp.tick(); select t('both hear the answer', pg_temp.got()='91 Đổi ca đã được duyệt | 92 Đổi ca đã được duyệt');
select act(93); select brewsip_schedule_publish(u(955),'2026-12-21',true); select pg_temp.tick();
select t('and not a second time as a changed schedule', pg_temp.got()='');

-- counter
insert into attendance_records(id,store_id,employee_id,work_date,check_in_at,in_source,in_device) values(u(99101),u(955),u(9591),'2026-12-23',now(),'qr',u(591));
insert into attendance_records(id,store_id,employee_id,work_date,check_in_at,in_source) values(u(99102),u(955),u(9592),'2026-12-23',now(),'manual');
select pg_temp.tick(); select t('Vào ca by QR: managers only, typed hours say nothing', pg_temp.got()='01 N91 vào làm ngoài lịch | 93 N91 vào làm ngoài lịch | 94 N91 vào làm ngoài lịch');
select act(94); select brewsip_push_prefs(array['punch']);
update attendance_records set check_out_at=now()+interval '1 second', out_source='qr', out_device=u(591) where id=u(99101);
select pg_temp.tick(); select t('Ra ca; 94 switched this kind off', pg_temp.got()='01 N91 ra ca (ngoài lịch) | 93 N91 ra ca (ngoài lịch)');

-- violations
select act(93); insert into violation_records(id,employee_id,store_id,violation_rule_id,incident_date,description) values(u(99201),u(9591),u(955),u(691),'2026-12-23','x');
select pg_temp.tick(); select t('new report: the other managers and the person, not who wrote it', pg_temp.got()='01 Biên bản chờ duyệt: N91 | 91 Bạn có biên bản vi phạm đang chờ duyệt | 94 Biên bản chờ duyệt: N91');
select act(1); update violation_records set status='approved', decision_reason='ok' where id=u(99201);
select pg_temp.tick(); select t('approved: the person', pg_temp.got('body') like '91 Không đồng phục (−3 điểm) · ngày 23/12. Bạn có 3 ngày để giải trình.%');

-- month target
insert into revenue_kpis(id,store_id,month,target_revenue,tiers,target_status,set_by) values(u(99301),u(955),'2026-12',100,'[]','approved',u(1));
update revenue_kpis set actual_revenue=99 where id=u(99301); select pg_temp.tick(); select t('below target: nothing', pg_temp.got() !~ 'mục tiêu');
update revenue_kpis set actual_revenue=100 where id=u(99301); select pg_temp.tick(); select t('target reached: managers and Owner', pg_temp.got()='01 PU đạt mục tiêu doanh thu tháng 12 | 93 PU đạt mục tiêu doanh thu tháng 12 | 94 PU đạt mục tiêu doanh thu tháng 12');
update revenue_kpis set actual_revenue=101 where id=u(99301); select pg_temp.tick(); select t('once only', pg_temp.got()='');

-- stock
select act(95); insert into stock_counts(id,store_id,work_date,actor_id) values(u(99401),u(955),'2026-12-23',u(95));
select pg_temp.tick(); select t('kiểm hàng xong', pg_temp.got()='01 PU đã kiểm hàng xong | 93 PU đã kiểm hàng xong | 94 PU đã kiểm hàng xong');
select t('… who and how many', (select payload->>'body' from private.push_queue where key like 'stock-%' limit 1) like 'N95 gửi lúc 10:0%· chưa món nào cần đặt thêm%');

-- clock
insert into schedule_assignments(id,week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by)
  select u(99500+n), (select id from schedule_weeks where store_id=u(955)), u(955), u(9595), '2026-12-23', u(890+n), 'Ca '||n, time '10:20'+(n-1)*interval '3 hours', time '13:20'+(n-1)*interval '3 hours', u(1) from generate_series(1,2) n;
select pg_temp.tick(); select pg_temp.tick(); select t('before the shift, once', pg_temp.got() like '95 Sắp vào ca 1 lúc 10:20');
insert into attendance_records(id,store_id,employee_id,work_date,check_in_at,sched_start,sched_end,shift_name,in_source) values(u(99103),u(955),u(9595),'2026-12-23',now()-interval '3 hours','07:00','09:30','Sáng','manual');
select pg_temp.tick(); select t('forgot Ra ca', pg_temp.got()='95 Bạn chưa Ra ca');

-- inbox
insert into salary_advances(id,store_id,employee_id,month,amount,earned_snapshot,limit_snapshot,status,requested_by) values(u(99601),u(955),u(9591),'2026-12',1000,1,1,'pending',u(91));
select set_config('request.jwt.claim.sub','',false); select private.v1_push_inbox_run();
select t('something new to decide: Owner', pg_temp.got('title',true) ~ '01 Ứng lương chờ duyệt' );
select t('94 switched punches off, still hears about hours to decide', exists(select 1 from private.push_queue q join private.push_devices d on d.id=q.device_id where d.user_id=u(94) and q.key like 'box-attendance-%'));
select private.v1_push_inbox_run(); select t('not repeated', pg_temp.got('title',true)='');
select t('no money on a locked screen', not exists(select 1 from private.push_queue where payload->>'body' ~ '\d(đ|\.000)'));
select t('nobody stays signed in', auth.uid() is null);

-- a phone changes hands; a locked person
select act(92); select brewsip_push_save('https://fcm.googleapis.com/fcm/send/d91-0',repeat('A',87),repeat('B',22),'');
select t('signing in as somebody else takes the phone over', (select string_agg(right(user_id::text,2),',') from private.push_devices where endpoint like '%d91-0')='92');
update auth.users set banned_until='2030-01-01' where id=u(94);
insert into stock_counts(id,store_id,work_date,actor_id) values(u(99402),u(955),'2026-12-22',u(95));
select pg_temp.tick(); select t('a locked account gets nothing', pg_temp.got()='01 PU đã kiểm hàng xong | 93 PU đã kiểm hàng xong');

-- sending
select act(93); select brewsip_push_test('https://fcm.googleapis.com/fcm/send/d93-0');
select t('wrong secret refused', err('select brewsip_push_claim(''x'')')='no');
create temp table cl as select brewsip_push_claim((select secret from private.push_config)) j;
select t('one message claimed, with its phone', jsonb_array_length(j->'items')=1 and j->'items'->0->>'endpoint' like '%d93-0') from cl;
select t('not handed out twice', jsonb_array_length(brewsip_push_claim((select secret from private.push_config))->'items')=0);
select t('keys: the first ones stay', brewsip_push_keys((select secret from private.push_config),'P1','{"d":1}')->>'public_key'='P1' and brewsip_push_keys((select secret from private.push_config),'P2','{"d":2}')->>'public_key'='P1');
select brewsip_push_done((select secret from private.push_config), jsonb_build_array(jsonb_build_object('id',j->'items'->0->'id','ok',false,'gone',true,'error','410'))) from cl;
select t('a phone that is gone is forgotten', not exists(select 1 from private.push_devices where endpoint like '%d93-0'));
select t('no event failed: '||coalesce(pg_temp.errors(),''), pg_temp.errors() is null);
select 'done push.test';
