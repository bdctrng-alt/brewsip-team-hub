-- Every shift both stores really have, leaving at its end, alone and next to every one or two colleagues (Owner 2026-12-24).
-- db-tests/shifts.sh runs this once per clock time; whoever ends a minute ago is the one leaving. Prints one line per shift with what is wrong.
-- The expected answer is worked out here from the plain rules, not with the functions under test.
set session_replication_role=replica;
insert into auth.users(id) select u(g) from generate_series(31,35) g; insert into profiles(id,full_name) select u(g),'P'||g from generate_series(31,35) g on conflict do nothing;
insert into stores(id,store_code,store_name) values(u(921),'STORE-TP','TP'),(u(922),'STORE-CL','CL');
insert into employees(id,employee_code,full_name,store_id,user_id,employment_type) select u(100+g),'E'||g,'N'||g,u(921),u(g),'full_time' from generate_series(31,35) g;
insert into employee_store_links(employee_id,store_id,position,is_active,updated_by) select u(100+g),u(922),'Barista',true,u(1) from generate_series(31,35) g;
insert into user_store_access(user_id,store_id,role) select u(g),s,case g when 35 then 'manager' else 'staff' end::app_role from generate_series(31,35) g, unnest(array[u(921),u(922)]) s;
insert into kiosk_devices(id,store_id,name,token_hash,code_key,created_by) values(u(99921),u(921),'q','s1','key',u(1)),(u(99922),u(922),'q','s2','key',u(1));
insert into schedule_weeks(id,store_id,week_start,status) values(u(90721),u(921),'2026-12-21','published'),(u(90722),u(922),'2026-12-21','published');
select always_manned(90721,921), always_manned(90722,922); -- 121: work left by ca sáng needs a ca sáng
insert into shift_types(store_id,name,start_time,end_time) select u(921),n,a::time,b::time from (values ('Ca Sáng','07:00','12:00'),('8h - 12h','08:00','12:00'),('Full sáng','07:00','15:00'),('Gãy','08:00','15:00'),
  ('Hành Chính','08:00','16:00'),('Ca Chiều','12:00','18:00'),('Full tối','15:00','23:00'),('Ca Tối','18:00','23:00')) v(n,a,b);
insert into shift_types(store_id,name,start_time,end_time) select u(922),n,a::time,b::time from (values ('Ca Sáng 7','07:00','12:00'),('Ca Sáng 8','08:00','12:00'),('Full sáng','07:00','14:30'),('HT Sáng','08:00','14:30'),
  ('Hành Chính','08:00','16:00'),('Ca Chiều 4','12:00','16:00'),('Ca Chiều 5','12:00','17:00'),('HT Trưa','12:00','19:00'),('HT Chiều','14:30','19:00'),('Full tối','14:30','22:00'),('Ca Tối 5','17:00','22:00'),('Ca Tối 6','18:00','22:00')) v(n,a,b);
set session_replication_role=origin;
select act(1);
insert into checklist_templates(id,store_id,name,kind,slot,items)
  select gen_random_uuid(),s,x,'shift',x,jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'label',x,'required',true,'evidence_required',false),jsonb_build_object('id',gen_random_uuid(),'label',x||' riêng','required',true,'evidence_required',false,'assignee',u(131)))
    from unnest(array[u(921),u(922)]) s, unnest(array['morning','afternoon','evening']) x;
-- set up long ago, not after the shifts of today
set session_replication_role=replica; update checklist_templates set updated_at='2026-12-01' where store_id in (u(921),u(922)); set session_replication_role=origin;
create type slot_t as (n text, i int, a time, b time);
create function slots_of(cl boolean) returns setof slot_t language sql as $$ select * from (values ('morning',1,'07:00'::time,'12:00'::time),('afternoon',2,'12:00'::time,case when cl then '17:00'::time else '18:00' end),('evening',3,case when cl then '17:00'::time else '18:00' end,case when cl then '22:00'::time else '23:00' end)) v $$;
create function covers(s shift_types, x slot_t) returns boolean language sql as $$ select least(s.end_time,x.b)-greatest(s.start_time,x.a)>=interval '30 minutes' $$;
create function put(p int, s shift_types, t time) returns void language plpgsql as $$ declare i uuid:=gen_random_uuid(); begin
  insert into schedule_assignments(id,week_id,store_id,employee_id,work_date,shift_type_id,shift_name,start_time,end_time,assigned_by) values(i,(select id from schedule_weeks where store_id=s.store_id),s.store_id,u(100+p),'2026-12-23',s.id,s.name,s.start_time,s.end_time,u(35));
  if s.start_time<t then insert into attendance_records(store_id,employee_id,work_date,assignment_id,shift_name,sched_start,sched_end,check_in_at,in_source) values(s.store_id,u(100+p),'2026-12-23',i,s.name,s.start_time,s.end_time,private.v1_vn_ts('2026-12-23',s.start_time),'qr'); end if; end $$;
