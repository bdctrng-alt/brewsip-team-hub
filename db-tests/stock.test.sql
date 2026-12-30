-- Kho (SQL 65). Clock = 23/12/2026 10:00 in Vietnam. Store A (901); 4 = Quản lý A and B, 5 = Quản lý A, 6 and 7 = Nhân viên A, 2 = Partner A.
update kiosk_devices set revoked_at=now(),revoked_by=u(1) where store_id=u(901) and revoked_at is null;
create function n(i int) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0065-'||lpad(i::text,12,'0'))::uuid $$;
create function p(who int,q text) returns text language plpgsql as $$ begin perform public.act(who); execute q; return 'OK'; exception when others then return sqlerrm; end $$;
create function v(who int,q text) returns jsonb language plpgsql as $$ declare j jsonb; begin perform public.act(who); execute 'select '||q into j; return j; end $$;
create function stk(i int,d jsonb,s int default 901,who int default 4) returns text language sql as $$ select p(who,format('select brewsip_stock_item_save(n(%s),u(%s),%L)',i,s,d)) $$;
create function log(who int,i int,d jsonb,s int default 901) returns text language sql as $$ select p(who,format('select brewsip_stock_log(n(%s),u(%s),%L)',i,s,d)) $$;
create function m(i int) returns jsonb language sql as $$ select x from jsonb_array_elements(v(4,'brewsip_stock_day(u(901))')->'moves') x where x->>'id'=n(i)::text $$;
create function ln(i int,d date default null) returns jsonb language sql as $$ select x from jsonb_array_elements(v(4,format('brewsip_stock_report(u(901),%L)',d))->'lines') x where x->>'item_id'=n(i)::text $$;
create function nd(i int) returns jsonb language sql as $$ select x from jsonb_array_elements(v(4,'brewsip_stock_report(u(901))')->'need') x where x->>'item_id'=n(i)::text $$;
-- lines: '1:4,120|2:15' = item 1: 4 + 120, item 2: 15
create function cnt(who int,i int,l text,sure boolean default false) returns text language plpgsql as $$ declare j jsonb; begin perform public.act(who);
  select jsonb_object_agg(n(split_part(x,':',1)::int),jsonb_build_object('qty',split_part(split_part(x,':',2),',',1),'sub',nullif(split_part(split_part(x,':',2),',',2),''))) into j from regexp_split_to_table(l,'\|') x;
  j := public.brewsip_stock_count(n(i),u(901),j,sure); return coalesce((select string_agg(right(z,2),',') from jsonb_array_elements_text(j->'check') z),'OK'); exception when others then return sqlerrm; end $$;
create function ord(i int) returns uuid language sql as $$ select (x->>'id')::uuid from jsonb_array_elements(v(4,'brewsip_stock_day(u(901))')->'orders') x where x->>'item_id'=n(i)::text $$;
create function parts(i int) returns boolean language sql as $$ select (x->>'decimals')::boolean from jsonb_array_elements(v(6,'brewsip_stock_day(u(901))')->'items') x where x->>'id'=n(i)::text $$;
grant execute on function n(int),p(int,text),v(int,text),stk(int,jsonb,int,int),log(int,int,jsonb,int),m(int),ln(int,date),nd(int),cnt(int,int,text,boolean),ord(int),parts(int) to authenticated;
set role authenticated;
select t('staff cannot change the list '||e, e like '%Chỉ Quản lý%') from stk(1,'{"name":"X","unit":"hộp"}',901,6) e;
select t('manager of A only cannot touch B '||e, e like '%không có quyền%') from stk(1,'{"name":"X","unit":"hộp"}',902,5) e;
select t('items', stk(1,'{"name":"Matcha","unit":"gói","sub_unit":"g","sub_per_unit":100,"tare":10,"count_every":"day","level_qty":5}')='OK' and stk(2,'{"name":"Sua tuoi","unit":"hộp","count_every":"day","level_qty":25}',901,2)='OK'
  and stk(3,'{"name":"Kem man","kind":"made","unit":"g","tare":180,"count_every":"day","batch_unit":"âu","tap":"one","shelf_hours":72}')='OK' and stk(4,'{"name":"Siro dao","unit":"chai","count_every":"week"}')='OK'
  and stk(5,'{"name":"Coc L","unit":"dây","sub_unit":"cái","count_every":"day"}')='OK');
select t('same name refused '||e, e like '%đã có món%') from stk(9,'{"name":" KEM man","unit":"g"}') e;
select t('an item cannot move to another store '||e, e like '%cửa hàng khác%') from stk(2,'{"name":"Sua","unit":"hộp"}',902) e;
select t('tables closed: '||x, err(format('select 1 from %I',x)) like '%permission denied%') from unnest(array['stock_items','stock_orders','stock_moves','stock_counts','stock_count_lines','stock_changes']) x;
select t('staff A see nothing of B '||e, e like '%không có quyền%') from p(6,'select brewsip_stock_day(u(902))') e;
select t('staff A write nothing in B '||e, e like '%không có quyền%') from log(6,100,jsonb_build_object('item',n(3),'action','make','qty',1),902) e;
select t('item of A not usable in B '||e, e like '%không còn%') from log(4,100,jsonb_build_object('item',n(3),'action','make','qty',1),902) e;
select t('report is for managers '||e, e like '%Chỉ Quản lý%') from p(6,'select brewsip_stock_report(u(901))') e;

