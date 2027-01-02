-- Danh sách món chung (SQL 129, 130). 1 = Owner, 5 = Quản lý A only, 11 = Quản lý B only (made here), 6 = Nhân viên A, 4 = Quản lý A and B.
set session_replication_role=replica;
insert into user_store_access(user_id,store_id,role) values(u(11),u(902),'manager') on conflict do nothing;
set session_replication_role=origin;
create function sl(i int) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0129-'||lpad(i::text,12,'0'))::uuid $$;
create function sp(who int,q text) returns text language plpgsql as $$ begin perform public.act(who); execute q; return 'OK'; exception when others then return sqlerrm; end $$;
create function sv(who int,q text) returns jsonb language plpgsql as $$ declare j jsonb; begin perform public.act(who); execute 'select '||q into j; return j; end $$;
create function ss(i int,d jsonb,s int,who int) returns text language sql as $$ select sp(who,format('select brewsip_stock_item_save(sl(%s),u(%s),%L)',i,s,d)) $$;
create function si(i int,s int default 901,who int default 1) returns jsonb language sql as $$ select x from jsonb_array_elements(sv(who,format('brewsip_stock_day(u(%s))',s))->'items') x where x->>'id'=sl(i)::text $$;
create function sn(nm text,s int) returns jsonb language sql as $$ select x from jsonb_array_elements(sv(1,format('brewsip_stock_day(u(%s))',s))->'items') x where x->>'name'=nm $$;
create function scat(i int) returns uuid language sql security definer set search_path to '' as $$ select catalog_id from public.stock_items where id = public.sl(i) $$;
grant execute on function scat(int),sl(int),sp(int,text),sv(int,text),ss(int,jsonb,int,int),si(int,int,int),sn(text,int) to authenticated;
set role authenticated;

-- Only the Owner makes items (130).
select t('130 a manager cannot make an item '||e, e like '%Chỉ chủ thêm được món mới%') from ss(1,'{"name":"Dừa 129","unit":"hộp"}',901,5) e;
select t('129 the Owner makes one for A', ss(1,'{"name":"Dừa 129","unit":"hộp","area":"Kệ A","level_qty":1}',901,1)='OK');
select t('130 nor for B, even by the name of the list '||e, e like '%Chỉ chủ thêm được món mới%') from ss(2,'{"name":"Dừa 129","unit":"hộp"}',902,11) e;
select t('129 the same name in B: one item for both', ss(2,'{"name":"Dừa 129","unit":"hộp","area":"Kệ B","level_qty":3}',902,1)='OK'
  and si(2,902)->>'name'='Dừa 129' and (si(1)->>'level_qty')::numeric=1 and (si(2,902)->>'level_qty')::numeric=3 and si(1)->>'area'='Kệ A');
select t('130 a manager cannot change the unit '||e, e like '%chỉ chủ sửa được%') from ss(1,'{"name":"Dừa 129","unit":"Chai","sub_unit":"g","sub_per_unit":500,"level_qty":2}',901,5) e;
select t('130 nor the name '||e, e like '%chỉ chủ sửa được%') from ss(1,'{"name":"Dừa xiêm 129","unit":"hộp"}',901,5) e;
select t('130 a manager changes minimum, place, supplier, on/off and counting of own store', ss(1,'{"name":"Dừa 129","unit":"hộp","area":"Tủ A","level_qty":2,"supplier":"Uy Vũ","is_active":false,"counted":false}',901,5)='OK'
  and si(1)->>'is_active'='false' and si(1)->>'counted'='false' and ss(1,'{"name":"Dừa 129","unit":"hộp","area":"Tủ A","level_qty":2,"supplier":"Uy Vũ","counted":true}',901,5)='OK'
  and (si(1)->>'level_qty')::numeric=2 and si(1)->>'supplier'='Uy Vũ' and si(1)->>'is_active'='true' and (si(2,902)->>'level_qty')::numeric=3 and si(2,902)->>'area'='Kệ B' and si(2,902)->>'supplier'='');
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

-- An item only one store has: still only its settings for the manager (130).
select t('129 an item only A has', ss(3,'{"name":"Chỉ A 129","unit":"gói","area":"Kệ A","level_qty":4}',901,1)='OK');
select t('130 own item: the manager keeps to the settings '||e, e like '%chỉ chủ sửa được%'
  and ss(3,'{"name":"Chỉ A 129","unit":"gói","area":"Kệ A","level_qty":6}',901,5)='OK' and (si(3)->>'level_qty')::numeric=6)
  from ss(3,'{"name":"Chỉ A 129","unit":"hộp","area":"Kệ A","level_qty":4}',901,5) e;
select t('129 a rename to a name the shared list has is refused '||e, e like '%Danh sách chung đã có%')
  from (select ss(4,'{"name":"Chỉ B 129","unit":"gói"}',902,1) x) a, ss(4,'{"name":"chỉ a 129","unit":"gói"}',902,1) e;

-- What Danh sách món shows.
select t('130 the Owner sees the items B does not have, the manager not', (select count(*) from jsonb_array_elements(sv(1,'brewsip_stock_day(u(902))')->'shared') x where x->>'name'='Chỉ A 129')=1
  and not exists (select 1 from jsonb_array_elements(sv(1,'brewsip_stock_day(u(902))')->'shared') x where x->>'name'='Nước dừa 129')
  and sv(11,'brewsip_stock_day(u(902))')->'shared'='null');
select t('130 who may add and change', si(2,902,11)->'shared_with'='["A"]' and si(2,902,11)->>'shared_ok'='false' and si(2,902,1)->>'shared_ok'='true'
  and si(4,902,11)->>'shared_ok'='false' and sv(11,'brewsip_stock_day(u(902))')->>'can_add_items'='false' and sv(1,'brewsip_stock_day(u(902))')->>'can_add_items'='true');
