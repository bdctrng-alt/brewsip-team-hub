import { createFileRoute, Outlet, redirect } from "@tanstack/react-router";
import {
  bindPendingInvite,
  captureAuthLink,
  getVerifiedUser,
  hasPendingInvite,
} from "@/lib/supabase-access";
import { mustChangePassword, safeNext } from "@/lib/phone-login";
import { AccessGuard } from "@/components/AccessGuard";
import { AppShell } from "@/components/AppShell";

export const Route = createFileRoute("/_authenticated")({
  ssr: false,
  beforeLoad: async ({ location }) => {
    // Captured before the SDK consumes the fragment; bindPendingInvite preserves it
    // after the hash is gone. A stale in-memory invite never overrides a verified user.
    const link = captureAuthLink();
    const user = await getVerifiedUser();
    if (!user) {
      if (link === "invite")
        throw redirect({
          to: "/accept-invite",
          hash: window.location.hash.slice(1),
          replace: true,
        });
      // Keep where the person was going (e.g. /cham-cong?c=<QR code>) so login does not lose a scanned code.
      throw redirect({ to: "/login", search: { next: safeNext(location.href) } });
    }
    bindPendingInvite(user.id);
    // An invited user who has not set a password yet never reaches the dashboard, in any tab.
    if (hasPendingInvite(user.id)) throw redirect({ to: "/accept-invite", replace: true });
    // A manager-issued temporary password must be replaced before using the app (SQL 22).
    if (mustChangePassword(user)) throw redirect({ to: "/doi-mat-khau", replace: true });
  },
  pendingComponent: () => (
    <p role="status" className="p-8 text-center">
      Đang kiểm tra phiên đăng nhập…
    </p>
  ),
  component: () => (
    <AccessGuard>
      <AppShell>
        <Outlet />
      </AppShell>
    </AccessGuard>
  ),
});