-- One tap.
select t('one âu of kem', log(6,101,jsonb_build_object('item',n(3),'action','make','qty',1))='OK' and log(6,101,jsonb_build_object('item',n(3),'action','make','qty',1))='OK');
select t('written once, by whom, 72 hours', jsonb_array_length(v(6,'brewsip_stock_day(u(901))')->'moves')=1 and m(101)->>'by'='N6' and m(101)->>'unit'='âu' and (m(101)->>'expires_at')::timestamptz-(m(101)->>'at')::timestamptz=interval '72 hours');
select t('undo own', log(6,102,jsonb_build_object('item',n(3),'action','make','qty',1))='OK' and p(6,'select brewsip_stock_fix(n(102))')='OK' and m(102) is null);
select t('not a colleague''s '||e, e like '%Nhờ quản lý%') from p(7,'select brewsip_stock_fix(n(101))') e;
select t('staff cannot change a number '||e, e like '%Nhờ quản lý%') from p(6,$$select brewsip_stock_fix(n(101),'x',2)$$) e;
select t('manager needs a reason '||e, e like '%lý do%') from p(4,'select brewsip_stock_fix(n(101),$$$$,2)') e;
select t('manager fixes', p(4,$$select brewsip_stock_fix(n(101),'đánh 2 âu',2)$$)='OK' and (m(101)->>'qty')::numeric=2);
select t('the old number stays', (v(4,'brewsip_stock_report(u(901))')->'changes'->0) @> '{"old":"1 âu","new":"2 âu","reason":"đánh 2 âu"}');
select t('bad numbers', log(6,103,jsonb_build_object('item',n(3),'action','make','qty',-1)) like '%không hợp lệ%' and log(6,103,jsonb_build_object('item',n(3),'action','make')) like '%Nhập số%' and log(6,103,jsonb_build_object('item',n(3),'action','make','qty','NaN')) like '%không hợp lệ%');
select t('waste needs a reason', log(6,103,jsonb_build_object('item',n(3),'action','waste','qty',200)) like '%lý do%' and log(6,103,jsonb_build_object('item',n(3),'action','waste','qty',200,'reason','other')) like '%Ghi rõ%');
select t('goods are not made, kem is not delivered', log(6,103,jsonb_build_object('item',n(2),'action','make','qty',1)) like '%kiểu đó%' and log(6,103,jsonb_build_object('item',n(3),'action','in','qty',1)) like '%kiểu đó%');
select t('last bottle', log(6,104,jsonb_build_object('item',n(4),'action','last'))='OK' and nd(4)->>'why'='last' and nd(4)->>'last_by'='N6');
select t('told once '||e, e like '%đã có người báo%') from log(7,105,jsonb_build_object('item',n(4),'action','last')) e;

-- Orders and goods received.
select t('staff do not order '||e, e like '%Chỉ Quản lý%') from p(6,$$select brewsip_stock_order(u(901),jsonb_build_array(jsonb_build_object('item',n(4),'qty',2)))$$) e;
select t('order', p(4,$$select brewsip_stock_order(u(901),jsonb_build_array(jsonb_build_object('item',n(4),'qty',2),jsonb_build_object('item',n(2),'qty',10)))$$)='OK' and nd(4) is null);
select t('not twice '||e, e like '%đã đặt rồi%') from p(4,$$select brewsip_stock_order(u(901),jsonb_build_array(jsonb_build_object('item',n(4),'qty',2)))$$) e;
select t('received short', log(6,106,jsonb_build_object('item',n(4),'action','in','qty',1,'order',ord(4)))='OK' and ord(4) is null and (m(106)->>'ordered')::numeric=2 and nd(4) is null);
select t('taken back = on the way again', p(6,'select brewsip_stock_fix(n(106))')='OK' and ord(4) is not null);
select t('nothing came at all', log(6,107,jsonb_build_object('item',n(4),'action','in','qty',0,'order',ord(4)))='OK' and ord(4) is null and nd(4)->>'why'='last');
select t('cancel an order', p(6,format('select brewsip_stock_order_cancel(%L)',ord(2))) like '%Chỉ Quản lý%' and p(4,format('select brewsip_stock_order_cancel(%L)',ord(2)))='OK' and ord(2) is null);

-- Counting. The first night everything is due.
select t('staff not before 17:00 '||e, e like '%17 giờ%') from cnt(6,200,'01:4') e;
select t('not all blank '||e, e like '%Chưa nhập số của món nào%') from cnt(4,200,'99:1') e;
select t('lighter than the box '||e, e like '%nhẹ hơn cả vỏ hộp%') from cnt(4,200,'01:4,110|02:15|03:90|04:3|05:16,25') e;
select t('first count', cnt(4,200,'01:4,110|02:15|03:640|04:3|05:16,25')='OK');
select t('4 gói + 110 g with 10 g box = 5', (ln(1)->>'total')::numeric=5 and ln(1)->>'used' is null);
select t('640 g with 180 g box = 460', (ln(3)->>'total')::numeric=460);
select t('dây unknown = no total', ln(5)->>'total' is null and ln(5)->>'used' is null);
select t('milk 15 of 25: order 10', nd(2)->>'why'='low' and (nd(2)->>'suggest')::numeric=10);
select t('once a night '||e, e like '%đã có người gửi%') from cnt(7,201,'01:4') e;
select t('staff cannot reopen '||e, e like '%Chỉ Quản lý%') from p(6,$$select brewsip_stock_count_reopen(n(200),'x')$$) e;
select t('fix one number', p(4,$$select brewsip_stock_count_fix(n(200),n(2),14,null,'đếm lại')$$)='OK' and (ln(2)->>'total')::numeric=14 and (v(4,'brewsip_stock_report(u(901))')->'changes'->0) @> '{"old":"15 hộp","new":"14 hộp"}');
select t('1.5 is kept as typed', p(4,$$select brewsip_stock_count_fix(n(200),n(2),1.5,null,'còn hộp rưỡi')$$)='OK' and (ln(2)->>'total')::numeric=1.5 and p(4,$$select brewsip_stock_count_fix(n(200),n(2),14,null,'đếm lại')$$)='OK');
select t('parts allowed at first, switched per item, an older app changes nothing', parts(4) and stk(4,'{"name":"Siro dao","unit":"chai","count_every":"week","decimals":false}')='OK' and not parts(4) and parts(2)
  and stk(4,'{"name":"Siro dao","unit":"chai","count_every":"week"}')='OK' and not parts(4));
