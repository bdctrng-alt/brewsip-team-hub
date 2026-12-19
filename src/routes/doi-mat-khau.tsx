import { createFileRoute, Link, useNavigate } from "@tanstack/react-router";
import { useState, type FormEvent } from "react";
import { getSupabase } from "@/lib/supabase-access";
import { useAuth } from "@/components/AuthProvider";
import { AuthCard } from "@/components/AuthCard";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { authError, passwordError } from "@/lib/auth";
import { mustChangePassword } from "@/lib/phone-login";

export const Route = createFileRoute("/doi-mat-khau")({
  ssr: false,
  head: () => ({
    meta: [{ title: "Đổi mật khẩu — Brewsip" }, { name: "robots", content: "noindex" }],
  }),
  component: ChangePassword,
});

/**
 * Signed-in password change. A manager-issued temporary password (SQL 22, app_metadata flag)
 * brings people here before any other page; anyone may also open it from the account menu.
 */
function ChangePassword() {
  const { user, loading } = useAuth();
  const navigate = useNavigate();
  const [current, setCurrent] = useState("");
  const [password, setPassword] = useState("");
  const [confirmation, setConfirmation] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const forced = mustChangePassword(user);

  async function submit(event: FormEvent) {
    event.preventDefault();
    const validation = passwordError(password, confirmation);
    if (validation) {
      setError(validation);
      return;
    }
    if (!current) {
      setError("Nhập mật khẩu hiện tại.");
      return;
    }
    setBusy(true);
    setError("");
    try {
      const supabase = await getSupabase();
      // Someone holding an unlocked, signed-in phone must not be able to take the account over:
      // the current password is checked first (and sent along, so Supabase checks it too when
      // "require current password" is on for the project).
      const check = await supabase.auth.signInWithPassword({
        email: user!.email ?? "",
        password: current,
      });
      if (check.error) {
        setError(
          check.error.code === "invalid_credentials"
            ? "Mật khẩu hiện tại không đúng."
            : authError(check.error.code),
        );
        return;
      }
      const result = await supabase.auth.updateUser({ password, current_password: current });
      if (result.error) {
        setError(authError(result.error.code));
        return;
      }
      // Clear the "temporary password" mark, then refresh the session so it no longer carries it.
      await supabase.rpc("brewsip_password_changed" as never);
      await supabase.auth.refreshSession();
      void navigate({ to: "/", replace: true });
    } catch {
      setError(authError());
    } finally {
      setBusy(false);
    }
  }

  return (
    <AuthCard
      title={forced ? "Đặt mật khẩu của bạn" : "Đổi mật khẩu"}
      description={
        forced
          ? "Bạn đang dùng mật khẩu tạm do quản lý đưa. Hãy đặt mật khẩu mới chỉ mình bạn biết."
          : "Nhập mật khẩu mới cho tài khoản của bạn."
      }
    >
      {loading ? (
        <p role="status">Đang kiểm tra phiên đăng nhập…</p>
      ) : !user ? (
        <Link to="/login" className="block text-sm text-primary">
          Đăng nhập trước
        </Link>
      ) : (
        <form onSubmit={submit} className="space-y-4">
          <div className="space-y-2">
            <Label htmlFor="current-password">
              {forced ? "Mật khẩu tạm quản lý đưa" : "Mật khẩu hiện tại"}
            </Label>
            <Input
              id="current-password"
              type="password"
              autoComplete="current-password"
              required
              value={current}
              onChange={(e) => setCurrent(e.target.value)}
            />
          </div>
          <div className="space-y-2">
            <Label htmlFor="new-password">Mật khẩu mới</Label>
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
            <Label htmlFor="confirmation">Nhập lại mật khẩu mới</Label>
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
            {busy ? "Đang lưu…" : "Lưu mật khẩu"}
          </Button>
          {!forced && (
            <Link to="/" className="block text-center text-sm text-primary">
              Quay lại
            </Link>
          )}
        </form>
      )}
    </AuthCard>
  );
}
