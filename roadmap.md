# Roadmap
- [x] V1 centralized store-scoped permission rules, active-account gate, Staging-only server functions; current Production configuration and invite/recovery logic preserved.
- [x] Employee list/filter/pagination/create/update/detail/status history UI and server paths prepared; no salary controls or deletion.
- [x] Basic dashboard counts/audit reads and real accessible store switcher prepared.
- [x] Canonical V1 dependency manifest and additive training/shared-checklist SQL draft, not executed.
- [x] Local verification: 43 unit tests, 12 browser checks with mocked Supabase responses, SQL parser (61 statements/8 PLpgSQL blocks), changed-file lint (0 errors/2 existing export warnings), platform typecheck OK; full lint remains blocked by 451 generated-file formatting errors.
- [ ] Runtime employee/dashboard CRUD and RLS acceptance — requires separate Staging app/session, approved SQL and role mapping; do not enable on current Production connection.
- [ ] Training/checklist operational CRUD UI, Storage evidence/upload policies, violation administration, advanced KPI/time metrics and secure Owner invitation/linking backend — deferred from this foundation tranche; schema/security prerequisites and acceptance are not yet ready.
- [ ] Correct and rehearse Phase 1 effective/default ACL rollback plus feature rollback/backup restore — separate SQL review/approval required, no database execution in this request.
- [ ] Real invitation/recovery email end-to-end verification — existing authorized account needed.
