# Brewsip V1 — canonical manifest (NOT APPROVED FOR EXECUTION)

**Status 2026-12-10:** Phase 1 + last-owner guard + V1 01–07 + the three private buckets are applied on Staging and on Production (owner-approved, Production backed up first). Acceptance: `acceptance/staging-rls-acceptance.sql` and `acceptance/production-rls-acceptance.sql`, both 103/103 inside a rolled-back transaction. Service-role Part B was not run. The notes below describe the original preparation.

Repository-only preparation (original note). No database was queried or modified for this task. Production remains `aisvhznkfeyvwtzeekzp`; Staging is `tosgmbcoylnkkktkqtwp`. Do not run this manifest automatically or against Production.

## Canonical order (no duplicated Phase 1 SQL)

1. The two unchanged historical migrations under `supabase/migrations/`, in timestamp order, on a confirmed empty Staging only.
2. `../phase-1-security-migration.sql` remains the canonical RBAC/security base. Its mandatory approved TEMP role mapping must be supplied in the same connection and before its precheck. Do not infer roles from old global memberships. No automatic user/Owner creation or role mapping is part of V1.
3. `../phase-1-last-owner-guard.sql` remains the canonical Owner guard. There is no bootstrap step in the V1 migration set. If Staging has no active Owner, testing is blocked until the operator separately approves an existing-account/rights procedure.
4. `01-operational-foundation.draft.sql` is the canonical additive V1 draft: minimal ACL hardening, training and shared checklist schema, immutable history, audit, active-store policies and schema contract. Not a replacement for the security base or guard.
5. `02-training-checklist-versions.draft.sql` adds author metadata, immutable material/template snapshots, role assignments, stronger history/evidence guards and Staff participation in shared runs. Its preflight requires empty feature tables; a populated environment needs a separate reviewed backfill.
6. Provision private `brewsip-training` and `brewsip-checklists` through the Storage API on isolated Staging only. No bucket creation has been executed here. Then review `03-private-storage.draft.sql`, which rejects existing permissive Storage policies rather than silently removing them and installs the separate operations capability probe.
7. Review `04-violations-performance.draft.sql` (requires empty violation records or a separately verified historical snapshot import). Provision private `brewsip-violations` via Storage API: 10 MB max, JPEG/PNG/WebP only. Review `05-violation-private-storage.draft.sql`, which rejects unknown permissive Storage policies and installs capability 3. No bucket creation or SQL execution occurred.
8. `../phase-1-last-owner-tests.sql`, followed by `../phase-1-service-role-privileges.sql` (Part A read-only), plus the V1 acceptance matrix below.

Old review files are retained. `../security-migration.md` is superseded by the Phase 1 base; it must not be replayed. Bootstrap, archive, reset and rollback are separate approved operator actions, not migrations. Service-role Part B is NOT APPROVED and is excluded.

## Confirmed static blockers

- Phase 1 rollback compares raw `proacl` text after reconstructing effective grants. An originally NULL ACL can become an explicit default-equivalent ACL and fail the equality check (`phase-1-security-rollback.sql`, function restore and final assertions).
- Default privilege rollback does not reproduce every changed scope, absent entry and grant option exactly; no post-default-ACL drift snapshot exists. Runtime round-trip is unverified.
- The V1 additive draft requires its own tested rollback/ACL snapshot restore before approval. Never remove dependencies or weaken the base preflight to force rollback.
- Current browser auth remains connected to Production by instruction. V1 operations accept only verified Staging sessions and never fall back to Production. No working Staging session can be assumed. The unchanged current app is not an end-to-end V1 test environment.
- Private bucket provisioning and live Storage/RLS acceptance remain blocked by the no-remote-changes scope. Operational training/checklist code and separate Storage policy drafts are now prepared; secure Owner invitation remains outside this tranche. Violation/KPI code and SQL drafts are now prepared but blocked pending isolated Staging acceptance.

## Backup and rollback approval requirements

Before staging execution, capture a full logical dump (schema, rows, privileges, functions, triggers, policies, sequences, defaults), Auth configuration/users by supported export procedure, and Storage objects + policies separately. Verify the backup by restoring into a disposable isolated project. Record row counts, checksums, account identifiers and salary reconciliation securely; do not put private data in this repository.

Take a catalog snapshot covering effective ACLs (using `acldefault` for NULL), grant options, role membership, global/schema-specific default ACLs, owners and object definitions. Compare effective—not raw nullable—ACLs after restore. Snapshot post-migration ACLs too, so unexpected drift fails closed.

Unwind V1 feature policies/functions/triggers and any Owner-guard changes before attempting base rollback. Do not delete audit rows. Do not reset Staging or transfer bootstrap ownership implicitly. If membership or schema drift prevents the base rollback, stop and use separately approved rights reconciliation or the verified backup/PITR procedure. A destructive down script is intentionally not supplied as safe recovery.

## Separate Staging environment (operator only; not changed here)

