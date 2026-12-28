-- 96: Doanh thu ca per day and part (Sáng/Chiều/Tối), whatever checklists exist. Store 957: 61 staff, 62 Trưởng ca, 63 Quản lý.
select set_config('request.jwt.claim.sub','',false);
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(61,64) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(61,64) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(957),'SR','SR');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(6100+g),'SR'||g,'N'||g,u(957),u(g),'full_time' from generate_series(61,64) g;
insert into user_store_access(user_id,store_id,role) select u(g),u(957),case g when 62 then 'shift_leader' when 63 then 'manager' when 64 then 'operating_partner' else 'staff' end::app_role from generate_series(61,64) g;
insert into shift_types(store_id,name,start_time,end_time,sort_order) values(u(957),'Ca Sáng','07:00','12:00',1),(u(957),'Ca Chiều','12:00','17:00',2),(u(957),'Ca Tối','17:00','22:00',3);
-- An old opening checklist with no part (like "Ủ cà phê") must not show up as a shift.
insert into checklist_shift_runs(store_id,kind,status,run_date,shift,template_snapshot,template_id,template_version_id,created_by) values(u(957),'opening','completed','2026-12-22','Ủ cà phê','{"items":[]}',gen_random_uuid(),gen_random_uuid(),u(63));
insert into attendance_records(store_id,employee_id,work_date,sched_start,sched_end,check_in_at,check_out_at) values(u(957),u(6161),'2026-12-22','12:00','17:00','2026-12-22 12:00+07','2026-12-22 17:00+07');
set session_replication_role=origin;
select act(61);
select t('staff cannot open Doanh thu ca', err($$select brewsip_shift_revenue_day(u(957),'2026-12-22')$$) like 'Chỉ Trưởng ca%');
select act(62);
select t('Trưởng ca sees the three parts, not the checklist name', (select jsonb_agg(x->>'shift') from jsonb_array_elements(brewsip_shift_revenue_day(u(957),'2026-12-22')->'shifts') x)='["Ca sáng","Ca chiều","Ca tối"]'::jsonb);
select t('with their hours', (select x->>'from'||'-'||(x->>'to') from jsonb_array_elements(brewsip_shift_revenue_day(u(957),'2026-12-22')->'shifts') x where x->>'slot'='afternoon')='12:00-17:00');
select t('who worked the part comes from chấm công', (select x->'crew'->0->>'name' from jsonb_array_elements(brewsip_shift_revenue_day(u(957),'2026-12-22')->'shifts') x where x->>'slot'='afternoon')='N61');
select t('Trưởng ca types revenue', err($$select brewsip_shift_revenue_slot_save(u(957),'2026-12-22','afternoon',4200000)$$)='NO ERROR');
select t('again with a change', err($$select brewsip_shift_revenue_slot_save(u(957),'2026-12-22','afternoon',4300000)$$)='NO ERROR');
select t('every change is kept', (select count(*) from store_shift_revenue_log where store_id=u(957))=2 and (select revenue from store_shift_revenue where store_id=u(957) and slot='afternoon')=4300000);
select t('not a future day', err($$select brewsip_shift_revenue_slot_save(u(957),'2026-12-24','morning',1)$$) like 'Chưa đến%');
select t('not a made-up part', err($$select brewsip_shift_revenue_slot_save(u(957),'2026-12-22','night',1)$$) like 'Ca không%');
select t('the old per-checklist save asks to reload', err($$select brewsip_shift_revenue_save(gen_random_uuid(),1)$$) like '%tải lại%');
-- 96b: a Trưởng ca's figure waits for a Quản lý.
select t('96b: Trưởng ca figure waits', (select x->>'status' from jsonb_array_elements(brewsip_shift_revenue_day(u(957),'2026-12-22')->'shifts') x where x->>'slot'='afternoon')='pending');
select t('96b: a waiting figure does not count yet', brewsip_shift_revenue_day(u(957),'2026-12-22')->>'month_total' is null);
select t('96b: …but is not listed as missing', jsonb_array_length(brewsip_shift_revenue_day(u(957),'2026-12-22')->'month_missing')=22*3-1);
select t('96b: Trưởng ca cannot approve', err($$select brewsip_shift_revenue_approve(u(957),'2026-12-22','afternoon',4300000)$$) like 'Chỉ Quản lý%');
select t('96b: Trưởng ca is not offered approval', (brewsip_shift_revenue_day(u(957),'2026-12-22')->>'can_approve')::boolean=false);
select act(63);
select t('96b: Quản lý sees it waiting', (select (x->>'count')::int from jsonb_array_elements(brewsip_approval_inbox()->'items') x where x->>'kind'='shift_revenue')=1
  and (select x->>'note' from jsonb_array_elements(brewsip_approval_inbox()->'items') x where x->>'kind'='shift_revenue')='Ca chiều 22/12'
  and jsonb_array_length(brewsip_shift_revenue_day(u(957),'2026-12-22')->'pending')=1);
