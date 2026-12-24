-- Sổ pha chế (SQL 65). Clock = 23/12/2026 10:00 in Vietnam. Store A (901); store B (902) must see nothing of it.
-- 4 = Quản lý (A and B), 6 and 7 = Nhân viên A, 2 = Partner A.
create function n(i int) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0065-'||lpad(i::text,12,'0'))::uuid $$;
create function p(who int,q text) returns text language plpgsql as $$ begin perform public.act(who); execute q; return 'OK'; exception when others then return sqlerrm; end $$;
grant execute on function n(int), p(int,text) to authenticated;
select act(4);
insert into checklist_templates(id,store_id,name,kind,slot,items) values(n(1),u(901),'Ca sáng','shift','morning',jsonb_build_array(
  jsonb_build_object('id',n(11),'label','Ủ cold','required',true,'evidence_required',false),jsonb_build_object('id',n(12),'label','Lau bàn','required',true,'evidence_required',false)));
set role authenticated;
select t('staff cannot add an item '||e, e like '%Chỉ Quản lý%') from p(6,$$select brewsip_prep_item_save(n(20),u(901),'{"name":"Câu","unit":"lít"}')$$) e;
select t('manager adds câu, 10 lít, 24 hours, tied to Ủ cold', p(4,$$select brewsip_prep_item_save(n(20),u(901),jsonb_build_object('name','Câu','unit','lít','target_qty',10,'shelf_hours',24,'task_items',jsonb_build_array(n(11))))$$)='OK');
select t('manager adds kem mặn without a level', p(4,$$select brewsip_prep_item_save(n(21),u(901),'{"name":"Kem mặn","unit":"g","shelf_hours":48}')$$)='OK');
select t('same name refused '||e, e like '%đã có món%') from p(4,$$select brewsip_prep_item_save(n(22),u(901),'{"name":" kem MẶN","unit":"g"}')$$) e;
select t('one task, one item '||e, e like '%gắn với món khác%') from p(4,$$select brewsip_prep_item_save(n(22),u(901),jsonb_build_object('name','X','unit','g','task_items',jsonb_build_array(n(11))))$$) e;
select t('task of nowhere refused '||e, e like '%không còn%') from p(4,$$select brewsip_prep_item_save(n(22),u(901),jsonb_build_object('name','X','unit','g','task_items',jsonb_build_array(n(99))))$$) e;
select t('cannot move an item to another store '||e, e like '%cửa hàng khác%') from p(4,$$select brewsip_prep_item_save(n(20),u(902),'{"name":"Câu","unit":"lít"}')$$) e;
select t('tables closed: '||x, err(format('select 1 from %I',x)) like '%permission denied%') from unnest(array['prep_items','prep_batches','prep_events']) x;
select t('partner only looks '||e, e like '%không có quyền%') from p(2,$$select brewsip_prep_count(n(100),n(20),2)$$) e;