Use an isolated checkout/app for testing; never edit this app's Production connection. Configure its browser `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY`, `VITE_SUPABASE_PROJECT_ID` for Staging, regenerate/verify its managed browser client (the current client embeds the Production URL, so environment variables alone are insufficient), and server `BREWSIP_STAGING_URL=https://tosgmbcoylnkkktkqtwp.supabase.co`, `BREWSIP_STAGING_PUBLISHABLE_KEY` with the Staging publishable key. No service-role key is needed for the prepared employee operations.

Do not set these server values in the current Production-connected app to simulate a test session. A Production JWT must be rejected by Staging getUser. V1 server requests are blocked before creating a client when the Staging URL/key are absent, mismatched or secret-key formatted.

## Acceptance before enabling the V1 contract

- 5 roles, two stores, multi-role user, role-less user, inactive user with still-valid JWT, inactive store; direct REST and server-function calls, not only hidden menus.
- Employee create without account; update; duplicate code; own-only Staff read; Shift Leader restricted colleague RPC; Manager cannot link login or move store; resigned preserves all history.
- Compensation: only Owner writes; Manager reads only with a flag at that store; Partner/Shift Leader/Staff denied even for own salary. No salary UI.
- Last Owner deletion/deactivation/reassignment, service-role INSERT/UPDATE, READ COMMITTED concurrent sessions and Auth delete lifecycle.
- Checklist shared-run uniqueness, valid snapshot items, actor attribution, mandatory-item rules and used-template immutability.
- Training draft/role/store visibility, archived-history preservation, self acknowledgments, forged actor and cross-store writes rejected.
- File controls remain behind the separate operations contract. Before enabling them, test private Storage reads, malformed/cross-store paths, mandatory real-object evidence, upload limits and signed URL expiry. Signed URLs are bearer links until their 60-second expiry, not immediately revocable access.
- Backup restore, rollback ACL/default ACL equality, audit retention and salary checksums.

## Delivery status

Prepared: centralized permission rules and tests; Staging-only server authorization and employee create/update/list/detail and status audit history with filters/pagination; basic dashboard counts/audit reads and genuine store list from verified access (no hardcoded stores); access-error gate; canonical additive schema draft.

Not verified against live Supabase: all RLS/CRUD/trigger/rollback/concurrency behavior. No migration is READY FOR PRODUCTION. Do not mark Staging-ready until the listed blockers are resolved.

## Local verification completed

- 43 unit/component tests pass, including unchanged invitation/recovery checks, 5-role permission decisions, no-Production client creation and employee form success/failure/resigned behavior.
- 12 browser checks pass using intercepted synthetic Supabase responses: login, refresh, two-tab invitation, completion and re-login, logout, recovery separation, mobile gate and absence of Production business requests. These are not real email or database acceptance tests.
- SQL grammar: 61 statements and 8 PL/pgSQL blocks parse locally. Parsing does not resolve relations, check privileges or exercise triggers.
- Latest platform TypeScript check: build OK. No production deployment build was run.
- Changed-file lint: 0 errors; two export/fast-refresh warnings in existing AuthProvider/StoreContext structure. Full repository lint fails with 451 formatting errors in generated integration files; those immutable files were not edited.
- Production client/config/env, generated database types, historical migrations and old review drafts are unchanged.

## Training and checklist tranche — repository-only delivery

### Web operations

`/dao-tao`: categories (create/edit/archive), material drafts/publication/archive, plain text content, HTTPS video links, private PDF/image/video upload, role targeting, ordering, current-revision acknowledgment and latest 100 personal completion records. One material is owned by one store; select that store to author it. Assignments follow the current revision and are generated transactionally from the parent role/status/order fields, not a second independently editable permissions system.

`/checklist-ca`: ordered UUID JSON items (equivalent to a normalized item table), required/evidence flags, activation, versioned editing, shared-run create/join, date/kind filters, contributor/time/note/evidence, and mandatory-rule finalization. Existing shared-run uniqueness excludes user and version. The detail polls every 15 seconds with a manual refresh button; no Realtime schema changes. Failed uploads/saves never show success.

All prepared server paths call the real caller-scoped Supabase/Storage APIs after `stagingCaller()` and operations contract 2. No mock source is installed in the app. Current Production browser sessions do not enable Staging operations. Keep the existing gate; tests with synthetic responses are not evidence of live CRUD.

### Private files

- Bucket `brewsip-training`: private, max 50 MB, allowed PDF, JPEG, PNG, WebP, MP4, WebM.
- Bucket `brewsip-checklists`: private, max 50 MB, allowed JPEG, PNG, WebP.
- Object key: `<store UUID>/materials/<material UUID>/<asset UUID>.<ext>` or `<store UUID>/runs/<run UUID>/<asset UUID>.<ext>`.
- Upload requires a saved material or an open run, plus verified store permissions. Record guards verify referenced Storage objects exist and belong to that record.
- No overwrite/delete policy: new asset keys preserve earlier versions and completed evidence. Removed attachments and failed/abandoned uploads may leave orphan objects; an approved retention/cleanup procedure is still needed.
- Historical completions retain text and attachment paths. Access to historical files still requires active current store access, not merely an old completion.

### Remaining acceptance and scope limits

No live Staging/Production SQL, bucket changes, account creation or deploy. No live CRUD, signed URL expiry, RLS/role matrix, concurrent SQL locks or backup/rollback acceptance was exercised. The SQL parser checks grammar only. Operations contract 2 is compatibility, not acceptance approval. Drafts are NOT READY FOR PRODUCTION.

