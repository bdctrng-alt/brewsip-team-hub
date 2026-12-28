import { displayLogin } from "@/lib/phone-login";
import { useState } from "react";
import { useNavigate } from "@tanstack/react-router";
import { useQueryClient } from "@tanstack/react-query";
import { useAuth } from "./AuthProvider";
import { getSupabase } from "@/lib/supabase-access";
import { currentSubscription } from "@/lib/push-phone";
import { removePush } from "@/lib/push.functions";
import { Button } from "@/components/ui/button";
import {
  DropdownMenu,
  DropdownMenuTrigger,
  DropdownMenuContent,
  DropdownMenuLabel,
  DropdownMenuSeparator,
} from "@/components/ui/dropdown-menu";
async function forgetPhone() {
  try {
    const sub = await currentSubscription();
    if (!sub) return;
    await removePush({ data: { endpoint: sub.endpoint } });
    await sub.unsubscribe();
  } catch {
    // Offline or already gone.
  }
}
export function AccountMenu() {
  const { user, profile, profileError } = useAuth();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const queryClient = useQueryClient();
  const navigate = useNavigate();
  const name = profile?.full_name?.trim() || displayLogin(user?.email) || "Tài khoản";
  async function logout() {
    setBusy(true);
    setError("");
    try {
      await queryClient.cancelQueries();
      queryClient.clear();
      // The next person on this phone must not get this one's notices; signing out never waits long for it.
      await Promise.race([forgetPhone(), new Promise((r) => setTimeout(r, 3000))]);
      // This device only: the same account stays signed in on the person's other phone or laptop.
      // The saved session is removed before the server is told, so a network error does not matter.
      await (await getSupabase()).auth.signOut({ scope: "local" });
      await navigate({ to: "/login", replace: true });
    } catch {
      setError("Chưa đăng xuất được. Vui lòng thử lại.");
    } finally {
      setBusy(false);
    }
  }
  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button
          variant="ghost"
          aria-label="Thông tin tài khoản"
          className="max-w-48 gap-2 px-1 sm:px-2"
        >
          <span className="flex size-8 shrink-0 items-center justify-center rounded-full bg-secondary text-xs font-semibold text-secondary-foreground">
            {name.slice(0, 2).toUpperCase()}
          </span>
          <span className="hidden truncate sm:block">{name}</span>
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="w-72">
        <DropdownMenuLabel className="break-words">{name}</DropdownMenuLabel>
        <div className="space-y-1 px-2 pb-2 text-xs text-muted-foreground">
          <p className="break-words">{displayLogin(user?.email)}</p>
          {profile?.phone && <p>{profile.phone}</p>}
          {profile?.is_active === false && <p>Tài khoản đang ngừng hoạt động.</p>}
          {profileError && <p role="alert">{profileError}</p>}
        </div>
        <DropdownMenuSeparator />
        <div className="space-y-2 p-2">
          <Button
            variant="ghost"
            className="w-full"
            onClick={() => void navigate({ to: "/thong-bao" })}
          >
            Thông báo
          </Button>
          <Button
            variant="ghost"
            className="w-full"
            onClick={() => void navigate({ to: "/doi-mat-khau" })}
          >
            Đổi mật khẩu
          </Button>
          {error && (
            <p role="alert" className="mb-2 text-xs text-destructive">
              {error}
            </p>
          )}
          <Button
            variant="outline"
            className="w-full"
            disabled={busy}
            onClick={() => void logout()}
          >
            {busy ? "Đang đăng xuất…" : "Đăng xuất"}
          </Button>
        </div>
      </DropdownMenuContent>
    </DropdownMenu>
  );
}
