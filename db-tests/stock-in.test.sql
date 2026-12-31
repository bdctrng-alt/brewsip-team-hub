-- Goods of a week or a month (SQL 111), at store B (902): 4 = Quản lý A and B, 5 = Quản lý A only, 6 = Nhân viên A.
reset role;
insert into stock_items(id,store_id,name,unit,created_by) values(n(1101),u(902),'IN sữa','hộp',u(4)),(n(1102),u(902),'IN đường','kg',u(4));
insert into stock_moves(id,store_id,item_id,action,work_date,at,actor_id,qty,unit,voided_at) values
 (n(1111),u(902),n(1101),'in','2026-12-02','2026-12-02 09:00+07',u(4),10,'hộp',null),(n(1112),u(902),n(1101),'in','2026-12-05','2026-12-05 09:00+07',u(4),2.5,'hộp',null),
 (n(1113),u(902),n(1101),'in','2026-12-05','2026-12-05 09:05+07',u(4),99,'hộp',now()),(n(1114),u(902),n(1101),'waste','2026-12-05','2026-12-05 09:10+07',u(4),1,'hộp',null),
 (n(1115),u(902),n(1102),'in','2026-12-05','2026-12-05 09:15+07',u(4),0,'kg',null),(n(1116),u(902),n(1101),'in','2026-11-30','2026-11-30 09:00+07',u(4),7,'hộp',null);
insert into stock_bills(id,store_id,work_date,at,actor_id,paths) values(n(1121),u(902),'2026-12-06','2026-12-06 09:00+07',u(4),array['x']);
grant execute on function n(int),p(int,text),v(int,text) to authenticated;
set role authenticated;
select t('111 adds up the days asked for, without voided, waste, nothing-came', jsonb_array_length(j->'items')=1 and (j#>>'{items,0,qty}')::numeric=12.5 and j#>>'{items,0,moves,0,date}'='2026-12-05' and jsonb_array_length(j#>'{items,0,moves}')=2) from v(4,$$brewsip_stock_in(u(902),'2026-12-01','2026-12-07')$$) j;
select t('111 a bill nobody typed is told', (j->>'waiting')::int=1) from v(4,$$brewsip_stock_in(u(902),'2026-12-01','2026-12-07')$$) j;
select t('111 empty days', j='{"items":[],"waiting":0}') from v(4,$$brewsip_stock_in(u(902),'2026-10-01','2026-10-07')$$) j;
select t('111 not for the Quản lý of another store', e like '%không có quyền%') from p(5,$$select brewsip_stock_in(u(902),'2026-12-01','2026-12-07')$$) e;
select t('111 not for Nhân viên', e like '%Chỉ Quản lý%') from p(6,$$select brewsip_stock_in(u(901),'2026-12-01','2026-12-07')$$) e;
select t('111 wrong days refused', e like '%không hợp lệ%') from p(4,$$select brewsip_stock_in(u(902),'2026-12-07','2026-12-01')$$) e;
reset role;
select t('111 closed to anon', not has_function_privilege('anon','brewsip_stock_in(uuid,date,date)','execute'));
\echo done stock-in.test