create temp table res(store text, leaver text, mates text, asked text, want text, moved int, want_moved int, help text, want_help text);
do $$ declare st uuid; cl boolean; t time:=(now() at time zone 'Asia/Ho_Chi_Minh')::time; x shift_types; y shift_types; z shift_types; c text; j jsonb; r jsonb; ask text; want text; mv int; wm int; hp text; wh text; tk uuid; none_y boolean; none_z boolean;
begin
 for st in select unnest(array[u(921),u(922)]) loop cl:=st=u(922);
  for x in select * from shift_types where store_id=st and end_time<=t and end_time>t-interval '5 minutes' loop
   for y in select (q).* from (select null::shift_types as q union all select s from shift_types s where s.store_id=st and s.end_time>t-interval '5 minutes') w loop
    for z in select (q).* from (select null::shift_types as q union all select s from shift_types s where s.store_id=st and s.end_time>t-interval '5 minutes' and s.name>=y.name) w loop
     continue when y.id is null and z.id is not null;
     begin
      perform put(31,x,t); if y.id is not null then perform put(32,y,t); end if; if z.id is not null then perform put(33,z,t); end if;
      -- expected: work given to X, shared work nobody else of that shift is still in for (over), or that nobody is left for (still running)
      select coalesce(string_agg(l,', ' order by i,l),'-') into want from (
        select s.i,s.n||' riêng' l from slots_of(cl) s where covers(x,s) union all
        select s.i,s.n from slots_of(cl) s where covers(x,s) and not exists(select 1 from unnest(array[y,z]) m where m.id is not null and case
          when s.b<=t then covers(m,s) and m.end_time>t
          else (m.start_time<t) or least(m.end_time,s.b)-m.start_time>=interval '30 minutes' and m.start_time<s.b end)) w;
      wm:=case when exists(select 1 from slots_of(cl) s where s.a<t and s.b>t and want ~ (s.n||'(,|$)') ) then 1 else 0 end;
      perform act(31); c:=concat_ws('.',case when cl then u(99922) else u(99921) end,private.v1_qr_window(now()),private.v1_qr_sig('key',case when cl then u(99922) else u(99921) end,private.v1_qr_window(now())));
      j:=brewsip_attendance_scan(c)->'leaving'->'tasks';
      select coalesce(string_agg(v->>'label',', ' order by o),'-') into ask from jsonb_array_elements(j) with ordinality q(v,o);
      -- a colleague of the running shift does the shared work of each shift that is over, before X leaves: always offered to Quản lý as chủ động.
      -- Not after closing: there is no next shift that evening.
      hp:=''; wh:='';
      begin
        insert into attendance_records(store_id,employee_id,work_date,check_in_at,in_source) values(st,u(134),'2026-12-23',now()-interval '1 minute','qr'); perform act(34);
        for tk in select k.id from checklist_tasks k, slots_of(cl) s where k.store_id=st and k.origin_date='2026-12-23' and k.label=s.n and s.b<=t order by s.i loop
          perform brewsip_checklist_act(tk,'done','{}');
          select hp||k.review_status||' '||exists(select 1 from private.v1_cl_helped(st,'2026-12-23','2026-12-23') h where h.task_id=k.id)||';' into hp from checklist_tasks k where k.id=tk;
        end loop;
        select coalesce(string_agg(case when exists(select 1 from unnest(array[y,z]) m where m.id is not null and covers(m,s) and m.start_time<t and m.end_time>t) then 'none true;' when s.i=3 then 'pending false;' else 'pending true;' end,'' order by s.i),'') into wh from slots_of(cl) s where s.b<=t;
        raise exception 'UNDO';
      exception when raise_exception then if sqlerrm<>'UNDO' then hp:=sqlerrm; end if; end;
      perform act(31);
      r:=brewsip_attendance_punch(c,'out','về',(select coalesce(jsonb_agg(jsonb_build_object('task',v->'id','reason','busy')),'[]') from jsonb_array_elements(j) v));
      mv:=(select count(*) from checklist_tasks k, slots_of(cl) s where k.store_id=st and k.label=s.n and s.a<t and s.b>t and k.carry_count=1);
      raise exception 'UNDO';
     exception when raise_exception then if sqlerrm<>'UNDO' then ask:=sqlerrm; end if; end;
     insert into res values(case when cl then 'CL' else 'TP' end,x.name,concat_ws(' + ',y.name,z.name),ask,want,mv,wm,hp,wh);
    end loop;
   end loop;
  end loop;
 end loop; end $$;
select case when bool_and(asked=want and moved=want_moved and help=want_help) then 'ok   ' else 'FAIL ' end||to_char(now() at time zone 'Asia/Ho_Chi_Minh','HH24:MI')||' '||store||' '||leaver||': '||count(*)||' tổ hợp' ||coalesce('; sai: '||string_agg('['||mates||'] hỏi '||asked||' cần '||want||' chuyển '||moved||'/'||want_moved||' đỡ '||help||'/'||want_help,' | ') filter(where not(asked=want and moved=want_moved and help=want_help)),'') from res group by store,leaver;
\if :{?show}
select * from res order by 1,2,3;
\endif
select 'done shifts';
