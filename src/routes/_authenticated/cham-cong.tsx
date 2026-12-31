import { Link, createFileRoute } from "@tanstack/react-router";
import { useState } from "react";
import { z } from "zod";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { CheckCircle2, QrCode } from "lucide-react";
import { getMyAttendance, punchAttendance, scanAttendance } from "@/lib/attendance.functions";
import {
  codeToSend,
  hm,
  hoursText,
  lateAskedText,
  outIsEarly,
  NO_COUNT,
  outNeedsNote,
  reasonMissing,
  saveTicket,
  type AttendanceRecord,
  type LeavingReasons,
} from "@/lib/attendance";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { addDays, dayLabel } from "@/lib/schedule";
import { localDate } from "@/lib/performance";
import { PageHeader } from "@/components/AppShell";
import { useAuth } from "@/components/AuthProvider";
import { Button } from "@/components/ui/button";
import { LeavingTasks } from "@/components/LeavingTasks";
import { CountOrLeave, LeavingStock } from "@/components/LeavingStock";
import { OtNoteBox } from "@/components/OtNoteBox";
import { MorningPrompt } from "@/components/StockMorning";
import { STOCK } from "@/components/StockQuick";
import {
  MY_REVENUE,
  RevenueAtOut,
  RevenueDueCard,
  sentText,
  useRevenueDue,
} from "@/components/RevenueDue";
import { saveMyRevenue } from "@/lib/shift-revenue.functions";
import { draftMissing, parseMoney, type RevenueDraft } from "@/lib/shift-revenue";
import { RegisterReminder } from "@/components/RegisterReminder";

