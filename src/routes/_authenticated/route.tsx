import { createFileRoute, Outlet, redirect } from "@tanstack/react-router";
import {
  bindPendingInvite,
  captureAuthLink,
  getVerifiedUser,
  hasPendingInvite,
} from "@/lib/supabase-access";
import { AppShell } from "@/components/AppShell";

export const Route = createFileRoute("/_authenticated")({
  ssr: false,
  beforeLoad: async () => {
    // Invite emails may land on the Site URL: keep the fragment for the SDK.
    if (captureAuthLink() === "invite")
      throw redirect({ to: "/accept-invite", hash: window.location.hash.slice(1), replace: true });
    const user = await getVerifiedUser();
    if (!user) throw redirect({ to: "/login" });
    bindPendingInvite(user.id);
    // An invited user who has not set a password yet never reaches the dashboard, in any tab.
    if (hasPendingInvite(user.id)) throw redirect({ to: "/accept-invite", replace: true });
  },
  pendingComponent: () => (
    <p role="status" className="p-8 text-center">
      Đang kiểm tra phiên đăng nhập…
    </p>
  ),
  component: () => (
    <AppShell>
      <Outlet />
    </AppShell>
  ),
});