select t('waste by weight', log(6,110,jsonb_build_object('item',n(1),'action','waste','sub',50,'reason','spilled'))='OK' and m(110)->>'sub_unit'='g');
reset role;
-- Six earlier evenings are made up by moving what was written back in time.
update stock_counts set work_date='2026-12-15',at='2026-12-15 22:00+07'; update stock_moves set at='2026-12-15 12:00+07',work_date='2026-12-15' where id<>n(110); update stock_moves set at='2026-12-16 12:00+07' where id=n(110);
update stock_items set sub_per_unit=50 where id=n(5);
insert into stock_counts(id,store_id,work_date,at,actor_id) select n(210+g),u(901),'2026-12-15'::date+g,('2026-12-15'::date+g+time '22:00') at time zone 'Asia/Ho_Chi_Minh',u(6) from generate_series(1,7) g;
insert into stock_count_lines(count_id,item_id,qty,unit,total) select n(210+g),n(2),14-g*2+case when g>3 then 10 else 0 end,'hộp',14-g*2+case when g>3 then 10 else 0 end from generate_series(1,7) g;
insert into stock_moves(id,store_id,item_id,action,work_date,at,actor_id,qty,unit) values(n(300),u(901),n(2),'in','2026-12-19','2026-12-19 09:00+07',u(6),10,'hộp');
insert into stock_count_lines(count_id,item_id,qty,unit,total) values(n(211),n(1),4,'gói',4);
set role authenticated;
select t('used 2 a day, also on the day goods came', (ln(2,'2026-12-19')->>'used')::numeric=2 and (ln(2,'2026-12-19')->>'came')::numeric=10 and (ln(2,'2026-12-22')->>'usual')::numeric=2 and ln(2,'2026-12-22')->>'odd' is null);
select t('5 left, 50 g spilled, 4 left = 0.5 used', (ln(1,'2026-12-16')->>'used')::numeric=0.5);
select t('weekly item due again after 7 days', (select (x->>'due')::boolean from jsonb_array_elements(v(6,'brewsip_stock_day(u(901))')->'items') x where x->>'id'=n(4)::text));
select t('more than there can be is asked about', cnt(4,230,'01:3|02:40|03:0|04:2|05:16')='02' and v(4,'brewsip_stock_report(u(901))')->>'count_id' is null);
select t('far more used than usual is asked about', cnt(4,230,'01:3|02:0|03:0|04:2|05:16')='02');
select t('sure = saved', cnt(4,230,'01:3|02:0|03:0|04:2|05:16',true)='OK' and ln(2)->>'odd'='much' and (ln(2)->>'used')::numeric=10 and nd(2)->>'why'='out' and (nd(2)->>'suggest')::numeric=25);
select t('counted 0 = batches over', not exists(select 1 from jsonb_array_elements(v(6,'brewsip_stock_day(u(901))')->'expiring')));
select t('milk received after the count', log(6,111,jsonb_build_object('item',n(2),'action','in','qty',30))='OK' and nd(2) is null);
select t('unit changed: old numbers not compared', stk(2,'{"name":"Sua tuoi","unit":"thùng","count_every":"day"}')='OK' and (ln(2)->>'unit')='hộp');
select t('count again', p(4,$$select brewsip_stock_count_reopen(n(230),'gửi nhầm')$$)='OK' and v(6,'brewsip_stock_day(u(901))')->'count'='null'::jsonb);
reset role;
insert into stock_moves(id,store_id,item_id,action,work_date,actor_id,qty,unit,expires_at) values(n(310),u(901),n(3),'make','2026-12-23',u(6),1,'âu',now()+interval '3 hours');
set role authenticated;
select t('warning, then used up', jsonb_array_length(v(7,'brewsip_stock_day(u(901))')->'expiring')=1 and p(7,'select brewsip_stock_batch_done(n(310))')='OK' and jsonb_array_length(v(7,'brewsip_stock_day(u(901))')->'expiring')=0);
select t('staff only see today', v(6,$$brewsip_stock_day(u(901),'2026-12-19')$$)->>'date'='2026-12-23' and v(4,$$brewsip_stock_day(u(901),'2026-12-19')$$)->>'date'='2026-12-19');
-- Bills (66).
reset role;
create function pic(i int,s int default 901) returns text language sql as $$ select u(s)||'/bills/'||n(i)||'/'||n(i)||'.jpg' $$;
create function bill(who int,i int,s int default 901) returns text language sql as $$ select p(who,format('select brewsip_stock_bill_add(n(%s),u(%s),array[pic(%s,%s)])',i,s,i,s)) $$;
create function bl(who int) returns jsonb language sql as $$ select v(who,'brewsip_stock_day(u(901))')->'bills' $$;
grant execute on function pic(int,int),bill(int,int,int),bl(int) to authenticated;

