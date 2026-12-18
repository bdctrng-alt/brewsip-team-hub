import { createFileRoute, Link, useHydrated } from "@tanstack/react-router";
import { useState, type FormEvent } from "react";
import { getSupabase } from "@/lib/supabase-access";
import { AuthCard } from "@/components/AuthCard";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { normalizePhone } from "@/lib/phone-login";
import { authError } from "@/lib/auth";
export const Route = createFileRoute("/forgot-password")({
  head: () => ({
    meta: [
      { title: "Quên mật khẩu — Brewsip" },
      { name: "description", content: "Khôi phục tài khoản Brewsip." },
      { property: "og:title", content: "Quên mật khẩu — Brewsip" },
      { property: "og:description", content: "Khôi phục tài khoản Brewsip." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: ForgotPassword,
});
function ForgotPassword() {
  const hydrated = useHydrated();
  const [email, setEmail] = useState("");
  const [busy, setBusy] = useState(false);
  const [sent, setSent] = useState(false);
  const [error, setError] = useState("");
  const phone = normalizePhone(email);
  async function submit(event: FormEvent) {
    event.preventDefault();
    // Phone logins have no mailbox: the store manager sets a new temporary password instead.
    if (phone) return;
    setBusy(true);
    setError("");
    try {
      const result = await (
        await getSupabase()
      ).auth.resetPasswordForEmail(email.trim(), {
        redirectTo: `${window.location.origin}/reset-password`,
      });
      if (result.error) setError(authError(result.error.code));
      else setSent(true);
    } catch {
      setError(authError());
    } finally {
      setBusy(false);
    }
  }
  return (
    <AuthCard
      title="Quên mật khẩu"
      description="Đăng nhập bằng số điện thoại: nhắn quản lý cửa hàng để được đặt lại mật khẩu. Đăng nhập bằng email: nhập email để nhận liên kết."
    >
      {sent ? (
        <p role="status" className="rounded-lg bg-accent p-4 text-sm">
          Nếu email có tài khoản, bạn sẽ nhận được hướng dẫn đặt lại mật khẩu. Hãy kiểm tra cả thư
          rác.
        </p>
      ) : (
        <form onSubmit={submit} className="space-y-4">
          <div className="space-y-2">
            <Label htmlFor="email">Số điện thoại hoặc email</Label>
            <Input
              id="email"
              type="text"
              inputMode="email"
              autoComplete="username"
              required
              value={email}
              onChange={(e) => setEmail(e.target.value)}
            />
          </div>
          {phone && (
            <p role="status" className="rounded-lg bg-accent p-3 text-sm">
              Tài khoản số điện thoại không lấy lại mật khẩu qua email. Hãy nhắn quản lý cửa hàng:
              quản lý mở hồ sơ của bạn, bấm <strong>Đặt lại mật khẩu</strong> và đưa bạn mật khẩu
              tạm. Đăng nhập xong, app sẽ cho bạn đặt mật khẩu mới.
            </p>
          )}
          {error && (
            <p role="alert" className="text-sm text-destructive">
              {error}
            </p>
          )}
          <Button type="submit" className="w-full" disabled={busy || !hydrated || !!phone}>
            {busy ? "Đang gửi…" : "Gửi liên kết"}
          </Button>
        </form>
      )}
      <Link to="/login" className="mt-5 block text-center text-sm text-primary">
        Quay lại đăng nhập
      </Link>
    </AuthCard>
  );
}