Multi-store shared canonical training publication is not implemented: materials/categories are store-owned with role assignments in that store. Owner can manage each actual store; content is not silently duplicated. Old template versions remain in the database and used run snapshots; there is no independent template-version history browser. Employee names for contributors are not exposed through a new broad profiles policy; the current UI shows verified actor UUIDs. These are explicit remaining product limitations, not completed features.

### Checks for this tranche

- 78/78 unit and isolated server-client tests pass, including 26 new business-rule tests and 9 new server-path tests; all prior auth/employee tests rerun.
- 14 browser auth/gate checks pass on the current app (12 existing scenarios plus both new protected URLs). 11 module UI checks pass with intercepted synthetic same-origin server responses, including authoring, acknowledgment, version history, upload controls, shared-run participation/finalization and mobile layout. No mock data went to Supabase.
- New drafts parse: 02 has 50 SQL statements/4 PLpgSQL functions; 03 has 14 statements/1 PLpgSQL function. These are grammar checks, not database execution.
- Changed-file lint: 0 errors, 1 fast-refresh export warning. Latest platform typecheck: build OK. No deploy or production bundling run.


## Violation / KPI / monthly review tranche

Repository preparation only, NOT READY FOR PRODUCTION. Routes `/vi-pham`, `/kpi-thuong`, `/lich-su-danh-gia` and overview have real server-function paths, not runtime mock data. Missing Staging config or capability blocks requests; Production auth/config remains untouched.

- Store-owned violation rules: active Manager/Owner manages assigned stores; chain rules are Owner-only. Scope cannot change; version history is append-only. Existing shared rules are not silently copied to stores.
- Record facts, rule name/severity/points snapshot and terminal approved/rejected status are immutable. The original `guard_violation_record` and audit trigger remain; an additional guard narrows updates. Employee explanations are own/pending, compare expected timestamp, and append history. Only Manager/Owner decides with a reason; Shift Leader never approves.
- Private evidence uses new UUID names, signature/MIME/size checks in server code and bucket limits; attach RPC locks the record, verifies uploader-owned object, and advances the review token. No overwrite/delete paths. Signed URLs expire in 60 seconds, but are shareable bearer links until expiry.
- KPI filters dates (max 366 days), store and employee; server aggregation avoids fetching whole tables. Approved points come only from record snapshots. Team employee metrics are Manager/Partner/Owner; Staff and Shift Leader receive own personal metrics, plus permitted shared-store checklist measures.
- Shared runs have no individual assignment model: `checklist_assigned` is NULL, personal figures are response contributions, never personal compliance. This remains an explicit product limitation, not an inferred assignment.
- Training coverage is current role/assignment/revision coverage, independent of selected period. Historical completed count is acknowledged revisions in the selected period, using immutable completions even after archive/revision changes. Do not divide historical revision counts by current assignment count. A monthly review freezes both measures at save; it is not a reconstructed historical assignment ledger.
- Store violation totals use each record's original store; individual metrics use employee's currently authorized store, never leak a prior unauthorized store. Historical reviews authorize their own stored store scope, not current employee placement.
- Monthly review writes serialize on employee row, require the latest superseded ID and correction reason; preserve all revisions, reviewer, store/name and metrics snapshot. No update/delete grant.
- Rule/colleague selectors cap at 500 and require a narrower store for larger rosters. Records and reviews paginate; per-record event/evidence readers cap at 200/50. Audit actor display currently uses verified UUIDs, not resolved names.

### Acceptance still required on isolated Staging

Execute no SQL from this README automatically. After separate approval, verify five roles, two stores, inactive profile/JWT, direct RPC/REST/Storage calls, wrong-store rule/report/photo, Staff other-record access, forged actor fields, manager explanation impersonation, two-tab stale explanations, evidence-vs-approval race, approve/reject race, rule-edit vs report snapshot race, transferred employee store history, training archive/revision retention, simultaneous monthly corrections, signed-URL expiration, orphan upload handling, full backup restore and rollback/ACL round trip. No live CRUD, RLS, trigger, Storage or email tests were performed here. Existing rows without snapshots must stop preflight; do not backfill guessed historic values. Rule history begins at deployment/change; old audit data is retained, not misrepresented as newly captured versions.