insert into storage.objects(bucket_id,name) select 'brewsip-checklists',pic(g) from unnest(array[401,402,403]) g;
create function rd(who int,path text,w boolean) returns boolean language plpgsql security definer as $$ begin perform public.act(who); return private.v1_asset_access('brewsip-checklists',path,w); end $$;
grant execute on function rd(int,text,boolean) to authenticated;
set role authenticated;
select t('photo of a bill: own store only', rd(6,pic(401),true) and not rd(6,pic(401,902),true) and not rd(6,replace(pic(401),'.jpg','.pdf'),true));
select t('no photo, no bill '||e, e like '%chưa tải lên%') from bill(6,499) e;
select t('photo of another bill refused '||e, e like '%chưa tải lên%') from p(6,'select brewsip_stock_bill_add(n(402),u(901),array[pic(401)])') e;
select t('bill of another store refused '||e, e like '%không có quyền%') from bill(6,401,902) e;
select t('staff send a bill, twice counts once', bill(6,401)='OK' and bill(6,401)='OK' and jsonb_array_length(bl(6))=1 and not (bl(6)->0->>'done')::boolean);
select t('who may look: Quản lý and the one who took it', rd(6,pic(401),false) and rd(4,pic(401),false) and rd(2,pic(401),false) and not rd(7,pic(401),false) and not rd(6,pic(401),true));
select t('own bill can be dropped, a colleague''s not', p(7,'select brewsip_stock_bill_void(n(401))') like '%Nhờ quản lý%' and bill(6,402)='OK' and p(6,'select brewsip_stock_bill_void(n(402))')='OK' and jsonb_array_length(bl(4))=1);
select t('staff do not take a bill in '||e, e like '%Chỉ Trưởng ca%') from p(6,$$select brewsip_stock_bill_done(n(401),'[]')$$) e;
select t('order two', p(4,$$select brewsip_stock_order(u(901),jsonb_build_array(jsonb_build_object('item',n(4),'qty',2),jsonb_build_object('item',n(1),'qty',3)))$$)='OK');
select t('a wrong line saves nothing '||e, e like '%Nhập số lượng%' and ord(4) is not null and not (bl(4)->0->>'done')::boolean) from p(4,format($$select brewsip_stock_bill_done(n(401),jsonb_build_array(jsonb_build_object('item',n(4),'qty',2,'order',%L),jsonb_build_object('item',n(5),'qty',0)))$$,ord(4))) e;
select t('taken in: one ordered, one missing, one not ordered', p(4,format($$select brewsip_stock_bill_done(n(401),jsonb_build_array(jsonb_build_object('item',n(4),'qty',2,'order',%L),jsonb_build_object('item',n(1),'qty',0,'order',%L),jsonb_build_object('item',n(5),'qty',1)))$$,ord(4),ord(1)))='OK');
select t('orders closed, bill done', ord(4) is null and ord(1) is null and (bl(4)->0->>'done')::boolean);
select t('three lines by bill', (select count(*) from jsonb_array_elements(v(4,'brewsip_stock_day(u(901))')->'moves') x where (x->>'by_bill')::boolean)=3);
select t('not twice, not dropped', p(4,$$select brewsip_stock_bill_done(n(401),'[]')$$) like '%đã có người nhập%' and p(4,'select brewsip_stock_bill_void(n(401))') like '%đã nhập rồi%');
select t('bill from last night', bill(6,403)='OK');
reset role; update stock_bills set at='2026-12-22 15:00+07',work_date='2026-12-22' where id=n(403); set role authenticated;
select t('still waiting today, for managers', bl(4)->1->>'date'='2026-12-22' and jsonb_array_length(bl(6))=1);
select t('taken in later, counts from the photo', p(4,$$select brewsip_stock_bill_done(n(403),jsonb_build_array(jsonb_build_object('item',n(1),'qty',2)))$$)='OK');
select t('before last night''s count', exists(select 1 from jsonb_array_elements(v(4,$q$brewsip_stock_day(u(901),'2026-12-22')$q$)->'moves') x where (x->>'by_bill')::boolean and (x->>'at')::timestamptz='2026-12-22 15:00+07'));
-- Quick entry (68).
reset role; insert into storage.objects(bucket_id,name) values('brewsip-checklists',pic(404)); set role authenticated;
select t('bill 404', bill(6,404)='OK');
select t('taken in with the supplier', p(4,$$select brewsip_stock_bill_done(n(404),jsonb_build_array(jsonb_build_object('item',n(5),'qty',6)),' Cho Coc ')$$)='OK' and (select x->>'supplier' from jsonb_array_elements(bl(4)) x where x->>'id'=n(404)::text)='Cho Coc');
select t('the item learned it, manager sees the last amount', x->>'supplier'='Cho Coc' and (x->>'last_in')::numeric=6) from jsonb_array_elements(v(4,'brewsip_stock_day(u(901))')->'items') x where x->>'id'=n(5)::text;
select t('staff do not see the last amount', x->>'last_in' is null) from jsonb_array_elements(v(6,'brewsip_stock_day(u(901))')->'items') x where x->>'id'=n(5)::text;
-- Suppliers and order sizes (67). Own items, so the counts above stay as they are.
reset role;
insert into stock_items(id,store_id,name,kind,unit,level_qty,supplier,order_min,created_by) values
 (n(61),u(901),'T sua','bought','hop',15,'Uy Vu',10,u(1)),(n(62),u(901),'T siro','bought','chai',4,'uy vu',6,u(1)),(n(63),u(901),'T tui','bought','goi',5,'',10,u(1));
create function lf(i int,q numeric) returns jsonb language plpgsql as $$ begin
  delete from stock_count_lines where item_id=n(i);
  insert into stock_count_lines(count_id,item_id,qty,sub,total,unit) select c.id,n(i),q,0,q,'x' from stock_counts c where c.store_id=u(901) and c.voided_at is null order by c.at desc limit 1;
  return nd(i); end $$;
select t('milk: level 15, 7 or 6 left, order 10',(lf(61,7)->>'suggest')::numeric=10 and (lf(61,6)->>'suggest')::numeric=10);
select t('2 left, order 13',(lf(61,2)->>'suggest')::numeric=13 and nd(61)->>'supplier'='Uy Vu');
select t('same supplier shown too, without a number',lf(62,9)->>'why' is null and nd(62)->>'left' is not null and nd(62)->>'suggest' is null);
select t('nothing needed there: not shown',lf(61,20) is null and nd(62) is null);
select t('no supplier: not pulled in',lf(63,9) is null);
delete from stock_count_lines where item_id in(n(61),n(62),n(63)); delete from stock_items where id in(n(61),n(62),n(63));
set role authenticated;
select t('saved with the item',p(4,$$select brewsip_stock_item_save(n(64),u(901),'{"name":"T moi","kind":"bought","unit":"goi","supplier":" Uy Vu ","order_min":6}')$$)='OK'
 and exists(select 1 from jsonb_array_elements(v(4,'brewsip_stock_day(u(901))')->'items') x where x->>'supplier'='Uy Vu' and (x->>'order_min')::numeric=6));
