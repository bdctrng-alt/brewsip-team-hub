-- 120: the month's revenue fund follows the tiers typed with the monthly target (Owner 2027-01-01: "tối đa là 2 triệu, còn các mốc
-- thấp hơn thì chia theo tỷ lệ"). Before, the amounts typed on the tiers were only shown; the sheet always paid bonus_settings.revenue_fund at 100%.
-- * private.v1_tier_fund: the best amount among the tiers reached, never more than bonus_settings.revenue_fund (2.000.000đ).
--   No approved target, or no amount typed on any tier: as before, the whole fund at 100% of the target and nothing below.
-- * v1_bonus_compute uses it from 01/2027; settings in the sheet also carry revenue_fund_month (the fund really split that month).
--   Split between people, revenue_reached (= 100% of the target) and the months of 2026 do not change. Sheets already sent are not touched.
-- * brewsip_kpi_month: every store also gets revenue_max, the ceiling the target form shows.
-- Both functions are patched in place. Runs after 114. Rollback: 120-revenue-tier-fund.rollback.draft.sql
BEGIN;
CREATE FUNCTION private.v1_tier_fund(_target numeric, _actual numeric, _tiers jsonb, _max numeric) RETURNS numeric
LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
  SELECT CASE WHEN _actual IS NULL OR _target IS NULL OR _target <= 0 THEN 0
    WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(_tiers, '[]'::jsonb)) t WHERE (t->>'pool')::numeric > 0) THEN
      least(_max, coalesce((SELECT max((t->>'pool')::numeric) FROM jsonb_array_elements(_tiers) t
        WHERE _actual * 100 >= (t->>'percent')::numeric * _target), 0))
    WHEN _actual >= _target THEN _max ELSE 0 END
$$;
REVOKE ALL ON FUNCTION private.v1_tier_fund(numeric, numeric, jsonb, numeric) FROM PUBLIC, anon, authenticated, service_role;

DO $patch$
DECLARE d text; n text;
BEGIN
  d := pg_get_functiondef('private.v1_bonus_compute(uuid,text)'::regprocedure);
  n := replace(d, $a$  rev_fund := CASE WHEN reached THEN (cfg->>'revenue_fund')::numeric ELSE 0 END;
$a$, $b$  -- 120: from 2027 the fund is the amount of the best tier reached, at most revenue_fund.
  rev_fund := CASE WHEN d0 >= DATE '2027-01-01' THEN private.v1_tier_fund(target, actual,
                     CASE WHEN k.target_status='approved' THEN k.tiers END, (cfg->>'revenue_fund')::numeric)
                   WHEN reached THEN (cfg->>'revenue_fund')::numeric ELSE 0 END;
  cfg := cfg || jsonb_build_object('revenue_fund_month', rev_fund);
$b$);
  IF n = d THEN RAISE EXCEPTION '120: v1_bonus_compute is not the version expected'; END IF;
  EXECUTE n;
  d := pg_get_functiondef('public.brewsip_kpi_month(text,uuid)'::regprocedure);
  n := replace(d, $a$    'can_approve', private.v1_can_approve(v.id),
$a$, $b$    'can_approve', private.v1_can_approve(v.id),
    'revenue_max', (private.v1_bonus_settings(v.id, _month)->>'revenue_fund')::numeric,
$b$);
  IF n = d THEN RAISE EXCEPTION '120: brewsip_kpi_month is not the version expected'; END IF;
  EXECUTE n;
END $patch$;
COMMIT;
