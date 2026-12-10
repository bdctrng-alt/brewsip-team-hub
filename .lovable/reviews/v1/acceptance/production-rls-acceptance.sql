-- Production copy of the V1 RLS/RPC acceptance matrix (01-07); IDs mapped to Production stores/Owner,
-- other people are fake users created inside the transaction. Runs fully inside one transaction
-- and ends with ROLLBACK: no fixture or test row survives.
BEGIN;
DO $$ BEGIN IF (SELECT count(*) FROM public.stores WHERE id='4c8313f6-a516-43ea-8a40-00cfbe08b92f')<>1 THEN RAISE EXCEPTION 'Not Brewsip Production'; END IF; END $$;
CREATE TEMP TABLE _r(n serial, name text, who text, expect text, got text, pass boolean);
GRANT ALL ON _r TO authenticated, anon; GRANT ALL ON SEQUENCE _r_n_seq TO authenticated, anon;

-- t(name, user, sql, expect): runs sql as `authenticated` with that JWT sub ('anon' user → anon role).
-- expect: 'error' (must raise) or the exact text of the single value returned.
CREATE FUNCTION pg_temp.t(_name text, _who text, _sql text, _expect text) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE v text; uid text; err text;
BEGIN
  uid := CASE _who WHEN 'O' THEN '7e5c5bba-1b38-4870-90c7-1668c4462229' WHEN 'P' THEN '11111111-0000-4000-8000-000000000004'
    WHEN 'M' THEN '11111111-0000-4000-8000-000000000005' WHEN 'S' THEN '11111111-0000-4000-8000-000000000006'
    WHEN 'N' THEN '11111111-0000-4000-8000-000000000007' WHEN 'SL' THEN '11111111-0000-4000-8000-000000000001'
    WHEN 'MU' THEN '11111111-0000-4000-8000-000000000002' WHEN 'IN' THEN '11111111-0000-4000-8000-000000000003' ELSE NULL END;
  BEGIN
    IF _who='anon' THEN
      PERFORM set_config('request.jwt.claims','{"role":"anon"}',true); EXECUTE 'SET LOCAL ROLE anon';
    ELSE
      PERFORM set_config('request.jwt.claims',json_build_object('sub',uid,'role','authenticated')::text,true); EXECUTE 'SET LOCAL ROLE authenticated';
    END IF;
    EXECUTE _sql INTO v;
    EXECUTE 'RESET ROLE';
  EXCEPTION WHEN others THEN
    EXECUTE 'RESET ROLE'; err := SQLERRM; v := 'error';
  END;
  PERFORM set_config('request.jwt.claims','',true);
  INSERT INTO _r(name,who,expect,got,pass) VALUES(_name,_who,_expect,coalesce(v,'null')||coalesce(' ['||left(err,90)||']',''),coalesce(v,'null')=_expect);
END $f$;

-- ===== Fixture (as DB admin) =====
INSERT INTO auth.users(id,instance_id,aud,role,email) VALUES
 ('11111111-0000-4000-8000-000000000004','00000000-0000-0000-0000-000000000000','authenticated','authenticated','partner.test@example.invalid'),
 ('11111111-0000-4000-8000-000000000005','00000000-0000-0000-0000-000000000000','authenticated','authenticated','manager.test@example.invalid'),
 ('11111111-0000-4000-8000-000000000006','00000000-0000-0000-0000-000000000000','authenticated','authenticated','staff.test@example.invalid'),
 ('11111111-0000-4000-8000-000000000007','00000000-0000-0000-0000-000000000000','authenticated','authenticated','norole.test@example.invalid'),
 ('11111111-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','sl.test@example.invalid'),
 ('11111111-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','multi.test@example.invalid'),
 ('11111111-0000-4000-8000-000000000003','00000000-0000-0000-0000-000000000000','authenticated','authenticated','inactive.test@example.invalid');