-- 69: the numbers on the buttons.
reset role;
create function pk() returns text language sql as $$ select x->>'picks' from jsonb_array_elements(v(6,'brewsip_stock_day(u(901))')->'items') x where x->>'id'=n(65)::text $$;
grant execute on function pk() to authenticated;
set role authenticated;
select t('own numbers', stk(65,'{"name":"T phin","kind":"made","unit":"g","batch_unit":"phin","tap":"pick","picks":[2,4,7.5]}')='OK' and replace(pk(),'.0','')='[2, 4, 7.5]');
select t('kept by an app that does not send them', stk(65,'{"name":"T phin","kind":"made","unit":"g","batch_unit":"phin","tap":"pick"}')='OK' and replace(pk(),'.0','')='[2, 4, 7.5]');
select t('back to 1 to 6', stk(65,'{"name":"T phin","kind":"made","unit":"g","batch_unit":"phin","tap":"pick","picks":null}')='OK' and pk() is null);
select t('bad numbers refused '||x, stk(65,('{"name":"T phin","kind":"made","unit":"g","batch_unit":"phin","tap":"pick","picks":'||x||'}')::jsonb)<>'OK') from unnest(array['[]','[0]','[-1,2]','[2000]','[null]','["a"]']) x;
-- 70: the order of the list.
reset role;
create function ids(st int) returns uuid[] language sql security definer as $$ select array_agg(id order by sort_order desc, created_at desc, id) from stock_items where store_id=u(st) $$;
create function srt(i int, st int, a uuid[]) returns text language sql as $$ select p(i, format('select brewsip_stock_sort(u(%s),%L)', st, a)) $$;
grant execute on function srt(int,int,uuid[]) to authenticated;
create table want as select ids(901) a;
grant select on want to authenticated;
set role authenticated;
select t('staff cannot sort', srt(6,901,(select a from want))<>'OK');
select t('not another store', srt(4,902,(select a from want))<>'OK');
select t('a missing item is refused', srt(4,901,(select a[2:] from want)) like '%vừa thay đổi%');
select t('a double item is refused', srt(4,901,(select a||a[1] from want)) like '%vừa thay đổi%');
select t('manager sorts', srt(4,901,(select a from want))='OK');
select t('the day follows the new order', (select array_agg((x->>'id')::uuid order by o) from jsonb_array_elements(v(4,'brewsip_stock_day(u(901))')->'items') with ordinality e(x,o))=(select a from want));
-- 71: the newest batch of each item, also for staff.
reset role;
create function lm(i int) returns jsonb language sql as $$ select x->'last_make' from jsonb_array_elements(v(6,'brewsip_stock_day(u(901))')->'items') x where x->>'id'=n(i)::text $$;
grant execute on function lm(int) to authenticated;
insert into stock_moves(id,store_id,item_id,action,qty,sub,unit,actor_id,at,work_date,voided_at) values
 (n(711),u(901),n(65),'make',4,0,'phin',u(6),'2026-01-02 09:00+07','2026-01-02',null),(n(712),u(901),n(65),'make',9,0,'phin',u(6),'2026-01-03 09:00+07','2026-01-03',now());