select t('129 staff see no shared list', sv(6,'brewsip_stock_day(u(901))')->'shared'='null' and not (si(1,901,6) ? 'shared_with'));
select t('130 a manager cannot take from the list '||e, e like '%Chỉ chủ đưa món%') from sp(11,format('select brewsip_stock_add_shared(u(902),%L)',array[scat(3)])) e;
select t('129 staff even less '||e, e like '%Chỉ Quản lý%') from sp(6,format('select brewsip_stock_add_shared(u(901),%L)',array[scat(3)])) e;
select t('129 the Owner puts it in B', sp(1,format('select brewsip_stock_add_shared(u(902),%L)',array[scat(3)]))='OK');
select t('129 with the unit of the list and the settings of A', sn('Chỉ A 129',902) @> '{"unit":"gói","area":"Kệ A","level_qty":6.00,"is_active":true}');
select t('129 taking it twice adds nothing', sp(1,format('select brewsip_stock_add_shared(u(902),%L)',array[scat(3)]))='OK'
  and (select count(*) from jsonb_array_elements(sv(1,'brewsip_stock_day(u(902))')->'items') x where x->>'name'='Chỉ A 129')=1);

-- "1 gói = 1000 g" written in a recipe is the same fact at every store, and the Owner's.
select t('129 a bought item in both stores', ss(5,'{"name":"Bột 129","unit":"gói","sub_unit":"g"}',901,1)='OK'
  and sp(1,format('select brewsip_stock_add_shared(u(902),%L)',array[scat(5)]))='OK');
select t('130 a manager''s recipe does not fill the shared 1 gói', ss(7,'{"name":"Kem 130","kind":"made","unit":"g","batch_unit":"âu","tap":"one"}',901,1)='OK'
  and ss(7,jsonb_build_object('name','Kem 130','kind','made','unit','g','batch_unit','âu','tap','one','recipe',jsonb_build_array(jsonb_build_object('item',sl(5),'qty',100,'unit','g','per',500,'made_only',false))),901,5)='OK'
  and si(5)->>'sub_per_unit' is null);
select t('129 the Owner''s recipe does', ss(6,jsonb_build_object('name','Kem 129','kind','made','unit','g','batch_unit','âu','tap','one','recipe',jsonb_build_array(jsonb_build_object('item',sl(5),'qty',100,'unit','g','per',1000,'made_only',false))),901,1)='OK'
  and (si(5)->>'sub_per_unit')::numeric=1000 and (sn('Bột 129',902)->>'sub_per_unit')::numeric=1000);
select t('129 the made item and its recipe go to B with B''s own ingredient', sp(1,format('select brewsip_stock_add_shared(u(902),%L)',array[scat(6)]))='OK'
  and sn('Kem 129',902)->'recipe'->0->>'item' = sn('Bột 129',902)->>'id');

-- The Owner's list of both stores (130).
select t('130 a new item for both stores at once', ss(8,'{"name":"Cả hai 130","unit":"chai","area":"Kệ","level_qty":2,"also":["00000000-0000-0000-0000-000000000902"]}',901,1)='OK'
  and (sn('Cả hai 130',902)->>'level_qty')::numeric=2 and sn('Cả hai 130',902)->>'area'='Kệ');
select t('130 the list of both stores', (select x->'at' ? u(901)::text and x->'at' ? u(902)::text and x->'at'->(u(902)::text)->>'area'='Kệ B'
    from jsonb_array_elements(sv(1,'brewsip_stock_chain()')->'items') x where x->>'name'='Nước dừa 129')
  and (select count(*) from jsonb_array_elements(sv(1,'brewsip_stock_chain()')->'stores') x where x->>'id' in (u(901)::text,u(902)::text))=2);
select t('130 only for the Owner '||e, e like '%Chỉ chủ%') from sp(4,'select brewsip_stock_chain()') e;
select t('130 the Owner takes an item out of B and back', sp(1,format('select brewsip_stock_chain_set(%L,u(902),false)',scat(2)))='OK' and si(2,902)->>'is_active'='false'
  and sp(1,format('select brewsip_stock_chain_set(%L,u(902),true)',scat(2)))='OK' and si(2,902)->>'is_active'='true');
select t('130 and puts one of B in A', sp(1,format('select brewsip_stock_chain_set(%L,u(901),true)',scat(4)))='OK' and sn('Chỉ B 129',901)->>'unit'='gói');
select t('130 not a manager '||e, e like '%Chỉ chủ%') from sp(4,format('select brewsip_stock_chain_set(%L,u(901),false)',scat(4))) e;
select t('129 catalog closed: '||e, e like '%permission denied%') from err('select 1 from stock_catalog') e;
reset role;
select t('129 add from list closed to anon', not has_function_privilege('anon','brewsip_stock_add_shared(uuid,uuid[])','execute')
  and not has_function_privilege('anon','brewsip_stock_chain()','execute') and not has_function_privilege('anon','brewsip_stock_chain_set(uuid,uuid,boolean)','execute'));
select t('129 every item on the list, every copy equal', not exists (select 1 from stock_items where catalog_id is null)
  and not exists (select 1 from stock_items i join stock_catalog c on c.id=i.catalog_id where (i.name,i.kind,i.unit,i.sub_unit,i.sub_per_unit,i.tare,i.decimals,i.batch_unit,i.tap,i.picks,i.shelf_hours)
    is distinct from (c.name,c.kind,c.unit,c.sub_unit,c.sub_per_unit,c.tare,c.decimals,c.batch_unit,c.tap,c.picks,c.shelf_hours)));
\echo done shared-list.test