-- Owner's example: 2 lít left -> make 8.
select t('make 8 with 2 left', p(6,$$select brewsip_prep_make(n(101),n(20),2,8)$$)='OK');
select t('the same tap twice counts once', p(6,$$select brewsip_prep_make(n(101),n(20),2,8)$$)='OK');
create function it(who int,nm text) returns jsonb language plpgsql as $$ begin perform public.act(who); return (select x from jsonb_array_elements(public.brewsip_prep_day(public.u(901))->'items') x where x->>'name'=nm); end $$;
create function ev(i int) returns jsonb language plpgsql as $$ begin perform public.act(4); return (select x from jsonb_array_elements(public.brewsip_prep_report(public.u(901),'2026-12-20','2026-12-31')) x where x->>'id'=public.n(i)::text); end $$;
create function lefts(nm text) returns text language sql as $$ select coalesce(string_agg(trim_scale((b->>'left')::numeric)::text,',' order by o),'') from jsonb_array_elements(public.it(6,nm)->'batches') with ordinality z(b,o) $$;
select t('suggested 8, first stock is no surplus to explain', (e->>'suggested')::numeric=8 and (e->>'extra')::numeric=2 and (e->>'first_count')::boolean and (e->>'used')::numeric=0) from ev(101) e;
select t('two batches 2 + 8: '||lefts('Câu'), lefts('Câu')='2,8');
select t('expiry = made + 24 hours', (b->>'expires_at')::timestamptz=(b->>'made_at')::timestamptz+interval '24 hours') from (select it(6,'Câu')->'batches'->1 b) x;
-- 5 left next time: 5 used, oldest first, make 5.
select t('make 5 with 5 left', p(7,$$select brewsip_prep_make(n(102),n(20),5,5)$$)='OK');
select t('used 5, suggested 5', (e->>'used')::numeric=5 and (e->>'suggested')::numeric=5 and not (e->>'first_count')::boolean) from ev(102) e;
select t('oldest first: '||lefts('Câu'), lefts('Câu')='5,5');
select t('enough left: nothing to make', p(6,$$select brewsip_prep_make(n(103),n(20),10,0)$$)='OK' and (ev(103)->>'suggested')::numeric=0 and lefts('Câu')='5,5');
select t('not enough and nothing made needs a reason '||e, e like '%Ghi lý do%') from p(6,$$select brewsip_prep_make(n(104),n(20),4,0)$$) e;
select t('a refused entry changes nothing', lefts('Câu')='5,5');
select t('negative, empty, NaN refused', p(6,$$select brewsip_prep_make(n(104),n(20),-1,5)$$) like '%không hợp lệ%' and p(6,$$select brewsip_prep_make(n(104),n(20),null,5)$$) like '%Nhập%' and p(6,$$select brewsip_prep_count(n(104),n(20),'NaN')$$) like '%không hợp lệ%');
-- More than the book says.
select t('count above the book', p(6,$$select brewsip_prep_count(n(105),n(20),12.5)$$)='OK' and (ev(105)->>'extra')::numeric=2.5 and lefts('Câu')='2.5,5,5');
select t('undo gives the numbers back', p(6,$$select brewsip_prep_undo(n(105))$$)='OK' and lefts('Câu')='5,5' and ev(105)->>'undone_by'='N6');
select t('undo twice refused '||e, e like '%Chỉ bỏ được%') from p(6,$$select brewsip_prep_undo(n(105))$$) e;
select t('only the latest entry '||e, e like '%Chỉ bỏ được%') from p(6,$$select brewsip_prep_undo(n(101))$$) e;
select t('not a colleague''s entry '||e, e like '%Chỉ bỏ được%') from p(7,$$select brewsip_prep_undo(n(103))$$) e;
select t('a manager may', p(4,$$select brewsip_prep_undo(n(103))$$)='OK' and p(4,$$select brewsip_prep_undo(n(102))$$)='OK' and lefts('Câu')='2,8');

-- Kem mặn: 500 g made, 120 g thrown away after it went bad = 380 used.
select t('no level: amount needed '||e, e like '%Nhập số lượng làm%') from p(6,$$select brewsip_prep_make(n(110),n(21),0,0)$$) e;
select t('make 500 g', p(6,$$select brewsip_prep_make(n(110),n(21),0,500)$$)='OK' and ev(110)->>'suggested' is null);
create function bat(nm text) returns uuid language sql as $$ select (public.it(6,nm)->'batches'->0->>'id')::uuid $$;
select t('reason needed '||e, e like '%Chọn lý do%') from p(6,$$select brewsip_prep_close(n(111),bat('Kem mặn'),120)$$) e;
select t('not more than was made '||e, e like '%chỉ có 500 g%') from p(6,$$select brewsip_prep_close(n(111),bat('Kem mặn'),501,'spoiled')$$) e;
select t('throw 120 away', p(6,$$select brewsip_prep_close(n(111),bat('Kem mặn'),120,'spoiled')$$)='OK' and (ev(111)->>'used')::numeric=380 and (ev(111)->>'discarded')::numeric=120 and lefts('Kem mặn')='');
select t('undo a discard', p(6,$$select brewsip_prep_undo(n(111))$$)='OK' and lefts('Kem mặn')='500');
select t('used up', p(6,$$select brewsip_prep_close(n(112),bat('Kem mặn'),0)$$)='OK' and (ev(112)->>'used')::numeric=500 and ev(112)->>'action'='finish');
select t('unit is fixed once used '||e, e like '%không đổi đơn vị%') from p(4,$$select brewsip_prep_item_save(n(21),u(901),'{"name":"Kem mặn","unit":"kg"}')$$) e;