set role authenticated;
select t('newest batch, not a cancelled one', (lm(65)->>'qty')::numeric=4 and lm(65)->>'at' like '2026-01-02%');
select t('nothing made yet', lm(64) is null or lm(64)='null'::jsonb);
-- 72: written down later. Now is 10:00 on 23/12; the counts of 22:00 on 20/12 and 22/12 are made above (215, 217).
reset role;
insert into stock_items(id,store_id,name,kind,unit,count_every,created_by) values(n(72),u(901),'T bu','bought','hop','day',u(1));
insert into stock_items(id,store_id,name,kind,unit,count_every,batch_unit,tap,shelf_hours,created_by) values(n(73),u(901),'T kem bu','made','g','day','au','one',72,u(1));
insert into stock_count_lines(count_id,item_id,qty,sub,total,unit) values(n(215),n(72),10,0,10,'hop'),(n(217),n(72),12,0,12,'hop'),(n(217),n(73),0,0,0,'g');
create function us() returns numeric language sql security definer as $$ select used from private.v1_stock_used(n(72),'2026-12-22 23:00+07') limit 1 $$;
create function mv(i int) returns stock_moves language sql security definer as $$ select * from stock_moves where id=n(i) $$;
create function dy(who int,k text) returns jsonb language sql as $$ select v(who,'brewsip_stock_day(u(901))')->k $$;
grant execute on function us(),mv(int),dy(int,text) to authenticated;
set role authenticated;
select t('before: used looks like -2', us()=-2);
select t('goods of yesterday, before the count', log(6,731,jsonb_build_object('item',n(72),'action','in','qty',5,'back','{"days":1,"time":"15:00"}'::jsonb))='OK' and (mv(731)).at='2026-12-22 15:00+07' and (mv(731)).work_date='2026-12-22' and (mv(731)).entered_at is not null);
select t('yesterday''s used is right again', us()=3);
select t('and nothing is added after that count', (nd(72)->>'left')::numeric is not distinct from null or (nd(72)->>'left')::numeric=12);
select t('shown today as written later, undo within 10 minutes', dy(6,'late')->0->>'id'=n(731)::text and (dy(6,'late')->0->>'can_undo')::boolean and not exists(select 1 from jsonb_array_elements(dy(6,'moves')) x where x->>'id'=n(731)::text));
select t('taken back', p(6,'select brewsip_stock_fix(n(731))')='OK' and us()=-2 and dy(6,'late')='[]');
select t('today, earlier', log(6,732,jsonb_build_object('item',n(73),'action','make','qty',1,'back','{"days":0,"time":"08:10"}'::jsonb))='OK' and (m(732)->>'at')::timestamptz='2026-12-23 08:10+07' and (m(732)->>'expires_at')::timestamptz='2026-12-26 08:10+07' and not (m(732)->>'finished')::boolean);
select t('a batch already counted as empty is over', log(6,733,jsonb_build_object('item',n(73),'action','make','qty',1,'back','{"days":1,"time":"09:00"}'::jsonb))='OK' and (mv(733)).finished_at='2026-12-22 22:00+07');
select t('after midnight belongs to the evening', log(6,734,jsonb_build_object('item',n(73),'action','make','qty',1,'back','{"days":1,"time":"00:30"}'::jsonb))='OK' and (mv(734)).at='2026-12-23 00:30+07' and (mv(734)).work_date='2026-12-22');
select t('not later than now '||e, e like '%chưa tới%') from log(6,735,jsonb_build_object('item',n(73),'action','make','qty',1,'back','{"days":0,"time":"10:30"}'::jsonb)) e;
select t('refused '||b, log(6,735,jsonb_build_object('item',n(73),'action','make','qty',1,'back',b::jsonb)) like '%Chọn ngày%') from unnest(array['{"days":2,"time":"09:00"}','{"days":-1,"time":"09:00"}','{"days":1}','{"days":1,"time":"25:00"}','{}','"x"']) b;
select t('without a time it is now', log(6,736,jsonb_build_object('item',n(73),'action','make','qty',1,'back',null))='OK' and m(736)->>'entered_at' is null);
reset role; insert into storage.objects(bucket_id,name) values('brewsip-checklists',pic(740)); set role authenticated;
select t('bill photo of yesterday', p(6,$$select brewsip_stock_bill_add(n(740),u(901),array[pic(740)],'{"days":1,"time":"16:00"}')$$)='OK' and exists(select 1 from jsonb_array_elements(bl(6)) x where x->>'id'=n(740)::text and x->>'date'='2026-12-22' and (x->>'can_undo')::boolean));
select t('its goods stand before the count', p(4,$$select brewsip_stock_bill_done(n(740),jsonb_build_array(jsonb_build_object('item',n(72),'qty',5)))$$)='OK' and us()=3);
-- 74: never counted
select t('not counted: not due, not in the order list', stk(74,'{"name":"Ong hut","unit":"bịch","count_every":"day","level_qty":5,"counted":false}')='OK' and (select not (x->>'due')::boolean and not (x->>'counted')::boolean from jsonb_array_elements(v(4,'brewsip_stock_day(u(901))')->'items') x where x->>'id'=n(74)::text) and nd(74) is null);
select t('not counted: still received', log(6,741,jsonb_build_object('item',n(74),'action','in','qty',2))='OK');
select t('the app before 74 leaves it', stk(74,'{"name":"Ong hut","unit":"bịch","count_every":"day"}')='OK' and (select not (x->>'due')::boolean from jsonb_array_elements(v(4,'brewsip_stock_day(u(901))')->'items') x where x->>'id'=n(74)::text));
select t('counted again', stk(74,'{"name":"Ong hut","unit":"bịch","count_every":"day","counted":true}')='OK' and (select (x->>'due')::boolean from jsonb_array_elements(v(4,'brewsip_stock_day(u(901))')->'items') x where x->>'id'=n(74)::text));
-- 75: recipes
reset role;
create function it(who int,i int) returns jsonb language sql as $$ select x from jsonb_array_elements(v(who,'brewsip_stock_day(u(901))')->'items') x where x->>'id'=n(i)::text $$;
create function phin(r jsonb,who int default 4) returns text language sql as $$ select stk(76,jsonb_build_object('name','R phin','kind','made','unit','g','count_every','day','batch_unit','phin','tap','pick','recipe',r),901,who) $$;
grant execute on function it(int,int),phin(jsonb,int) to authenticated;
set role authenticated;
select t('coffee', stk(75,'{"name":"R ca phe","unit":"gói","sub_unit":"g","sub_per_unit":1000,"count_every":"day"}')='OK' and stk(77,'{"name":"R rich","unit":"hộp","count_every":"day"}')='OK');
select t('recipe refused '||e, e like '%'||m||'%') from (values (jsonb_build_array(jsonb_build_object('item',n(76),'qty',1,'unit','g')),'món mua về'),(jsonb_build_array(jsonb_build_object('item',n(75),'qty',0,'unit','g')),'Nhập lượng'),
  (jsonb_build_array(jsonb_build_object('item',n(75),'qty',1,'unit','g'),jsonb_build_object('item',n(75),'qty',2,'unit','g')),'hai lần')) z(r,m), lateral phin(r) e;