INSERT INTO public.profiles(id) VALUES ('11111111-0000-4000-8000-000000000004'),('11111111-0000-4000-8000-000000000005'),('11111111-0000-4000-8000-000000000006'),('11111111-0000-4000-8000-000000000007'),('11111111-0000-4000-8000-000000000001'),('11111111-0000-4000-8000-000000000002'),('11111111-0000-4000-8000-000000000003') ON CONFLICT DO NOTHING;
INSERT INTO public.user_store_access(user_id,store_id,role,can_view_compensation) VALUES
 ('11111111-0000-4000-8000-000000000004','260f9c05-92a7-41d7-9556-b0411827adb1','partner',false),
 ('11111111-0000-4000-8000-000000000005','4c8313f6-a516-43ea-8a40-00cfbe08b92f','manager',false),
 ('11111111-0000-4000-8000-000000000006','260f9c05-92a7-41d7-9556-b0411827adb1','staff',false),
 ('11111111-0000-4000-8000-000000000001','4c8313f6-a516-43ea-8a40-00cfbe08b92f','shift_leader',false),
 ('11111111-0000-4000-8000-000000000002','260f9c05-92a7-41d7-9556-b0411827adb1','manager',true),
 ('11111111-0000-4000-8000-000000000002','4c8313f6-a516-43ea-8a40-00cfbe08b92f','staff',false),
 ('11111111-0000-4000-8000-000000000003','4c8313f6-a516-43ea-8a40-00cfbe08b92f','staff',false);
UPDATE public.profiles SET is_active=false WHERE id='11111111-0000-4000-8000-000000000003';
INSERT INTO public.stores(id,store_code,store_name,is_active) VALUES ('22222222-0000-4000-8000-00000000000f','XX001','Test inactive',false);
INSERT INTO public.employees(id,employee_code,full_name,store_id,user_id) VALUES
 ('33333333-0000-4000-8000-000000000001','T-S','Staff CL','260f9c05-92a7-41d7-9556-b0411827adb1','11111111-0000-4000-8000-000000000006'),
 ('33333333-0000-4000-8000-000000000002','T-SL','Leader TP','4c8313f6-a516-43ea-8a40-00cfbe08b92f','11111111-0000-4000-8000-000000000001'),
 ('33333333-0000-4000-8000-000000000003','T-M','Manager TP','4c8313f6-a516-43ea-8a40-00cfbe08b92f','11111111-0000-4000-8000-000000000005'),
 ('33333333-0000-4000-8000-000000000004','T-MU','Multi TP','4c8313f6-a516-43ea-8a40-00cfbe08b92f','11111111-0000-4000-8000-000000000002'),
 ('33333333-0000-4000-8000-000000000005','T-X','No account TP','4c8313f6-a516-43ea-8a40-00cfbe08b92f',NULL),
 ('33333333-0000-4000-8000-000000000006','T-Y','No account CL','260f9c05-92a7-41d7-9556-b0411827adb1',NULL);
INSERT INTO public.employee_compensation(employee_id,base_salary,hourly_rate) VALUES
 ('33333333-0000-4000-8000-000000000001',0,25000),('33333333-0000-4000-8000-000000000005',0,24000);

