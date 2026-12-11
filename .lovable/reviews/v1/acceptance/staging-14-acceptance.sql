-- Staging-only acceptance for draft 14, run as the real QA accounts (qa.*@brewsip.test).
-- One transaction, ends with ROLLBACK: nothing survives. Never run on Production.
BEGIN;
DO $$ BEGIN IF (SELECT count(*) FROM auth.users WHERE email='qa.partner@brewsip.test')<>1 THEN RAISE EXCEPTION 'Not Brewsip Staging'; END IF; END $$;
CREATE TEMP TABLE _r(n serial, name text, who text, expect text, got text, pass boolean);
GRANT ALL ON _r TO authenticated; GRANT ALL ON SEQUENCE _r_n_seq TO authenticated;
-- expect: exact single value, 'error' (must raise) or 'error:<text>' (must raise with that text).
CREATE FUNCTION pg_temp.t(_name text, _who text, _sql text, _expect text) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE v text; uid text; err text;
BEGIN
  uid := CASE _who WHEN 'O' THEN 'e76e71c2-466c-49cd-b44f-1d09723b0544' WHEN 'OP' THEN 'ab8744a5-21b4-4ec9-a537-6e1811a736a9'
    WHEN 'P' THEN '5107f97c-93cc-4dde-a7ff-040c6e5ec528' WHEN 'M' THEN '7d814c16-a5ee-4159-9a23-53c930e88bab'
    WHEN 'MC' THEN 'd92ba7c7-fae6-4c51-935f-cf929608582c' WHEN 'SL' THEN 'b650035c-2260-45af-b934-168d2949dbcf'
    WHEN 'S' THEN '3a54cec3-4421-4f9c-8240-a5afd57ec8ff' WHEN 'S2' THEN '0fae87ce-6433-41eb-8e7a-cf18c2bc5bcc'
    WHEN 'SC' THEN '7d069687-6298-448f-9f4a-b202e13d6428' END;
  BEGIN
    PERFORM set_config('request.jwt.claims',json_build_object('sub',uid,'role','authenticated')::text,true); EXECUTE 'SET LOCAL ROLE authenticated';
    EXECUTE _sql INTO v;
    EXECUTE 'RESET ROLE';
  EXCEPTION WHEN others THEN
    EXECUTE 'RESET ROLE'; err := SQLERRM; v := 'error';
  END;
  PERFORM set_config('request.jwt.claims','',true);
  INSERT INTO _r(name,who,expect,got,pass) VALUES(_name,_who,_expect,coalesce(v,'null')||coalesce(' ['||left(err,80)||']',''),
    CASE WHEN _expect LIKE 'error:%' THEN v='error' AND position(substr(_expect,7) IN coalesce(err,''))>0 ELSE coalesce(v,'null')=_expect END);
