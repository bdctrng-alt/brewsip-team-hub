import { createFileRoute, Link, useNavigate } from "@tanstack/react-router";
import { useEffect, useState, type FormEvent } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { clearPendingInvite, getSupabase } from "@/lib/supabase-access";
import { useAuth } from "@/components/AuthProvider";
import { AuthCard } from "@/components/AuthCard";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { authError, passwordError } from "@/lib/auth";

export const Route = createFileRoute("/accept-invite")({
  head: () => ({
    meta: [
      { title: "Nhận lời mời — Brewsip" },
      { name: "description", content: "Thiết lập mật khẩu cho tài khoản Brewsip được mời." },
      { name: "robots", content: "noindex" },
      { property: "og:title", content: "Nhận lời mời — Brewsip" },
      { property: "og:description", content: "Thiết lập mật khẩu cho tài khoản Brewsip." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: AcceptInvite,
});

function AcceptInvite() {
  const { user, loading, invite } = useAuth();
  const [password, setPassword] = useState("");
  const [confirmation, setConfirmation] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [done, setDone] = useState(false);
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const allowed = !!user && invite;

  useEffect(() => {
    if (!done) return;
    const timer = setTimeout(() => void navigate({ to: "/login", replace: true }), 3000);
    return () => clearTimeout(timer);
  }, [done, navigate]);

  async function submit(event: FormEvent) {
    event.preventDefault();
    const validation = passwordError(password, confirmation);
    if (validation) {
      setError(validation);
      return;
    }
    if (!allowed) return;
    setBusy(true);
    setError("");
    try {
      const result = await (await getSupabase()).auth.updateUser({ password });
      if (result.error) {
        setError(authError(result.error.code));
        return;
      }
      const userId = user!.id;
      await queryClient.cancelQueries();
      queryClient.clear();
      const out = await (await getSupabase()).auth.signOut();
      if (out.error) {
        setError("Đã lưu mật khẩu nhưng chưa đăng xuất được. Vui lòng thử lại.");
        return;
      }
      // Cleared only after both the password update and sign-out succeeded.
      clearPendingInvite(userId);
      // Remove any unconsumed fragment without dropping the path or query string.
      if (window.location.hash)
        window.history.replaceState(
          null,
          "",
          `${window.location.pathname}${window.location.search}`,
        );
      setDone(true);
    } catch {
      setError(authError());
    } finally {
      setBusy(false);
    }
  }

  return (
    <AuthCard
      title="Chào mừng đến Brewsip"
      description="Thiết lập mật khẩu để kích hoạt tài khoản được mời."
    >
      {done ? (
        <>
          <p role="status" className="text-sm">
            Tài khoản đã được kích hoạt. Đang chuyển về trang đăng nhập để bạn đăng nhập bằng mật
            khẩu mới…
          </p>
          <Button
            className="mt-4 w-full"
            onClick={() => void navigate({ to: "/login", replace: true })}
          >
            Đăng nhập
          </Button>
        </>
      ) : loading ? (
        <p role="status">Đang xác minh lời mời…</p>
      ) : !allowed ? (
        <>
          <p role="alert" className="text-sm text-destructive">
            Lời mời không hợp lệ, đã hết hạn hoặc đã được sử dụng.
          </p>
          <p className="mt-2 text-sm text-muted-foreground">
            Vui lòng liên hệ quản lý cửa hàng hoặc chủ thương hiệu để được gửi lại lời mời.
          </p>
          <Link to="/login" className="mt-4 block text-sm text-primary">
            Quay lại đăng nhập
          </Link>
        </>
      ) : (
        <form onSubmit={submit} className="space-y-4">
          <div className="space-y-2">
            <Label htmlFor="new-password">Mật khẩu</Label>
            <Input
              id="new-password"
              type="password"
              autoComplete="new-password"
              required
              minLength={8}
              value={password}
              onChange={(e) => setPassword(e.target.value)}
            />
            <p className="text-xs text-muted-foreground">Ít nhất 8 ký tự.</p>
          </div>
          <div className="space-y-2">
            <Label htmlFor="confirmation">Nhập lại mật khẩu</Label>
            <Input
              id="confirmation"
              type="password"
              autoComplete="new-password"
              required
              value={confirmation}
              onChange={(e) => setConfirmation(e.target.value)}
            />
          </div>
          {error && (
            <p role="alert" className="text-sm text-destructive">
              {error}
            </p>
          )}
          <Button type="submit" className="w-full" disabled={busy}>
            {busy ? "Đang lưu…" : "Kích hoạt tài khoản"}
          </Button>
        </form>
      )}
    </AuthCard>
  );
}
