import { useState } from "react";
import { createFileRoute } from "@tanstack/react-router";
import { useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { BellOff, BellRing } from "lucide-react";
import { toast } from "sonner";
import { PUSH_GROUPS, type PushGroup } from "@/lib/push";
import { savePushGroups, testPush } from "@/lib/push.functions";
import { PageHeader } from "@/components/AppShell";
import { LoadError } from "@/components/LoadError";
import { IosSteps } from "@/components/PushNotices";
import { usePush } from "@/components/usePush";
import { Button } from "@/components/ui/button";

export const Route = createFileRoute("/_authenticated/thong-bao")({
  head: () => ({
    meta: [
      { title: "Thông báo — Brewsip Staff" },
      { name: "description", content: "Bật thông báo trên điện thoại và chọn loại muốn nhận" },
      { property: "og:title", content: "Thông báo — Brewsip Staff" },
      {
        property: "og:description",
        content: "Bật thông báo trên điện thoại và chọn loại muốn nhận",
      },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Notices,
});

const message = (e: unknown) => (e instanceof Error ? e.message : "Chưa làm được. Thử lại nhé.");

function Notices() {
  const push = usePush();
  const { state } = push;
  return (
    <>
      <PageHeader title="Thông báo" desc="Điện thoại báo khi có việc, kể cả lúc không mở app" />
      {push.q.error ? (
        <LoadError text={push.q.error.message} onRetry={() => void push.q.refetch()} />
      ) : push.q.isPending ? (
        <p className="text-sm text-muted-foreground">Đang tải…</p>
      ) : !state?.key ? (
        <p className="rounded-xl border bg-card p-4 text-sm">
          Phần thông báo chưa mở. Quay lại sau nhé.
        </p>
      ) : (
        <div className="max-w-xl space-y-5">
          <ThisPhone push={push} />
          <Groups key={state.off.join()} groups={state.groups} off={state.off} />
        </div>
      )}
    </>
  );
}

function ThisPhone({ push }: { push: ReturnType<typeof usePush> }) {
  const { state, support, blocked, busy, error, endpoint } = push;
  const testFn = useServerFn(testPush);
  const [testing, setTesting] = useState(false);
  const on = !!state?.on && !blocked;
  const test = async () => {
    if (!endpoint) return;
    setTesting(true);
    try {
      await testFn({ data: { endpoint } });
      toast.success("Đã gửi thử. Thông báo hiện ra sau vài giây.");
    } catch (e) {
      toast.error(message(e));
    } finally {
      setTesting(false);
    }
  };
  return (
    <section className="space-y-3 rounded-xl border bg-card p-4 text-sm" aria-label="Máy này">
      <h2 className="flex items-center gap-2 text-base font-semibold">
        {on ? <BellRing className="size-5 text-green-700" /> : <BellOff className="size-5" />}
        {on ? "Máy này đang bật thông báo" : "Máy này chưa bật thông báo"}
      </h2>
      {support === "ios-install" && (
        <>
          <p>iPhone chỉ hiện thông báo khi app nằm trên màn hình chính. Làm một lần:</p>
          <IosSteps />
        </>
      )}
      {support === "ios-old" && (
        <p>
          iPhone này cần cập nhật lên iOS 16.4 trở lên: vào <b>Cài đặt</b> → <b>Cài đặt chung</b> →{" "}
          <b>Cập nhật phần mềm</b>.
        </p>
      )}
      {support === "none" && (
        <p>
          Trình duyệt này không nhận được thông báo. Mở app bằng <b>Chrome</b> (Android) hoặc{" "}
          <b>Safari</b> (iPhone), đừng mở trong Zalo hay Facebook.
        </p>
      )}
      {support === "ok" && blocked && (
        <p>
          Máy đang chặn thông báo của Brewsip. Vào <b>Cài đặt</b> của điện thoại → <b>Thông báo</b>{" "}
          → <b>Brewsip Staff</b> (Android: <b>Chrome</b>), bật <b>Cho phép</b>, rồi mở lại trang
          này.
        </p>
      )}
      {error && (
        <p role="alert" className="text-destructive">
          {error}
        </p>
      )}
      {support === "ok" && !blocked && (
        <div className="flex flex-wrap gap-2">
          {on ? (
            <>
              <Button disabled={testing || busy} onClick={() => void test()}>
                {testing ? "Đang gửi…" : "Gửi thử"}
              </Button>
              <Button variant="outline" disabled={busy} onClick={() => void push.turnOff()}>
                Tắt trên máy này
              </Button>
            </>
          ) : (
            <Button disabled={busy} onClick={() => void push.turnOn()}>
              {busy ? "Đang bật…" : "Bật thông báo"}
            </Button>
          )}
        </div>
      )}
    </section>
  );
}

function Groups({ groups, off }: { groups: PushGroup[]; off: PushGroup[] }) {
  const saveFn = useServerFn(savePushGroups);
  const queryClient = useQueryClient();
  const [now, setNow] = useState(off);
  const [busy, setBusy] = useState(false);
  const change = async (g: PushGroup) => {
    const next = now.includes(g) ? now.filter((x) => x !== g) : [...now, g];
    setNow(next);
    setBusy(true);
    try {
      await saveFn({ data: { off: next } });
      await queryClient.invalidateQueries({ queryKey: ["v1-push"] });
    } catch (e) {
      setNow(now);
      toast.error(message(e));
    } finally {
      setBusy(false);
    }
  };
  return (
    <section className="rounded-xl border bg-card p-4" aria-label="Loại thông báo">
      <h2 className="mb-1 font-semibold">Bạn muốn nhận</h2>
      <p className="mb-2 text-sm text-muted-foreground">Áp dụng cho mọi máy bạn đã bật.</p>
      <ul className="divide-y">
        {groups.map((g) => (
          <li key={g}>
            <label className="flex min-h-12 cursor-pointer items-center gap-3 py-2">
              <input
                type="checkbox"
                className="size-5 shrink-0 accent-primary"
                checked={!now.includes(g)}
                disabled={busy}
                onChange={() => void change(g)}
              />
              <span className="text-sm">
                <span className="block font-medium">{PUSH_GROUPS[g].label}</span>
                <span className="block text-muted-foreground">{PUSH_GROUPS[g].hint}</span>
              </span>
            </label>
          </li>
        ))}
      </ul>
    </section>
  );
}
