# Staging acceptance (V1 01–06)

`staging-rls-acceptance.sql` runs 183 permission checks (V1 01–11b) as real API roles (`authenticated`/`anon` with a JWT `sub`) inside one transaction and ends with `ROLLBACK`, so no fixture survives. Staging only.

Result on Staging, 2026-12-10: 103/103 as expected (75 for 01–06, 28 for 07 Xét tăng lương). Covers 5 roles (Owner, Partner, Manager, Shift Leader, Staff), 2 stores, a multi-store user, a role-less user, a locked account, an inactive store and anon: store/employee visibility, self-promotion, last Owner, salary visibility/writes, training authoring/visibility/acknowledgment, checklist runs/mandatory items/immutability, violation rules/report/approval/immutability, KPI and monthly reviews, private Storage upload/read/delete.

Notes: a Shift Leader approving a violation is silently filtered by RLS (0 rows) rather than raising; direct Storage deletes are refused by Supabase itself.

## Staging build

`vite build --mode staging` (or `vite dev --mode staging`) reads `.env.staging`: the browser signs in against Staging through `src/lib/staging-client.ts`; the Lovable-generated Production client is unchanged and a normal build never loads the Staging client. The host must also provide `BREWSIP_STAGING_URL` and `BREWSIP_STAGING_PUBLISHABLE_KEY` to the server (and `BREWSIP_STAGING_SERVICE_ROLE_KEY` as a secret, only for Owner invitations).