END $f$;
-- Admin-side lookups (tables have no client grants): SECURITY DEFINER temp helper.
CREATE FUNCTION pg_temp.q(_sql text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER AS $f$ DECLARE v text; BEGIN EXECUTE _sql INTO v; RETURN v; END $f$;
GRANT EXECUTE ON FUNCTION pg_temp.q(text) TO authenticated;
-- Employees: NV0001 OP 58ef1097…, NV0002 Partner c2a63dc9…, NV0003 Mgr TP 88755c7d…, NV0005 SL 27de26a9…,
-- NV0006 Staff 65bd9c9c…, NV0007 Staff2 ec394b8b…, NV0008 Staff CL 468a14b6… (TP 54e7b1bc…, CL ab1515fc…)
SELECT pg_temp.t('L1 partner sees TP salary','P',$$SELECT count(*) FROM public.employee_compensation WHERE employee_id='65bd9c9c-455c-418f-a195-aa8cae569e61'$$,'1');
SELECT pg_temp.t('L1 OP sees TP salary','OP',$$SELECT count(*) FROM public.employee_compensation WHERE employee_id='65bd9c9c-455c-418f-a195-aa8cae569e61'$$,'1');
SELECT pg_temp.t('L1 manager CL no TP salary','MC',$$SELECT count(*) FROM public.employee_compensation WHERE employee_id='65bd9c9c-455c-418f-a195-aa8cae569e61'$$,'0');
SELECT pg_temp.t('L1 SL no staff salary','SL',$$SELECT count(*) FROM public.employee_compensation WHERE employee_id='65bd9c9c-455c-418f-a195-aa8cae569e61'$$,'0');
SELECT pg_temp.t('L1 staff own salary','S',$$SELECT count(*) FROM public.employee_compensation WHERE employee_id='65bd9c9c-455c-418f-a195-aa8cae569e61'$$,'1');
SELECT pg_temp.t('L1 staff2 not colleague salary','S2',$$SELECT count(*) FROM public.employee_compensation WHERE employee_id='65bd9c9c-455c-418f-a195-aa8cae569e61'$$,'0');
SELECT pg_temp.t('L1 partner no CL salary','P',$$SELECT public.brewsip_compensation('468a14b6-22fc-4ab9-a910-bf9b69634171') IS NULL$$,'true');
SELECT pg_temp.t('L1 staff2 cannot read history of staff1','S2',$$SELECT count(*) FROM public.employee_compensation_history WHERE employee_id='65bd9c9c-455c-418f-a195-aa8cae569e61'$$,'0');
SELECT pg_temp.t('N1 partner sets staff2 salary','P',$$SELECT public.brewsip_set_compensation('ec394b8b-9aee-4c82-97a2-d3ebbf4ea669',5000000,26000,current_date,'QA lương khởi điểm')::text$$,'');
SELECT pg_temp.t('N1 history records partner','P',$$SELECT changed_by_role||'/'||source FROM public.employee_compensation_history WHERE employee_id='ec394b8b-9aee-4c82-97a2-d3ebbf4ea669' ORDER BY created_at DESC LIMIT 1$$,'partner/initial');
SELECT pg_temp.t('N1 owner edits salary','O',$$SELECT public.brewsip_set_compensation('ec394b8b-9aee-4c82-97a2-d3ebbf4ea669',5200000,27000,current_date,'QA sửa')::text$$,'');
SELECT pg_temp.t('N1 history old value kept','O',$$SELECT old_base_salary::bigint||'>'||base_salary::bigint FROM public.employee_compensation_history WHERE employee_id='ec394b8b-9aee-4c82-97a2-d3ebbf4ea669' AND base_salary=5200000$$,'5000000>5200000');
SELECT pg_temp.t('L1 partner cannot edit OP (superior)','P',$$SELECT public.brewsip_set_compensation('58ef1097-5ef7-4d2a-a145-21abe897c1f1',1,1,NULL,NULL)::text$$,'error');
SELECT pg_temp.t('L1 partner cannot edit self','P',$$SELECT public.brewsip_set_compensation('c2a63dc9-fb18-4211-8a55-ab5d816f217a',1,1,NULL,NULL)::text$$,'error');
SELECT pg_temp.t('L1 partner cannot edit CL','P',$$SELECT public.brewsip_set_compensation('468a14b6-22fc-4ab9-a910-bf9b69634171',1,1,NULL,NULL)::text$$,'error');
SELECT pg_temp.t('L1 manager cannot edit salary','M',$$SELECT public.brewsip_set_compensation('ec394b8b-9aee-4c82-97a2-d3ebbf4ea669',1,1,NULL,NULL)::text$$,'error');
SELECT pg_temp.t('L1 OP cannot edit salary','OP',$$SELECT public.brewsip_set_compensation('ec394b8b-9aee-4c82-97a2-d3ebbf4ea669',1,1,NULL,NULL)::text$$,'error');
SELECT pg_temp.t('L1 staff direct update blocked','S',$$WITH u AS (UPDATE public.employee_compensation SET base_salary=1 WHERE employee_id='65bd9c9c-455c-418f-a195-aa8cae569e61' RETURNING 1) SELECT count(*) FROM u$$,'0');
SELECT pg_temp.t('L1 partner direct update CL blocked','P',$$WITH u AS (UPDATE public.employee_compensation SET base_salary=1 WHERE employee_id='468a14b6-22fc-4ab9-a910-bf9b69634171' RETURNING 1) SELECT count(*) FROM u$$,'0');
SELECT pg_temp.t('History cannot be deleted','O',$$WITH d AS (DELETE FROM public.employee_compensation_history RETURNING 1) SELECT count(*) FROM d$$,'error');
-- Raises
SELECT pg_temp.t('Manager proposes NV0006','M',$$SELECT public.brewsip_propose_raise('65bd9c9c-455c-418f-a195-aa8cae569e61',6500000,32000,'QA 14') IS NOT NULL$$,'true');
SELECT pg_temp.t('OP cannot decide raise','OP',$$SELECT public.brewsip_decide_raise(pg_temp.q('SELECT id FROM public.raise_proposals WHERE employee_id=''65bd9c9c-455c-418f-a195-aa8cae569e61'' AND status=''pending''')::uuid,'approve',NULL,NULL)::text$$,'error');
SELECT pg_temp.t('Manager cannot decide raise','M',$$SELECT public.brewsip_decide_raise(pg_temp.q('SELECT id FROM public.raise_proposals WHERE employee_id=''65bd9c9c-455c-418f-a195-aa8cae569e61'' AND status=''pending''')::uuid,'approve',NULL,NULL)::text$$,'error');
SELECT pg_temp.t('Partner sees can_decide','P',$$SELECT can_decide FROM public.brewsip_raise_proposals(NULL,'pending',1) WHERE employee_id='65bd9c9c-455c-418f-a195-aa8cae569e61'$$,'true');
SELECT pg_temp.t('Partner approves raise','P',$$SELECT public.brewsip_decide_raise(pg_temp.q('SELECT id FROM public.raise_proposals WHERE employee_id=''65bd9c9c-455c-418f-a195-aa8cae569e61'' AND status=''pending''')::uuid,'approve',NULL,NULL)::text$$,'');
SELECT pg_temp.t('L4 approver role recorded','M',$$SELECT decided_role||'/'||decided_by_name FROM public.brewsip_raise_proposals(NULL,'approved',1) WHERE employee_id='65bd9c9c-455c-418f-a195-aa8cae569e61' ORDER BY decided_at DESC LIMIT 1$$,'partner/QA Partner');
SELECT pg_temp.t('L3 salary updated by approval','S',$$SELECT base_salary::bigint FROM public.employee_compensation WHERE employee_id='65bd9c9c-455c-418f-a195-aa8cae569e61'$$,'6500000');
SELECT pg_temp.t('Raise history source=raise','S',$$SELECT string_agg(source,',' ORDER BY source) FROM public.employee_compensation_history WHERE employee_id='65bd9c9c-455c-418f-a195-aa8cae569e61'$$,'legacy,raise');
SELECT pg_temp.t('Partner cannot approve own proposal','P',$$SELECT public.brewsip_decide_raise(pg_temp.q('SELECT id FROM public.raise_proposals WHERE employee_id=''ec394b8b-9aee-4c82-97a2-d3ebbf4ea669'' AND status=''pending''')::uuid,'approve',NULL,NULL)::text$$,'error');
SELECT pg_temp.t('N2 request changes needs reason','O',$$SELECT public.brewsip_decide_raise(pg_temp.q('SELECT id FROM public.raise_proposals WHERE employee_id=''ec394b8b-9aee-4c82-97a2-d3ebbf4ea669'' AND status=''pending''')::uuid,'request_changes','',NULL)::text$$,'error');
SELECT pg_temp.t('N2 owner requests changes','O',$$SELECT public.brewsip_decide_raise(pg_temp.q('SELECT id FROM public.raise_proposals WHERE employee_id=''ec394b8b-9aee-4c82-97a2-d3ebbf4ea669'' AND status=''pending''')::uuid,'request_changes','QA: ghi rõ lý do',NULL)::text$$,'');
SELECT pg_temp.t('N2 other cannot resubmit','M',$$SELECT public.brewsip_resubmit_raise(pg_temp.q('SELECT id FROM public.raise_proposals WHERE employee_id=''ec394b8b-9aee-4c82-97a2-d3ebbf4ea669'' AND status=''changes_requested''')::uuid,5500000,NULL,'x')::text$$,'error');
SELECT pg_temp.t('N2 proposer resubmits','P',$$SELECT public.brewsip_resubmit_raise(pg_temp.q('SELECT id FROM public.raise_proposals WHERE employee_id=''ec394b8b-9aee-4c82-97a2-d3ebbf4ea669'' AND status=''changes_requested''')::uuid,5500000,NULL,'QA sửa lại')::text$$,'');
SELECT pg_temp.t('N2 back to pending','O',$$SELECT pg_temp.q('SELECT status FROM public.raise_proposals WHERE employee_id=''ec394b8b-9aee-4c82-97a2-d3ebbf4ea669'' ORDER BY created_at DESC LIMIT 1')$$,'pending');
SELECT pg_temp.t('SL cannot list raises','SL',$$SELECT count(*) FROM public.brewsip_raise_proposals(NULL,NULL,1)$$,'0');
SELECT pg_temp.t('Manager CL sees no TP raises','MC',$$SELECT count(*) FROM public.brewsip_raise_proposals('54e7b1bc-f6f9-496b-9cab-fd12bb207316',NULL,1)$$,'0');
-- KPI
SELECT pg_temp.t('Manager drafts target','M',$$SELECT public.brewsip_kpi_set_target('54e7b1bc-f6f9-496b-9cab-fd12bb207316','2027-06',100000000,'[{"percent":100,"pool":2000000}]'::jsonb,false) IS NOT NULL$$,'true');
SELECT pg_temp.t('Draft status','M',$$SELECT pg_temp.q('SELECT target_status FROM public.revenue_kpis WHERE store_id=''54e7b1bc-f6f9-496b-9cab-fd12bb207316'' AND month=''2027-06''')$$,'draft');
SELECT pg_temp.t('Draft cannot be approved','O',$$SELECT public.brewsip_kpi_decide_target(pg_temp.q('SELECT id FROM public.revenue_kpis WHERE store_id=''54e7b1bc-f6f9-496b-9cab-fd12bb207316'' AND month=''2027-06''')::uuid,'approve',NULL)::text$$,'error');
SELECT pg_temp.t('Manager submits target','M',$$SELECT public.brewsip_kpi_set_target('54e7b1bc-f6f9-496b-9cab-fd12bb207316','2027-06',100000000,'[{"percent":100,"pool":2000000}]'::jsonb,true) IS NOT NULL$$,'true');
SELECT pg_temp.t('OP requests changes','OP',$$SELECT public.brewsip_kpi_decide_target(pg_temp.q('SELECT id FROM public.revenue_kpis WHERE store_id=''54e7b1bc-f6f9-496b-9cab-fd12bb207316'' AND month=''2027-06''')::uuid,'request_changes','QA tăng mức')::text$$,'');
SELECT pg_temp.t('Manager resubmits target','M',$$SELECT public.brewsip_kpi_set_target('54e7b1bc-f6f9-496b-9cab-fd12bb207316','2027-06',110000000,'[{"percent":100,"pool":2000000}]'::jsonb,true) IS NOT NULL$$,'true');
SELECT pg_temp.t('Staff cannot see pending target','S',$$SELECT (public.brewsip_kpi_month('2027-06','54e7b1bc-f6f9-496b-9cab-fd12bb207316')->0->'kpi') IS NULL OR (public.brewsip_kpi_month('2027-06','54e7b1bc-f6f9-496b-9cab-fd12bb207316')->0->'kpi')='null'::jsonb$$,'true');
SELECT pg_temp.t('OP approves target','OP',$$SELECT public.brewsip_kpi_decide_target(pg_temp.q('SELECT id FROM public.revenue_kpis WHERE store_id=''54e7b1bc-f6f9-496b-9cab-fd12bb207316'' AND month=''2027-06''')::uuid,'approve',NULL)::text$$,'');
SELECT pg_temp.t('L4 target role = operating_partner','M',$$SELECT (public.brewsip_kpi_month('2027-06','54e7b1bc-f6f9-496b-9cab-fd12bb207316')->0->'kpi'->>'target_decided_role')||'/'||(public.brewsip_kpi_month('2027-06','54e7b1bc-f6f9-496b-9cab-fd12bb207316')->0->'kpi'->>'target_decided_by_name')$$,'operating_partner/QA Operating Partner');
SELECT pg_temp.t('Manager enters revenue','M',$$SELECT public.brewsip_kpi_set_actual(pg_temp.q('SELECT id FROM public.revenue_kpis WHERE store_id=''54e7b1bc-f6f9-496b-9cab-fd12bb207316'' AND month=''2027-06''')::uuid,120000000)::text$$,'');
SELECT pg_temp.t('N5 staff sees target','S',$$SELECT public.brewsip_kpi_month('2027-06','54e7b1bc-f6f9-496b-9cab-fd12bb207316')->0->'kpi'->>'target_revenue'$$,'110000000');
SELECT pg_temp.t('N5 staff never sees revenue figure','S',$$SELECT public.brewsip_kpi_month('2027-06','54e7b1bc-f6f9-496b-9cab-fd12bb207316')->0->'kpi' ? 'actual_revenue'$$,'false');
SELECT pg_temp.t('R4 manager not in pool','M',$$SELECT public.brewsip_kpi_save_split(pg_temp.q('SELECT id FROM public.revenue_kpis WHERE store_id=''54e7b1bc-f6f9-496b-9cab-fd12bb207316'' AND month=''2027-06''')::uuid,'[{"employee_id":"88755c7d-79ba-4c0f-9023-732d02c6239e","amount":100}]'::jsonb,false)::text$$,'error:không được chia');
SELECT pg_temp.t('R4 partner not in pool','M',$$SELECT public.brewsip_kpi_save_split(pg_temp.q('SELECT id FROM public.revenue_kpis WHERE store_id=''54e7b1bc-f6f9-496b-9cab-fd12bb207316'' AND month=''2027-06''')::uuid,'[{"employee_id":"c2a63dc9-fb18-4211-8a55-ab5d816f217a","amount":100}]'::jsonb,false)::text$$,'error:không được chia');
SELECT pg_temp.t('R4 eligible flag','M',$$SELECT string_agg((x->>'eligible'),',' ORDER BY x->>'full_name') FROM jsonb_array_elements(public.brewsip_kpi_month('2027-06','54e7b1bc-f6f9-496b-9cab-fd12bb207316')->0->'staff') x WHERE x->>'employee_id' IN ('58ef1097-5ef7-4d2a-a145-21abe897c1f1','65bd9c9c-455c-418f-a195-aa8cae569e61')$$,'true,false');
SELECT pg_temp.t('Split to staff + SL','M',$$SELECT public.brewsip_kpi_save_split(pg_temp.q('SELECT id FROM public.revenue_kpis WHERE store_id=''54e7b1bc-f6f9-496b-9cab-fd12bb207316'' AND month=''2027-06''')::uuid,'[{"employee_id":"65bd9c9c-455c-418f-a195-aa8cae569e61","amount":1200000},{"employee_id":"27de26a9-4df5-43be-82b1-cde7598ae0dd","amount":800000}]'::jsonb,true)::text$$,'');
SELECT pg_temp.t('OP rejects split','OP',$$SELECT public.brewsip_kpi_decide_split(pg_temp.q('SELECT id FROM public.revenue_kpis WHERE store_id=''54e7b1bc-f6f9-496b-9cab-fd12bb207316'' AND month=''2027-06''')::uuid,'reject','QA chia lại')::text$$,'');
SELECT pg_temp.t('Manager resubmits split','M',$$SELECT public.brewsip_kpi_save_split(pg_temp.q('SELECT id FROM public.revenue_kpis WHERE store_id=''54e7b1bc-f6f9-496b-9cab-fd12bb207316'' AND month=''2027-06''')::uuid,'[{"employee_id":"65bd9c9c-455c-418f-a195-aa8cae569e61","amount":1100000},{"employee_id":"27de26a9-4df5-43be-82b1-cde7598ae0dd","amount":900000}]'::jsonb,true)::text$$,'');
SELECT pg_temp.t('OP approves split','OP',$$SELECT public.brewsip_kpi_decide_split(pg_temp.q('SELECT id FROM public.revenue_kpis WHERE store_id=''54e7b1bc-f6f9-496b-9cab-fd12bb207316'' AND month=''2027-06''')::uuid,'approve',NULL)::text$$,'');
SELECT pg_temp.t('L2 SL sees only own share','SL',$$SELECT string_agg(x->>'amount',',') FROM jsonb_array_elements(public.brewsip_kpi_month('2027-06','54e7b1bc-f6f9-496b-9cab-fd12bb207316')->0->'shares') x$$,'900000');
SELECT pg_temp.t('L2 staff sees only own share','S',$$SELECT string_agg(x->>'amount',',') FROM jsonb_array_elements(public.brewsip_kpi_month('2027-06','54e7b1bc-f6f9-496b-9cab-fd12bb207316')->0->'shares') x$$,'1100000');
SELECT pg_temp.t('L2 staff2 (not in split) sees none','S2',$$SELECT jsonb_array_length(public.brewsip_kpi_month('2027-06','54e7b1bc-f6f9-496b-9cab-fd12bb207316')->0->'shares')$$,'0');
SELECT pg_temp.t('N5 own bonus history','S',$$SELECT (SELECT x->>'amount' FROM jsonb_array_elements(public.brewsip_my_bonus_history()) x WHERE x->>'month'='2027-06')$$,'1100000');
SELECT pg_temp.t('L4 split role recorded','M',$$SELECT public.brewsip_kpi_month('2027-06','54e7b1bc-f6f9-496b-9cab-fd12bb207316')->0->'kpi'->>'split_decided_role'$$,'operating_partner');
-- Training
SELECT pg_temp.t('Author OP cannot return own material','OP',$$SELECT public.brewsip_training_decide('d1411c8c-7a78-4609-9b9b-689f84347479','request_changes','x')::text$$,'error');
SELECT pg_temp.t('Manager (no delegation) cannot return','M',$$SELECT public.brewsip_training_decide('d1411c8c-7a78-4609-9b9b-689f84347479','reject','x')::text$$,'error');
SELECT pg_temp.t('Return needs reason','O',$$SELECT public.brewsip_training_decide('d1411c8c-7a78-4609-9b9b-689f84347479','request_changes','')::text$$,'error');
SELECT pg_temp.t('Owner requests changes','O',$$SELECT public.brewsip_training_decide('d1411c8c-7a78-4609-9b9b-689f84347479','request_changes','QA: thêm ảnh')::text$$,'');
SELECT pg_temp.t('Status + reason stored','OP',$$SELECT status||'/'||review_note FROM public.training_materials WHERE id='d1411c8c-7a78-4609-9b9b-689f84347479'$$,'changes_requested/QA: thêm ảnh');
SELECT pg_temp.t('Author resubmits','OP',$$WITH u AS (UPDATE public.training_materials SET status='review', body=coalesce(body,'')||' (sửa)' WHERE id='d1411c8c-7a78-4609-9b9b-689f84347479' RETURNING status) SELECT status FROM u$$,'review');
SELECT pg_temp.t('Owner publishes','O',$$WITH u AS (UPDATE public.training_materials SET status='published' WHERE id='d1411c8c-7a78-4609-9b9b-689f84347479' RETURNING status) SELECT status FROM u$$,'published');
-- Violations
SELECT pg_temp.t('SL cannot report manager','SL',$$WITH i AS (INSERT INTO public.violation_records(employee_id,store_id,violation_rule_id,incident_date,description,rule_snapshot) VALUES('88755c7d-79ba-4c0f-9023-732d02c6239e','54e7b1bc-f6f9-496b-9cab-fd12bb207316','a19f5511-ffe4-4d33-8310-4487b8e115c9',current_date,'QA','{}') RETURNING 1) SELECT count(*) FROM i$$,'error:Cấp dưới');
SELECT pg_temp.t('Manager cannot report OP','M',$$WITH i AS (INSERT INTO public.violation_records(employee_id,store_id,violation_rule_id,incident_date,description,rule_snapshot) VALUES('58ef1097-5ef7-4d2a-a145-21abe897c1f1','54e7b1bc-f6f9-496b-9cab-fd12bb207316','a19f5511-ffe4-4d33-8310-4487b8e115c9',current_date,'QA','{}') RETURNING 1) SELECT count(*) FROM i$$,'error:Cấp dưới');
SELECT pg_temp.t('SL reports staff','SL',$$WITH i AS (INSERT INTO public.violation_records(employee_id,store_id,violation_rule_id,incident_date,description,rule_snapshot) VALUES('65bd9c9c-455c-418f-a195-aa8cae569e61','54e7b1bc-f6f9-496b-9cab-fd12bb207316','a19f5511-ffe4-4d33-8310-4487b8e115c9',current_date,'QA','{}') RETURNING 1) SELECT count(*) FROM i$$,'1');
SELECT pg_temp.t('Reportable list for SL excludes manager','SL',$$SELECT count(*) FROM public.brewsip_reportable_employees('54e7b1bc-f6f9-496b-9cab-fd12bb207316') r WHERE r='88755c7d-79ba-4c0f-9023-732d02c6239e'$$,'0');
SELECT pg_temp.t('Owner reports anyone','O',$$WITH i AS (INSERT INTO public.violation_records(employee_id,store_id,violation_rule_id,incident_date,description,rule_snapshot) VALUES('58ef1097-5ef7-4d2a-a145-21abe897c1f1','54e7b1bc-f6f9-496b-9cab-fd12bb207316','a19f5511-ffe4-4d33-8310-4487b8e115c9',current_date,'QA','{}') RETURNING 1) SELECT count(*) FROM i$$,'1');
-- Checklist (N4)
SELECT pg_temp.t('Staff opens run','S',$$WITH i AS (INSERT INTO public.checklist_shift_runs(store_id,template_id,run_date,shift,kind,template_snapshot,created_by,template_version_id) VALUES('54e7b1bc-f6f9-496b-9cab-fd12bb207316','a8b41657-afac-472f-a47c-e2b714ac338f','2027-01-05','QA','opening','{}',gen_random_uuid(),gen_random_uuid()) RETURNING 1) SELECT count(*) FROM i$$,'1');
SELECT pg_temp.t('Staff cannot close shift','S',$$WITH u AS (UPDATE public.checklist_shift_runs SET status='completed' WHERE run_date='2027-01-05' AND shift='QA' RETURNING 1) SELECT count(*) FROM u$$,'error:đóng ca');
SELECT pg_temp.t('SL close reaches item check','SL',$$WITH u AS (UPDATE public.checklist_shift_runs SET status='completed' WHERE run_date='2027-01-05' AND shift='QA' RETURNING 1) SELECT count(*) FROM u$$,'error:Mandatory');
-- Names
SELECT pg_temp.t('Owner name visible to staff','S',$$SELECT full_name FROM public.brewsip_person_names(ARRAY['e76e71c2-466c-49cd-b44f-1d09723b0544']::uuid[])$$,'Chủ thương hiệu');

SELECT count(*) FILTER (WHERE pass) AS passed, count(*) AS total,
  string_agg(n||' '||name||' ['||who||'] expect '||expect||' got '||got, E'\n') FILTER (WHERE NOT pass) AS failures FROM _r;
ROLLBACK;
