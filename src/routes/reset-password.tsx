import { createFileRoute, Link, useNavigate } from "@tanstack/react-router";
import { useState, type FormEvent } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { getSupabase } from "@/lib/supabase-access";
import { useAuth } from "@/components/AuthProvider";
import { AuthCard } from "@/components/AuthCard";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { authError, passwordError } from "@/lib/auth";
export const Route = createFileRoute("/reset-password")({
  head: () => ({
    meta: [
      { title: "Đặt lại mật khẩu — Brewsip" },
      { name: "description", content: "Đặt lại mật khẩu tài khoản Brewsip." },
      { property: "og:title", content: "Đặt lại mật khẩu — Brewsip" },
      { property: "og:description", content: "Đặt lại mật khẩu tài khoản Brewsip." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: ResetPassword,
});
function ResetPassword() {
  const { user, loading, recovery } = useAuth();
  const [password, setPassword] = useState("");
  const [confirmation, setConfirmation] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [done, setDone] = useState(false);
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const allowed = !!user && recovery;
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
        setError(
          result.error.code === "same_password"
            ? "Mật khẩu mới phải khác mật khẩu cũ."
            : authError(result.error.code),
        );
        return;
      }
      setDone(true);
      await queryClient.cancelQueries();
      queryClient.clear();
      await (await getSupabase()).auth.signOut();
    } catch {
      setError(authError());
    } finally {
      setBusy(false);
    }
  }
  return (
    <AuthCard
      title="Đặt lại mật khẩu"
      description="Chọn mật khẩu mới cho tài khoản Brewsip của bạn."
    >
      {done ? (
        <>
          <p role="status" className="text-sm">
            Mật khẩu đã được cập nhật. Vui lòng đăng nhập lại.
          </p>
          <Button
            className="mt-4 w-full"
            onClick={() => void navigate({ to: "/login", replace: true })}
          >
            Đăng nhập
          </Button>
        </>
      ) : loading ? (
        <p role="status">Đang xác minh liên kết…</p>
      ) : !allowed ? (
        <>
          <p role="alert" className="text-sm text-destructive">
            Liên kết không hợp lệ hoặc đã hết hạn. Vui lòng yêu cầu liên kết mới.
          </p>
          <Link to="/forgot-password" className="mt-4 block text-sm text-primary">
            Yêu cầu liên kết mới
          </Link>
        </>
      ) : (
        <form onSubmit={submit} className="space-y-4">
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
            {busy ? "Đang cập nhật…" : "Lưu mật khẩu mới"}
          </Button>
        </form>
      )}
    </AuthCard>
  );
}