## Owner Admin Center tranche (06) — repository-only, NOT APPROVED, never executed
Order: … → 05 → `06-admin-center.draft.sql`; inverse `06-admin-center.rollback.draft.sql` (fail-closed when invitations or multi-store links exist; keeps `audit_logs.reason`; never re-grants store DELETE).
- Stores: unique code (also case-insensitive index), no hard delete (privilege revoked + trigger), `updated_at` stale-write guard. Inactive stores refuse new assignments (trigger on user_store_access, employees, training_assignments, checklist_shift_runs, training_material_stores); SELECT policies switch from `v1_store_active` to `v1_store_readable` so history stays readable by role.
- Invitations: `account_invitations` with one open invitation per employee and per email; begin locks the employee row and reuses the open row; Auth user id recorded before linking; link failure → `link_failed` for retry; cancel never deletes Auth users/profiles and refuses accepted invitations. `employees.user_id` unique.
- Last Owner: Phase 1 `guard_last_owner` trigger stays authoritative; `brewsip_admin_set_owner` adds a transaction advisory lock, row locks on owner rows and READ COMMITTED check. Server check of active Owner is an extra layer only.
- Every admin RPC calls `private.v1_require_owner()`; contract 4 is a capability probe, not permission. Self-changes blocked in DB and server.
- Server needs `BREWSIP_STAGING_SERVICE_ROLE_KEY` (sb_secret_, server-only) solely for Auth Admin invite/getUserById; table writes stay caller-scoped RPC/RLS.
### Acceptance still required on Staging
Two-session last-owner race, invite/resend/cancel with real email, link-failure retry, inactive-store refusal, policy rewrite result (list `pg_policies` before/after), five roles × two stores, locked account with live JWT, rollback on a copy.

## Raise proposals tranche (07) — applied on Staging 2026-12-10
Order: … → 06 → `07-raise-proposals.draft.sql`. Rule chosen by the Owner: a store Manager proposes a new hourly/monthly pay with a reason; the page shows seniority, last raise, training, 90-day checklist contributions and the latest monthly review, never violations. Only an active Owner approves (writes `employee_compensation` in the same transaction) or rejects with a reason; the proposer or Owner may cancel a pending one. One pending proposal per employee; no self-proposals; table has no client grants (RPC only), current pay is masked unless `private.can_view_compensation`. Contract 5. Staging acceptance: 28 checks in `acceptance/staging-rls-acceptance.sql` (total 103/103).

## Employee profile tranche (08) — applied on Staging 2026-12-10
Order: … → 07 → `08-employee-profile.draft.sql`. Owner feedback after the first Production click-test: staff codes are generated automatically (`NV0001`, `NV0002`…, via `private.employee_code_seq` and the `trg_aa_employee_code` BEFORE INSERT trigger; a hand-typed code is kept), and `employees.date_of_birth` (nullable date) is added. Phone and position are required by the app form, not by the database, so older rows stay valid. The app reads `date_of_birth`, so apply 08 on a database before the app build that reads it goes live there.

