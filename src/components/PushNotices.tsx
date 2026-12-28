import { useEffect, useRef } from "react";
import { useServerFn } from "@tanstack/react-start";
import { Link, useNavigate } from "@tanstack/react-router";
import { BellRing, Share } from "lucide-react";
import { useState } from "react";
import { jumpTo } from "@/lib/jump";
import { askedLater, askLater, readTarget, targetFromHash, type PushTarget } from "@/lib/push";
import { currentSubscription, phoneOf } from "@/lib/push-phone";
import { savePush } from "@/lib/push.functions";
import { Button } from "@/components/ui/button";
import { useOpenInbox } from "./ApprovalInbox";
import { useAuth } from "./AuthProvider";
import { useStore } from "./StoreContext";
import { usePush } from "./usePush";

/** In the app shell: a tapped notice goes to its store and card, and the phone follows who is signed in. */
export function PushLanding() {
  const { access } = useAuth();
  const { store, setStore } = useStore();
  const navigate = useNavigate();
  const { open } = useOpenInbox();
  const saveFn = useServerFn(savePush);

  const go = (t: PushTarget) => {
    if (t.kind)
      return void open({
        kind: t.kind,
        store_id: t.store ?? null,
        store_name: "",
        count: 1,
        note: t.note ?? null,
      });
    if (t.store && t.store !== store && access?.stores.some((s) => s.id === t.store))
      setStore(t.store);
    void navigate({ href: t.url });
    if (t.jump) jumpTo(t.jump);
  };
  const latest = useRef(go);
  useEffect(() => {
    latest.current = go;
  });

  useEffect(() => {
    // Opened by a notice: sw.js puts where to go behind "#tb=".
    const t = targetFromHash(window.location.hash);
    if (t) latest.current(t);
    if (!("serviceWorker" in navigator)) return;
    const onMessage = (e: MessageEvent) => {
      const d = e.data as { type?: string; go?: unknown } | null;
      const to = d?.type === "brewsip-open" ? readTarget(d.go) : null;
      if (to) latest.current(to);
    };
    navigator.serviceWorker.addEventListener("message", onMessage);
    return () => navigator.serviceWorker.removeEventListener("message", onMessage);
  }, []);

  const userId = access?.userId;
  useEffect(() => {
    if (!userId) return;
    // Phones renew their address now and then, and another person may have signed in on this one.
    void currentSubscription()
      .then((sub) => sub && saveFn({ data: phoneOf(sub) }))
      .catch(() => {});
  }, [userId, saveFn]);
  return null;
}

export function IosSteps() {
  return (
    <ol className="list-decimal space-y-1.5 pl-5">
      <li>
        Bấm nút <b>Chia sẻ</b> <Share className="inline size-4 align-text-bottom" /> của Safari
        (thanh dưới cùng, có máy phải bấm dấu <b>…</b> trước).
      </li>
      <li>
        Kéo xuống, chọn <b>Thêm vào MH chính</b>, rồi bấm <b>Thêm</b>.
      </li>
      <li>
        Mở app từ biểu tượng <b>Brewsip Staff</b> vừa hiện trên màn hình, đăng nhập lại rồi bấm{" "}
        <b>Bật thông báo</b>.
      </li>
    </ol>
  );
}

/** On Tổng quan until this phone is switched on; "Để sau" hides it for two weeks. */
export function PushPrompt() {
  const { state, support, busy, error, blocked, turnOn } = usePush();
  const [later, setLater] = useState(askedLater);
  if (later || !state?.key || state.on || blocked) return null;
  if (support !== "ok" && support !== "ios-install") return null;
  return (
    <section
      aria-label="Bật thông báo"
      className="mb-5 rounded-xl border border-blue-300 bg-blue-50 p-4 text-sm dark:bg-blue-950/30"
    >
      <h2 className="mb-1 flex items-center gap-2 font-semibold">
        <BellRing className="size-4" /> Nhận thông báo trên điện thoại
      </h2>
      {support === "ios-install" ? (
        <div className="mb-3 space-y-2">
          <p>iPhone chỉ hiện thông báo khi app nằm trên màn hình chính. Làm một lần:</p>
          <IosSteps />
        </div>
      ) : (
        <p className="mb-3">
          Có việc mới là điện thoại báo ngay, kể cả khi bạn không mở app. Bấm <b>Bật thông báo</b>{" "}
          rồi chọn <b>Cho phép</b>.
        </p>
      )}
      {error && (
        <p role="alert" className="mb-2 text-destructive">
          {error}
        </p>
      )}
      <div className="flex flex-wrap items-center gap-2">
        {support === "ok" && (
          <Button disabled={busy} onClick={() => void turnOn()}>
            {busy ? "Đang bật…" : "Bật thông báo"}
          </Button>
        )}
        <Button
          variant="ghost"
          onClick={() => {
            askLater();
            setLater(true);
          }}
        >
          Để sau
        </Button>
        <Link to="/thong-bao" className="ml-auto underline underline-offset-2">
          Chọn loại thông báo
        </Link>
      </div>
    </section>
  );
}