select t('staff cannot write one '||e, e like '%Chỉ Quản lý%') from phin('[]',6) e;
select t('recipe saved', phin(jsonb_build_array(jsonb_build_object('item',n(75),'qty',200,'unit','g','made_only',true),jsonb_build_object('item',n(77),'qty',100,'unit','ml','per',1000,'made_only',false)))='OK' and jsonb_array_length(it(4,76)->'recipe')=2 and (it(4,75)->>'made_only')::boolean);
select t('staff do not see it', it(6,76)->>'recipe' is null and not (it(6,75)->>'made_only')::boolean);
select t('the app before 75 leaves it', stk(76,'{"name":"R phin","kind":"made","unit":"g","count_every":"day","batch_unit":"phin","tap":"pick"}')='OK' and jsonb_array_length(it(4,76)->'recipe')=2);
reset role;
insert into stock_counts(id,store_id,work_date,at,actor_id) values(n(751),u(901),'2026-12-01','2026-12-01 22:00+07',u(4)),(n(752),u(901),'2026-12-02','2026-12-02 22:00+07',u(4));
insert into stock_count_lines(count_id,item_id,qty,sub,tare,unit,sub_unit,total) values(n(751),n(75),5,0,0,'gói','g',5),(n(752),n(75),4,0,0,'gói','g',4),(n(751),n(77),5,0,0,'hộp',null,5),(n(752),n(77),1,0,0,'hộp',null,1);
insert into stock_moves(id,store_id,item_id,action,work_date,actor_id,qty,sub,unit,at) values(n(753),u(901),n(76),'make','2026-12-02',u(6),4,0,'phin','2026-12-02 08:00+07'),(n(754),u(901),n(76),'make','2026-12-01',u(6),3,0,'phin','2026-12-01 08:00+07');
set role authenticated;
select t('4 phin should take 0.8 gói, 1 is gone', (ln(75,'2026-12-02')->>'recipe')::numeric=0.8 and (ln(75,'2026-12-02')->>'used')::numeric=1 and (ln(75,'2026-12-02')->>'made_only')::boolean);
select t('ml of a hộp', (ln(77,'2026-12-02')->>'recipe')::numeric=0.4 and not (ln(77,'2026-12-02')->>'made_only')::boolean);
select t('first count: nothing to compare', ln(75,'2026-12-01')->>'recipe' is null);
select t('recipe changed: the old one is kept', phin(jsonb_build_array(jsonb_build_object('item',n(75),'qty',250,'unit','g','made_only',true)))='OK' and (ln(75,'2026-12-02')->>'recipe')::numeric=1 and ln(77,'2026-12-02')->>'recipe' is null);
reset role; select t('three rows, two ended', count(*)=3 and count(ended_at)=2) from stock_recipes where made_id=n(76); set role authenticated;
select t('coffee without g per gói', stk(78,'{"name":"R cold","unit":"gói","sub_unit":"g","count_every":"day"}')='OK' and phin(jsonb_build_array(jsonb_build_object('item',n(78),'qty',50,'unit','g','per',500,'made_only',true)))='OK' and (it(4,78)->>'sub_per_unit')::numeric=500);
select t('recipe emptied', phin('[]')='OK' and it(4,76)->>'recipe' is null);
reset role; create function private_taker(s int) returns boolean language plpgsql security definer as $$ begin perform public.act(7); return private.v1_stock_bill_taker(u(s)); end $$; grant execute on function private_taker(int) to authenticated; set role authenticated;
-- 76: Trưởng ca takes bills in; 7 is one from here to the end of this block
reset role; insert into storage.objects(bucket_id,name) values('brewsip-checklists',pic(761)),('brewsip-checklists',pic(762));
select public.act(1); update user_store_access set role='shift_leader' where user_id=u(7) and store_id=u(901);
set role authenticated;
select t('leader: bills yes, managing no', bill(6,761)='OK' and bill(6,762)='OK' and (v(7,'brewsip_stock_day(u(901))')->>'can_take_bills')::boolean and not (v(7,'brewsip_stock_day(u(901))')->>'can_manage')::boolean and not (v(6,'brewsip_stock_day(u(901))')->>'can_take_bills')::boolean);
select t('leader sees the photo, staff who did not take it do not', rd(7,pic(761),false) and not rd(7,pic(761),true));
select t('leader takes a bill in', p(7,$$select brewsip_stock_bill_done(n(761),jsonb_build_array(jsonb_build_object('item',n(5),'qty',1)))$$)='OK');
select t('leader does not drop the bill of another', p(7,'select brewsip_stock_bill_void(n(762))') like '%Nhờ quản lý%');
select t('leader: still no report, no list, no recipes', p(7,'select brewsip_stock_report(u(901))') like '%Chỉ Quản lý%' and stk(79,'{"name":"L","unit":"hộp","count_every":"day"}',901,7) like '%Chỉ Quản lý%' and not exists(select 1 from jsonb_array_elements(v(7,'brewsip_stock_day(u(901))')->'items') x where x->>'recipe' is not null or (x->>'made_only')::boolean));
select t('leader of A, not of B', not private_taker(902));
reset role; select public.act(1); update user_store_access set role='staff' where user_id=u(7) and store_id=u(901); set role authenticated;
reset role;
insert into kiosk_devices(store_id,name,token_hash,code_key,created_by) select u(901),'Q','stock','stock',u(1);
set role authenticated;
select t('not checked in '||e, e like '%Vào ca%') from log(6,120,jsonb_build_object('item',n(3),'action','make','qty',1)) e;
-- 78: the sender corrects until Ra ca. The kiosk is on from here; 8 = on shift by an open attendance record made below.
reset role;
update stock_items set is_active=false where store_id=u(901);
create function fixc(who int,c int,i int,q numeric,why text) returns text language sql as $$ select p(who,format('select brewsip_stock_count_fix(n(%s),n(%s),%s,null,%L)',c,i,q,why)) $$;
create function mine(who int) returns jsonb language sql as $$ select v(who,'brewsip_stock_day(u(901))')->'count'->'mine' $$;
grant execute on function fixc(int,int,int,numeric,text),mine(int) to authenticated;
select public.act(4);
set role authenticated;
select t('items for 78', stk(781,'{"name":"F sua","unit":"hộp","count_every":"day"}')='OK' and stk(782,'{"name":"F kem","kind":"made","unit":"g","count_every":"day","batch_unit":"âu","shelf_hours":72}')='OK');
reset role;
update stock_counts set voided_at=now(),voided_by=u(4) where store_id=u(901) and work_date>='2026-12-22' and voided_at is null;
insert into stock_counts(id,store_id,work_date,at,actor_id) values(n(780),u(901),'2026-12-22','2026-12-22 22:00+07',u(6)),(n(785),u(901),'2026-12-23',now()-interval '2 hours',u(6));
insert into stock_count_lines(count_id,item_id,qty,sub,tare,unit,total) values(n(780),n(781),20,0,0,'hộp',20),(n(785),n(781),15,0,0,'hộp',15),(n(785),n(782),0,0,0,'g',0);
insert into stock_moves(id,store_id,item_id,action,work_date,actor_id,qty,sub,unit,at,finished_at) values(n(786),u(901),n(782),'make','2026-12-23',u(6),1,0,'âu',now()-interval '3 hours',(select at from stock_counts where id=n(785))),
  (n(787),u(901),n(781),'in','2026-12-23',u(6),10,0,'hộp',now()-interval '1 hour',null);
