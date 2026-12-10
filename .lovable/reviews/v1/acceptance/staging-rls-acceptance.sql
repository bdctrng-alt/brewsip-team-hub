-- Staging-only RLS/RPC acceptance matrix for V1 (01-12). Runs fully inside one transaction
-- and ends with ROLLBACK: no fixture or test row survives. Never run on Production.
BEGIN;
DO $$ BEGIN IF (SELECT count(*) FROM public.stores WHERE id='54e7b1bc-f6f9-496b-9cab-fd12bb207316')<>1 THEN RAISE EXCEPTION 'Not Brewsip Staging'; END IF; END $$;
CREATE TEMP TABLE _r(n serial, name text, who text, expect text, got text, pass boolean);
GRANT ALL ON _r TO authenticated, anon; GRANT ALL ON SEQUENCE _r_n_seq TO authenticated, anon;

-- t(name, user, sql, expect): runs sql as `authenticated` with that JWT sub ('anon' user → anon role).
-- expect: 'error' (must raise) or the exact text of the single value returned.
CREATE FUNCTION pg_temp.t(_name text, _who text, _sql text, _expect text) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE v text; uid text; err text;
BEGIN
  uid := CASE _who WHEN 'O' THEN '9bc7650b-59bb-441c-afb9-9dde2c006ddf' WHEN 'P' THEN '16169494-c99b-4809-8e7d-9bc4e8d75401'
    WHEN 'M' THEN '13e4ec70-680a-46a5-96a9-e7268388d256' WHEN 'S' THEN 'aaf7c8a9-2e32-47d8-a69f-5b6dd4744285'
    WHEN 'N' THEN 'e62d1eaa-4229-4a12-8f93-142f3bc4bd19' WHEN 'SL' THEN '11111111-0000-4000-8000-000000000001'
    WHEN 'MU' THEN '11111111-0000-4000-8000-000000000002' WHEN 'IN' THEN '11111111-0000-4000-8000-000000000003'
    WHEN 'OP' THEN '11111111-0000-4000-8000-000000000004' WHEN 'OA' THEN '11111111-0000-4000-8000-000000000005' ELSE NULL END;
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
 ('11111111-0000-4000-8000-000000000004','00000000-0000-0000-0000-000000000000','authenticated','authenticated','op.test@example.invalid'),
 ('11111111-0000-4000-8000-000000000005','00000000-0000-0000-0000-000000000000','authenticated','authenticated','opa.test@example.invalid'),
 ('11111111-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','sl.test@example.invalid'),
 ('11111111-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','multi.test@example.invalid'),
 ('11111111-0000-4000-8000-000000000003','00000000-0000-0000-0000-000000000000','authenticated','authenticated','inactive.test@example.invalid');
INSERT INTO public.profiles(id) VALUES ('11111111-0000-4000-8000-000000000004'),('11111111-0000-4000-8000-000000000005'),('11111111-0000-4000-8000-000000000001'),('11111111-0000-4000-8000-000000000002'),('11111111-0000-4000-8000-000000000003') ON CONFLICT DO NOTHING;
INSERT INTO public.user_store_access(user_id,store_id,role,can_view_compensation) VALUES
 ('11111111-0000-4000-8000-000000000001','54e7b1bc-f6f9-496b-9cab-fd12bb207316','shift_leader',false),
 ('11111111-0000-4000-8000-000000000002','ab1515fc-40b0-4f32-b772-d93fdaa2acb6','manager',true),
 ('11111111-0000-4000-8000-000000000002','54e7b1bc-f6f9-496b-9cab-fd12bb207316','staff',false),
 ('11111111-0000-4000-8000-000000000003','54e7b1bc-f6f9-496b-9cab-fd12bb207316','staff',false);
-- 11b: OP = Operating Partner at TP without approval delegation; OA = Operating Partner at CL with delegation.
INSERT INTO public.user_store_access(user_id,store_id,role,can_view_compensation,can_approve) VALUES
 ('11111111-0000-4000-8000-000000000004','54e7b1bc-f6f9-496b-9cab-fd12bb207316','operating_partner',false,false),
 ('11111111-0000-4000-8000-000000000005','ab1515fc-40b0-4f32-b772-d93fdaa2acb6','operating_partner',false,true);
