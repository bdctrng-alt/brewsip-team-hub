-- Raise suggestion levels (SQL 88). Pure rule on made-up months, then the late count from real rows. Clock: 23/12/2026.
create function pg_temp.lv(kpis numeric[], late int default 0, own int default 0, vio int default 0) returns text language sql as $$
  select private.v1_raise_level((select jsonb_agg(jsonb_build_object('month', to_char(date '2026-12-01' - make_interval(months => o::int), 'YYYY-MM'),
      'done', true, 'kpi', k, 'hours', 210, 'violations', vio, 'late', late, 'self_mistakes', own) order by o) from unnest(kpis) with ordinality q(k,o)),
    null, true, (select to_jsonb(s) from raise_settings s)) #>> '{level}' $$;
delete from raise_settings where true;
insert into raise_settings(levels,full_time_hours,part_time_hours) values ('[
  {"key":"excellent","months":2,"avg_min":100,"month_min":100,"max_violations":0,"max_late":2,"max_self":1,"hourly_add":3000,"base_pct":12},
  {"key":"very_good","months":4,"avg_min":95,"month_min":90,"max_violations":null,"max_late":null,"max_self":null,"hourly_add":2000,"base_pct":8},
  {"key":"good","months":6,"avg_min":92,"month_min":85,"max_violations":null,"max_late":null,"max_self":null,"hourly_add":1000,"base_pct":4}]',200,100);
select t('100 points for two months = Xuất sắc', pg_temp.lv('{101,100}')='excellent');
select t('99 is not enough', pg_temp.lv('{105,99}')='none');
select t('2 late arrivals a month still pass', pg_temp.lv('{101,101}',2)='excellent');
select t('3 late arrivals do not', pg_temp.lv('{101,101}',3)='none');
select t('2 own-reported mistakes do not', pg_temp.lv('{101,101}',0,2)='none');
select t('a violation does not', pg_temp.lv('{101,101}',0,0,1)='none');
select t('often late but good: Rất tốt only after 4 months', pg_temp.lv('{99,99,100}',5)='none' and pg_temp.lv('{99,99,100,99}',5)='very_good');
select t('Tốt takes 6 months', pg_temp.lv('{93,92,93,92,93}')='none' and pg_temp.lv('{93,92,93,92,93,92}')='good');
set session_replication_role=replica;
insert into stores(id,store_code,store_name) values(u(991),'RL','RL');
insert into employees(id,employee_code,full_name,store_id,employment_type) values(u(191),'E191','N191',u(991),'full_time');
insert into attendance_records(employee_id,store_id,work_date,check_in_at,sched_start,sched_end,late_status,late_asked)
select u(191),u(991),date '2026-11-01'+n,((date '2026-11-01'+n)::text||' 07:'||mi||'+07')::timestamptz,'07:00','12:00',st,ask
from (values (1,'20','excused','early'),(2,'20','unexcused','none'),(3,'20',null,null),(4,'10',null,null),(5,'20','excused',null)) v(n,mi,st,ask);
set session_replication_role=origin;
select t('late: asked ahead, not asked and unmarked count; 10 minutes and a genuine reason do not',
  (select x->>'late' from private.v1_raise_months(u(991),u(191)) m, jsonb_array_elements(m.months) x where x->>'month'='2026-11')='3');
create or replace function pg_temp.save(l jsonb) returns text language plpgsql as $$ begin perform act(1);
  return err(format('select brewsip_raise_settings_save(%L)', (select jsonb_build_object('levels',l,'full_time_hours',200,'part_time_hours',100)))); end $$;
select t('an older app keeps the new limits', pg_temp.save((select jsonb_agg(x-'max_late'-'max_self') from raise_settings, jsonb_array_elements(levels) x))='NO ERROR');
select t('… still 2', (select levels->0->>'max_late' from raise_settings)='2');
select t('blank removes a limit', pg_temp.save((select jsonb_agg(x||'{"max_late":null}') from raise_settings, jsonb_array_elements(levels) x))='NO ERROR');
select t('… gone', (select levels->0->>'max_late' from raise_settings) is null);
-- At least 4 months between two raises (SQL 94). Clock: 23/12/2026.
create function pg_temp.sg(d date) returns jsonb language plpgsql set session_replication_role=replica as $$ begin
  update raise_proposals set effective_date=d where employee_id=u(191);
  return private.v1_raise_suggest(u(191),(select jsonb_agg(jsonb_build_object('month', to_char(date '2026-12-01' - make_interval(months => o), 'YYYY-MM'),
    'done', true, 'kpi', 101, 'hours', 210, 'violations', 0, 'late', 0, 'self_mistakes', 0) order by o) from generate_series(1,6) o)); end $$;
select t('no raise yet: 2 months are enough', pg_temp.sg(null)->>'level'='excellent');
set session_replication_role=replica;
insert into raise_proposals(employee_id,store_id,employee_name,proposed_by,proposed_hourly_rate,reason,facts,status,effective_date,decided_at) values(u(191),u(991),'N191',u(1),28000,'x','{}','approved','2026-09-01','2026-09-01');
set session_replication_role=origin;
select t('raised 24/08: not on 23/12', s->>'level'='none' and s->'missing'->>0 like '%24/08/2026%4 tháng%24/12/2026%') from pg_temp.sg('2026-08-24') s;
select t('raised 23/08: again from 23/12', pg_temp.sg('2026-08-23')->>'level'='excellent');
select t('gap saved as 0 = no waiting '||e, e='NO ERROR') from err($$select brewsip_raise_settings_save((select to_jsonb(s)||'{"gap_months":0}' from raise_settings s))$$) e;
select t('… excellent again after 2 full months', pg_temp.sg('2026-10-01')->>'level'='excellent');
select t('an older app keeps the gap', pg_temp.save((select levels from raise_settings))='NO ERROR' and (select gap_months from raise_settings)=0);
select 'done raise-levels';
