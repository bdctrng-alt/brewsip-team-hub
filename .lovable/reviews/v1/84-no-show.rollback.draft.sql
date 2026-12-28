-- Rollback for 84. Marks on shifts are lost; violations already filed and the two rules stay (switch them off in Vi phạm → Quy định).
BEGIN;
DO $do$ DECLARE x record; d text; BEGIN
  FOR x IN SELECT * FROM (VALUES
    ('public.brewsip_attendance_day(uuid,date)', $b$ 'no_show', private.v1_no_show_json(a),$b$, ''),
    ('public.brewsip_approval_inbox()', $b$ AND a.no_show_violation_id IS NULL$b$, ''),
    ('public.brewsip_violation_cancel(uuid,text,timestamptz)', $b$ UPDATE public.schedule_assignments SET leave_reason=left('Chấp nhận giải trình: ' || why, 500), leave_by=auth.uid(), leave_at=now()
 WHERE no_show_violation_id=v.id;
$b$, ''),
    ('private.v1_raise_suggest(uuid,jsonb)', $b$         WHEN ns.b IS NOT NULL THEN jsonb_build_object('level', 'none', 'no_show', ns.b, 'missing', jsonb_build_array(
           format('Tự ý bỏ ca 2 lần trong 3 tháng (%s và %s): chưa gợi ý tăng lương đến hết %s',
             to_char((ns.b->>'before')::date,'DD/MM/YYYY'), to_char((ns.b->>'last')::date,'DD/MM/YYYY'), to_char((ns.b->>'until')::date,'DD/MM/YYYY'))))
$b$, ''),
    ('private.v1_raise_suggest(uuid,jsonb)', $b$  CROSS JOIN LATERAL (SELECT private.v1_no_show_block(e.id) AS b) ns
$b$, ''),
    ('public.brewsip_raise_settings_save(jsonb)', $b$no_show_months=coalesce((_s->>'no_show_months')::int, no_show_months), $b$, '')
  ) AS t(fn, a, b) LOOP
    d := pg_get_functiondef(x.fn::regprocedure);
    IF length(d) - length(replace(d, x.a, '')) <> length(x.a) THEN RAISE EXCEPTION '84 rollback: % is not the expected version', x.fn; END IF;
    EXECUTE replace(d, x.a, x.b);
  END LOOP;
END $do$;
DROP TRIGGER trg_no_show_shift ON public.schedule_assignments;
DROP TRIGGER trg_no_show_punched ON public.attendance_records;
DROP FUNCTION public.brewsip_attendance_no_show(uuid,boolean,text), private.v1_no_show_json(public.schedule_assignments), private.v1_no_show_punched(),
  private.v1_no_show_shift(), private.v1_no_show_drop(uuid,uuid,text), private.v1_no_show_block(uuid), private.v1_no_show_rule(uuid,boolean),
  private.v1_no_show_repeat(uuid,date), private.v1_no_show_days(uuid), private.v1_no_show_window();
ALTER TABLE public.schedule_assignments DROP COLUMN no_show_violation_id, DROP COLUMN no_show_note, DROP COLUMN no_show_by, DROP COLUMN no_show_at;
ALTER TABLE public.raise_settings DROP COLUMN no_show_months;
NOTIFY pgrst, 'reload schema';
COMMIT;