select t('96b: Quản lý approves', err($$select brewsip_shift_revenue_approve(u(957),'2026-12-22','afternoon',4350000)$$)='NO ERROR');
select t('96b: …with the corrected number', (select status||revenue from store_shift_revenue where store_id=u(957) and slot='afternoon')='approved4350000');
select t('96b: approving twice is refused', err($$select brewsip_shift_revenue_approve(u(957),'2026-12-22','afternoon',4350000)$$) like '%không có doanh thu chờ duyệt%');
select t('96b: nothing left waiting', not exists (select 1 from jsonb_array_elements(brewsip_approval_inbox()->'items') x where x->>'kind'='shift_revenue'));
select t('96b: Quản lý types a figure', err($$select brewsip_shift_revenue_slot_save(u(957),'2026-12-22','morning',1000000)$$)='NO ERROR');
select t('96b: …approved at once', (select status from store_shift_revenue where store_id=u(957) and slot='morning')='approved');
select t('96b: log keeps the approval', (select count(*) from store_shift_revenue_log where store_id=u(957) and action='approve')=2);
select act(62);
select t('96b: Trưởng ca cannot change an approved figure', err($$select brewsip_shift_revenue_slot_save(u(957),'2026-12-22','afternoon',1)$$) like '%đã được duyệt%');
select t('month sum = approved parts', (brewsip_shift_revenue_day(u(957),'2026-12-22')->>'month_total')::numeric=5350000);
select t('missing parts listed up to yesterday', jsonb_array_length(brewsip_shift_revenue_day(u(957),'2026-12-22')->'month_missing')=22*3-2);
select t('range: 7 days × 3 parts', jsonb_array_length(brewsip_shift_revenue_range(u(957),'2026-12-16','2026-12-22')->'rows')=21);
select t('range at most 3 months', err($$select brewsip_shift_revenue_range(u(957),'2026-01-01','2026-12-22')$$) like 'Chỉ Trưởng ca%');
select act(61);
select t('staff cannot type', err($$select brewsip_shift_revenue_slot_save(u(957),'2026-12-22','morning',1)$$) like 'Chỉ Trưởng ca%');
select set_config('request.jwt.claim.sub','',false);
-- From 2027 the shift sum is the month's revenue, even when a figure was typed by hand.
set session_replication_role=replica;
insert into store_shift_revenue(store_id,work_date,slot,revenue,status) values(u(957),'2027-01-05','morning',3000000,'approved'),(u(957),'2027-01-05','evening',2500000,'approved'),(u(957),'2026-11-05','morning',4000000,'approved'),(u(957),'2027-01-06','morning',9000000,'pending');
insert into revenue_kpis(store_id,month,target_revenue,actual_revenue,tiers,target_status,set_by) values(u(957),'2027-01',100000000,99000000,'[]','approved',u(1)),(u(957),'2026-11',100000000,185000000,'[]','approved',u(1));
set session_replication_role=origin;
select t('96: January revenue = sum of shifts (5.500.000), typed figure and waiting figure ignored', (private.v1_bonus_compute(u(957),'2027-01')->>'revenue_actual')::numeric=5500000);
-- Other tests move the 2027 start back to December, so the old rule is checked on November.
select t('96: 2026 months keep the figure typed by hand', (private.v1_bonus_compute(u(957),'2026-11')->>'revenue_actual')::numeric=185000000);
-- Mục tiêu doanh thu: Owner, Partner, Operating Partner only.
select act(63);
select t('Quản lý cannot set the target', err($$select brewsip_kpi_set_target(u(957),'2027-02',100000000,'[]',true)$$) like 'Chỉ Owner, Partner hoặc Operating Partner%');
select t('…and is not offered the button', (select (x->>'can_set')::boolean from jsonb_array_elements(brewsip_kpi_month('2027-02',u(957))) x)=false);
select act(64);
select t('Operating Partner may', err($$select brewsip_kpi_set_target(u(957),'2027-02',100000000,'[]',true)$$) not like 'Chỉ Owner%');
select t('…and sees the button', (select (x->>'can_set')::boolean from jsonb_array_elements(brewsip_kpi_month('2027-02',u(957))) x));
select set_config('request.jwt.claim.sub','',false);
select 'done shift-revenue-parts';
