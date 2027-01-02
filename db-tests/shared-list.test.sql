-- Danh sách món chung (SQL 129). 1 = Owner, 5 = Quản lý A only, 11 = Quản lý B only (made here), 6 = Nhân viên A.
set session_replication_role=replica;
insert into user_store_access(user_id,store_id,role) values(u(11),u(902),'manager') on conflict do nothing;
set session_replication_role=origin;
create function sl(i int) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0129-'||lpad(i::text,12,'0'))::uuid $$;
create function sp(who int,q text) returns text language plpgsql as $$ begin perform public.act(who); execute q; return 'OK'; exception when others then return sqlerrm; end $$;
create function sv(who int,q text) returns jsonb language plpgsql as $$ declare j jsonb; begin perform public.act(who); execute 'select '||q into j; return j; end $$;
create function ss(i int,d jsonb,s int,who int) returns text language sql as $$ select sp(who,format('select brewsip_stock_item_save(sl(%s),u(%s),%L)',i,s,d)) $$;
create function si(i int,s int default 901,who int default 1) returns jsonb language sql as $$ select x from jsonb_array_elements(sv(who,format('brewsip_stock_day(u(%s))',s))->'items') x where x->>'id'=sl(i)::text $$;
create function scat(i int) returns uuid language sql security definer set search_path to '' as $$ select catalog_id from public.stock_items where id = public.sl(i) $$;
grant execute on function scat(int),sl(int),sp(int,text),sv(int,text),ss(int,jsonb,int,int),si(int,int,int) to authenticated;
set role authenticated;

select t('129 an item of one store', ss(1,'{"name":"Dừa 129","unit":"hộp","area":"Kệ A","level_qty":1}',901,5)='OK');
select t('129 the same name in B with another unit is refused '||e, e like '%dùng chung với A%chỉ chủ%')
  from ss(2,'{"name":"dừa 129","unit":"Chai","sub_unit":"g","sub_per_unit":500}',902,11) e;
select t('129 the same name in B as it is: one item for both', ss(2,'{"name":"Dừa 129","unit":"hộp","area":"Kệ B","level_qty":3}',902,11)='OK'
  and si(2,902)->>'name'='Dừa 129' and (si(1)->>'level_qty')::numeric=1 and (si(2,902)->>'level_qty')::numeric=3 and si(1)->>'area'='Kệ A');
select t('129 a manager cannot change the shared unit '||e, e like '%dùng chung với B%')
  from ss(1,'{"name":"Dừa 129","unit":"Chai","sub_unit":"g","sub_per_unit":500,"level_qty":2}',901,5) e;
select t('129 nor the name '||e, e like '%dùng chung với B%') from ss(1,'{"name":"Dừa xiêm 129","unit":"hộp"}',901,5) e;
select t('129 a manager changes only own store settings', ss(1,'{"name":"Dừa 129","unit":"hộp","area":"Tủ A","level_qty":2,"supplier":"Uy Vũ"}',901,5)='OK'
  and (si(1)->>'level_qty')::numeric=2 and si(1)->>'supplier'='Uy Vũ' and (si(2,902)->>'level_qty')::numeric=3 and si(2,902)->>'area'='Kệ B' and si(2,902)->>'supplier'='');
select t('129 a delivery before the change', sp(5,format('select brewsip_stock_log(%L,u(901),%L)',sl(50),jsonb_build_object('item',sl(1),'action','in','qty',2)))='OK');
select t('129 the Owner changes it once, from B', ss(2,'{"name":"Dừa 129","unit":"Chai","sub_unit":"g","sub_per_unit":500,"decimals":false,"area":"Kệ B","level_qty":3}',902,1)='OK');
select t('129 and A follows', si(1)->>'unit'='Chai' and si(1)->>'sub_unit'='g' and (si(1)->>'sub_per_unit')::numeric=500 and si(1)->>'decimals'='false'
  and (si(1)->>'level_qty')::numeric=2 and si(1)->>'area'='Tủ A');
reset role;
select t('129 the old delivery keeps its unit', (select unit from public.stock_moves where id=sl(50))='hộp');
select t('129 one catalog row, both stores on it', (select count(distinct catalog_id) from stock_items where id in (sl(1),sl(2)))=1
  and (select c.unit from stock_catalog c join stock_items i on i.catalog_id=c.id where i.id=sl(1))='Chai');
set role authenticated;
select t('129 the Owner renames from A, B follows', ss(1,'{"name":"Nước dừa 129","unit":"Chai","sub_unit":"g","sub_per_unit":500,"area":"Tủ A","level_qty":2}',901,1)='OK'
  and si(2,902)->>'name'='Nước dừa 129');

-- An item only one store has is that store's own.
select t('129 own item: the manager changes everything', ss(3,'{"name":"Chỉ A 129","unit":"gói","area":"Kệ A","level_qty":4}',901,5)='OK'
  and ss(3,'{"name":"Chỉ A 129","unit":"hộp","area":"Kệ A","level_qty":4}',901,5)='OK' and si(3)->>'unit'='hộp');
