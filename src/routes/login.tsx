import { createFileRoute, Link, useNavigate } from "@tanstack/react-router";
import { useEffect, useState, type FormEvent } from "react";
import { getSupabase } from "@/lib/supabase-access";
import { useAuth } from "@/components/AuthProvider";
import { AuthCard } from "@/components/AuthCard";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { authError } from "@/lib/auth";
import { loginIdentifier, mustChangePassword, safeNext } from "@/lib/phone-login";
import { z } from "zod";

export const Route = createFileRoute("/login")({
  validateSearch: z.object({ next: z.string().max(300).optional().catch(undefined) }),
  head: () => ({
    meta: [
      { title: "Đăng nhập — Brewsip" },
      { name: "description", content: "Đăng nhập tài khoản Brewsip." },
      { property: "og:title", content: "Đăng nhập — Brewsip" },
      { property: "og:description", content: "Đăng nhập tài khoản Brewsip." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Login,
});
function Login() {
  const { user, loading, recovery, invite } = useAuth();
  const navigate = useNavigate();
  const { next } = Route.useSearch();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  useEffect(() => {
    // Single post-sign-in navigation, after AuthProvider verified the user and its invite state.
    if (!loading && user) {
      const back = safeNext(next);
      // A scanned QR code (/cham-cong?c=…) or any page the person opened before logging in.
      if (!invite && !recovery && !mustChangePassword(user) && back) {
        void navigate({ href: back, replace: true });
        return;
      }
      void navigate({
        to: invite
          ? "/accept-invite"
          : recovery
            ? "/reset-password"
            : mustChangePassword(user)
              ? "/doi-mat-khau"
              : "/",
        replace: true,
      });
    }
  }, [user, loading, recovery, invite, navigate, next]);
  async function submit(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError("");
    try {
      const result = await (
        await getSupabase()
      ).auth.signInWithPassword({ email: loginIdentifier(email), password });
      // On success, navigation waits for the verified user (effect above).
      if (result.error) setError(authError(result.error.code));
    } catch {
      setError(authError());
    } finally {
      setBusy(false);
    }
  }
  return (
    <AuthCard title="Đăng nhập" description="Chào mừng bạn đến với hệ thống quản lý Brewsip.">
      <form onSubmit={submit} className="space-y-4">
        <div className="space-y-2">
          <Label htmlFor="email">Số điện thoại hoặc email</Label>
          <Input
            id="email"
            type="text"
            inputMode="email"
            autoComplete="username"
            placeholder="Ví dụ: 0912345678"
            required
            value={email}
            onChange={(e) => setEmail(e.target.value)}
          />
        </div>
        <div className="space-y-2">
          <Label htmlFor="password">Mật khẩu</Label>
          <Input
            id="password"
            type="password"
            autoComplete="current-password"
            required
            value={password}
            onChange={(e) => setPassword(e.target.value)}
          />
        </div>
        {error && (
          <p role="alert" className="text-sm text-destructive">
            {error}
          </p>
        )}
        <Button type="submit" className="w-full" disabled={busy || loading}>
          {busy ? "Đang đăng nhập…" : loading ? "Đang kiểm tra phiên…" : "Đăng nhập"}
        </Button>
        <Link to="/forgot-password" className="block text-center text-sm text-primary">
          Quên mật khẩu?
        </Link>
      </form>
      <p className="mt-6 text-xs text-muted-foreground">
        Tài khoản do người quản lý cung cấp. Không hỗ trợ đăng ký công khai.
      </p>
    </AuthCard>
  );
}
