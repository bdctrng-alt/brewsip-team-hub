import { createFileRoute, Outlet, redirect } from "@tanstack/react-router";
import { getVerifiedUser } from "@/lib/supabase-access";
import { AppShell } from "@/components/AppShell";

export const Route = createFileRoute("/_authenticated")({
  ssr: false,
  beforeLoad: async () => {
    const user = await getVerifiedUser();
    if (!user) throw redirect({ to: "/login" });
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