export const Route = createFileRoute("/_authenticated/cham-cong")({
  validateSearch: z.object({ c: z.string().max(80).default("").catch("") }),
  head: () => ({
    meta: [
      { title: "Chấm công — Brewsip Staff" },
      { name: "description", content: "Vào ca / Ra ca bằng mã QR ở quầy" },
      { property: "og:title", content: "Chấm công — Brewsip Staff" },
      { property: "og:description", content: "Vào ca / Ra ca bằng mã QR ở quầy" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: CheckIn,
});

function RecordLine({ r, noNote }: { r: AttendanceRecord; noNote?: boolean }) {
  return (
    <li className="rounded-lg border bg-card p-3 text-sm">
      <div className="font-medium">
        {dayLabel(r.date)} · {r.shift_name ?? "Ngoài lịch"}
        {r.start && (
          <span className="font-normal text-muted-foreground">
            {" "}
            ({r.start}–{r.end})
          </span>
        )}
      </div>
      <div>
        Vào {hm(r.check_in)}
        {r.auto_in ? " (nối ca)" : ""} · Ra{" "}
        {r.check_out
          ? hm(r.check_out) + (r.auto_out ? " (nối ca)" : "")
          : r.forgot_out
            ? "quên bấm"
            : "—"}{" "}
        · Tính công {hoursText(r.paid_minutes)}
        {r.pay_status === "pending" && (
          <span className="text-amber-700"> · chờ quản lý xác nhận giờ</span>
        )}
        {r.pay_status === "refused" && <span className="text-amber-700"> · không tính giờ</span>}
        {r.late && (
          <span className="text-amber-700">
            {" "}
            · muộn {r.late_minutes} phút
            {r.late_status &&
              ` (${lateAskedText(r)}, ${
                r.late_status === "excused"
                  ? "không trừ điểm"
                  : r.late_points
                    ? `trừ ${r.late_points} điểm`
                    : "đã trừ điểm"
              })`}
          </span>
        )}
        {r.early && (
          <span className="text-amber-700">
            {" "}
            · về sớm {r.early_minutes} phút
            {r.early_status === "excused" ? " (được cho phép)" : ""}
            {r.early_status === "unexcused" ? " (không được cho phép, đã trừ điểm)" : ""}
            {!r.early_status ? " (chờ quản lý xem)" : ""}
          </span>
        )}
        {!!r.ot_minutes && (
          <span className="text-green-700">
            {" "}
            · tăng ca {hoursText(r.ot_minutes)}
            {r.ot_auto ? " (tự duyệt)" : " (quản lý đã duyệt)"}
          </span>
        )}
        {!!r.ot_reason && !r.ot_minutes && (
          <span className="text-muted-foreground"> · quản lý không duyệt tăng ca</span>
        )}
        {r.corrections.length > 0 && (
          <span className="text-muted-foreground"> · Quản lý đã sửa</span>
        )}
      </div>
      {r.ot_note && r.ot_reason && (
        <div className="text-muted-foreground">Lý do bạn ghi: {r.ot_note}</div>
      )}
      {!noNote && <OtNoteBox r={r} />}
    </li>
  );
}

function CheckIn() {
  const { access } = useAuth();
  const { c } = Route.useSearch();
  const navigate = Route.useNavigate();
  const scanFn = useServerFn(scanAttendance);
  const punchFn = useServerFn(punchAttendance);
  const client = useQueryClient();
  const mineFn = useServerFn(getMyAttendance);
  const today = localDate();
  const [done, setDone] = useState<{
    action: "in" | "out";
    r: AttendanceRecord & { checklists_opened?: number; handed_over?: number };
    /** Doanh thu ca sent together with Ra ca. */
    revenue?: string[];
  } | null>(null);
  const status = useQuery({
    queryKey: ["v1-attendance-scan", access?.userId, c],
    queryFn: async () => {
      const r = await scanFn({ data: { code: codeToSend(c) } });
      saveTicket(c, r.ticket);
      return r;
    },
    enabled: !!access && !!c && !done,
    retry: false,
  });
  const mine = useQuery({
    queryKey: ["v1-my-attendance", access?.userId, today, done?.r.id],
    queryFn: () => mineFn({ data: { from: addDays(today, -59), to: today } }),
    enabled: !!access,
    retry: false,
  });
  const leaving = status.data?.leaving ?? { slot: null, tasks: [] };
  const [error, setError] = useState("");
  const [outNote, setOutNote] = useState("");
  const [why, setWhy] = useState<LeavingReasons>({});
  const [tried, setTried] = useState(false);
  const revenueFn = useServerFn(saveMyRevenue);
  const [money, setMoney] = useState<RevenueDraft>({});
  const revenue = useRevenueDue(true, !!status.data?.open && !done).data ?? [];
  const m = useMutation({
    mutationFn: async (action: "in" | "out") => {
      try {
        // Before Ra ca: afterwards the shift is closed. Somebody else's figure is no reason to stop.
        const told: string[] = [];
        for (const d of action === "out" ? revenue : []) {
          const n = parseMoney(money[d.slot]?.text ?? "");
          if (money[d.slot]?.skip || typeof n !== "number") continue;
          const r = await revenueFn({
            data: { store: d.store_id, date: d.date, slot: d.slot, revenue: n },
          });
          told.push(sentText(d.slot, r));
        }
        const note = action === "out" && outNote.trim() ? outNote.trim() : undefined;
        const reasons =
          action === "out"
            ? leaving.tasks.map((t) => ({
                task: t.id,
                reason: why[t.id]!.reason!,
                note: why[t.id]!.note,
              }))
            : undefined;
        const stock =
          action === "out" && status.data?.stock
            ? { done: true as const, no_count: status.data.count_first ? NO_COUNT : "" }
            : undefined;
        const r = await punchFn({ data: { code: codeToSend(c), action, note, reasons, stock } });
        setDone({ action, r, revenue: told });
        void client.invalidateQueries({ queryKey: [MY_REVENUE] });
        // On shift now: Kho takes what this person writes down.
        void client.invalidateQueries({ queryKey: [STOCK] });
        setError("");
        // The code is single-use from here on: drop it from the address bar.
        void navigate({ search: { c: "" }, replace: true });
      } catch (e) {
        const text = e instanceof Error ? e.message : "Không chấm công được.";
        // A colleague left meanwhile, so this is the last one now: the reminder comes with the refetch.
        setError(
          action === "out" && status.data?.stock && text.includes("Gửi Kiểm hàng")
            ? "Bây giờ bạn là người ra ca cuối cùng. Chọn Kiểm hàng hoặc Vẫn ra ca."
            : text,
        );
        // Work left can change while this page is open (a colleague leaves, a shift ends).
        if (action === "out") void status.refetch();
      }
    },
  });
  const s = status.data;
  // Ids of the boxes still to be filled in, top to bottom.
  const noNote = outNeedsNote(s) && !outNote.trim();
  const missing = [
    ...leaving.tasks.filter((t) => reasonMissing(why[t.id])).map((t) => `why-${t.id}`),
    ...(noNote ? ["out-note"] : []),
    ...revenue.filter((d) => draftMissing(money[d.slot])).map((d) => `rev-${d.slot}`),
  ];
  // The button stays tappable and leads to the empty box: a greyed one looked broken (Owner 2026-12-26).
  const leave = () => {
    setTried(true);
    if (!missing.length) return m.mutate("out");
    const box = document.getElementById(missing[0]!);
    box?.focus({ preventScroll: true });
    box?.scrollIntoView({ block: "center", behavior: "smooth" });
  };
  return (
    <>
      <PageHeader title="Chấm công" desc="Vào ca / Ra ca bằng mã QR ở quầy" />
      {done && (
        <section
          className="mb-5 rounded-xl border border-green-400 bg-green-50 p-5 text-green-950"
          role="status"
        >
          <h2 className="flex items-center gap-2 text-lg font-semibold">
            <CheckCircle2 className="size-5" />
            {done.action === "in" ? "Đã Vào ca" : "Đã Ra ca"} lúc{" "}
            {hm(done.action === "in" ? done.r.check_in : done.r.check_out)}
          </h2>
          <p className="mt-1">
            {done.r.shift_name
              ? `${done.r.shift_name} ${done.r.start}–${done.r.end}`
              : "Không có ca nào trong lịch lúc này: Quản lý sẽ xem lại."}
            {done.action === "in" && done.r.late && ` · Muộn ${done.r.late_minutes} phút.`}
            {done.action === "out" && ` · Tính công ${hoursText(done.r.paid_minutes)}.`}
          </p>
          {done.action === "out" &&
            (done.r.early || (!!done.r.early_minutes && done.r.early_note)) && (
              <p className="mt-2">
                Về sớm {done.r.early_minutes} phút. Lý do bạn đã ghi: {done.r.early_note ?? "—"}
                {done.r.early && " · chờ quản lý xem"}.
              </p>
            )}
          {done.action === "out" && !!done.r.handed_over && (
            <p className="mt-2">Đã chuyển {done.r.handed_over} việc chưa xong sang ca sau.</p>
          )}
          {done.revenue?.map((x) => (
            <p key={x} className="mt-2">
              {x}
            </p>
          ))}
          {done.action === "out" && <OtNoteBox r={done.r} />}
          {done.action === "in" && (
            <p className="mt-2">
              <Link to="/checklist-ca" className="font-medium underline">
                {done.r.checklists_opened
                  ? "Checklist ca hôm nay đã mở. Bấm vào đây để làm."
                  : "Mở checklist ca"}
              </Link>
            </p>
          )}
        </section>
      )}
      {done?.action === "in" && done.r.store_id && <MorningPrompt store={done.r.store_id} />}
      {/* Not while a scanned code waits for Vào ca / Ra ca: leaving the page would lose it. */}
      {!c && !done && <RevenueDueCard />}
      {(!c || done) && <RegisterReminder today={today} />}
      {!c && !done && (
        <section className="mb-5 rounded-xl border bg-card p-5 text-sm">
          <h2 className="mb-1 flex items-center gap-2 font-semibold">
            <QrCode className="size-4" /> Cách chấm công
          </h2>
          <p>
            Mở <b>camera điện thoại</b>, quét mã QR trên máy ở quầy. Điện thoại sẽ mở trang này, bạn
            bấm <b>Vào ca</b> hoặc <b>Ra ca</b>. Mã đổi mỗi 30 giây, nên phải quét tại quán và mở
            ngay trong 1 phút.
          </p>
        </section>
      )}
      {c && !done && (
        <section className="mb-5 rounded-xl border bg-card p-5">
          {status.isLoading && <p className="text-sm">Đang kiểm tra mã…</p>}
          {status.error && <p role="alert">{status.error.message}</p>}
          {s && (
            <>
              <h2 className="mb-2 text-lg font-semibold">Brewsip {s.store_name}</h2>
              {s.code_at && Date.now() - Date.parse(s.code_at) > 90_000 && (
                <p className="mb-3 rounded-lg border border-blue-200 bg-blue-50 p-2 text-sm text-blue-950">
                  Bạn quét mã lúc <b>{hm(s.code_at)}</b>. Giờ chấm công sẽ tính theo lúc quét mã,
                  không tính thời gian đăng nhập.
                </p>
              )}
              {s.today.length > 0 ? (
                <ul className="mb-3 text-sm">
                  {s.today.map((t) => (
                    <li key={t.shift_name + t.start}>
                      Ca hôm nay: <b>{t.shift_name}</b> {t.start}–{t.end}
                      {t.done ? " · đã chấm" : ""}
                    </li>
                  ))}
                </ul>
              ) : (
                <p className="mb-3 text-sm text-muted-foreground">
                  Hôm nay bạn không có ca trong lịch.
                </p>
              )}
              {s.open ? (
                <>
                  <p className="mb-3 text-sm">
                    Bạn đang trong ca <b>{s.open.shift_name ?? "ngoài lịch"}</b>, vào lúc{" "}
                    {hm(s.open.check_in)}.
                  </p>
                  <LeavingTasks leaving={leaving} value={why} onChange={setWhy} />
                  {outNeedsNote(s) && (
                    <div className="mb-3 space-y-2 rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm text-amber-950">
                      {outIsEarly(s) ? (
                        <p>
                          Bạn về sớm{" "}
                          <b>
                            {(s.out_early ?? 0) < 60
                              ? `${s.out_early} phút`
                              : hoursText(s.out_early ?? 0)}
                          </b>{" "}
                          so với giờ hết ca (ca {s.open.start}–{s.open.end}). Lương tính đến lúc bạn
                          Ra ca.
                        </p>
                      ) : (
                        <p>
                          Bạn làm ngoài giờ ca <b>{hoursText(s.out_outside ?? 0)}</b> (ca{" "}
                          {s.open.start}–{s.open.end}). Quá {s.note_after ?? 10} phút thì phải ghi
                          lý do để quản lý duyệt tăng ca.
                        </p>
                      )}
                      <Label htmlFor="out-note">
                        {outIsEarly(s)
                          ? "Vì sao bạn về sớm? (bắt buộc)"
                          : "Vì sao bạn ra ca muộn (hoặc vào ca sớm)? (bắt buộc)"}
                      </Label>
                      <Textarea
                        id="out-note"
                        aria-invalid={tried && noNote}
                        className={tried && noNote ? "border-2 border-red-600" : ""}
                        maxLength={500}
                        placeholder={
                          outIsEarly(s)
                            ? "Ví dụ: bị ốm, việc gia đình"
                            : "Ví dụ: khách đông, ở lại dọn quầy"
                        }
                        value={outNote}
                        onChange={(e) => setOutNote(e.target.value)}
                      />
                      {tried && noNote && (
                        <p role="alert" className="font-semibold text-red-700">
                          Gõ lý do vào ô này rồi bấm Ra ca.
                        </p>
                      )}
                    </div>
                  )}
                  <RevenueAtOut due={revenue} value={money} onChange={setMoney} tried={tried} />
                  {s.stock && s.open.store_id && s.open.check_in && (
                    <LeavingStock store={s.open.store_id} since={s.open.check_in} />
                  )}
                  {tried && missing.length > 0 && (
                    <p role="alert" className="mb-2 text-sm font-semibold text-red-700">
                      Chưa Ra ca được: còn {missing.length} ô
                      {missing.some((x) => x.startsWith("rev-")) ? "" : " lý do"} ở trên chưa điền.
                    </p>
                  )}
                  {/* Only a reminder, nothing to tick (Owner 2026-12-31). */}
                  <p className="mb-3 rounded-lg border border-blue-200 bg-blue-50 p-3 text-base font-semibold text-blue-950">
                    Bạn đã dọn quầy và giao ca chưa?
                  </p>
                  {s.count_first ? (
                    <CountOrLeave disabled={m.isPending} onLeave={leave} />
                  ) : (
                    <Button
                      size="lg"
                      className="h-auto min-h-12 w-full whitespace-normal"
                      disabled={m.isPending}
                      onClick={leave}
                    >
                      {s.stock ? "Đã ghi đủ, Ra ca" : "Ra ca"}
                    </Button>
                  )}
                </>
              ) : (
                <Button
                  size="lg"
                  className="w-full"
                  disabled={m.isPending}
                  onClick={() => m.mutate("in")}
                >
                  Vào ca
                </Button>
              )}
              {error && (
                <p role="alert" className="mt-3 text-red-700">
                  {error}
                </p>
              )}
            </>
          )}
        </section>
      )}
      <h2 className="mb-2 font-semibold">Chấm công 60 ngày gần đây</h2>
      {mine.error && <p role="alert">{mine.error.message}</p>}
      {mine.data?.length === 0 && <p className="text-sm text-muted-foreground">Chưa có.</p>}
      <ul className="space-y-2">
        {mine.data?.map((r) => (
          <RecordLine key={r.id} r={r} noNote={done?.action === "out" && done.r.id === r.id} />
        ))}
      </ul>
    </>
  );
}
