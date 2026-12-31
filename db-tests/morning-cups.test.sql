-- Ca sáng counts the loose cups again (SQL 99). Clock = 23/12/2026 10:00 in Vietnam; uses the helpers of stock.test.
reset role;
update stock_items set is_active=false where store_id in (u(901),u(902));
update stock_counts set voided_at=now(),voided_by=u(4) where store_id=u(901) and work_date>='2026-12-22' and voided_at is null;
update attendance_records set check_out_at=now() where employee_id in (select id from employees where user_id in (u(6),u(7))) and check_out_at is null;
create function mor(who int,i int,l text) returns text language sql as $$ select p(who,format('select brewsip_stock_morning(n(%s),u(901),%L)',i,(select jsonb_object_agg(n(split_part(x,':',1)::int),split_part(x,':',2)::numeric) from regexp_split_to_table(l,'\|') x))) $$;
create function dm(who int) returns jsonb language sql as $$ select v(who,'brewsip_stock_day(u(901))')->'morning' $$;
create function rm(d date default null) returns jsonb language sql as $$ select v(4,format('brewsip_stock_report(u(901),%L)',d))->'morning' $$;
create function rl(i int) returns text language sql as $$ select concat_ws('/',trim_scale((x->>'morning')::numeric),trim_scale((x->>'evening')::numeric),trim_scale((x->>'gone')::numeric),trim_scale((x->>'diff')::numeric)) from jsonb_array_elements(rm()->'lines') x where x->>'item_id'=n(i)::text $$;
create function cup(who int) returns text language sql as $$ select x->>'note' from jsonb_array_elements(v(who,'brewsip_approval_inbox()')->'items') x where x->>'kind'='cup_diff' and x->>'store_id'=u(901)::text $$;
grant execute on function mor(int,int,text),dm(int),rm(date),rl(int),cup(int) to authenticated;
select public.act(4);
set role authenticated;
select t('99 nothing to count without loose pieces', jsonb_typeof(dm(6))='null' and jsonb_typeof(rm())='null');
reset role; update attendance_records set check_in_at=now()-interval '1 minute' where store_id=u(901) and work_date='2026-12-23' and (check_out_at is null or check_out_at>now()-interval '1 minute'); delete from attendance_records where store_id=u(901) and work_date='2026-12-23' and check_in_at<=now()-interval '30 minutes'; set role authenticated;
select t('99 items', stk(991,'{"name":"H coc M","unit":"dây","sub_unit":"cái","count_every":"day"}')='OK' and stk(992,'{"name":"H coc L","unit":"dây","sub_unit":"cái","count_every":"day"}')='OK'
  and stk(993,'{"name":"H tra","unit":"gói","sub_unit":"g","count_every":"day"}')='OK' and stk(994,'{"name":"H sua","unit":"hộp","count_every":"day"}')='OK' and stk(995,'{"name":"H coc giay","unit":"dây","sub_unit":"cái","count_every":"day"}')='OK');
select t('99 only the cups', dm(6)->'items'=jsonb_build_array(n(991),n(992),n(995)) and (dm(6)->>'open')::boolean and jsonb_typeof(dm(6)->'sent')='null' and jsonb_typeof(rm()->'at')='null');
reset role;
insert into stock_counts(id,store_id,work_date,at,actor_id) values(n(990),u(901),'2026-12-22','2026-12-22 22:30+07',u(7));
insert into stock_count_lines(count_id,item_id,qty,sub,tare,unit,sub_unit,total) values(n(990),n(991),3,40,0,'dây','cái',null),(n(990),n(992),2,15,0,'dây','cái',null);
insert into stock_moves(id,store_id,item_id,action,work_date,actor_id,qty,sub,unit,sub_unit,at,reason) values(n(996),u(901),n(991),'waste','2026-12-22',u(7),0,3,'dây','cái','2026-12-22 22:50+07','spilled'),
  (n(997),u(901),n(991),'in','2026-12-23',u(6),4,0,'dây','cái','2026-12-23 07:30+07',null),(n(998),u(901),n(992),'waste','2026-12-22',u(7),0,5,'dây','cái','2026-12-22 21:00+07','spilled');