-- Ticking the checklist.
select act(6); create temp table day as select brewsip_checklist_day(u(901)) j;
create function tk(l text) returns uuid language plpgsql as $$ begin perform public.act(6); return (select (x->>'id')::uuid from jsonb_array_elements(public.brewsip_checklist_day(public.u(901))->'tasks') x where x->>'label'=l); end $$;
create function st(l text) returns text language plpgsql as $$ begin perform public.act(6); return (select (x->>'status')||' '||coalesce(x->>'done_note','') from jsonb_array_elements(public.brewsip_checklist_day(public.u(901))->'tasks') x where x->>'label'=l); end $$;
select t('wrong task refused '||e, e like '%không thuộc món%') from p(6,format($$select brewsip_prep_make(n(120),n(20),2,8,'',%L)$$,tk('Lau bàn'))) e;
select t('task and batch in one step', p(6,format($$select brewsip_prep_make(n(120),n(20),3,7,'',%L)$$,tk('Ủ cold')))='OK' and lefts('Câu')='3,7');
select t('the task says how much: '||st('Ủ cold'), st('Ủ cold')='completed Làm 7 lít · còn lại trước đó 3 lít');
select t('task already done: no second batch '||e, e like '%đã được%' and lefts('Câu')='3,7') from p(6,format($$select brewsip_prep_make(n(121),n(20),3,7,'',%L)$$,tk('Ủ cold'))) e;

-- Who sees what.
select t('staff: no report '||e, e like '%Chỉ Quản lý%') from p(6,$$select brewsip_prep_report(u(901),'2026-12-23','2026-12-23')$$) e;
select t('partner sees the report', p(2,$$select brewsip_prep_report(u(901),'2026-12-23','2026-12-23')$$)='OK');
select t('staff of A see nothing of B', p(6,$$select brewsip_prep_day(u(902))$$) like '%không có quyền%');
select t('B has its own book', jsonb_array_length((select brewsip_prep_day(u(902)) from act(4))->'items')=0);
select t('staff get no list of checklist tasks to tie', (select brewsip_prep_day(u(901))->'tasks' from act(6))='[]');
select t('switched off: hidden and closed', p(4,$$select brewsip_prep_item_save(n(21),u(901),'{"name":"Kem mặn","unit":"g","is_active":false}')$$)='OK' and it(6,'Kem mặn') is null and p(6,$$select brewsip_prep_count(n(130),n(21),1)$$) like '%ngừng dùng%');
reset role;
-- Where the store has a counter QR, only people on shift write.
set session_replication_role=replica;
do $$ begin insert into public.kiosk_devices select * from jsonb_populate_record(null::public.kiosk_devices, jsonb_build_object('id',public.n(50),'store_id',public.u(901),'name','QR','created_by',public.u(1),'created_at',now(),'token_hash','x','secret','x')); end $$;
set session_replication_role=origin;
set role authenticated;
select t('checked in first '||e, e like '%Vào ca%') from p(9,$$select brewsip_prep_count(n(140),n(20),1)$$) e;
select t('manager needs no check-in', p(4,$$select brewsip_prep_count(n(140),n(20),1)$$)='OK');
reset role;
select t('anon has nothing', not exists(select 1 from pg_proc where proname like 'brewsip\_prep%' and has_function_privilege('anon',oid,'execute')));
select t('helpers closed', not exists(select 1 from pg_proc where proname like 'v1\_prep%' and has_function_privilege('authenticated',oid,'execute')));
\echo done prep.test
