import type { ReactNode } from "react";
import { AccountMenu } from "./AccountMenu";
import { useAuth } from "./AuthProvider";
import { Button } from "./ui/button";
import { ShieldCheck } from "lucide-react";

export function AccessGuard({ children }: { children: ReactNode }) {
  const { access, accessLoading, accessError, refreshAccess } = useAuth();
  if (accessLoading)
    return (
      <p role="status" className="p-8 text-center">
        Đang tải quyền truy cập…
      </p>
    );
  if (!access || accessError)
    return (
      <section className="mx-auto max-w-xl rounded-xl border bg-card p-6">
        <div className="mb-3 flex items-center justify-between">
          <ShieldCheck className="size-7 text-primary" />
          <AccountMenu />
        </div>
        <h1 className="text-xl font-semibold">V1 chưa mở vận hành</h1>
        <p role="alert" className="my-4 text-sm text-muted-foreground">
          {accessError || "Tài khoản chưa được cấp quyền vận hành."}
        </p>
        <Button onClick={refreshAccess}>Kiểm tra lại</Button>
      </section>
    );
  return children;
}