-- ===== Stores / accounts =====
SELECT pg_temp.t('stores visible','O','select count(*) from stores','3');
SELECT pg_temp.t('stores visible','S','select count(*) from stores','1');
SELECT pg_temp.t('stores visible','MU','select count(*) from stores','2');
SELECT pg_temp.t('stores visible (no role)','N','select count(*) from stores','0');
SELECT pg_temp.t('stores visible (locked account)','IN','select count(*) from stores','0');
SELECT pg_temp.t('stores visible','anon','select count(*) from stores','error');
SELECT pg_temp.t('self-promote to owner','S',$$insert into user_roles(user_id,role) values(auth.uid(),'owner') returning 1$$,'error');
SELECT pg_temp.t('grant self store role','M',$$insert into user_store_access(user_id,store_id,role) values(auth.uid(),'260f9c05-92a7-41d7-9556-b0411827adb1','manager') returning 1$$,'error');
SELECT pg_temp.t('unlock own account','IN',$$with x as (update profiles set is_active=true where id=auth.uid() returning 1) select count(*) from x$$,'0');
SELECT pg_temp.t('delete store','O',$$delete from stores where store_code='XX001' returning 1$$,'error');
SELECT pg_temp.t('remove last owner','O',$$delete from user_roles where role='owner' returning 1$$,'error');
SELECT pg_temp.t('admin rpc','O','select count(*) from brewsip_admin_stores()','3');
SELECT pg_temp.t('admin rpc','M','select count(*) from brewsip_admin_stores()','error');
SELECT pg_temp.t('admin rpc','P','select count(*) from brewsip_admin_accounts($q$$q$)','error');
SELECT pg_temp.t('owner revoke self','O',$$select brewsip_admin_set_owner(auth.uid(),false,'x')::text$$,'error');
-- ===== Employees / compensation =====
SELECT pg_temp.t('employees visible','O','select count(*) from employees','6');
SELECT pg_temp.t('employees visible (manager TP)','M','select count(*) from employees','4');
SELECT pg_temp.t('employees visible (partner CL)','P','select count(*) from employees','2');
SELECT pg_temp.t('employees visible (shift leader: own)','SL','select count(*) from employees','1');
SELECT pg_temp.t('employees visible (staff: own)','S','select count(*) from employees','1');
SELECT pg_temp.t('employees visible (manager CL + staff TP)','MU','select count(*) from employees','3');
SELECT pg_temp.t('create employee other store','M',$$insert into employees(employee_code,full_name,store_id) values('T-Z','Z','260f9c05-92a7-41d7-9556-b0411827adb1') returning 1$$,'error');
SELECT pg_temp.t('create employee own store','M',$$insert into employees(employee_code,full_name,store_id) values('T-Z','Z','4c8313f6-a516-43ea-8a40-00cfbe08b92f') returning 1$$,'1');
SELECT pg_temp.t('create employee (partner)','P',$$insert into employees(employee_code,full_name,store_id) values('T-Z2','Z','260f9c05-92a7-41d7-9556-b0411827adb1') returning 1$$,'error');
SELECT pg_temp.t('create employee (inactive store)','O',$$insert into employees(employee_code,full_name,store_id) values('T-Z3','Z','22222222-0000-4000-8000-00000000000f') returning 1$$,'error');
SELECT pg_temp.t('edit own employee row','S',$$with x as (update employees set full_name='hack' where user_id=auth.uid() returning 1) select count(*) from x$$,'0');
SELECT pg_temp.t('salary visible','O','select count(*) from employee_compensation','2');
SELECT pg_temp.t('salary visible (manager no flag)','M','select count(*) from employee_compensation','0');
SELECT pg_temp.t('salary visible (manager CL with flag)','MU','select count(*) from employee_compensation','1');
SELECT pg_temp.t('salary visible (staff own)','S','select count(*) from employee_compensation','0');
SELECT pg_temp.t('salary visible (partner)','P','select count(*) from employee_compensation','0');
SELECT pg_temp.t('write salary (manager)','MU',$$with x as (update employee_compensation set hourly_rate=99999 returning 1) select count(*) from x$$,'0');
SELECT pg_temp.t('write salary (owner)','O',$$with x as (update employee_compensation set hourly_rate=26000 where employee_id='33333333-0000-4000-8000-000000000001' returning 1) select count(*) from x$$,'1');
-- ===== Training =====
SELECT pg_temp.t('create category own store','M',$$insert into training_categories(id,store_id,name) values('44444444-0000-4000-8000-000000000001','4c8313f6-a516-43ea-8a40-00cfbe08b92f','Pha chế') returning 1$$,'1');
SELECT pg_temp.t('create category other store','M',$$insert into training_categories(store_id,name) values('260f9c05-92a7-41d7-9556-b0411827adb1','X') returning 1$$,'error');
SELECT pg_temp.t('create category (staff)','MU',$$insert into training_categories(store_id,name) values('4c8313f6-a516-43ea-8a40-00cfbe08b92f','X') returning 1$$,'error');
SELECT pg_temp.t('create material for staff','M',$$insert into training_materials(id,store_id,category_id,title,status,target_roles) values('44444444-0000-4000-8000-000000000002','4c8313f6-a516-43ea-8a40-00cfbe08b92f','44444444-0000-4000-8000-000000000001','Quy trình mở ca','published','{staff}') returning 1$$,'1');
SELECT pg_temp.t('material visible (staff TP)','MU','select count(*) from training_materials','1');
SELECT pg_temp.t('material visible (shift leader, not targeted)','SL','select count(*) from training_materials','0');
SELECT pg_temp.t('material visible (staff other store)','S','select count(*) from training_materials','0');
SELECT pg_temp.t('acknowledge material','MU',$$insert into training_completions(store_id,material_id,user_id,material_revision,material_snapshot,material_version_id) select '4c8313f6-a516-43ea-8a40-00cfbe08b92f','44444444-0000-4000-8000-000000000002',auth.uid(),1,'{}',gen_random_uuid() returning 1$$,'1');
SELECT pg_temp.t('acknowledge for someone else','MU',$$insert into training_completions(store_id,material_id,user_id,material_revision,material_snapshot,material_version_id) select '4c8313f6-a516-43ea-8a40-00cfbe08b92f','44444444-0000-4000-8000-000000000002','11111111-0000-4000-8000-000000000001',1,'{}',gen_random_uuid() returning 1$$,'error');
SELECT pg_temp.t('edit completion history','O',$$with x as (update training_completions set completed_at=now() returning 1) select count(*) from x$$,'error');
-- ===== Checklists =====
SELECT pg_temp.t('create template','M',$$insert into checklist_templates(id,store_id,name,kind,items) values('55555555-0000-4000-8000-000000000001','4c8313f6-a516-43ea-8a40-00cfbe08b92f','Mở ca','opening','[{"id":"55555555-0000-4000-8000-0000000000a1","label":"Bật máy","required":true,"evidence_required":false}]') returning 1$$,'1');
SELECT pg_temp.t('create template (shift leader)','SL',$$insert into checklist_templates(store_id,name,kind,items) values('4c8313f6-a516-43ea-8a40-00cfbe08b92f','X','opening','[{"id":"55555555-0000-4000-8000-0000000000a2","label":"x","required":true,"evidence_required":false}]') returning 1$$,'error');
SELECT pg_temp.t('open shift run (other store staff)','S',$$insert into checklist_shift_runs(store_id,template_id,run_date,shift,kind,template_snapshot,created_by,template_version_id) select '4c8313f6-a516-43ea-8a40-00cfbe08b92f','55555555-0000-4000-8000-000000000001',current_date,'Sáng','opening','{}',auth.uid(),gen_random_uuid() returning 1$$,'error');
SELECT pg_temp.t('open shift run (partner)','P',$$insert into checklist_shift_runs(store_id,template_id,run_date,shift,kind,template_snapshot,created_by,template_version_id) select '4c8313f6-a516-43ea-8a40-00cfbe08b92f','55555555-0000-4000-8000-000000000001',current_date,'Sáng','opening','{}',auth.uid(),gen_random_uuid() returning 1$$,'error');
SELECT pg_temp.t('open shift run','SL',$$insert into checklist_shift_runs(id,store_id,template_id,run_date,shift,kind,template_snapshot,created_by,template_version_id) select '55555555-0000-4000-8000-000000000002','4c8313f6-a516-43ea-8a40-00cfbe08b92f','55555555-0000-4000-8000-000000000001',current_date,'Sáng','opening','{}',auth.uid(),gen_random_uuid() returning 1$$,'1');
SELECT pg_temp.t('finish run with item missing','SL',$$with x as (update checklist_shift_runs set status='completed' where id='55555555-0000-4000-8000-000000000002' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('tick item (staff TP)','MU',$$insert into checklist_item_responses(store_id,run_id,item_id,completed,performed_by) values('4c8313f6-a516-43ea-8a40-00cfbe08b92f','55555555-0000-4000-8000-000000000002','55555555-0000-4000-8000-0000000000a1',true,'11111111-0000-4000-8000-000000000005') returning (performed_by=auth.uid())::text$$,'true');
SELECT pg_temp.t('finish run','MU',$$with x as (update checklist_shift_runs set status='completed' where id='55555555-0000-4000-8000-000000000002' returning 1) select count(*) from x$$,'1');
SELECT pg_temp.t('edit finished run','M',$$with x as (update checklist_item_responses set note='x' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('edit used template items','M',$$with x as (update checklist_templates set items='[{"id":"55555555-0000-4000-8000-0000000000a9","label":"new","required":false,"evidence_required":false}]' returning 1) select count(*) from x$$,'error');
-- ===== Violations / KPI =====
SELECT pg_temp.t('create chain rule','O',$$insert into violation_rules(id,violation_code,violation_name,severity,point_deduction) values('66666666-0000-4000-8000-000000000001','V-LATE','Đi muộn','V1',2) returning 1$$,'1');
SELECT pg_temp.t('create rule other store','M',$$insert into violation_rules(violation_code,violation_name,severity,point_deduction,store_id) values('V-X','x','V1',1,'260f9c05-92a7-41d7-9556-b0411827adb1') returning 1$$,'error');
SELECT pg_temp.t('create chain rule (manager)','M',$$insert into violation_rules(violation_code,violation_name,severity,point_deduction) values('V-X2','x','V1',1) returning 1$$,'error');
SELECT pg_temp.t('report violation (staff)','MU',$$insert into violation_records(employee_id,store_id,violation_rule_id) values('33333333-0000-4000-8000-000000000005','4c8313f6-a516-43ea-8a40-00cfbe08b92f','66666666-0000-4000-8000-000000000001') returning 1$$,'error');
SELECT pg_temp.t('report violation','SL',$$insert into violation_records(id,employee_id,store_id,violation_rule_id,rule_snapshot) values('66666666-0000-4000-8000-000000000002','33333333-0000-4000-8000-000000000004','4c8313f6-a516-43ea-8a40-00cfbe08b92f','66666666-0000-4000-8000-000000000001','{}') returning (rule_snapshot->>'point_deduction')$$,'2');
SELECT pg_temp.t('violation visible (affected staff)','MU','select count(*) from violation_records','1');
SELECT pg_temp.t('violation visible (staff other store)','S','select count(*) from violation_records','0');
SELECT pg_temp.t('approve (shift leader)','SL',$$with x as (update violation_records set status='approved',decision_reason='ok' returning 1) select count(*) from x$$,'0');
SELECT pg_temp.t('approve without reason','M',$$with x as (update violation_records set status='approved' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('approve','M',$$with x as (update violation_records set status='approved',decision_reason='Có camera' returning 1) select count(*) from x$$,'1');
SELECT pg_temp.t('change approved violation','O',$$with x as (update violation_records set status='rejected',decision_reason='x' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('delete violation','O',$$delete from violation_records returning 1$$,'error');
SELECT pg_temp.t('KPI points (manager TP)','M',$$select brewsip_performance('4c8313f6-a516-43ea-8a40-00cfbe08b92f',null,current_date-30,current_date)->'stores'->0->>'points'$$,'2');
SELECT pg_temp.t('KPI other employee (staff)','S',$$select brewsip_performance(null,'33333333-0000-4000-8000-000000000004',current_date-30,current_date)::text$$,'error');
SELECT pg_temp.t('monthly review (shift leader)','SL',$$select brewsip_save_review('33333333-0000-4000-8000-000000000004','2026-12','Tốt',null,null)::text$$,'error');
SELECT pg_temp.t('monthly review','M',$$select (brewsip_save_review('33333333-0000-4000-8000-000000000004','2026-12','Tốt',null,null) is not null)::text$$,'true');
-- ===== Storage =====
SELECT pg_temp.t('upload training file','M',$$insert into storage.objects(bucket_id,name,owner_id) values('brewsip-training','4c8313f6-a516-43ea-8a40-00cfbe08b92f/materials/44444444-0000-4000-8000-000000000002/77777777-0000-4000-8000-000000000001.pdf',auth.uid()::text) returning 1$$,'1');
SELECT pg_temp.t('upload training file (staff)','MU',$$insert into storage.objects(bucket_id,name,owner_id) values('brewsip-training','4c8313f6-a516-43ea-8a40-00cfbe08b92f/materials/44444444-0000-4000-8000-000000000002/77777777-0000-4000-8000-000000000002.pdf',auth.uid()::text) returning 1$$,'error');
SELECT pg_temp.t('upload to bad path','M',$$insert into storage.objects(bucket_id,name,owner_id) values('brewsip-training','public/x.pdf',auth.uid()::text) returning 1$$,'error');
SELECT pg_temp.t('read unattached draft file (staff)','MU',$$select count(*) from storage.objects where bucket_id='brewsip-training'$$,'0');
SELECT pg_temp.t('read training file (other store)','S',$$select count(*) from storage.objects$$,'0');
SELECT pg_temp.t('delete file','O',$$with x as (delete from storage.objects returning 1) select count(*) from x$$,'error');

-- ===== Xét tăng lương (07) =====
SELECT pg_temp.t('raise candidates (manager TP, not self)','M','select count(*) from brewsip_raise_candidates()','4');
SELECT pg_temp.t('raise candidates pay hidden (no flag)','M','select bool_or(pay_visible)::text from brewsip_raise_candidates()','false');
SELECT pg_temp.t('raise candidates pay shown (flag)','MU','select bool_and(pay_visible)::text from brewsip_raise_candidates()','true');
SELECT pg_temp.t('raise candidates (staff)','S','select count(*) from brewsip_raise_candidates()','0');
SELECT pg_temp.t('raise candidates (shift leader)','SL','select count(*) from brewsip_raise_candidates()','0');
SELECT pg_temp.t('raise candidates (partner)','P','select count(*) from brewsip_raise_candidates()','0');
SELECT pg_temp.t('raise facts exclude violations','O',$$select (facts ? 'points' or facts ? 'approved' or facts ? 'pending')::text from brewsip_raise_candidates() where employee_id='33333333-0000-4000-8000-000000000004'$$,'false');
SELECT pg_temp.t('propose raise','M',$$select (brewsip_propose_raise('33333333-0000-4000-8000-000000000005',null,26000,'Làm tốt 6 tháng') is not null)::text$$,'true');
SELECT pg_temp.t('propose twice','M',$$select brewsip_propose_raise('33333333-0000-4000-8000-000000000005',null,27000,'x')::text$$,'error');
SELECT pg_temp.t('propose for self','M',$$select brewsip_propose_raise('33333333-0000-4000-8000-000000000003',null,99000,'x')::text$$,'error');
SELECT pg_temp.t('propose other store','M',$$select brewsip_propose_raise('33333333-0000-4000-8000-000000000006',null,30000,'x')::text$$,'error');
SELECT pg_temp.t('propose (staff)','S',$$select brewsip_propose_raise('33333333-0000-4000-8000-000000000006',null,30000,'x')::text$$,'error');
SELECT pg_temp.t('propose (shift leader)','SL',$$select brewsip_propose_raise('33333333-0000-4000-8000-000000000005',null,30000,'x')::text$$,'error');
SELECT pg_temp.t('propose (partner)','P',$$select brewsip_propose_raise('33333333-0000-4000-8000-000000000006',null,30000,'x')::text$$,'error');
SELECT pg_temp.t('read proposals table directly','M','select count(*) from raise_proposals','error');
SELECT pg_temp.t('proposals visible (manager TP)','M','select count(*) from brewsip_raise_proposals()','1');
SELECT pg_temp.t('proposals visible (manager CL)','MU','select count(*) from brewsip_raise_proposals()','0');
SELECT pg_temp.t('proposals visible (staff)','S','select count(*) from brewsip_raise_proposals()','0');
SELECT pg_temp.t('current pay masked (no flag)','M','select coalesce(current_hourly_rate::text,$n$hidden$n$) from brewsip_raise_proposals()','hidden');
SELECT pg_temp.t('current pay (owner)','O','select current_hourly_rate::text from brewsip_raise_proposals()','24000');
SELECT pg_temp.t('approve (manager)','M',$$select 1 from brewsip_decide_raise((select id from brewsip_raise_proposals(null,'pending')),true,null,null)$$,'error');
SELECT pg_temp.t('reject without reason','O',$$select 1 from brewsip_decide_raise((select id from brewsip_raise_proposals(null,'pending')),false,'',null)$$,'error');
SELECT pg_temp.t('approve (owner)','O',$$select 1 from brewsip_decide_raise((select id from brewsip_raise_proposals(null,'pending')),true,'Đồng ý',null)$$,'1');
SELECT pg_temp.t('salary updated after approval','O',$$select hourly_rate::text from employee_compensation where employee_id='33333333-0000-4000-8000-000000000005'$$,'26000');
SELECT pg_temp.t('decide again','O',$$select 1 from brewsip_decide_raise((select id from brewsip_raise_proposals(null,'approved')),false,'x',null)$$,'error');
SELECT pg_temp.t('last raise date in facts','O',$$select (facts->>'last_raise_date' is not null)::text from brewsip_raise_candidates() where employee_id='33333333-0000-4000-8000-000000000005'$$,'true');
SELECT pg_temp.t('propose then cancel','M',$$select 1 from brewsip_cancel_raise(brewsip_propose_raise('33333333-0000-4000-8000-000000000002',null,25000,'Thử'))$$,'1');
SELECT pg_temp.t('cancel someone else proposal','MU',$$select 1 from brewsip_cancel_raise((select id from brewsip_raise_proposals(null,'cancelled')))$$,'error');

SELECT 0 AS n, format('PASSED %s / %s', count(*) FILTER (WHERE pass), count(*)) AS name, '' AS who, '' AS expect, '' AS got, bool_and(pass) AS pass FROM _r
UNION ALL SELECT n, name, who, expect, got, pass FROM _r WHERE NOT pass ORDER BY 1;
ROLLBACK;
