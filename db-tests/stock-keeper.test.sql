-- Kho hàng at another store and nothing else there (SQL 100). u(5) = manager without a role at store B (902).
reset role;
create function kd(who int) returns text language sql as $$ select p(who,'select brewsip_stock_day(u(902))') $$;
grant execute on function kd(int) to authenticated;
set role authenticated;
select t('100 nothing before', kd(5) like '%không có quyền%');
select t('100 only Owner grants', p(5,'select brewsip_admin_set_stock_keeper(u(5),u(902),true)') <> 'OK' and p(4,'select brewsip_admin_set_stock_keeper(u(5),u(902),true)') <> 'OK');
select t('100 Owner grants', p(1,'select brewsip_admin_set_stock_keeper(u(5),u(902),true)') = 'OK' and p(1,'select brewsip_admin_set_stock_keeper(u(5),u(902),true)') = 'OK');
select t('100 not for staff, not where there is a role already', p(1,'select brewsip_admin_set_stock_keeper(u(6),u(902),true)') like '%Quản lý trở lên%' and p(1,'select brewsip_admin_set_stock_keeper(u(4),u(902),true)') like '%đã có vai trò%');
select t('100 sees the stock as Quản lý does, no Vào ca', (d->>'can_manage')::boolean and (d->>'can_take_bills')::boolean and not (d->>'must_punch')::boolean and not (d->>'can_edit_items')::boolean
  and p(5,'select brewsip_stock_report(u(902))')='OK') from (select v(5,'brewsip_stock_day(u(902))') d) x;
select t('100 own Quản lý edits the list as before', (v(4,'brewsip_stock_day(u(902))')->>'can_edit_items')::boolean and stk(1001,'{"name":"K sua","unit":"hộp","count_every":"day"}',902)='OK');
select t('100 the list is not theirs', stk(1004,'{"name":"K x","unit":"hộp"}',902,5) like '%sửa được danh sách món%' and p(5,'select brewsip_stock_sort(u(902),array[n(1001)])') like '%sửa được danh sách món%');
select t('100 enters goods', p(5,$$select brewsip_stock_log(n(1002),u(902),jsonb_build_object('item',n(1001),'action','in','qty',5))$$)='OK');
select t('100 counts', p(5,$$select brewsip_stock_count(n(1003),u(902),jsonb_build_object(n(1001),jsonb_build_object('qty',4)),true)$$)='OK');
reset role;
select t('100 corrects with a reason', p(5,$$select brewsip_stock_count_fix(n(1003),n(1001),3,null,'typo')$$)='OK');
select t('100 corrected', qty=3) from stock_count_lines where count_id=n(1003);
set role authenticated;
select t('100 store list', jsonb_array_length(v(5,'(select coalesce(jsonb_agg(x),''[]'') from brewsip_my_stock_stores() x)'))=1 and jsonb_array_length(v(4,'(select coalesce(jsonb_agg(x),''[]'') from brewsip_my_stock_stores() x)'))=0);
select t('100 the store itself stays hidden', v(5,'(select to_jsonb(count(*)) from stores where id=u(902))')='0' and v(5,'(select to_jsonb(count(*)) from employees where store_id=u(902))')='0');
reset role;
select act(5);
select t('100 bill photos', private.v1_asset_access('brewsip-checklists',u(902)||'/bills/'||n(1005)||'/'||n(1006)||'.jpg',true) and not private.v1_asset_access('brewsip-checklists',u(902)||'/initiative/'||n(1005)||'/'||n(1006)||'.jpg',true));
select t('100 nothing else at that store', not private.v1_sched_admin(u(902)) and not private.has_store_access(u(902)));
select t('100 and not for others', kd(6) like '%không có quyền%');
set role authenticated;
reset role; select act(1); update user_store_access set role='staff' where user_id=u(5); set role authenticated;
select t('100 no longer Quản lý, no longer the stock', kd(5) like '%không có quyền%');
reset role; select act(1); update user_store_access set role='manager' where user_id=u(5); set role authenticated;
select t('100 back again', kd(5)='OK');
select t('100 taken back', p(1,'select brewsip_admin_set_stock_keeper(u(5),u(902),false)')='OK' and kd(5) like '%không có quyền%');
reset role;
select t('100 closed', not has_table_privilege('authenticated','stock_keepers','select') and not has_function_privilege('anon','brewsip_admin_set_stock_keeper(uuid,uuid,boolean)','execute'));
\echo done stock-keeper.test