set role authenticated;
select t('99 no numbers, halves, below zero', mor(6,991,'994:5') like '%Chưa nhập%' and mor(6,991,'991:2.5') like '%số nguyên%' and mor(6,991,'991:-1') like '%không hợp lệ%' and jsonb_typeof(dm(6)->'sent')='null');
select t('99 not in another store', p(6,'select brewsip_stock_morning(n(991),u(902),''{}'')') like '%không có quyền%');
reset role; create temp table first_in as select id,check_in_at from attendance_records where store_id=u(901) and work_date='2026-12-23'; update attendance_records set check_in_at=now()-interval '61 minutes' where id in (select id from first_in); set role authenticated;
select t('109 closed 61 minutes after the first Vào ca', not (dm(6)->>'open')::boolean and mor(6,991,'991:30') like '%60 phút%' and mor(4,991,'991:30') like '%60 phút%');
reset role; update attendance_records set check_in_at=now()-interval '59 minutes' where id in (select id from first_in); set role authenticated;
select t('109 open at 59 minutes', (dm(6)->>'open')::boolean);
select t('99 sent, twice the same is once', mor(6,991,'991:30|992:15')='OK' and mor(6,991,'991:30|992:15')='OK');
select t('99 3 thrown away in between, a delivery of dây changes nothing: 7 short; L the same', rl(991)='30/40/3/-7' and rl(992)='15/15/0/0' and rl(995) is null);
select t('99 both names and times', rm()->>'by'='N6' and rm()->>'evening_by'='N7' and rm()->>'evening_at' is not null);
select t('99 the sender sees own numbers only, never the evening', dm(6)->'sent'->'mine'=jsonb_build_object(n(991),30,n(992),15) and (dm(6)->'sent'->>'redo')::boolean and dm(6)::text not like '%evening%');
select t('99 a colleague sees no number and cannot send again', jsonb_typeof(dm(7)->'sent'->'mine')='null' and not (dm(7)->'sent'->>'redo')::boolean and mor(7,992,'991:37') like '%đã đếm cốc rồi%');
select t('99 staff have no report', p(6,'select brewsip_stock_report(u(901))') like '%Chỉ Quản lý%');
reset role; update attendance_records set check_in_at=now()-interval '65 minutes' where id in (select id from first_in); set role authenticated; -- sent in time, a slip is still corrected
select t('99 no notice while a slip can be corrected', cup(4) is null);
select t('99 corrected', mor(6,993,'991:37|992:12')='OK' and rl(991)='37/40/3/0' and rl(992)='12/15/0/-3');
reset role; select t('99 the first one is kept', voided_at is not null) from stock_mornings where id=n(991); update stock_mornings set at=now()-interval '11 minutes' where id=n(993); set role authenticated;
select t('99 after 10 minutes only Quản lý', mor(6,994,'991:36') like '%nhờ quản lý%' and not (dm(6)->'sent'->>'redo')::boolean and (dm(4)->'sent'->>'redo')::boolean);
select t('99 notice for Quản lý and up: '||coalesce(cup(4),''), cup(4)='H coc L thiếu 3 cái (tối: N7, sáng: N6)' and cup(2) is not null and cup(6) is null);
select t('107 the notice names today', v(4,'brewsip_approval_inbox()')->'items' @> '[{"kind":"cup_diff","days":["2026-12-23"]}]');
select t('107 Đã biết: gone for that person only', p(4,$$select brewsip_inbox_seen(u(901),'cup_diff','{2026-12-23}')$$)='OK' and cup(4) is null and cup(2) is not null);
reset role; update private.inbox_seen set at=now()-interval '3 hours'; set role authenticated;
select t('107 counted again after that: shows again', cup(4) is not null);
select t('107 no other kinds', p(4,$$select brewsip_inbox_seen(u(901),'raise','{2026-12-23}')$$)<>'OK');
select t('107 the day is listed, not handled yet', v(4,'brewsip_stock_cup_days(u(901))') @> '[{"date":"2026-12-23","morning_by":"N6","evening_by":"N7","handled":null,"lines":[{"item":"H coc L","diff":-3,"diff_qty":null}]}]');
select t('107 staff neither see nor write it', p(6,'select brewsip_stock_cup_days(u(901))') like '%Quản lý%' and p(6,$$select brewsip_stock_cup_handle(u(901),'2026-12-23','x')$$) like '%Quản lý%');
select t('107 needs words, and a day that is off', p(4,$$select brewsip_stock_cup_handle(u(901),'2026-12-23','  ')$$) like '%thế nào%' and p(4,$$select brewsip_stock_cup_handle(u(901),'2026-12-20','x')$$) like '%không lệch%');
select t('107 handled: gone for everybody, words in the list', p(4,$$select brewsip_stock_cup_handle(u(901),'2026-12-23','Đếm nhầm')$$)='OK' and p(4,$$select brewsip_stock_cup_handle(u(901),'2026-12-23','Đã nhắc N7')$$)='OK' and cup(4) is null and cup(2) is null
  and v(2,'brewsip_stock_cup_days(u(901))')->0->'handled'->>'note'='Đã nhắc N7' and v(2,'brewsip_stock_cup_days(u(901))')->0->'handled'->>'by' is not null);