select t('129 a new name that the shared list has is refused as a rename '||e, e like '%Danh sách chung đã có%')
  from (select ss(4,'{"name":"Chỉ B 129","unit":"gói"}',902,11) x) a, ss(4,'{"name":"chỉ a 129","unit":"gói"}',902,11) e;

-- What Danh sách món shows.
select t('129 B sees the shared items it does not have', (select count(*) from jsonb_array_elements(sv(11,'brewsip_stock_day(u(902))')->'shared') x where x->>'name'='Chỉ A 129')=1
  and not exists (select 1 from jsonb_array_elements(sv(11,'brewsip_stock_day(u(902))')->'shared') x where x->>'name'='Nước dừa 129'));
select t('129 shared with, and who may change it', si(2,902,11)->'shared_with'='["A"]' and si(2,902,11)->>'shared_ok'='false' and si(2,902,1)->>'shared_ok'='true'
  and si(4,902,11)->'shared_with'='[]' and si(4,902,11)->>'shared_ok'='true');
select t('129 staff see no shared list', sv(6,'brewsip_stock_day(u(901))')->'shared'='null' and not (si(1,901,6) ? 'shared_with'));
select t('129 staff cannot add from the list '||e, e like '%Chỉ Quản lý%')
  from sp(6,format('select brewsip_stock_add_shared(u(901),%L)',array[(select (x->>'id')::uuid from jsonb_array_elements(sv(11,'brewsip_stock_day(u(902))')->'shared') x where x->>'name'='Chỉ A 129')])) e;
select t('129 a manager of A cannot add to B '||e, e like '%không có quyền%')
  from sp(5,format('select brewsip_stock_add_shared(u(902),%L)',array[(select (x->>'id')::uuid from jsonb_array_elements(sv(11,'brewsip_stock_day(u(902))')->'shared') x where x->>'name'='Chỉ A 129')])) e;
select t('129 B takes the item from the list', sp(11,format('select brewsip_stock_add_shared(u(902),%L)',array[(select (x->>'id')::uuid from jsonb_array_elements(sv(11,'brewsip_stock_day(u(902))')->'shared') x where x->>'name'='Chỉ A 129')]))='OK');
select t('129 with the unit of the list and the settings of A', (select x from jsonb_array_elements(sv(11,'brewsip_stock_day(u(902))')->'items') x where x->>'name'='Chỉ A 129') @> '{"unit":"hộp","area":"Kệ A","level_qty":4.00,"is_active":true}');
select t('129 taking it twice adds nothing', sp(11,format('select brewsip_stock_add_shared(u(902),%L)',array[scat(3)]))='OK'
  and (select count(*) from jsonb_array_elements(sv(11,'brewsip_stock_day(u(902))')->'items') x where x->>'name'='Chỉ A 129')=1);
select t('129 now shared, the manager of A can no longer change its unit '||e, e like '%dùng chung với B%')
  from ss(3,'{"name":"Chỉ A 129","unit":"gói","area":"Kệ A","level_qty":4}',901,5) e;

-- "1 gói = 1000 g" written in a recipe is the same fact at every store.
select t('129 a bought item in both stores', ss(5,'{"name":"Bột 129","unit":"gói","sub_unit":"g"}',901,1)='OK'
  and sp(1,format('select brewsip_stock_add_shared(u(902),%L)',array[scat(5)]))='OK');
select t('129 a recipe fills 1 gói = 1000 g', ss(6,jsonb_build_object('name','Kem 129','kind','made','unit','g','batch_unit','âu','tap','one','recipe',jsonb_build_array(jsonb_build_object('item',sl(5),'qty',100,'unit','g','per',1000,'made_only',false))),901,5)='OK'
  and (si(5)->>'sub_per_unit')::numeric=1000
  and ((select x from jsonb_array_elements(sv(11,'brewsip_stock_day(u(902))')->'items') x where x->>'name'='Bột 129')->>'sub_per_unit')::numeric=1000);
select t('129 the made item and its recipe go to B with B''s own ingredient', sp(11,format('select brewsip_stock_add_shared(u(902),%L)',array[scat(6)]))='OK'
  and (select x->'recipe'->0->>'item' from jsonb_array_elements(sv(11,'brewsip_stock_day(u(902))')->'items') x where x->>'name'='Kem 129')
    = (select x->>'id' from jsonb_array_elements(sv(11,'brewsip_stock_day(u(902))')->'items') x where x->>'name'='Bột 129'));
select t('129 catalog closed: '||e, e like '%permission denied%') from err('select 1 from stock_catalog') e;
reset role;
select t('129 add from list closed to anon', not has_function_privilege('anon','brewsip_stock_add_shared(uuid,uuid[])','execute'));
select t('129 every item on the list, every copy equal', not exists (select 1 from stock_items where catalog_id is null)
  and not exists (select 1 from stock_items i join stock_catalog c on c.id=i.catalog_id where (i.name,i.kind,i.unit,i.sub_unit,i.sub_per_unit,i.tare,i.decimals,i.batch_unit,i.tap,i.picks,i.shelf_hours)
    is distinct from (c.name,c.kind,c.unit,c.sub_unit,c.sub_per_unit,c.tare,c.decimals,c.batch_unit,c.tap,c.picks,c.shelf_hours)));
\echo done shared-list.test