set role authenticated;
select t('not on shift: no numbers, no correction '||fixc(6,785,781,12,''), fixc(6,785,781,12,'') like '%trước khi Ra ca%' and jsonb_typeof(mine(6))='null');
reset role;
insert into attendance_records(employee_id,store_id,work_date,check_in_at) select e.id,u(901),'2026-12-23',now()-interval '4 hours' from employees e where e.user_id in (u(6),u(7));
set role authenticated;
select t('the sender sees own numbers, a colleague does not', jsonb_array_length(mine(6))=2 and jsonb_typeof(mine(7))='null' and jsonb_typeof(mine(4))='null');
select t('a colleague cannot correct', fixc(7,785,781,12,'') like '%Chỉ Quản lý%');
select t('last night is closed to the sender', fixc(6,780,781,12,'') like '%trước khi Ra ca%');
select t('Quản lý still gives a reason', fixc(4,785,781,12,' ') like '%lý do%');
select t('with a reason: time of the count stays, the later delivery is not in it', fixc(4,785,781,14,'Đếm nhầm')='OK' and (ln(781)->>'used')::numeric=6 and (ln(781)->>'came')::numeric=0);
select t('sender, no reason: as of now, the delivery is in it', fixc(6,785,781,22,'')='OK' and (ln(781)->>'came')::numeric=10 and (ln(781)->>'used')::numeric=8);
select t('manager sees who, old, new, reason', (v(4,'brewsip_stock_report(u(901))')->'changes'->0) @> '{"what":"count_fix","old":"14 hộp","new":"22 hộp","reason":""}' and v(4,'brewsip_stock_report(u(901))')->'changes'->0->>'by'<>'');
select t('some kem left after all: its batch is back', fixc(6,785,782,300,'')='OK');
reset role; select t('batch open', finished_at is null) from stock_moves where id=n(786); set role authenticated;
select t('none left', fixc(6,785,782,0,'')='OK');
reset role; select t('batch over', finished_at is not null) from stock_moves where id=n(786);
update attendance_records set check_out_at=now() where employee_id in (select id from employees where user_id=u(6)) and check_out_at is null;
set role authenticated;
select t('after Ra ca: only Quản lý', fixc(6,785,781,21,'') like '%trước khi Ra ca%' and jsonb_typeof(mine(6))='null' and fixc(4,785,781,21,'đếm lại')='OK');
reset role;
-- 83: blank = not counted. 831 is counted, 832 left blank and filled in later, 833 filled in by Quản lý, 834 is of store B.
update stock_items set is_active=false where store_id=u(901);
update stock_counts set voided_at=now(),voided_by=u(4) where store_id=u(901) and work_date='2026-12-23' and voided_at is null;
select public.act(4);
set role authenticated;
select t('items for 83', stk(831,'{"name":"G sua","unit":"hộp","count_every":"day"}')='OK' and stk(832,'{"name":"G rich","unit":"hộp","count_every":"day"}')='OK' and stk(833,'{"name":"G kem","kind":"made","unit":"g","count_every":"day","batch_unit":"âu","shelf_hours":72}')='OK' and stk(834,'{"name":"G sua","unit":"hộp","count_every":"day"}',902)='OK');
reset role;
insert into stock_count_lines(count_id,item_id,qty,sub,tare,unit,total) values(n(780),n(831),20,0,0,'hộp',20),(n(780),n(832),9,0,0,'hộp',9);
update stock_items set created_at=now()-interval '3 days' where id in (n(831),n(832),n(833));
insert into stock_moves(id,store_id,item_id,action,work_date,actor_id,qty,sub,unit,at) values(n(836),u(901),n(833),'make','2026-12-23',u(6),1,0,'âu',now()-interval '1 hour');
create function miss() returns text language sql as $$ select string_agg(x->>'item',',') from jsonb_array_elements(v(4,'brewsip_stock_report(u(901))')->'missing') x $$;
grant execute on function miss() to authenticated;
set role authenticated;
select t('sent with one item', cnt(4,830,'31:15')='OK' or p(4,$$select brewsip_stock_count(n(830),u(901),jsonb_build_object(n(831),jsonb_build_object('qty',15)))$$)='OK');
select t('blank has no line and is listed, not 0', ln(832) is null and ln(833) is null and miss()='G rich,G kem' and (ln(831)->>'used')::numeric=5);
select t('blank is not "đã hết": still the 9 of the night before', nd(832) is null or nd(832)->>'why' is null);
reset role; select t('blank ends no batch', finished_at is null) from stock_moves where id=n(836);
update stock_counts set actor_id=u(6) where id=n(830);
update attendance_records set check_out_at=null where employee_id in (select id from employees where user_id=u(6)) and work_date='2026-12-23';
set role authenticated;
select t('the sender fills in the rest', fixc(6,830,832,7,'')='OK' and (ln(832)->>'used')::numeric=2 and miss()='G kem');
select t('history says it was not counted', (v(4,'brewsip_stock_report(u(901))')->'changes'->0) @> '{"what":"count_fix","old":"chưa kiểm","new":"7 hộp"}');
select t('item of another store refused '||fixc(6,830,834,7,''), fixc(6,830,834,7,'') like '%Không tìm thấy%');
select t('a colleague cannot fill in', fixc(7,830,833,0,'') like '%Chỉ Quản lý%');
select t('Quản lý fills in, with a reason', fixc(4,830,833,0,'') like '%lý do%' and fixc(4,830,833,0,'hết')='OK' and coalesce(miss(),'')='');
reset role; select t('0 ends the batch', finished_at is not null) from stock_moves where id=n(836);
select t('anon has nothing', not exists(select 1 from pg_proc where proname like 'brewsip\_stock%' and has_function_privilege('anon',oid,'execute')));
select t('helpers closed', not exists(select 1 from pg_proc where proname like 'v1\_stock%' and has_function_privilege('authenticated',oid,'execute')));
\echo done stock.test