## Revenue KPI & bonus tranche (09) — applied on Staging 2026-12-10
Order: … → 08 → `09-revenue-kpi-bonus.draft.sql`. Rule chosen by the Owner: each store has a monthly revenue target with tiers; each tier is one bonus pool for the whole store. A Partner (or the Owner) sets the target, the Owner approves (an Owner's own target is approved at once). Revenue is entered by hand (no POS) by a Partner, Manager or the Owner. A Manager or Partner splits the reached pool between active staff of that store (total ≤ pool); the Owner approves or returns it with a reason. Tables `revenue_kpis` and `revenue_bonus_shares` have no client grants (RPC only). `revenue_bonus_shares.deduction` is reserved for the later rule "violation points reduce each person's month-end bonus" and stays 0. Contract 6. Staging acceptance: 28 checks added to `acceptance/staging-rls-acceptance.sql`.

## Auto codes tranche (10) — applied on Staging 2026-12-10
Order: … → 09 → `10-auto-codes.draft.sql`. Owner feedback: violation rule codes are generated (`VP001`… via `private.rule_code_seq` / `trg_aa_rule_code`), and both staff codes and rule codes are locked after creation (`trg_lock_employee_code`, `trg_lock_rule_code`). The app never sends a code. 10 also redefines `brewsip_kpi_month` so each staff entry carries `birthday` (birth month = the KPI month) and `birth_day`; the app shows a 100.000 đ birthday bonus per person, separate from the revenue pool (Owner rule 2026-12-10).

## Six roles tranche (11a + 11b) — applied on Staging 2026-12-10

Order: … → 10 → `11a-operating-partner-role.draft.sql` (its own transaction: a new enum value cannot be used in the transaction that adds it) → `11b-six-role-permissions.draft.sql`. Owner rules (2026-12-10):

1. Owner sees every store; all other roles only their assigned stores.
2. Everyone sees their own salary, KPI and bonus, never other people's personal data.
3. Managers create training and KPI/bonus proposals; a superior approves before it applies (training status `review` = "Chờ duyệt").
4. Operating Partner (`operating_partner`) works like a store Manager and approves only where the Owner ticked "Ủy quyền phê duyệt" for that store (`user_store_access.can_approve`): training, violations, KPI target, bonus split. Raises stay Owner-only.
5. Nobody approves their own proposal (training, violations, raises, KPI target, split); approvals are recorded (`approved_by`/`approved_at`, decision columns, audit log).

Partner = view + propose KPI targets + propose raises; no revenue entry or split. Trưởng ca sees the store target (`view = leader`); Nhân viên sees only their own approved bonus and birthday bonus (`view = self`). New RPC `brewsip_admin_set_store_access(..., _can_approve, ...)`; the old `brewsip_admin_set_store_role` still works. Contracts: `brewsip_kpi_contract` = 7, new `brewsip_roles_contract` = 11. Staging acceptance: `acceptance/staging-rls-acceptance.sql` now runs 183 checks (fixtures add an OP without and with delegation) — 183/183 on Staging, rolled back.

## Owner self-approval (12) — applied on Staging 2026-12-10
Order: … → 11b → `12-owner-self-approve.draft.sql`. Owner decision: the Owner may approve their own violation report, raise proposal, KPI target and bonus split (training already allowed it). Everyone else keeps the no-self-approval rule; decisions stay recorded. Staging check 7/7 (rolled back); the acceptance matrix now expects the Owner's own raise approval to succeed.

## Shift checklists (13) — applied on Staging 2026-12-11
Order: … → 12 → `13-shift-checklists.draft.sql`. Owner request: the store works with one task list per shift (Sáng / Chiều / Tối), some tasks at a set time and some only on certain weekdays. 13 adds checklist kind `shift` ("Ca làm việc"); items may carry an optional `time` (text ≤ 20, e.g. "15h30") and `weekdays` (ISO 1–7, empty = every day). A run snapshots only the items for its date's weekday, so ticking an off-day task is refused. Runs get `busy` ("Khách đông") and `note` ("Ghi chú ca"), editable only while the run is open; all other run fields stay locked. New `brewsip_checklist_contract()` = 13. The app adds "Mở checklist cả ngày": it opens every active shift template of the store for that date, so a quiet earlier shift can tick later shifts' tasks (each tick records who and when). Staging check 18/18 (rolled back). Apply 13 on a database before the app build that offers kind `shift` goes live there.

## Fix round 1 (14) — applied on Staging 2026-12-11, NOT on Production
Order: … → 13 → `14-fix-round-1.draft.sql`; inverse `14-fix-round-1.rollback.draft.sql` (keeps salary history in schema `backup_rollback_14`, maps new statuses back). Owner spec after the 6-role test (2026-12-11):

- Rank helpers (`private.v1_role_rank`, `v1_user_role_at`, `v1_employee_rank`, `v1_my_rank`): Owner > Operating Partner > Partner > Quản lý > Trưởng ca > Nhân viên.
- Salary (L1, N1): `can_view_compensation` = Owner, own record, Operating Partner and Partner of the store, Manager with the "Xem lương" tick. New `can_edit_compensation` = Owner, or Partner of an active assigned store for lower-ranked staff, never self (policies `comp_insert`/`comp_update`). New append-only `employee_compensation_history` (trigger on every salary write; old → new, effective date, source initial/manual/raise/legacy, changer + role). RPCs `brewsip_set_compensation`, `brewsip_compensation`.
- Raises: Owner or Partner of the store decides (`v1_can_decide_raise`; no self-approval except Owner); `brewsip_decide_raise(_id,_action,_note,_effective)` with `approve|reject|request_changes`; `brewsip_resubmit_raise` for the proposer; new status `changes_requested`; `decided_role`; list returns proposer/approver names, `can_decide`, masks proposed pay unless the caller may see pay or proposed it. Contract 6.
- KPI: target `draft|pending|approved|rejected|changes_requested` (`brewsip_kpi_set_target(..., _submit)`), split adds `rejected|changes_requested`; decide RPCs take `_action`; `target_decided_role`/`split_decided_role` record owner vs operating_partner. R4: the store pool only goes to rank < Quản lý (`staff[].eligible`). N5: Nhân viên get the approved target, tiers and reached tier (never `actual_revenue`), plus `brewsip_my_bonus_history()`. Contract 8.
- Training: statuses add `rejected` and `changes_requested` with `review_note`/`reviewed_by`/`reviewed_at`; `brewsip_training_decide` (Owner or delegated OP, never the author, reason required).
- Violations: a lower rank cannot report a higher rank (`v1_guard_violation`), `brewsip_reportable_employees` for the form.
- Checklist (N4): only Trưởng ca / Quản lý / Operating Partner / Owner set a run to completed (`v1_guard_history`).
- `brewsip_person_names` labels an Owner without an employee row as "Chủ thương hiệu".

Staging acceptance: `acceptance/staging-14-acceptance.sql` (QA accounts, rollback-only) = 76/76. Backup before 14: schema `backup_pre_14_20261211` + `Brewsip-Backups/Staging-pre-14-20261211-1150/`. Production needs 13 then 14, each with a fresh backup, only after the Owner accepts the Staging retest.

## Monthly KPI & bonus (15, 15b, 15c) — applied on Staging 2026-12-17, NOT on Production
Order: … → 14 → `15-monthly-kpi-bonus.draft.sql` → `15b-kpi-results-tables.draft.sql` → `15c-monthly-bonus-rpcs.draft.sql`.
Inverse: `15-monthly-kpi-bonus.rollback.draft.sql` (drop 15c functions first: `DROP FUNCTION` each `brewsip_bonus_*`, `brewsip_timesheet_save`, `brewsip_set_probation`, `brewsip_run_kpi`, `brewsip_shift_detail_save`, `brewsip_task_result_save`, `brewsip_rule_set_disqualifies`, `private.v1_bonus_*`, `private.v1_kpi_coef`, `private.v1_split_fund`, `private.v1_run_editable`).
15b exists because `private.v1_guard_history` locks closed runs and restamps `performed_by`; KPI data therefore lives in `shift_run_details` + `checklist_task_results`, not on runs/responses.
Formula = `src/lib/bonus.ts` (tests `src/test/bonus.test.ts`); SQL `private.v1_split_fund` gives the same Owner example (Khải 130.145/260.291, Uyên 99.041/198.081).
Staging checks (rollback-only, QA accounts): staff/other-store manager blocked from hours/roster; leader sets roster/revenue/results on a closed run; no self-verification; manager can't approve own sheet; delegated OP approves; only Owner reopens; locked lines can't be edited; staff sees only own approved line.
Backup before 15: schema `backup_pre_15_20261217`; log `Brewsip-Backups/Staging-SQL15-run-log-20261217.md`.

## Shift registration & schedule (16 + 16b) — applied on Staging 2026-12-17; Production 2026-12-18 (migration v1_16_shift_schedule, 16b folded in)
Order: … → 15c → `16-shift-schedule.draft.sql`; inverse `16-shift-schedule.rollback.draft.sql`. Owner spec (2026-12-17): each store has its own shift list (`shift_types`, seeded for TP001/CL001 with the Owner's times); staff tick every shift they can work next week (`shift_registrations`) until 23:59 Friday (Asia/Ho_Chi_Minh) before that week, after which only Quản lý trở lên (Manager, OP, Partner, Owner) change it; Quản lý trở lên build the week (`schedule_weeks` draft → published, `schedule_assignments` with a copy of the shift's times) and publish it; staff see only a published week. One person cannot hold two overlapping shifts on a day. All writes through RPCs (`brewsip_shift_types`, `brewsip_shift_type_save`, `brewsip_schedule_week`, `brewsip_registration_save`, `brewsip_schedule_save`, `brewsip_schedule_publish`, `brewsip_my_shifts`), contract `brewsip_schedule_contract()` = 16; new tables have no client grants and carry `write_audit_log`. Staging dry run (QA accounts, rolled back) 20/20. Later phases build on `schedule_assignments`: QR check-in (17), timesheet feed, payroll.
16b (`16b-extra-shift-notice.draft.sql`, inverse `16b-extra-shift-notice.rollback.draft.sql`) is the Staging delta: `schedule_assignments.extra/seen_at`, `private.v1_reg_covers` (registered shifts that day cover the shift's hours → not extra), `private.v1_mark_extra` (run on every schedule save), `brewsip_shift_seen(uuid[])` (person confirms "Đã xem"). The same changes are folded into 16, so Production runs 16 alone.

## QR check-in (17) — applied on Staging 2026-12-18 (migration v1_17_qr_attendance); Production 2026-12-18 (backup schema backup_pre_16_20_20261218)
Order: … → 16 → `17-qr-attendance.draft.sql`; inverse `17-qr-attendance.rollback.draft.sql`. Owner spec: per-store counter-screen link (`kiosk_devices`, Owner creates/revokes in Cài đặt → Máy chấm công; only a sha256 of the link secret is stored) shows a QR that changes every 30 s (`brewsip_kiosk_code`, the only anon-callable function). The QR opens `/cham-cong?c=<device>.<window>.<hmac>`; `brewsip_attendance_punch` accepts codes ≤ 90 s old, matches the person's published shift today (window 60 min before start → end) or records "ngoài lịch". Late = > 10 min after start; paid minutes clipped to shift hours; open record after shift end = "quên Ra ca", counted to shift end. Fixes (`brewsip_attendance_fix`, Quản lý trở lên) need a reason and are kept append-only in `attendance_corrections`. `brewsip_schedule_contract()` becomes 17.

## Timesheet from attendance + on-shift checklist (18) — applied on Staging 2026-12-18 (migration v1_18_timesheet_from_attendance); Production 2026-12-18 (backup schema backup_pre_16_20_20261218)
Order: … → 17 → `18-timesheet-from-attendance.draft.sql`; inverse `18-timesheet-from-attendance.rollback.draft.sql`. Owner spec: month-end hours/late/absences come from QR attendance (`brewsip_timesheet_from_attendance`, read-only; the manager reviews in "Nhập giờ làm" → "Lấy từ chấm công QR" and saves through the existing `brewsip_timesheet_save`). Overtime counts only when Quản lý trở lên approve minutes + reason (`brewsip_attendance_ot`, logged in `attendance_corrections`). A published shift that ended without check-in is nghỉ không phép unless marked nghỉ có phép (`brewsip_attendance_leave`). Trigger `v1_on_shift` on `checklist_item_responses`: staff/Trưởng ca must be checked in at that store to tick; Quản lý trở lên exempt; stores with no active counter link exempt. After Vào ca the app opens the day's shift checklists (code, no SQL). Contract 18.

## Monthly payroll (19) — applied on Staging 2026-12-18 (migration v1_19_monthly_payroll); Production 2026-12-18 (backup schema backup_pre_16_20_20261218)
Order: … → 18 → `19-monthly-payroll.draft.sql`; inverse `19-monthly-payroll.rollback.draft.sql`. Owner spec (2026-12-18): pay = base_salary + hours × hourly_rate (either may be 0) + OT hours × hourly_rate × ot_multiplier (default 1 = normal rate) + meal allowance (25.000đ per published shift ≥ 7 h with a check-in) + the person's total from the APPROVED bonus sheet + one "cộng/trừ khác" with a reason. Hours/OT from the saved monthly timesheet. Tables `payroll_settings` (one row, Owner edits), `payroll_sheets` (draft → submitted → approved / changes_requested, reopen with reason), `payroll_lines` (locked once approved). Preparer = Owner, Partner, or Manager/OP with "xem lương"; approver = Owner or the store's Partner (a Partner cannot approve a sheet they prepared). Each line shows only to people allowed to see that salary; staff see own payslip after approval (`brewsip_my_payslips`). Contract `brewsip_payroll_contract()` = 19. Page /bang-luong.

## Salary advance (20) — applied on Staging 2026-12-18 (migration v1_20_salary_advance); Production 2026-12-18 (backup schema backup_pre_16_20_20261218)
Order: … → 19 → `20-salary-advance.draft.sql`; inverse `20-salary-advance.rollback.draft.sql`. Owner spec (2026-12-18): staff request ≤ 50% of pay earned so far this month (base × days passed / days in month + QR paid hours × rate + approved OT), once a month, from the 15th (all three Owner-editable in `payroll_settings`). Owner or the store's Partner approves/rejects (reason required to reject; no self-decision except Owner). Approved advances appear as "Đã ứng" and are deducted in `payroll_lines.advance`; a payroll sheet can't be submitted while a request is pending. Contract `brewsip_payroll_contract()` = 20.

## Kiosk device lock (21) — applied on Staging and Production 2026-12-18 (migration v1_21_kiosk_device_lock; Production backup schema backup_pre_21_20261218)
`21-kiosk-device-lock.draft.sql` (inverse `21-kiosk-device-lock.rollback.draft.sql`), Owner 2026-12-18: a kiosk link only shows the QR on the first device that opens it. The counter browser keeps a random key in localStorage (`brewsip-kiosk-device`); `kiosk_devices.bound_hash` stores its sha256. `brewsip_kiosk_code(_token, _device)` replaces the one-argument version (dropped). Owner unlocks with `brewsip_kiosk_unbind(_id)` (Cài đặt → Máy chấm công → "Mở khóa máy"); the next device that opens the link becomes the counter device. Schedule contract 19. Apply SQL 21 and publish the app together (the old app calls the dropped function, so the counter screen errors until the new app is live). Staging browser test PASS (screens Brewsip-Testing/khoa-may-quay-20261218/).
## Phone login (22) — applied on Staging 2026-12-18 (migrations v1_21_phone_login + v1_21b_phone_login_guard, contract bumped to 22 by v1_22_phone_login_renumber); Production 2026-12-18 (migration v1_22_phone_login)
Order: … → 20 → `22-phone-login.draft.sql` (independent of 21 kiosk lock); inverse `22-phone-login.rollback.draft.sql`. Owner request (2026-12-18): staff log in with phone number + password, no email and no SMS. A phone login is an ordinary Supabase email account whose address is the fixed placeholder `<0xxxxxxxxx>@sdt.brewsip.invalid` (never mailed); the login page turns a typed phone into it (`src/lib/phone-login.ts`). `brewsip_create_phone_login(employee, role)` writes `auth.users` + `auth.identities` (bcrypt via pgcrypto, same shape as Supabase's own rows), links the employee and grants the store role, and returns an 8-character temporary password once; `brewsip_reset_login_password(employee)` sets a new temporary password and removes the person's sessions; both set `app_metadata.must_change_password`, which sends the person to `/doi-mat-khau` until `brewsip_password_changed()`. Who: active caller with rank ≥ Quản lý at the employee's store and above the employee (Owner: anyone but themself); the new role must rank below the caller (Owner: any non-Owner role). Every create/reset goes to `audit_logs`. The Phase 1 guards (`guard_employee_identity`, `guard_store_permission`) get one line that accepts exactly the link + role insert of the account being created (transaction-local `brewsip.login_grant`, checked by `private.v1_login_grant_ok`); the patch is applied by text (marked "-- 22 phone login"; Staging still carries the earlier "-- 21 phone login" marker) so it works on both databases' guard versions. No service-role key is involved. Staging check (rolled back) 13/13; app test on Staging: create → forced change → new password works, old temp refused; reset → old password refused, new temp forces change; forgot-password with a phone tells the person to ask the manager. Contract `brewsip_login_contract()` = 22.

## Register for next week only (24) — applied on Staging and Production 2026-12-18 (migration v1_24_register_next_week_only; Production backup schema backup_pre_24_20261218)
`24-register-next-week-only.draft.sql` (inverse `24-register-next-week-only.rollback.draft.sql`), Owner 2026-12-18 (bug on Production): staff could register up to 5 weeks ahead. Now staff may register only for the week starting next Monday (Hà Nội), until that Friday 23:59; Quản lý trở lên unchanged. Adds `private.v1_next_week()`; replaces `brewsip_schedule_week` (registration_open + `next_week`) and `brewsip_registration_save`. No tables. Old app keeps working (extra field ignored). Number 23 is used by the multi-store thread.

## Rehire a departed employee (25) — applied on Staging and Production 2026-12-18 (migration v1_25_rehire; backup schema backup_pre_25_20261218 on both)
Order: … → 24 → `25-rehire.draft.sql` (independent of 23); inverse `25-rehire.rollback.draft.sql`. Owner decision (2026-12-18): a departed employee comes back on the same profile. Leaving "Đã nghỉ việc" only through `brewsip_employee_rehire(employee, return_date, reason)` (Owner or Partner of the store; reason required; date within ±60 days); trigger `v1_status_guard` blocks every other change (transaction-local `brewsip.rehire` = employee id lets the RPC through) and never lets an Owner account or yourself be set to resigned. Trigger `v1_status_sync`: becoming resigned locks the login (`auth.users.banned_until` +100 years, sessions and refresh tokens removed) and logs an event; coming back unlocks it. `employee_status_events` (append-only, audited) holds resign/return with date, reason, who; read via `brewsip_employee_status_events`. Applying 25 also locks logins of people already resigned. Contract `brewsip_rehire_contract()` = 25. Staging dry run (rolled back) 9/9: manager resigns → login banned + signed out; manager can't set back to active or call rehire; partner needs a reason; partner rehire → active + unbanned.

## Hide Owner / Partner / Operating Partner from Lịch làm (26) — applied on Staging and Production 2026-12-18 (migration v1_26_hide_partners_from_schedule; Production backup schema backup_pre_26_20261218)
`26-hide-partners-from-schedule.draft.sql` (inverse `26-hide-partners-from-schedule.rollback.draft.sql` = the SQL 24 body), Owner 2026-12-18: they do not work shifts. Only `brewsip_schedule_week` changes: the managers' employees list (Xếp lịch + Đăng ký ca) leaves out accounts of rank ≥ 40 (Partner, Operating Partner, Owner) and records whose position is "Partner"/"Operating Partner"; Quản lý stays; anyone already scheduled that week stays listed. No table, RLS or permission change; the app is unchanged. If 23 (multi-store) also replaces this function, rebase one on the other before applying.

## Staff working at two stores (23) — applied on Staging 2026-12-18 (migration v1_23_multi_store_staff; backup schema backup_pre_23_20261218 = definitions of the 13 patched functions); applied on Production 2026-12-18 after a rolled-back dry run against live (after 24, 25, 26; same backup schema name)
Order: after 22 (applied after 24 and 25 on Staging; independent of them). Inverse `23-multi-store-staff.rollback.draft.sql`. Owner request (2026-12-18): one profile, one login, one home store; extra stores in `employee_store_links` (position + own base/hourly pay, active flag). Helpers `v1_at_store`, `v1_works_at`, `v1_position_at`, `v1_store_pay`, `v1_pay_visible_at`, `v1_link_can_edit` (Owner, or Partner of both stores, never self). RPCs `brewsip_store_links`, `brewsip_store_link_save`; contract `brewsip_multistore_contract()` = 23. Existing functions patched by exact text (each must match once): my_employee/QR, registration, schedule save/week (position per store), attendance day/fix, timesheet from attendance/save, payroll compute (pay per store; home = employee_compensation, extra = link), payroll month + advance list visibility, advance quote (pay + once-per-month per store), bonus compute (rank = role at THAT store; birthday only at home). Permissions at the extra store remain user_store_access (Owner: Cài đặt → Tài khoản). Staging check: QA manager TP linked to CL as Quản lý 500.000đ + manager role at CL → payroll TP 5.000.000 (with test pay, rolled back) / CL 500.000; not in CL bonus pool; listed and schedulable at CL.

## Staff order in Lịch làm set by hand (27) — applied on Staging and Production 2026-12-18 (migration v1_27_schedule_row_order; Production backup schema backup_pre_27_20261218)
`27-schedule-row-order.draft.sql` (inverse `27-schedule-row-order.rollback.draft.sql`), after 23 + 26. Owner 2026-12-18: "Cách 2, quản lý cũng có thể xếp". New table `schedule_row_order` (store, employee, pos; RLS on, REVOKE ALL, audit trigger); `brewsip_schedule_order_save(store, ids[])` for Quản lý trở lên of the store (v1_sched_admin), replaces the store's order, ignores people not working there; `brewsip_schedule_week` sorts employees by it (no place → last, by name), staff view too. Staging check: manager saves order, staff view follows it; staff call refused; direct table read refused.

## Attach "ngoài lịch" check-ins to a shift scheduled afterwards (28) — applied on Staging and Production 2026-12-19 (migration v1_28_attach_unscheduled_attendance; Production backup schema backup_pre_28_20261219)
`28-attach-unscheduled-attendance.draft.sql` (inverse `28-attach-unscheduled-attendance.rollback.draft.sql`), Owner decision 2026-12-19. Only `brewsip_schedule_save` changes: after saving, a check-in with no shift for the same person/day/store whose times overlap a shift in that week (and the shift has no record yet) is attached to it (assignment_id + shift name/times snapshot, updated_by = the manager; audit log keeps the change). One record per shift, one shift per record. Staging test (rolled back): 07:05–11:50 record attached to new Ca Sáng 07:00–12:00; 19:00–20:00 record stayed "ngoài lịch"; second save changed nothing.
