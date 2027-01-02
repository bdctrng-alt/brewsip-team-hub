<!-- LOVABLE:BEGIN -->
> [!IMPORTANT]
> This project is connected to [Lovable](https://lovable.dev). Avoid rewriting
> published git history — force pushing, or rebasing/amending/squashing commits
> that are already pushed — as it rewrites history on Lovable's side and the
> user will likely lose their project history.
>
> Commits you push to the connected branch sync back to Lovable and show up in
> the editor, so keep the branch in a working state.

## What Lovable manages

Rules outside this block are the project's own. Change the pieces below in
Lovable, not by hand. With the [Lovable MCP](https://mcp.lovable.dev)
connected, `send_message` asks Lovable to do it; otherwise ask the user to
use the editor.

- **Database.** Do not add or edit `supabase/migrations/` or `drizzle/`.
  Ask Lovable to change the schema.
- **Generated files.** Do not edit a file whose header says it is automatically
  generated.
- **AI gateway.** Keep model calls on Lovable's gateway, and keep
  `LOVABLE_API_KEY` out of browser code.
- **Connectors.** Lovable provides native connectors. `list_connectors` shows
  which are enabled; `add_connector` only returns the dashboard link. When a
  connector is enabled, calls go through the connector gateway and need
  `LOVABLE_API_KEY`. When Lovable does not provide one, users can bring their
  own key and store it in Secrets.
- **Secrets.** Lovable manages them. Do not put secret values in the repo.
<!-- LOVABLE:END -->

## Project rules
- App shell lives in src/components/AppShell.tsx around the authenticated Outlet; src/lib/nav.ts owns nav items and canonical enum role labels. Stores are read from verified access, never a hardcoded list.
- StoreContext selects only verified accessible store UUIDs; only an active Owner can select the chain-wide view.
- Roles live in public.user_roles (never on profiles) to prevent self-promotion; store scoping via user_store_access + has_store_role() SQL helper used by all RLS.
- Violation approval/immutability and audit logging are enforced by DB triggers (guard_violation_record, write_audit_log), not app code — keep app writes going through them.

- Phase 1 security SQL remains review-only under `.lovable/reviews/`; its helper design uses session identity, explicit store-role mapping and durable restricted snapshots so review never deploys database changes.

- Existing business URLs live under the client-only _authenticated layout; its getUser check precedes rendering because Supabase sessions use browser storage. Later page changes use getKnownUser: the last verified user (10 min, same session, re-checked in the background), so navigation does not wait on the auth server; routing only, the server still verifies every call. Public auth pages stay outside this gate.
- AuthProvider owns the single auth subscription and verifies identity with getUser; account details read only existing profiles. Never grant roles or derive them from metadata.
- Load the browser Supabase SDK through supabase-access after hydration; capture recovery fragments before initialization and authorize reset only after PASSWORD_RECOVERY and verified identity. This avoids lost recovery events.
- Auth email links are classified once by captureAuthLink() before the SDK loads; invite (verified user + type=invite → /accept-invite) and recovery (PASSWORD_RECOVERY + type=recovery → /reset-password) never share a condition. Tokens are never stored or logged.
- A pending invite is a localStorage flag map keyed by verified user ID (never tokens), shared across tabs via the storage event; the _authenticated guard sends flagged users to /accept-invite, and only a successful password update plus sign-out clears it. UI routing only, never a substitute for RLS.

- No answer is not a sign-out: only a real refusal or no saved session sends someone to /login. When the auth server is slow or unreachable (4 s), getVerifiedUser falls back to the user of the saved session (routing only) and checks again on the next page; v1Caller throws NoAnswerError so loadAccess keeps the rights already loaded, while a locked account is still returned as a refusal.

- After sign-in, navigation happens once, from the login page effect after AuthProvider verified the user and invite state; SIGNED_IN does not invalidate the router and concurrent getVerifiedUser calls share one request. Prevents the stuck pending screen.

- V1 business operations use src/lib/v1.functions.ts and v1.server.ts. v1Caller picks the database from the session issuer (resolveTarget in access.ts): a Staging-issued session goes only to Staging (and needs the BREWSIP_STAGING_* config), a Production-issued session goes only to Production; unknown issuers are refused before any network access. Since 2026-12-10 Production has Phase 1 + V1 01-07 applied.
- Access permissions and employee validation live in src/lib/access.ts; AuthProvider exposes verified V1 access separately from the unchanged invite/recovery identity state. AccessGuard blocks business rendering on access failure.
- V1 server functions transport sessions in headers, verify getUser against the project that issued the session and use caller-scoped clients/RLS, not service-role clients. Browser getSession is only credential transport, never proof of authorization.
- V1 SQL is review-only under .lovable/reviews/v1 with a canonical dependency manifest; do not merge bootstrap/tests/reset/Part B into schema migrations. Used checklist items are ordered template JSON snapshotted into shared runs to preserve history without duplicate version stores.

- Training/checklist operations use operations.functions.ts + operations.server.ts + operations.ts, reusing attachSession/v1Caller and a separate operations capability probe; keeps DTO/schema imports client-safe.
- Version and Storage SQL stay review-only under .lovable/reviews/v1; JSON checklist items are ordered immutable snapshots, assignments follow each store-owned material revision, and private assets use append-only UUID paths to retain history.

- Performance uses performance.functions.ts/server.ts and client-safe performance.ts with a capability (contract) gate; preserve caller RLS and original violation/audit triggers, adding append-only snapshots, stale-write guards and private evidence.
- Shared checklist metrics are store-run completion plus personal item contributions, never invented assignments; monthly reviews snapshot separate measures and append correction revisions to preserve history.
- Owner admin uses admin.ts/admin.functions.ts/admin.server.ts; adminCaller = v1Caller + contract 4 probe + active Owner, and every admin RPC re-checks Owner in the DB (draft 06). Defense in depth; the DB is authoritative.
- A session is never sent to another project. The service-role key (Staging: BREWSIP_STAGING_SERVICE_ROLE_KEY; Production: Lovable's SUPABASE_SERVICE_ROLE_KEY) is server-only, must match the session's project, and is used only for Auth Admin invite calls, never table writes.
- Invitations are idempotent rows in account_invitations; never delete Auth users when cancelling. Stores are deactivated, never deleted. People are shown via PersonName, never raw UUIDs.
- Phone logins (SQL 22): placeholder address <phone>@sdt.brewsip.invalid, created/reset only through brewsip_create_phone_login / brewsip_reset_login_password (DB checks rank and logs). app_metadata.must_change_password routes to /doi-mat-khau (UI routing only). Show logins with displayLogin(), never the placeholder address.
- Password resets (SQL 29): target rank = highest role in any store (v1_user_top_rank); Partner/OP reset only by Owner. Changing a password always asks for the current one.

- Danh sách món chung (SQL 129): an item's name, unit, sub unit, conversion, tare and count way live once in stock_catalog; stock_items holds a store's own settings and a trigger-kept copy of the shared fields. Only the Owner makes items, changes the shared fields and puts an item in a store (SQL 130); Quản lý change their store's minimum, place, supplier, on/off and counting. The Owner sees every store's list at once on /kho with "Tất cả cửa hàng" (brewsip_stock_chain). Never write the shared fields of stock_items for one store only.
- Kho hàng of another store without a role there: stock_keepers (SQL 100), granted by the Owner in Cài đặt → Tài khoản. Those stores come as access.stockStores, never in access.stores, and StoreContext offers them on /kho only. Stock functions ask private.v1_stock_manager; the item list and recipes ask v1_sched_admin.