select t('99 the closing count is as before', (v(4,$$brewsip_stock_report(u(901),'2026-12-22')$$)->>'count_id')=n(990)::text and v(4,'brewsip_stock_report(u(901))')->>'count_id' is null and dm(4)->'sent'->>'by'='N6');
reset role; update stock_counts set at=now() where id=n(990); set role authenticated;
select t('99 a closing count made up afterwards is no comparison', rl(991)='37/0' and rm()->>'evening_by' is null and cup(4) is null);
-- 117: every cup, full dây too. Evening: M 3 dây + 40, L 2 dây + 15; in between M: 3 cái thrown away, 4 dây came in; L: nothing.
reset role; update stock_counts set at='2026-12-22 22:30+07' where id=n(990);
update stock_mornings set at=now()-interval '1 minute' where store_id=u(901) and work_date='2026-12-23' and voided_at is null;
create function mq(i int,l text) returns text language sql as $$ select p(4,format('select brewsip_stock_morning(n(%s),u(901),%L)',i,(select jsonb_object_agg(n(split_part(x,':',1)::int),jsonb_strip_nulls(jsonb_build_object('qty',nullif(split_part(x,':',2),'')::numeric,'sub',nullif(split_part(x,':',3),'')::numeric))) from regexp_split_to_table(l,'\|') x))) $$;
create function rq(i int) returns text language sql as $$ select concat_ws('/',trim_scale((x->>'morning_qty')::numeric),trim_scale((x->>'evening_qty')::numeric),trim_scale((x->>'gone_qty')::numeric),trim_scale((x->>'came_qty')::numeric),trim_scale((x->>'diff_qty')::numeric),trim_scale((x->>'diff')::numeric)) from jsonb_array_elements(rm()->'lines') x where x->>'item_id'=n(i)::text $$;
grant execute on function mq(int,text),rq(int) to authenticated; set role authenticated;
select t('117 a count of before says nothing about dây', rq(991)='0/0/0');
select t('117 both numbers are needed, whole ones', mq(981,'991:7:') like '%gõ cả số dây và số cái%' and mq(981,'991::5') like '%gõ cả số%' and mq(981,'991:1.5:5') like '%số nguyên%' and mq(981,'991:-1:5') like '%không hợp lệ%');
select t('117 the same: 3 dây + 4 delivered, 40 - 3 loose', mq(981,'991:7:37|992:2:15')='OK' and rq(991)='7/3/0/4/0/0' and rq(992)='2/2/0/0/0/0');
select t('117 the sender sees own dây', dm(4)->'sent'->'mine_qty'=jsonb_build_object(n(991),7,n(992),2) and jsonb_typeof(dm(6)->'sent'->'mine_qty')='null');
select t('117 a dây short, and one opened', mq(982,'991:6:37|992:1:55')='OK' and rq(991)='6/3/0/4/-1/0' and rq(992)='1/2/0/0/-1/40');
reset role; update stock_mornings set at=now()-interval '11 minutes' where id=n(982); delete from private.stock_cup_handlings; delete from private.inbox_seen; set role authenticated;
select t('117 notice: '||coalesce(cup(4),''), cup(4)='H coc M thiếu 1 dây; H coc L thiếu 1 dây, dư 40 cái (tối: N7, sáng: N4)');
select t('117 only dây off: listed and can be handled', v(4,'brewsip_stock_cup_days(u(901))')->0->'lines'->0 @> '{"item":"H coc M","diff":0,"diff_qty":-1,"unit":"dây"}' and p(4,$$select brewsip_stock_cup_handle(u(901),'2026-12-23','x')$$)='OK');
reset role; update stock_items set sub_per_unit=40 where id=n(992); set role authenticated;
select t('117 40 in one dây: an opened dây is no difference', rq(992)='1/2/0/0/0/0');
reset role;
select t('99 tables closed', not has_table_privilege('authenticated','stock_mornings','select') and not has_table_privilege('anon','stock_morning_lines','select'));
select t('99 helpers closed', not exists(select 1 from pg_proc where (proname like 'v1\_stock%' and has_function_privilege('authenticated',oid,'execute')) or (proname='brewsip_stock_morning' and has_function_privilege('anon',oid,'execute'))));
\echo done morning-cups.test
