-- Rollback of 120: the fund is revenue_fund at 100% of the target again, whatever the tiers say.
BEGIN;
DO $patch$
DECLARE d text; n text;
BEGIN
  d := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure);
  n := replace(d, $b$  -- 120: from 2027 the fund is the amount of the best tier reached, at most revenue_fund.
  rev_fund := CASE WHEN d0 >= DATE '2027-01-01' THEN private.v1_tier_fund(target, actual,
                     CASE WHEN k.target_status='approved' THEN k.tiers END, (cfg->>'revenue_fund')::numeric)
                   WHEN reached THEN (cfg->>'revenue_fund')::numeric ELSE 0 END;
  cfg := cfg || jsonb_build_object('revenue_fund_month', rev_fund);
$b$, $a$  rev_fund := CASE WHEN reached THEN (cfg->>'revenue_fund')::numeric ELSE 0 END;
$a$);
  IF n = d THEN RAISE EXCEPTION '120 rollback: v1_bonus_compute is not the version expected'; END IF;
  EXECUTE n;
  d := pg_get_functiondef('public.brewsip_kpi_month(text,uuid)'::regprocedure);
  n := replace(d, $b$    'revenue_max', (private.v1_bonus_settings(v.id, _month)->>'revenue_fund')::numeric,
$b$, '');
  IF n = d THEN RAISE EXCEPTION '120 rollback: brewsip_kpi_month is not the version expected'; END IF;
  EXECUTE n;
END $patch$;
DROP FUNCTION private.v1_tier_fund(numeric, numeric, jsonb, numeric);
COMMIT;