UPDATE public.profiles SET is_active=false WHERE id='11111111-0000-4000-8000-000000000003';
INSERT INTO public.stores(id,store_code,store_name,is_active) VALUES ('22222222-0000-4000-8000-00000000000f','XX001','Test inactive',false);
INSERT INTO public.employees(id,employee_code,full_name,store_id,user_id) VALUES
 ('33333333-0000-4000-8000-000000000001','T-S','Staff CL','ab1515fc-40b0-4f32-b772-d93fdaa2acb6','aaf7c8a9-2e32-47d8-a69f-5b6dd4744285'),
 ('33333333-0000-4000-8000-000000000002','T-SL','Leader TP','54e7b1bc-f6f9-496b-9cab-fd12bb207316','11111111-0000-4000-8000-000000000001'),
 ('33333333-0000-4000-8000-000000000003','T-M','Manager TP','54e7b1bc-f6f9-496b-9cab-fd12bb207316','13e4ec70-680a-46a5-96a9-e7268388d256'),
 ('33333333-0000-4000-8000-000000000004','T-MU','Multi TP','54e7b1bc-f6f9-496b-9cab-fd12bb207316','11111111-0000-4000-8000-000000000002'),
 ('33333333-0000-4000-8000-000000000005','T-X','No account TP','54e7b1bc-f6f9-496b-9cab-fd12bb207316',NULL),
 ('33333333-0000-4000-8000-000000000006','T-Y','No account CL','ab1515fc-40b0-4f32-b772-d93fdaa2acb6',NULL);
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
SELECT pg_temp.t('grant self store role','M',$$insert into user_store_access(user_id,store_id,role) values(auth.uid(),'ab1515fc-40b0-4f32-b772-d93fdaa2acb6','manager') returning 1$$,'error');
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
SELECT pg_temp.t('create employee other store','M',$$insert into employees(employee_code,full_name,store_id) values('T-Z','Z','ab1515fc-40b0-4f32-b772-d93fdaa2acb6') returning 1$$,'error');
SELECT pg_temp.t('create employee own store','M',$$insert into employees(employee_code,full_name,store_id) values('T-Z','Z','54e7b1bc-f6f9-496b-9cab-fd12bb207316') returning 1$$,'1');
SELECT pg_temp.t('create employee (partner)','P',$$insert into employees(employee_code,full_name,store_id) values('T-Z2','Z','ab1515fc-40b0-4f32-b772-d93fdaa2acb6') returning 1$$,'error');
SELECT pg_temp.t('create employee (inactive store)','O',$$insert into employees(employee_code,full_name,store_id) values('T-Z3','Z','22222222-0000-4000-8000-00000000000f') returning 1$$,'error');
SELECT pg_temp.t('edit own employee row','S',$$with x as (update employees set full_name='hack' where user_id=auth.uid() returning 1) select count(*) from x$$,'0');
SELECT pg_temp.t('salary visible','O','select count(*) from employee_compensation','2');
SELECT pg_temp.t('salary visible (manager no flag)','M','select count(*) from employee_compensation','0');
SELECT pg_temp.t('salary visible (manager CL with flag)','MU','select count(*) from employee_compensation','1');
SELECT pg_temp.t('salary visible (staff own)','S','select count(*) from employee_compensation','1');
SELECT pg_temp.t('salary visible (staff, not own)','S',$$select count(*) from employee_compensation where employee_id<>'33333333-0000-4000-8000-000000000001'$$,'0');
SELECT pg_temp.t('salary visible (OP no flag)','OP','select count(*) from employee_compensation','0');
SELECT pg_temp.t('salary visible (partner)','P','select count(*) from employee_compensation','0');
SELECT pg_temp.t('write salary (manager)','MU',$$with x as (update employee_compensation set hourly_rate=99999 returning 1) select count(*) from x$$,'0');
SELECT pg_temp.t('write salary (owner)','O',$$with x as (update employee_compensation set hourly_rate=26000 where employee_id='33333333-0000-4000-8000-000000000001' returning 1) select count(*) from x$$,'1');
-- ===== Training =====
SELECT pg_temp.t('create category own store','M',$$insert into training_categories(id,store_id,name) values('44444444-0000-4000-8000-000000000001','54e7b1bc-f6f9-496b-9cab-fd12bb207316','Pha chế') returning 1$$,'1');
SELECT pg_temp.t('create category other store','M',$$insert into training_categories(store_id,name) values('ab1515fc-40b0-4f32-b772-d93fdaa2acb6','X') returning 1$$,'error');
SELECT pg_temp.t('create category (staff)','MU',$$insert into training_categories(store_id,name) values('54e7b1bc-f6f9-496b-9cab-fd12bb207316','X') returning 1$$,'error');
SELECT pg_temp.t('manager publishes directly','M',$$insert into training_materials(store_id,category_id,title,status,target_roles) values('54e7b1bc-f6f9-496b-9cab-fd12bb207316','44444444-0000-4000-8000-000000000001','X','published','{staff}') returning 1$$,'error');
SELECT pg_temp.t('create material for staff (review)','M',$$insert into training_materials(id,store_id,category_id,title,status,target_roles) values('44444444-0000-4000-8000-000000000002','54e7b1bc-f6f9-496b-9cab-fd12bb207316','44444444-0000-4000-8000-000000000001','Quy trình mở ca','review','{staff}') returning (submitted_by=auth.uid())::text$$,'true');
SELECT pg_temp.t('material in review hidden (staff)','MU','select count(*) from training_materials','0');
SELECT pg_temp.t('manager approves own material','M',$$with x as (update training_materials set status='published' where id='44444444-0000-4000-8000-000000000002' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('OP (not delegated) approves material','OP',$$with x as (update training_materials set status='published' where id='44444444-0000-4000-8000-000000000002' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('owner approves material','O',$$with x as (update training_materials set status='published' where id='44444444-0000-4000-8000-000000000002' returning (approved_by=auth.uid()) as ok) select bool_and(ok)::text from x$$,'true');
SELECT pg_temp.t('manager edits published content','M',$$with x as (update training_materials set title='Đổi' where id='44444444-0000-4000-8000-000000000002' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('create material CL (review)','MU',$$insert into training_materials(id,store_id,title,status,target_roles) values('44444444-0000-4000-8000-000000000003','ab1515fc-40b0-4f32-b772-d93fdaa2acb6','Vệ sinh','review','{staff}') returning 1$$,'1');
SELECT pg_temp.t('delegated OP approves material','OA',$$with x as (update training_materials set status='published' where id='44444444-0000-4000-8000-000000000003' returning 1) select count(*) from x$$,'1');
SELECT pg_temp.t('delegated OP self-approves own','OA',$$with x as (insert into training_materials(store_id,title,status,target_roles) values('ab1515fc-40b0-4f32-b772-d93fdaa2acb6','Y','published','{staff}') returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('training visible (partner CL, read-only)','P','select count(*) from training_materials','1');
SELECT pg_temp.t('training edit (partner)','P',$$with x as (update training_materials set title='p' returning 1) select count(*) from x$$,'0');
SELECT pg_temp.t('material visible (staff TP + manager CL)','MU','select count(*) from training_materials','2');
SELECT pg_temp.t('material visible (shift leader, not targeted)','SL','select count(*) from training_materials','0');
SELECT pg_temp.t('material visible (staff CL: CL only)','S',$$select count(*) from training_materials where store_id='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'$$,'1');
SELECT pg_temp.t('material visible (staff other store)','S',$$select count(*) from training_materials where store_id<>'ab1515fc-40b0-4f32-b772-d93fdaa2acb6'$$,'0');
SELECT pg_temp.t('acknowledge material','MU',$$insert into training_completions(store_id,material_id,user_id,material_revision,material_snapshot,material_version_id) select '54e7b1bc-f6f9-496b-9cab-fd12bb207316','44444444-0000-4000-8000-000000000002',auth.uid(),1,'{}',gen_random_uuid() returning 1$$,'1');
SELECT pg_temp.t('acknowledge for someone else','MU',$$insert into training_completions(store_id,material_id,user_id,material_revision,material_snapshot,material_version_id) select '54e7b1bc-f6f9-496b-9cab-fd12bb207316','44444444-0000-4000-8000-000000000002','11111111-0000-4000-8000-000000000001',1,'{}',gen_random_uuid() returning 1$$,'error');
SELECT pg_temp.t('edit completion history','O',$$with x as (update training_completions set completed_at=now() returning 1) select count(*) from x$$,'error');
-- ===== Checklists =====
SELECT pg_temp.t('create template','M',$$insert into checklist_templates(id,store_id,name,kind,items) values('55555555-0000-4000-8000-000000000001','54e7b1bc-f6f9-496b-9cab-fd12bb207316','Mở ca','opening','[{"id":"55555555-0000-4000-8000-0000000000a1","label":"Bật máy","required":true,"evidence_required":false}]') returning 1$$,'1');
SELECT pg_temp.t('create template (shift leader)','SL',$$insert into checklist_templates(store_id,name,kind,items) values('54e7b1bc-f6f9-496b-9cab-fd12bb207316','X','opening','[{"id":"55555555-0000-4000-8000-0000000000a2","label":"x","required":true,"evidence_required":false}]') returning 1$$,'error');
SELECT pg_temp.t('open shift run (other store staff)','S',$$insert into checklist_shift_runs(store_id,template_id,run_date,shift,kind,template_snapshot,created_by,template_version_id) select '54e7b1bc-f6f9-496b-9cab-fd12bb207316','55555555-0000-4000-8000-000000000001',current_date,'Sáng','opening','{}',auth.uid(),gen_random_uuid() returning 1$$,'error');
SELECT pg_temp.t('open shift run (partner)','P',$$insert into checklist_shift_runs(store_id,template_id,run_date,shift,kind,template_snapshot,created_by,template_version_id) select '54e7b1bc-f6f9-496b-9cab-fd12bb207316','55555555-0000-4000-8000-000000000001',current_date,'Sáng','opening','{}',auth.uid(),gen_random_uuid() returning 1$$,'error');
SELECT pg_temp.t('open shift run','SL',$$insert into checklist_shift_runs(id,store_id,template_id,run_date,shift,kind,template_snapshot,created_by,template_version_id) select '55555555-0000-4000-8000-000000000002','54e7b1bc-f6f9-496b-9cab-fd12bb207316','55555555-0000-4000-8000-000000000001',current_date,'Sáng','opening','{}',auth.uid(),gen_random_uuid() returning 1$$,'1');
SELECT pg_temp.t('finish run with item missing','SL',$$with x as (update checklist_shift_runs set status='completed' where id='55555555-0000-4000-8000-000000000002' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('tick item (staff TP)','MU',$$insert into checklist_item_responses(store_id,run_id,item_id,completed,performed_by) values('54e7b1bc-f6f9-496b-9cab-fd12bb207316','55555555-0000-4000-8000-000000000002','55555555-0000-4000-8000-0000000000a1',true,'13e4ec70-680a-46a5-96a9-e7268388d256') returning (performed_by=auth.uid())::text$$,'true');
SELECT pg_temp.t('finish run','MU',$$with x as (update checklist_shift_runs set status='completed' where id='55555555-0000-4000-8000-000000000002' returning 1) select count(*) from x$$,'1');
SELECT pg_temp.t('edit finished run','M',$$with x as (update checklist_item_responses set note='x' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('edit used template items','M',$$with x as (update checklist_templates set items='[{"id":"55555555-0000-4000-8000-0000000000a9","label":"new","required":false,"evidence_required":false}]' returning 1) select count(*) from x$$,'error');
-- ===== Violations / KPI =====
SELECT pg_temp.t('create chain rule','O',$$insert into violation_rules(id,violation_code,violation_name,severity,point_deduction) values('66666666-0000-4000-8000-000000000001','V-LATE','Đi muộn','V1',2) returning 1$$,'1');
SELECT pg_temp.t('create rule other store','M',$$insert into violation_rules(violation_code,violation_name,severity,point_deduction,store_id) values('V-X','x','V1',1,'ab1515fc-40b0-4f32-b772-d93fdaa2acb6') returning 1$$,'error');
SELECT pg_temp.t('create chain rule (manager)','M',$$insert into violation_rules(violation_code,violation_name,severity,point_deduction) values('V-X2','x','V1',1) returning 1$$,'error');
SELECT pg_temp.t('report violation (staff)','MU',$$insert into violation_records(employee_id,store_id,violation_rule_id) values('33333333-0000-4000-8000-000000000005','54e7b1bc-f6f9-496b-9cab-fd12bb207316','66666666-0000-4000-8000-000000000001') returning 1$$,'error');
SELECT pg_temp.t('report violation','SL',$$insert into violation_records(id,employee_id,store_id,violation_rule_id,rule_snapshot) values('66666666-0000-4000-8000-000000000002','33333333-0000-4000-8000-000000000004','54e7b1bc-f6f9-496b-9cab-fd12bb207316','66666666-0000-4000-8000-000000000001','{}') returning (rule_snapshot->>'point_deduction')$$,'2');
SELECT pg_temp.t('violation visible (affected staff)','MU','select count(*) from violation_records','1');
SELECT pg_temp.t('violation visible (staff other store)','S','select count(*) from violation_records','0');
SELECT pg_temp.t('approve (shift leader)','SL',$$with x as (update violation_records set status='approved',decision_reason='ok' returning 1) select count(*) from x$$,'0');
SELECT pg_temp.t('approve without reason','M',$$with x as (update violation_records set status='approved' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('approve','M',$$with x as (update violation_records set status='approved',decision_reason='Có camera' returning 1) select count(*) from x$$,'1');
SELECT pg_temp.t('report violation 2','SL',$$insert into violation_records(id,employee_id,store_id,violation_rule_id,rule_snapshot) values('66666666-0000-4000-8000-000000000003','33333333-0000-4000-8000-000000000004','54e7b1bc-f6f9-496b-9cab-fd12bb207316','66666666-0000-4000-8000-000000000001','{}') returning 1$$,'1');
SELECT pg_temp.t('approve (OP not delegated)','OP',$$with x as (update violation_records set status='approved',decision_reason='ok' where id='66666666-0000-4000-8000-000000000003' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('report violation (manager)','M',$$insert into violation_records(id,employee_id,store_id,violation_rule_id,rule_snapshot) values('66666666-0000-4000-8000-000000000004','33333333-0000-4000-8000-000000000002','54e7b1bc-f6f9-496b-9cab-fd12bb207316','66666666-0000-4000-8000-000000000001','{}') returning 1$$,'1');
SELECT pg_temp.t('approve own report (manager)','M',$$with x as (update violation_records set status='approved',decision_reason='ok' where id='66666666-0000-4000-8000-000000000004' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('approve manager report (owner)','O',$$with x as (update violation_records set status='approved',decision_reason='ok' where id='66666666-0000-4000-8000-000000000004' returning 1) select count(*) from x$$,'1');
SELECT pg_temp.t('report violation CL','MU',$$insert into violation_records(id,employee_id,store_id,violation_rule_id,rule_snapshot) values('66666666-0000-4000-8000-000000000005','33333333-0000-4000-8000-000000000001','ab1515fc-40b0-4f32-b772-d93fdaa2acb6','66666666-0000-4000-8000-000000000001','{}') returning 1$$,'1');
SELECT pg_temp.t('approve (delegated OP)','OA',$$with x as (update violation_records set status='approved',decision_reason='ok' where id='66666666-0000-4000-8000-000000000005' returning 1) select count(*) from x$$,'1');
SELECT pg_temp.t('change approved violation','O',$$with x as (update violation_records set status='rejected',decision_reason='x' returning 1) select count(*) from x$$,'error');
SELECT pg_temp.t('delete violation','O',$$delete from violation_records returning 1$$,'error');
SELECT pg_temp.t('KPI points (manager TP)','M',$$select brewsip_performance('54e7b1bc-f6f9-496b-9cab-fd12bb207316',null,current_date-30,current_date)->'stores'->0->>'points'$$,'4');
SELECT pg_temp.t('KPI other employee (staff)','S',$$select brewsip_performance(null,'33333333-0000-4000-8000-000000000004',current_date-30,current_date)::text$$,'error');
SELECT pg_temp.t('monthly review (shift leader)','SL',$$select brewsip_save_review('33333333-0000-4000-8000-000000000004','2026-12','Tốt',null,null)::text$$,'error');
SELECT pg_temp.t('monthly review','M',$$select (brewsip_save_review('33333333-0000-4000-8000-000000000004','2026-12','Tốt',null,null) is not null)::text$$,'true');
-- ===== Storage =====
SELECT pg_temp.t('upload training file','M',$$insert into storage.objects(bucket_id,name,owner_id) values('brewsip-training','54e7b1bc-f6f9-496b-9cab-fd12bb207316/materials/44444444-0000-4000-8000-000000000002/77777777-0000-4000-8000-000000000001.pdf',auth.uid()::text) returning 1$$,'1');
SELECT pg_temp.t('upload training file (staff)','MU',$$insert into storage.objects(bucket_id,name,owner_id) values('brewsip-training','54e7b1bc-f6f9-496b-9cab-fd12bb207316/materials/44444444-0000-4000-8000-000000000002/77777777-0000-4000-8000-000000000002.pdf',auth.uid()::text) returning 1$$,'error');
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
SELECT pg_temp.t('raise candidates (partner CL can propose)','P','select count(*) from brewsip_raise_candidates()','2');
SELECT pg_temp.t('raise facts exclude violations','O',$$select (facts ? 'points' or facts ? 'approved' or facts ? 'pending')::text from brewsip_raise_candidates() where employee_id='33333333-0000-4000-8000-000000000004'$$,'false');
SELECT pg_temp.t('propose raise','M',$$select (brewsip_propose_raise('33333333-0000-4000-8000-000000000005',null,26000,'Làm tốt 6 tháng') is not null)::text$$,'true');
SELECT pg_temp.t('propose twice','M',$$select brewsip_propose_raise('33333333-0000-4000-8000-000000000005',null,27000,'x')::text$$,'error');
SELECT pg_temp.t('propose for self','M',$$select brewsip_propose_raise('33333333-0000-4000-8000-000000000003',null,99000,'x')::text$$,'error');
SELECT pg_temp.t('propose other store','M',$$select brewsip_propose_raise('33333333-0000-4000-8000-000000000006',null,30000,'x')::text$$,'error');
SELECT pg_temp.t('propose (staff)','S',$$select brewsip_propose_raise('33333333-0000-4000-8000-000000000006',null,30000,'x')::text$$,'error');
SELECT pg_temp.t('propose (shift leader)','SL',$$select brewsip_propose_raise('33333333-0000-4000-8000-000000000005',null,30000,'x')::text$$,'error');
SELECT pg_temp.t('propose (partner)','P',$$select (brewsip_propose_raise('33333333-0000-4000-8000-000000000006',null,30000,'x') is not null)::text$$,'true');
SELECT pg_temp.t('approve (delegated OP, raises Owner-only)','OA',$$select 1 from brewsip_decide_raise((select id from brewsip_raise_proposals(null,'pending') where employee_id='33333333-0000-4000-8000-000000000006'),true,null,null)$$,'error');
SELECT pg_temp.t('read proposals table directly','M','select count(*) from raise_proposals','error');
SELECT pg_temp.t('proposals visible (manager TP)','M',$$select count(*) from brewsip_raise_proposals() where store_id='54e7b1bc-f6f9-496b-9cab-fd12bb207316'$$,'1');
SELECT pg_temp.t('proposals visible (manager CL: partner proposal)','MU','select count(*) from brewsip_raise_proposals()','1');
SELECT pg_temp.t('proposals visible (staff)','S','select count(*) from brewsip_raise_proposals()','0');
SELECT pg_temp.t('current pay masked (no flag)','M','select coalesce(current_hourly_rate::text,$n$hidden$n$) from brewsip_raise_proposals()','hidden');
SELECT pg_temp.t('current pay (owner)','O','select current_hourly_rate::text from brewsip_raise_proposals()','24000');
SELECT pg_temp.t('approve (manager)','M',$$select 1 from brewsip_decide_raise((select id from brewsip_raise_proposals(null,'pending') where employee_id='33333333-0000-4000-8000-000000000005'),true,null,null)$$,'error');
SELECT pg_temp.t('reject without reason','O',$$select 1 from brewsip_decide_raise((select id from brewsip_raise_proposals(null,'pending') where employee_id='33333333-0000-4000-8000-000000000005'),false,'',null)$$,'error');
SELECT pg_temp.t('approve (owner)','O',$$select 1 from brewsip_decide_raise((select id from brewsip_raise_proposals(null,'pending') where employee_id='33333333-0000-4000-8000-000000000005'),true,'Đồng ý',null)$$,'1');
SELECT pg_temp.t('salary updated after approval','O',$$select hourly_rate::text from employee_compensation where employee_id='33333333-0000-4000-8000-000000000005'$$,'26000');
SELECT pg_temp.t('decide again','O',$$select 1 from brewsip_decide_raise((select id from brewsip_raise_proposals(null,'approved')),false,'x',null)$$,'error');
SELECT pg_temp.t('owner approves own proposal (allowed, SQL 12)','O',$$select 1 from brewsip_decide_raise(brewsip_propose_raise('33333333-0000-4000-8000-000000000004',null,30000,'x'),true,null,null)$$,'1');
SELECT pg_temp.t('propose (OP)','OP',$$select (brewsip_propose_raise('33333333-0000-4000-8000-000000000004',null,31000,'x') is not null)::text$$,'true');
SELECT pg_temp.t('last raise date in facts','O',$$select (facts->>'last_raise_date' is not null)::text from brewsip_raise_candidates() where employee_id='33333333-0000-4000-8000-000000000005'$$,'true');
SELECT pg_temp.t('propose then cancel','M',$$select 1 from brewsip_cancel_raise(brewsip_propose_raise('33333333-0000-4000-8000-000000000002',null,25000,'Thử'))$$,'1');
SELECT pg_temp.t('cancel someone else proposal','MU',$$select 1 from brewsip_cancel_raise((select id from brewsip_raise_proposals(null,'cancelled')))$$,'error');

-- ===== 09 revenue KPI & bonus =====
SELECT pg_temp.t('kpi target (manager proposes)','MU',$q$select 1 from brewsip_kpi_set_target('ab1515fc-40b0-4f32-b772-d93fdaa2acb6','2099-01',100000000,'[{"percent":90,"pool":1000000},{"percent":100,"pool":2000000},{"percent":120,"pool":3000000}]')$q$,'1');
SELECT pg_temp.t('kpi target (staff)','S',$q$select 1 from brewsip_kpi_set_target('ab1515fc-40b0-4f32-b772-d93fdaa2acb6','2099-01',100000000,'[{"percent":90,"pool":1000000},{"percent":100,"pool":2000000},{"percent":120,"pool":3000000}]')$q$,'error');
SELECT pg_temp.t('kpi duplicate tier','P',$q$select 1 from brewsip_kpi_set_target('ab1515fc-40b0-4f32-b772-d93fdaa2acb6','2099-01',100000000,'[{"percent":90,"pool":1},{"percent":90,"pool":2}]')$q$,'error');
SELECT pg_temp.t('kpi target (partner)','P',$q$select 1 from brewsip_kpi_set_target('ab1515fc-40b0-4f32-b772-d93fdaa2acb6','2099-01',100000000,'[{"percent":90,"pool":1000000},{"percent":100,"pool":2000000},{"percent":120,"pool":3000000}]')$q$,'1');
SELECT pg_temp.t('kpi partner target pending','O',$q$select e->'kpi'->>'target_status' from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'$q$,'pending');
SELECT pg_temp.t('kpi month scope (partner CL)','P',$q$select jsonb_array_length(brewsip_kpi_month('2099-01'))::text$q$,'1');
SELECT pg_temp.t('kpi month scope (staff)','S',$q$select jsonb_array_length(brewsip_kpi_month('2099-01'))::text$q$,'1');
SELECT pg_temp.t('kpi month staff sees no store KPI','S',$q$select (e->>'view')||':'||coalesce(e->>'kpi','none') from jsonb_array_elements(brewsip_kpi_month('2099-01')) e$q$,'self:none');
SELECT pg_temp.t('kpi month (anon)','anon',$q$select jsonb_array_length(brewsip_kpi_month('2099-01'))::text$q$,'error');
SELECT pg_temp.t('kpi actual before approval','P',$q$select 1 from brewsip_kpi_set_actual((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),1)$q$,'error');
SELECT pg_temp.t('kpi approve (partner)','P',$q$select 1 from brewsip_kpi_decide_target((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),true,null)$q$,'error');
SELECT pg_temp.t('kpi approve (owner)','O',$q$select 1 from brewsip_kpi_decide_target((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),true,null)$q$,'1');
SELECT pg_temp.t('kpi partner edits approved','P',$q$select 1 from brewsip_kpi_set_target('ab1515fc-40b0-4f32-b772-d93fdaa2acb6','2099-01',90000000,'[{"percent":90,"pool":1000000},{"percent":100,"pool":2000000},{"percent":120,"pool":3000000}]')$q$,'error');
SELECT pg_temp.t('kpi actual (manager CL)','MU',$q$select 1 from brewsip_kpi_set_actual((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),105000000)$q$,'1');
SELECT pg_temp.t('kpi actual (manager other store)','M',$q$select 1 from brewsip_kpi_set_actual((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),1)$q$,'error');
SELECT pg_temp.t('kpi reached pool','O',$q$select e->'kpi'->'reached'->>'pool' from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'$q$,'2000000');
SELECT pg_temp.t('kpi split over pool','MU',$q$select 1 from brewsip_kpi_save_split((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),'[{"employee_id":"33333333-0000-4000-8000-000000000001","amount":2500000}]',true)$q$,'error');
SELECT pg_temp.t('kpi split other store staff','MU',$q$select 1 from brewsip_kpi_save_split((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),'[{"employee_id":"33333333-0000-4000-8000-000000000002","amount":100}]',false)$q$,'error');
SELECT pg_temp.t('kpi split submit','MU',$q$select 1 from brewsip_kpi_save_split((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),'[{"employee_id":"33333333-0000-4000-8000-000000000001","amount":1500000,"note":"x"}]',true)$q$,'1');
SELECT pg_temp.t('kpi actual after submit','MU',$q$select 1 from brewsip_kpi_set_actual((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),1)$q$,'error');
SELECT pg_temp.t('kpi split decide (manager)','MU',$q$select 1 from brewsip_kpi_decide_split((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),true,null)$q$,'error');
SELECT pg_temp.t('kpi split reject no note','O',$q$select 1 from brewsip_kpi_decide_split((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),false,'')$q$,'error');
SELECT pg_temp.t('kpi split reject','O',$q$select 1 from brewsip_kpi_decide_split((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),false,'Chia lại')$q$,'1');
SELECT pg_temp.t('kpi split back to draft','O',$q$select e->'kpi'->>'split_status' from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'$q$,'draft');
SELECT pg_temp.t('kpi split (partner)','P',$q$select 1 from brewsip_kpi_save_split((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),'[{"employee_id":"33333333-0000-4000-8000-000000000001","amount":2000000}]',true)$q$,'error');
SELECT pg_temp.t('kpi split resubmit','MU',$q$select 1 from brewsip_kpi_save_split((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),'[{"employee_id":"33333333-0000-4000-8000-000000000001","amount":2000000}]',true)$q$,'1');
SELECT pg_temp.t('kpi split approve','O',$q$select 1 from brewsip_kpi_decide_split((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),true,null)$q$,'1');
SELECT pg_temp.t('kpi share amount','O',$q$select (e->'shares'->0->>'amount') from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'$q$,'2000000');
SELECT pg_temp.t('kpi target locked after payout','O',$q$select 1 from brewsip_kpi_set_target('ab1515fc-40b0-4f32-b772-d93fdaa2acb6','2099-01',1,'[{"percent":90,"pool":1000000},{"percent":100,"pool":2000000},{"percent":120,"pool":3000000}]')$q$,'error');
SELECT pg_temp.t('kpi own share (staff)','S',$q$select (e->'shares'->0->>'amount')||'/'||jsonb_array_length(e->'shares') from jsonb_array_elements(brewsip_kpi_month('2099-01')) e$q$,'2000000/1');
SELECT pg_temp.t('kpi others share hidden (staff TP)','MU',$q$select jsonb_array_length(e->'shares')::text from jsonb_array_elements(brewsip_kpi_month('2099-01')) e where e->>'store_id'='54e7b1bc-f6f9-496b-9cab-fd12bb207316'$q$,'0');
SELECT pg_temp.t('kpi tables closed to clients','O',$q$select count(*)::text from revenue_kpis$q$,'error');

-- ===== 11b six roles: delegation, self-approval, views =====
SELECT pg_temp.t('roles contract','O','select brewsip_roles_contract()::text','11');
SELECT pg_temp.t('kpi contract','O','select brewsip_kpi_contract()::text','7');
SELECT pg_temp.t('delegate approval to manager','O',$$select brewsip_admin_set_store_access('11111111-0000-4000-8000-000000000002','ab1515fc-40b0-4f32-b772-d93fdaa2acb6','manager',true,true,'x')::text$$,'error');
SELECT pg_temp.t('set store access (manager)','M',$$select brewsip_admin_set_store_access('11111111-0000-4000-8000-000000000004','54e7b1bc-f6f9-496b-9cab-fd12bb207316','operating_partner',false,true,'x')::text$$,'error');
SELECT pg_temp.t('old role rpc keeps delegation','O',$$select brewsip_admin_set_store_role('11111111-0000-4000-8000-000000000005','ab1515fc-40b0-4f32-b772-d93fdaa2acb6','operating_partner',false,'x')::text$$,'');
SELECT pg_temp.t('delegation kept','O',$$select can_approve::text from user_store_access where user_id='11111111-0000-4000-8000-000000000005'$$,'true');
SELECT pg_temp.t('kpi target (OP not delegated)','OP',$q$select 1 from brewsip_kpi_set_target('54e7b1bc-f6f9-496b-9cab-fd12bb207316','2099-02',50000000,'[{"percent":100,"pool":1000000}]')$q$,'1');
SELECT pg_temp.t('kpi approve (OP not delegated)','OP',$q$select 1 from brewsip_kpi_decide_target((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-02')) e where e->>'store_id'='54e7b1bc-f6f9-496b-9cab-fd12bb207316'),true,null)$q$,'error');
SELECT pg_temp.t('kpi approve (manager)','M',$q$select 1 from brewsip_kpi_decide_target((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-02')) e where e->>'store_id'='54e7b1bc-f6f9-496b-9cab-fd12bb207316'),true,null)$q$,'error');
SELECT pg_temp.t('kpi view (shift leader)','SL',$q$select (e->>'view')||':'||(e->'kpi'->>'target_revenue')||':'||jsonb_array_length(e->'staff') from jsonb_array_elements(brewsip_kpi_month('2099-02')) e$q$,'leader:50000000:1');
SELECT pg_temp.t('kpi target (delegated OP)','OA',$q$select 1 from brewsip_kpi_set_target('ab1515fc-40b0-4f32-b772-d93fdaa2acb6','2099-02',80000000,'[{"percent":100,"pool":1000000}]')$q$,'1');
SELECT pg_temp.t('kpi self-approve (delegated OP)','OA',$q$select 1 from brewsip_kpi_decide_target((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-02')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),true,null)$q$,'error');
SELECT pg_temp.t('kpi target (manager CL)','MU',$q$select 1 from brewsip_kpi_set_target('ab1515fc-40b0-4f32-b772-d93fdaa2acb6','2099-03',80000000,'[{"percent":100,"pool":1000000}]')$q$,'1');
SELECT pg_temp.t('kpi approve (delegated OP)','OA',$q$select 1 from brewsip_kpi_decide_target((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-03')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),true,null)$q$,'1');
SELECT pg_temp.t('kpi actual (partner)','P',$q$select 1 from brewsip_kpi_set_actual((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-03')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),90000000)$q$,'error');
SELECT pg_temp.t('kpi actual (manager CL)','MU',$q$select 1 from brewsip_kpi_set_actual((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-03')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),90000000)$q$,'1');
SELECT pg_temp.t('kpi split submit (manager CL)','MU',$q$select 1 from brewsip_kpi_save_split((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-03')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),'[{"employee_id":"33333333-0000-4000-8000-000000000001","amount":500000}]',true)$q$,'1');
SELECT pg_temp.t('kpi split self-approve (manager)','MU',$q$select 1 from brewsip_kpi_decide_split((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-03')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),true,null)$q$,'error');
SELECT pg_temp.t('kpi share hidden before approval (staff)','S',$q$select jsonb_array_length(e->'shares')::text from jsonb_array_elements(brewsip_kpi_month('2099-03')) e$q$,'0');
SELECT pg_temp.t('kpi split approve (delegated OP)','OA',$q$select 1 from brewsip_kpi_decide_split((select (e->'kpi'->>'id')::uuid from jsonb_array_elements(brewsip_kpi_month('2099-03')) e where e->>'store_id'='ab1515fc-40b0-4f32-b772-d93fdaa2acb6'),true,null)$q$,'1');
SELECT pg_temp.t('kpi flags (partner)','P',$q$select (e->>'can_set')||(e->>'can_split')||(e->>'can_approve') from jsonb_array_elements(brewsip_kpi_month('2099-03')) e$q$,'truefalsefalse');
SELECT pg_temp.t('kpi flags (delegated OP)','OA',$q$select (e->>'can_set')||(e->>'can_split')||(e->>'can_approve') from jsonb_array_elements(brewsip_kpi_month('2099-03')) e$q$,'truetruetrue');
SELECT pg_temp.t('kpi owner sets target','O',$q$select 1 from brewsip_kpi_set_target('54e7b1bc-f6f9-496b-9cab-fd12bb207316','2099-04',1000000,'[{"percent":100,"pool":1}]')$q$,'1');
SELECT pg_temp.t('kpi owner target applies at once','O',$q$select e->'kpi'->>'target_status' from jsonb_array_elements(brewsip_kpi_month('2099-04')) e where e->>'store_id'='54e7b1bc-f6f9-496b-9cab-fd12bb207316'$q$,'approved');

SELECT 0 AS n, format('PASSED %s / %s', count(*) FILTER (WHERE pass), count(*)) AS name, '' AS who, '' AS expect, '' AS got, bool_and(pass) AS pass FROM _r
UNION ALL SELECT n, name, who, expect, got, pass FROM _r WHERE NOT pass ORDER BY 1;
ROLLBACK;
