-- Lower coefficients below 90 points from 01/2027 (SQL 91); 2026 keeps the old scale.
update bonus_settings set attendance_fund = 0, performance_fund = 1000000, coef_bands = '[{"min":105,"coef":1.1},{"min":95,"coef":1},{"min":90,"coef":0.95},{"min":80,"coef":0.75},{"min":70,"coef":0.55},{"min":60,"coef":0.35}]' where true;
select t('new rows start with the new scale', (select column_default from information_schema.columns where table_name='bonus_settings' and column_name='coef_bands') like '%0.75%0.55%0.35%');
create function pg_temp.c(m text) returns numeric[] language sql as $$
  select array_agg(private.v1_kpi_coef(s, private.v1_bonus_settings(u(995), m)->'coef_bands') order by s desc) from unnest('{105,95,90,89,80,79,70,69,60,59}'::numeric[]) s $$;
select t('January 2027 uses the new scale', pg_temp.c('2027-01')='{1.1,1,0.95,0.75,0.75,0.55,0.55,0.35,0.35,0}');
select t('December 2026 keeps the old one', pg_temp.c('2026-12')='{1.1,1,0.95,0.85,0.85,0.7,0.7,0.5,0.5,0}');
-- One person with 15 violation points (no checklist = 100) in each month: 85 points.
set session_replication_role=replica;
insert into stores(id,store_code,store_name) values(u(995),'CF','CF');
insert into employees(id,employee_code,full_name,store_id,employment_type,user_id) values(u(195),'E195','N195',u(995),'full_time',null);
insert into violation_records(store_id,employee_id,violation_rule_id,incident_date,status,rule_snapshot)
  select u(995),u(195),u(601),d,'approved','{"violation_name":"x","point_deduction":15}' from unnest('{2026-12-10,2027-01-10}'::date[]) d;
insert into monthly_timesheets(store_id,employee_id,month,hours,ot_hours,entered_by) values(u(995),u(195),'2026-12',200,0,u(4)),(u(995),u(195),'2027-01',200,0,u(4));
set session_replication_role=origin;
select t('85 points in '||m||' = '||c, (select x->>'kpi_score' from jsonb_array_elements(private.v1_kpi_people(u(995),m)) x)::numeric=85
  and (select x->>'coef' from jsonb_array_elements(private.v1_kpi_people(u(995),m)) x)::numeric=c
  and private.v1_bonus_compute(u(995),m)->'settings'->'coef_bands'=private.v1_bonus_settings(u(995),m)->'coef_bands')
  from (values ('2026-12',0.85),('2027-01',0.75)) v(m,c);
select t('nobody calls it directly', not has_function_privilege('authenticated','private.v1_bonus_settings(uuid,text)','execute'));
select t('separate attendance fund only before 2027 (92 then splits it, see split-fund.test)', private.v1_bonus_compute(u(995),'2026-12')->'settings'->>'attendance_fund'='1000000' and private.v1_bonus_compute(u(995),'2027-01')->'settings'->>'attendance_fund'='0');
select 'done coefficients';
