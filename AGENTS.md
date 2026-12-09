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
- App shell (sidebar + store switcher) lives in src/components/AppShell.tsx, wrapped around <Outlet /> in the _authenticated route layout; nav items and store/role lists in src/lib/nav.ts — single source for navigation.
- Selected store is React context (StoreContext) for now; move to URL/DB-backed once Cloud is wired.
- Roles live in public.user_roles (never on profiles) to prevent self-promotion; store scoping via user_store_access + has_store_role() SQL helper used by all RLS.
- Violation approval/immutability and audit logging are enforced by DB triggers (guard_violation_record, write_audit_log), not app code — keep app writes going through them.

- Phase 1 security SQL remains review-only under `.lovable/reviews/`; its helper design uses session identity, explicit store-role mapping and durable restricted snapshots so review never deploys database changes.

- Existing business URLs live under the client-only _authenticated layout; its getUser check precedes rendering because Supabase sessions use browser storage. Public auth pages stay outside this gate.
- AuthProvider owns the single auth subscription and verifies identity with getUser; account details read only existing profiles. Never grant roles or derive them from metadata.
- Load the browser Supabase SDK through supabase-access after hydration; capture recovery fragments before initialization and authorize reset only after PASSWORD_RECOVERY and verified identity. This avoids lost recovery events.
- Auth email links are classified once by captureAuthLink() before the SDK loads; invite (verified user + type=invite → /accept-invite) and recovery (PASSWORD_RECOVERY + type=recovery → /reset-password) never share a condition. Tokens are never stored or logged.
- A pending invite is a localStorage flag map keyed by verified user ID (never tokens), shared across tabs via the storage event; the _authenticated guard sends flagged users to /accept-invite, and only a successful password update plus sign-out clears it. UI routing only, never a substitute for RLS.

- After sign-in, navigation happens once, from the login page effect after AuthProvider verified the user and invite state; SIGNED_IN does not invalidate the router and concurrent getVerifiedUser calls share one request. Prevents the stuck pending screen.
