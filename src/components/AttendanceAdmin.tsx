import { useEffect, useState } from "react";
import { ChevronRight } from "lucide-react";
import { toast } from "sonner";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import {
  approveHours,
  approveHoursMany,
  createKiosk,
  fixAttendance,
  getAttendanceDay,
  listKiosks,
  approveOvertime,
  markEarly,
  markNoShow,
  markShiftLeave,
  revokeKiosk,
  unbindKiosk,
  voidPunch,
} from "@/lib/attendance.functions";
import {
  hm,
  canDecideOt,
  isDefaultOtReason,
  lateCounts,
  otOnFix,
  outsideMinutes,
  outsideOf,
  hoursText,
  makeUpOf,
  pendingOf,
  vnIso,
  vnTime,
  workedMinutes,
  type AttendanceRecord,
  type DayShift,
  type VoidedPunch,
} from "@/lib/attendance";
import { addDays, dayLabel } from "@/lib/schedule";
import { localDate } from "@/lib/performance";
import { isJumping, jumpTo } from "@/lib/jump";
import { DayNav } from "@/components/StockDayNav";
import { FoldCard, Help } from "@/components/Help";
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { PersonName } from "@/components/PersonName";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { AttendanceMonth } from "@/components/AttendanceMonth";
import { ConfirmButton } from "@/components/ConfirmButton";
import { LateLevel } from "@/components/LateLevel";
import { useAttendanceDays } from "@/components/useAttendanceDays";
import { BulkApprove } from "@/components/BulkApprove";
import { useSave } from "@/components/useSave";

function statusOf(s: DayShift) {
  const r = s.record;
  if (!r?.check_in && s.leave_reason) return `Nghỉ có phép · “${s.leave_reason}”`;
  if (!r?.check_in && s.no_show?.marked)
    return `Tự ý bỏ ca${s.no_show.repeat ? " (tái phạm)" : ""} · trừ ${s.no_show.points} điểm`;
  if (!r?.check_in)
    return s.ended ? "Vắng (không vào ca)" : s.started ? "Chưa vào ca" : "Chưa tới giờ";
  if (r.check_out) return `Đã ra ca · ${hoursText(r.paid_minutes)}`;
  if (r.forgot_out) return "Quên Ra ca · chưa tính giờ, chờ quản lý xác nhận giờ ra";
  return "Đang làm";
}

/** Quản lý trở lên: one day's shifts and check-ins, with fixes (reason required, history kept). */
export function AttendanceTab({
  store,
  onSchedule,
}: {
  store: string;
  /** Opens "Xếp lịch" on the week of this day. */
  onSchedule?: ((date: string) => void) | undefined;
}) {
  const today = localDate();
  const [date, setDate] = useState(today);
  const fetchDay = useServerFn(getAttendanceDay);
  const q = useQuery({
    queryKey: ["v1-attendance-day", store, date],
    queryFn: () => fetchDay({ data: { store, date } }),
    retry: false,
  });
  const [adding, setAdding] = useState(false);
  const [view, setView] = useState<"day" | "month">("day");
  const pick = (d: string) => {
    setDate(d);
    setView("day");
  };
  return (
    <div className="space-y-4">
      <Tabs value={view} onValueChange={(v) => setView(v as "day" | "month")}>
        <TabsList aria-label="Cách xem">
          <TabsTrigger value="day">Xem từng ngày</TabsTrigger>
          <TabsTrigger value="month">Bảng cả tháng</TabsTrigger>
        </TabsList>
      </Tabs>
      {view === "month" && <AttendanceMonth store={store} today={today} onPick={pick} />}
      {view === "day" && (
        <>
          <PendingList
            store={store}
            today={today}
            current={date}
            onPick={setDate}
            onSchedule={onSchedule}
          />
          <DayNav date={date} today={today} future onDate={setDate} />
          <Help title="Giờ công và đi muộn được tính thế nào?">
            <ul className="list-disc space-y-1 pl-4">
              <li>
                Muộn = vào ca trễ quá 10 phút (trễ từ 1 đến 10 phút không tính). Chọn mức theo lúc
                bạn đó nhắn nhóm để xin, app tự trừ đúng số điểm.
              </li>
              <li>Giờ công chỉ tính trong giờ ca.</li>
              <li>
                Quên Ra ca hoặc chấm công ngoài lịch thì chưa tính giờ cho tới khi quản lý duyệt.
                Không ai tự duyệt cho mình, trừ Owner.
              </li>
              <li>
                Chấm nhầm ngoài lịch thì bấm "Hủy, chấm nhầm": lượt đó ẩn đi và không tính giờ. Cần
                lấy lại thì mở "Đã hủy" ở ngày đó rồi bấm Khôi phục.
              </li>
              <li>
                Làm ngoài giờ ca không quá 10 phút được tự duyệt tăng ca, quá 10 phút thì quản lý
                duyệt.
              </li>
              <li>
                Ca của Quản lý không cần duyệt tăng ca hay chọn mức đi muộn, vì Quản lý tự xếp lịch.
                Giờ công của Quản lý tính theo ca đã xếp: làm thêm thì xếp thêm ca.
              </li>
              <li>
                Làm liền nhiều ca thì chỉ cần Vào ca đầu và Ra ca cuối, app tự nối ca (ghi "nối
                ca").
              </li>
              <li>Sửa chấm công phải ghi lý do, mọi lần sửa đều được lưu lại.</li>
            </ul>
          </Help>
          {q.isLoading && <p className="text-sm">Đang tải…</p>}
          {q.error && <p role="alert">{q.error.message}</p>}
          {q.data && (
            <>
              {q.data.shifts.length === 0 && (
                <p className="text-sm">Ngày này không có ai trong lịch.</p>
              )}
              <ul className="space-y-2">
                {q.data.shifts.map((s) => (
                  <ShiftRow key={s.assignment_id} s={s} store={store} date={date} />
                ))}
              </ul>
              {q.data.unscheduled.length > 0 && (
                <h3 className="pt-2 font-semibold">Chấm công ngoài lịch</h3>
              )}
              <ul className="space-y-2">
                {q.data.unscheduled.map((r) => (
                  <UnscheduledRow
                    key={r.id}
                    r={r}
                    store={store}
                    date={date}
                    onSchedule={onSchedule}
                  />
                ))}
              </ul>
              {!!q.data.voided?.length && <VoidedList rows={q.data.voided} />}
              {adding ? (
                <FixForm
                  store={store}
                  date={date}
                  employees={q.data.employees}
                  onDone={() => setAdding(false)}
                />
              ) : (
                <Button variant="outline" size="sm" onClick={() => setAdding(true)}>
                  Thêm chấm công ngoài lịch
                </Button>
              )}
            </>
          )}
        </>
      )}
    </div>
  );
}

const PENDING_DAYS = 31;
/** Lines shown before "Xem thêm", so the day below stays within reach. */
const FIRST = 5;
const MAKE_UP_HOW =
  "Khi xếp, chọn đủ các ca người đó đã làm rồi Lưu lịch (tuần còn là bản nháp thì bấm thêm Công bố lịch). App tự gắn giờ vào ca, không cộng tiền ăn hai lần.";

/** Everything left to handle in the last 31 days, so the manager doesn't open each day. */
function PendingList({
  store,
  today,
  current,
  onPick,
  onSchedule,
}: {
  store: string;
  today: string;
  current: string;
  onPick: (d: string) => void;
  onSchedule?: ((d: string) => void) | undefined;
}) {
  const q = useAttendanceDays(store, addDays(today, 1 - PENDING_DAYS), today);
  const loading = q.isLoading;
  const [all, setAll] = useState(false);
  // Newest day first.
  const items = [...(q.data ?? [])].reverse().flatMap(pendingOf);
  // From Tổng quan with a single thing left: straight to its card, no second tap.
  const only = items.length === 1 ? items[0] : undefined;
  useEffect(() => {
    if (!only || !isJumping("attendance")) return;
    onPick(only.date);
    jumpTo(only.id);
  }, [only, onPick]);
  const makeUp = [...(q.data ?? [])].reverse().flatMap(makeUpOf);
  const approveMany = useServerFn(approveHoursMany);
  const hours = [...(q.data ?? [])]
    .reverse()
    .flatMap((d) =>
      d.unscheduled
        .filter((r) => r.pay_status === "pending" && r.check_out && !r.self && workedMinutes(r) > 0)
        .map((r) => ({ r, date: d.date })),
    );
  return (
    <section
      className="rounded-xl border bg-card p-3 text-sm"
      data-jump={q.data ? "attendance" : undefined}
    >
      <h3 className="font-semibold">
        Cần xử lý trong {PENDING_DAYS} ngày qua
        {q.data && ` (${items.length})`}
      </h3>
      {loading && <p className="text-muted-foreground">Đang kiểm tra…</p>}
      {q.error && (
        <p role="alert" className="text-red-700">
          Chưa tải được danh sách này. Tải lại trang để thử lại.
        </p>
      )}
      {q.data && items.length === 0 && (
        <p className="text-green-700">Không còn việc nào cần xử lý.</p>
      )}
      {items.length > 0 && (
        <ul className="mt-2 divide-y">
          {(all ? items : items.slice(0, FIRST)).map((it, i) => (
            <li key={i}>
              <button
                type="button"
                className={`flex min-h-12 w-full items-center gap-3 rounded-lg px-2 py-1.5 text-left hover:bg-muted ${
                  it.date === current ? "bg-muted" : ""
                }`}
                onClick={() => {
                  onPick(it.date);
                  jumpTo(it.id);
                }}
              >
                <span className="min-w-0 flex-1">
                  <span className="block font-medium">{it.name}</span>
                  <span className="block text-amber-700">{it.what}</span>
                </span>
                <span className="shrink-0 text-right text-muted-foreground">
                  {dayLabel(it.date)}
                </span>
                <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
              </button>
            </li>
          ))}
        </ul>
      )}
      {items.length > FIRST && (
        <Button
          variant="ghost"
          className="min-h-11 w-full text-primary"
          onClick={() => setAll(!all)}
        >
          {all ? "Thu gọn" : `Xem thêm ${items.length - FIRST} việc`}
        </Button>
      )}
      <BulkApprove
        what="lượt ngoài lịch"
        items={hours.map(({ r, date }) => ({
          id: r.id,
          text: (
            <>
              {dayLabel(date)} · <b>{r.name}</b> · {hm(r.check_in)}–{hm(r.check_out)}: tính đủ{" "}
              {hoursText(workedMinutes(r))}
            </>
          ),
        }))}
        run={(ids) =>
          approveMany({
            data: {
              items: hours
                .filter(({ r }) => ids.includes(r.id))
                .map(({ r }) => ({ id: r.id, minutes: workedMinutes(r) })),
            },
          })
        }
        keys={["v1-attendance-day", "v1-my-attendance", "v1-inbox"]}
      />
      {makeUp.length > 0 && (
        <div className="mt-3 border-t pt-3" data-jump="make_up">
          <h4 className="font-semibold">Cần xếp lịch bù ({makeUp.length})</h4>
          <p className="text-xs text-muted-foreground">
            Các ngày này đã duyệt giờ và đã cộng tiền ăn nhưng trong lịch chưa có ca. {MAKE_UP_HOW}
          </p>
          <ul className="mt-2 space-y-1">
            {makeUp.map(({ r, date }) => (
              <li
                key={r.id}
                className="flex flex-wrap items-center justify-between gap-2 px-2 py-1"
              >
                <span>
                  <span className="font-medium">{dayLabel(date)}</span> · <b>{r.name}</b> ·{" "}
                  {hm(r.check_in)}–{hm(r.check_out)} · {r.meals} bữa ăn
                </span>
                {onSchedule && (
                  <Button size="sm" variant="outline" onClick={() => onSchedule(date)}>
                    Xếp lịch bù
                  </Button>
                )}
              </li>
            ))}
          </ul>
        </div>
      )}
    </section>
  );
}

function History({ r }: { r: AttendanceRecord }) {
  if (r.corrections.length === 0) return null;
  return (
    <details className="mt-1 text-xs text-muted-foreground">
      <summary>Lịch sử sửa ({r.corrections.length})</summary>
      <ul className="mt-1 space-y-1">
        {r.corrections.map((c, i) => (
          <li key={i}>
            {new Date(c.at).toLocaleString("vi-VN", { timeZone: "Asia/Ho_Chi_Minh" })} ·{" "}
            <PersonName id={c.by} />: vào {hm(c.old_in)} → {hm(c.new_in)}, ra {hm(c.old_out)} →{" "}
            {hm(c.new_out)} · “{c.reason}”
          </li>
        ))}
      </ul>
    </details>
  );
}

function ShiftRow({ s, store, date }: { s: DayShift; store: string; date: string }) {
  const [edit, setEdit] = useState(false);
  const [extra, setExtra] = useState<"ot" | "leave" | "noshow" | null>(null);
  const r = s.record;
  const warn =
    (!r?.check_in && s.ended && !s.leave_reason) || r?.forgot_out || lateCounts(r) || r?.early;
  return (
    <li
      data-jump={s.assignment_id}
      className={`rounded-xl border bg-card p-3 text-sm ${warn ? "border-amber-400" : ""}`}
    >
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <b>{s.name}</b> · {s.shift_name} {s.start}–{s.end}
          <div>
            {r?.check_in && (
              <>
                Vào {hm(r.check_in)}
                {r.in_source === "manual" ? " (sửa tay)" : r.auto_in ? " (nối ca)" : ""} · Ra{" "}
                {hm(r.check_out)}
                {r.out_source === "manual" ? " (sửa tay)" : r.auto_out ? " (nối ca)" : ""} ·{" "}
              </>
            )}
            <span className={warn ? "text-amber-700" : ""}>{statusOf(s)}</span>
            {r?.late && (
              <span className={lateCounts(r) ? "text-amber-700" : ""}>
                {" "}
                · muộn {r.late_minutes} phút
              </span>
            )}
            {!!r?.early_minutes && (
              <span className="text-amber-700"> · về sớm {r.early_minutes} phút</span>
            )}
            {!!r?.ot_minutes && (
              <span className="text-green-700">
                {" "}
                · tăng ca {hoursText(r.ot_minutes)}{" "}
                {r.ot_auto ? "(tự duyệt, không quá 10 phút)" : "(đã duyệt)"}
              </span>
            )}
            {!!r?.ot_reason && !r.ot_minutes && (
              <span className="text-muted-foreground"> · không duyệt tăng ca</span>
            )}
          </div>
        </div>
        <div className="flex flex-wrap gap-2">
          {r?.check_in ? (
            canDecideOt(r) &&
            !r.self && (
              <>
                <Button
                  size="sm"
                  variant="outline"
                  onClick={() => setExtra((v) => (v === "ot" ? null : "ot"))}
                >
                  {r.ot_reason ? "Đổi duyệt tăng ca" : "Duyệt tăng ca"}
                </Button>
                {!r.ot_reason && extra !== "ot" && <RefuseOt r={r} />}
              </>
            )
          ) : (
            <>
              <Button
                size="sm"
                variant="outline"
                onClick={() => setExtra((v) => (v === "leave" ? null : "leave"))}
              >
                {s.leave_reason ? "Bỏ nghỉ có phép" : "Nghỉ có phép"}
              </Button>
              {s.no_show && (
                <Button
                  size="sm"
                  variant="outline"
                  className={s.no_show.marked ? "" : "border-red-300 text-red-700"}
                  onClick={() => setExtra((v) => (v === "noshow" ? null : "noshow"))}
                >
                  {s.no_show.marked ? "Bỏ đánh dấu bỏ ca" : "Tự ý bỏ ca"}
                </Button>
              )}
            </>
          )}
          <Button size="sm" variant="outline" onClick={() => setEdit((v) => !v)}>
            {r ? "Sửa" : "Chấm hộ"}
          </Button>
        </div>
      </div>
      {r?.ot_note && (
        <div className="mt-2 rounded-lg border bg-muted/40 p-2">
          <b>Lý do làm ngoài giờ (nhân viên ghi):</b> {r.ot_note}
        </div>
      )}
      {r?.forgot_out && !r.self && <ConfirmOut r={r} store={store} />}
      {r && lateCounts(r) && <LateLevel key={`${r.late_status}-${r.late_asked}`} r={r} />}
      {r?.early && <EarlyMark r={r} />}
      {/* SQL 110: up to 10 minutes early only the reason is asked, nothing to decide. */}
      {r && !r.early && !!r.early_minutes && r.early_note && (
        <div className="mt-2 rounded-lg border bg-muted/40 p-2">
          <b>Lý do về sớm (nhân viên ghi):</b> {r.early_note}
        </div>
      )}
      {r && <History r={r} />}
      {extra === "ot" && r && <OtForm r={r} onDone={() => setExtra(null)} />}
      {extra === "leave" && <LeaveForm s={s} onDone={() => setExtra(null)} />}
      {s.no_show?.marked && (
        <p className="mt-2 text-muted-foreground">
          {s.no_show.by_name && `${s.no_show.by_name} ghi`}
          {s.no_show.note && ` · “${s.no_show.note}”`}
        </p>
      )}
      {extra === "noshow" && s.no_show && (
        <NoShowForm s={s} info={s.no_show} onDone={() => setExtra(null)} />
      )}
      {edit && (
        <FixForm
          store={store}
          date={date}
          record={r}
          assignment={r ? null : s.assignment_id}
          defaults={{ in: s.start, out: s.end }}
          onDone={() => setEdit(false)}
        />
      )}
    </li>
  );
}

/** SQL 54: no Ra ca = no paid time until a manager confirms when the person left. */
function ConfirmOut({ r, store }: { r: AttendanceRecord; store: string }) {
  const action = useServerFn(fixAttendance);
  const m = useSave(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    ["v1-attendance-day", "v1-my-attendance", "v1-inbox"],
  );
  return (
    <div className="mt-2 rounded-lg border border-amber-300 bg-amber-50 p-2">
      <p>
        <b>Quên Ra ca.</b> Nếu người này về sớm hoặc về muộn hơn, bấm Sửa để nhập đúng giờ ra.
      </p>
      <Button
        className="mt-2"
        size="sm"
        disabled={m.isPending || !r.check_in || !r.end}
        onClick={() =>
          m.mutate({
            record: r.id,
            assignment: null,
            store,
            employee: null,
            date: null,
            check_in: r.check_in!,
            check_out: vnIso(r.date, r.end!),
            reason: "Quên Ra ca, quản lý xác nhận làm đến hết ca",
          })
        }
      >
        Xác nhận làm đến hết ca ({r.end})
      </Button>
      {m.error && (
        <p role="alert" className="mt-1 text-red-700">
          {m.error}
        </p>
      )}
    </div>
  );
}

// SQL 51: Ra ca more than 10 minutes before the shift end. "Không cho phép" files an approved violation with
// the store's "Về sớm …" rule for those minutes; changing the mark cancels it.
function EarlyMark({ r }: { r: AttendanceRecord }) {
  const [reason, setReason] = useState("");
  const action = useServerFn(markEarly);
  const m = useSave(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    ["v1-attendance-day", "v1-my-attendance"],
    () => setReason(""),
  );
  const set = (status: "excused" | "unexcused" | "clear") =>
    m.mutate({ record: r.id, status, reason });
  const st = r.early_status ?? null;
  const by = r.early_by_name;
  const why = r.early_reason;
  const yes = "Cho phép";
  const no = "Không cho phép";
  return (
    <div
      className={`mt-2 rounded-lg border p-2 ${
        st === "unexcused"
          ? "border-red-300 bg-red-50"
          : st === "excused"
            ? "border-green-300 bg-green-50"
            : "border-amber-300 bg-amber-50"
      }`}
    >
      <p>
        <b>Về sớm {r.early_minutes} phút</b> ·{" "}
        {st === "excused"
          ? `${yes} (không trừ điểm)`
          : st === "unexcused"
            ? `${no} · đã tạo vi phạm và trừ điểm`
            : "Chưa chọn cho phép hay không"}
        {st && by ? ` · ${by}` : ""}
        {st && why ? ` · “${why}”` : ""}
      </p>
      {r.early_note && (
        <p className="mt-1">
          <b>Lý do nhân viên ghi:</b> {r.early_note}
        </p>
      )}
      {r.early_status === undefined ? (
        <p className="text-xs text-muted-foreground">
          Chưa dùng được. Tải lại trang, nếu vẫn vậy thì báo Owner.
        </p>
      ) : (
        <div className="mt-2 flex flex-wrap items-center gap-2">
          <Input
            className="h-8 max-w-xs"
            placeholder="Ghi chú (không bắt buộc)"
            maxLength={500}
            value={reason}
            onChange={(e) => setReason(e.target.value)}
          />
          {st !== "excused" && (
            <Button
              size="sm"
              variant="outline"
              disabled={m.isPending}
              onClick={() => set("excused")}
            >
              {yes}
            </Button>
          )}
          {st !== "unexcused" && (
            <ConfirmButton
              size="sm"
              variant="destructive"
              label={`${no} (trừ điểm)`}
              title={`${no} và trừ điểm?`}
              disabled={m.isPending}
              onConfirm={() => set("unexcused")}
            >
              <p>App tạo ngay một vi phạm đã duyệt cho lần về sớm {r.early_minutes} phút này.</p>
              <p>Bấm nhầm thì chọn “{yes}” hoặc “Bỏ chọn” để hủy vi phạm.</p>
            </ConfirmButton>
          )}
          {st && (
            <Button size="sm" variant="ghost" disabled={m.isPending} onClick={() => set("clear")}>
              Bỏ chọn
            </Button>
          )}
        </div>
      )}
      {m.error && (
        <p role="alert" className="mt-1 text-red-700">
          {m.error}
        </p>
      )}
    </div>
  );
}

/** SQL 118, Owner 2027-01-01: one tap takes a mistaken off-schedule punch away; the times are kept. */
function useVoidPunch() {
  const action = useServerFn(voidPunch);
  const save = (data: { record: string; void: boolean }) => action({ data });
  return useSave(save, OT_KEYS, undefined, {
    doing: "Đang lưu…",
    done: (d) =>
      d.void ? "Đã hủy lượt chấm nhầm, không tính giờ." : "Đã khôi phục lượt chấm công.",
  });
}

function VoidedList({ rows }: { rows: VoidedPunch[] }) {
  const restore = useVoidPunch();
  return (
    <details className="text-sm text-muted-foreground">
      <summary className="inline-flex min-h-10 cursor-pointer items-center">
        Đã hủy ({rows.length})
      </summary>
      <ul className="space-y-2">
        {rows.map((r) => (
          <li
            key={r.id}
            className="flex flex-wrap items-center justify-between gap-2 rounded-xl border p-3"
          >
            <span>
              <b>{r.name}</b> · Vào {hm(r.check_in)} · Ra {hm(r.check_out)} · không tính giờ
              {r.by_name && ` · ${r.by_name} hủy`}
            </span>
            {!r.self && (
              <Button
                size="sm"
                variant="outline"
                disabled={restore.isPending}
                onClick={() => restore.mutate({ record: r.id, void: false })}
              >
                Khôi phục
              </Button>
            )}
          </li>
        ))}
      </ul>
      {restore.error && (
        <p role="alert" className="mt-1 text-red-700">
          {restore.error}
        </p>
      )}
    </details>
  );
}

function UnscheduledRow({
  r,
  store,
  date,
  onSchedule,
}: {
  r: AttendanceRecord;
  store: string;
  date: string;
  onSchedule?: ((date: string) => void) | undefined;
}) {
  const [edit, setEdit] = useState(false);
  const cancel = useVoidPunch();
  return (
    <li data-jump={r.id} className="rounded-xl border border-amber-400 bg-card p-3 text-sm">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <b>{r.name}</b> · Vào {hm(r.check_in)} · Ra {hm(r.check_out)} · có mặt{" "}
          {hoursText(workedMinutes(r))} · tính công {hoursText(r.paid_minutes)}
        </div>
        {!r.self && (
          <div className="flex flex-wrap gap-2">
            <Button
              size="sm"
              variant="outline"
              className="border-red-300 text-red-700"
              disabled={cancel.isPending}
              onClick={() => cancel.mutate({ record: r.id, void: true })}
            >
              Hủy, chấm nhầm
            </Button>
            <Button size="sm" variant="outline" onClick={() => setEdit((v) => !v)}>
              Sửa
            </Button>
          </div>
        )}
      </div>
      {cancel.error && (
        <p role="alert" className="mt-1 text-red-700">
          {cancel.error}
        </p>
      )}
      {r.check_out && r.pay_status && <ApproveHours key={r.pay_status} r={r} />}
      {r.pay_status === "approved" && !!r.meals && (
        <div className="mt-2 rounded-lg border border-amber-300 bg-amber-50 p-2">
          <p>
            <b>Đã cộng {r.meals} bữa ăn, nhưng ngày này chưa có ca trong lịch.</b> {MAKE_UP_HOW}
          </p>
          {onSchedule && (
            <Button className="mt-2" size="sm" variant="outline" onClick={() => onSchedule(date)}>
              Xếp lịch bù
            </Button>
          )}
        </div>
      )}
      <History r={r} />
      {edit && <FixForm store={store} date={date} record={r} onDone={() => setEdit(false)} />}
    </li>
  );
}

/** SQL 54: an off-schedule punch is paid only for the minutes a manager approves. */
function ApproveHours({ r }: { r: AttendanceRecord }) {
  const worked = workedMinutes(r);
  const [hours, setHours] = useState(String(Math.floor(worked / 60)));
  const [mins, setMins] = useState(String(worked % 60));
  const [open, setOpen] = useState(r.pay_status === "pending");
  const [note, setNote] = useState("");
  const action = useServerFn(approveHours);
  const m = useSave(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    ["v1-attendance-day", "v1-my-attendance", "v1-inbox"],
    () => setOpen(false),
  );
  const valid = /^\d+$/.test(hours) && /^\d{1,2}$/.test(mins);
  const total = valid ? Number(hours) * 60 + Number(mins) : -1;
  if (r.self)
    return (
      <p className="mt-2 text-amber-700">
        {r.pay_status === "pending"
          ? "Đây là giờ của bạn: quản lý khác, Partner hoặc Owner duyệt mới được tính."
          : null}
      </p>
    );
  if (!open)
    return (
      <p className="mt-2">
        {r.pay_status === "refused" ? "Không tính giờ" : `Đã duyệt ${hoursText(r.paid_minutes)}`}
        {r.pay_by_name ? ` · ${r.pay_by_name}` : ""}
        {r.pay_note ? ` · “${r.pay_note}”` : ""}{" "}
        <button type="button" className="underline" onClick={() => setOpen(true)}>
          Đổi
        </button>
      </p>
    );
  return (
    <div className="mt-2 rounded-lg border border-amber-300 bg-amber-50 p-2">
      <p>
        <b>Chờ duyệt giờ.</b> Chưa tính tiền cho tới khi bạn duyệt. Nếu đây là ca thật, xếp đủ các
        ca đã làm ở Xếp lịch là tự gắn vào ca.
      </p>
      <div className="mt-2 flex flex-wrap items-center gap-2">
        <Input
          aria-label={`Số giờ duyệt ${r.name ?? ""}`}
          className="w-16"
          inputMode="numeric"
          value={hours}
          onChange={(e) => setHours(e.target.value)}
        />
        giờ
        <Input
          aria-label={`Số phút duyệt ${r.name ?? ""}`}
          className="w-16"
          inputMode="numeric"
          value={mins}
          onChange={(e) => setMins(e.target.value)}
        />
        phút
        <Input
          className="max-w-xs"
          placeholder="Ghi chú (không bắt buộc)"
          maxLength={400}
          value={note}
          onChange={(e) => setNote(e.target.value)}
        />
        <Button
          size="sm"
          disabled={m.isPending || total <= 0 || total > worked}
          onClick={() => m.mutate({ record: r.id, minutes: total, note })}
        >
          Duyệt giờ
        </Button>
        <Button
          size="sm"
          variant="outline"
          disabled={m.isPending}
          onClick={() => m.mutate({ record: r.id, minutes: 0, note })}
        >
          Không tính giờ
        </Button>
      </div>
      {total > worked && (
        <p className="mt-1 text-red-700">
          Không duyệt quá thời gian đã chấm ({hoursText(worked)}).
        </p>
      )}
      {m.error && (
        <p role="alert" className="mt-1 text-red-700">
          {m.error}
        </p>
      )}
    </div>
  );
}

function FixForm({
  store,
  date,
  record,
  assignment,
  employees,
  defaults,
  onDone,
}: {
  store: string;
  date: string;
  record?: AttendanceRecord | null;
  assignment?: string | null;
  employees?: { id: string; name: string }[];
  defaults?: { in: string; out: string };
  onDone: () => void;
}) {
  const [emp, setEmp] = useState("");
  const [tin, setIn] = useState(vnTime(record?.check_in ?? null) || defaults?.in || "");
  const [tout, setOut] = useState(
    vnTime(record?.check_out ?? null) || (record ? "" : defaults?.out || ""),
  );
  const [reason, setReason] = useState("");
  const action = useServerFn(fixAttendance);
  const m = useSave(
    async (data: Parameters<typeof action>[0]["data"]) => {
      const r = await action({ data });
      if (r.ot_error)
        toast.error(`Đã lưu giờ, nhưng chưa lưu được tăng ca: ${r.ot_error}`, { duration: 8000 });
    },
    OT_KEYS,
    onDone,
  );
  const extra = outsideOf(defaults ? { start: defaults.in, end: defaults.out } : null, tin, tout);
  const fix = otOnFix(record, extra);
  // Ticked unless this shift's overtime was refused before.
  const [payOt, setPayOt] = useState(!(record?.ot_reason && !record.ot_minutes));
  // A record keeps its own date; times are Hà Nội times on that date.
  const day = record?.date ?? date;
  return (
    <form
      className="mt-3 grid gap-2 rounded-lg border p-3 sm:grid-cols-2"
      onSubmit={(e) => {
        e.preventDefault();
        m.mutate({
          record: record?.id ?? null,
          assignment: assignment ?? null,
          store,
          employee: record || assignment ? null : emp,
          date: record || assignment ? null : date,
          check_in: vnIso(day, tin),
          check_out: tout ? vnIso(day, tout) : null,
          reason,
          ot: fix.ask ? (payOt ? Math.min(extra, 720) : 0) : fix.ot,
        });
      }}
    >
      {employees && (
        <div className="sm:col-span-2">
          <Label htmlFor="fix-emp">Nhân viên</Label>
          <select
            id="fix-emp"
            className="mt-1 h-9 w-full rounded-md border bg-background px-2"
            value={emp}
            required
            onChange={(e) => setEmp(e.target.value)}
          >
            <option value="">Chọn nhân viên</option>
            {employees.map((p) => (
              <option key={p.id} value={p.id}>
                {p.name}
              </option>
            ))}
          </select>
        </div>
      )}
      <div>
        <Label htmlFor={`fi-${record?.id ?? assignment ?? "new"}`}>Giờ vào</Label>
        <Input
          id={`fi-${record?.id ?? assignment ?? "new"}`}
          type="time"
          required
          value={tin}
          onChange={(e) => setIn(e.target.value)}
        />
      </div>
      <div>
        <Label htmlFor={`fo-${record?.id ?? assignment ?? "new"}`}>
          Giờ ra (để trống nếu còn đang làm)
        </Label>
        <Input
          id={`fo-${record?.id ?? assignment ?? "new"}`}
          type="time"
          value={tout}
          onChange={(e) => setOut(e.target.value)}
        />
      </div>
      <div className="sm:col-span-2">
        <Label htmlFor={`fr-${record?.id ?? assignment ?? "new"}`}>Lý do sửa (bắt buộc)</Label>
        <Input
          id={`fr-${record?.id ?? assignment ?? "new"}`}
          required
          maxLength={500}
          placeholder="Ví dụ: quên bấm Ra ca, đã xác nhận với Trưởng ca"
          value={reason}
          onChange={(e) => setReason(e.target.value)}
        />
      </div>
      {fix.ask && (
        <label className="flex cursor-pointer items-start gap-2 rounded-lg border border-amber-300 bg-amber-50 p-2 sm:col-span-2">
          <input
            type="checkbox"
            className="mt-0.5 size-5 shrink-0"
            checked={payOt}
            onChange={(e) => setPayOt(e.target.checked)}
          />
          <span>
            <b>Duyệt luôn tăng ca {hoursText(extra)}</b> (làm ngoài giờ ca). Bỏ tích nếu không tính
            tăng ca.
          </span>
        </label>
      )}
      <div className="flex gap-2 sm:col-span-2">
        <Button size="sm" disabled={m.isPending || !tin || !reason.trim() || (!!employees && !emp)}>
          {fix.ask && payOt ? "Lưu và duyệt tăng ca" : "Lưu"}
        </Button>
        <Button size="sm" type="button" variant="ghost" onClick={onDone}>
          Hủy
        </Button>
        {m.error && (
          <span role="alert" className="text-red-700">
            {m.error}
          </span>
        )}
      </div>
    </form>
  );
}

const OT_KEYS = ["v1-attendance-day", "v1-my-attendance", "v1-inbox"];

/** Owner 2026-12-23 "Sao ko có nút ko duyệt": refuse in one tap, next to "Duyệt tăng ca".
 *  The time outside the shift stays unpaid and the row leaves the pending lists; "Đổi duyệt tăng ca" undoes it. */
function RefuseOt({ r }: { r: AttendanceRecord }) {
  const action = useServerFn(approveOvertime);
  const m = useSave((data: Parameters<typeof action>[0]["data"]) => action({ data }), OT_KEYS);
  return (
    <>
      <Button
        size="sm"
        variant="outline"
        disabled={m.isPending}
        onClick={() => m.mutate({ record: r.id, minutes: 0, reason: "" })}
      >
        Không duyệt
      </Button>
      {m.error && (
        <span role="alert" className="order-last basis-full text-red-700">
          {m.error}
        </span>
      )}
    </>
  );
}

/** Overtime: only time a manager approves counts beyond the shift hours (Owner spec).
 *  Owner 2026-12-20: "Sao duyệt vẫn phải ghi lí do": minutes come pre-filled, the note is optional,
 *  so approving is one tap. */
function OtForm({ r, onDone }: { r: AttendanceRecord; onDone: () => void }) {
  const [minutes, setMinutes] = useState(String(r.ot_minutes || outsideMinutes(r) || ""));
  const [reason, setReason] = useState(
    r.ot_reason && !isDefaultOtReason(r.ot_reason) ? r.ot_reason : "",
  );
  const action = useServerFn(approveOvertime);
  const m = useSave(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    OT_KEYS,
    onDone,
  );
  const n = Math.round(Number(minutes.replace(",", ".")) || 0);
  const ok = !m.isPending && n >= 0 && n <= 720;
  return (
    <form
      className="mt-3 grid gap-2 rounded-lg border p-3 sm:grid-cols-2"
      onSubmit={(e) => {
        e.preventDefault();
        m.mutate({ record: r.id, minutes: n, reason });
      }}
    >
      <div>
        <Label htmlFor={`ot-${r.id}`}>Số phút tăng ca được tính</Label>
        <Input
          id={`ot-${r.id}`}
          inputMode="numeric"
          value={minutes}
          onChange={(e) => setMinutes(e.target.value)}
        />
      </div>
      <div>
        <Label htmlFor={`otr-${r.id}`}>Ghi chú của quản lý (không bắt buộc)</Label>
        <Input
          id={`otr-${r.id}`}
          maxLength={500}
          value={reason}
          onChange={(e) => setReason(e.target.value)}
        />
      </div>
      <div className="flex flex-wrap gap-2 sm:col-span-2">
        <Button size="sm" disabled={!ok || n === 0}>
          Duyệt {hoursText(n)}
        </Button>
        <Button
          size="sm"
          type="button"
          variant="outline"
          disabled={m.isPending}
          onClick={() => m.mutate({ record: r.id, minutes: 0, reason })}
        >
          Không duyệt
        </Button>
        <Button size="sm" type="button" variant="ghost" onClick={onDone}>
          Hủy
        </Button>
        {m.error && (
          <span role="alert" className="text-red-700">
            {m.error}
          </span>
        )}
      </div>
    </form>
  );
}

/** A scheduled shift the person was allowed to miss: not counted as nghỉ không phép. */
function LeaveForm({ s, onDone }: { s: DayShift; onDone: () => void }) {
  const [reason, setReason] = useState("");
  const action = useServerFn(markShiftLeave);
  const m = useSave(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    ["v1-attendance-day"],
    onDone,
  );
  if (s.leave_reason)
    return (
      <div className="mt-3 flex flex-wrap items-center gap-2 rounded-lg border p-3">
        Bỏ đánh dấu nghỉ có phép? Ca này sẽ lại tính là vắng nếu không vào ca.
        <Button
          size="sm"
          disabled={m.isPending}
          onClick={() => m.mutate({ assignment: s.assignment_id, reason: null })}
        >
          Bỏ nghỉ có phép
        </Button>
        <Button size="sm" variant="ghost" onClick={onDone}>
          Hủy
        </Button>
        {m.error && (
          <span role="alert" className="text-red-700">
            {m.error}
          </span>
        )}
      </div>
    );
  return (
    <form
      className="mt-3 grid gap-2 rounded-lg border p-3"
      onSubmit={(e) => {
        e.preventDefault();
        m.mutate({ assignment: s.assignment_id, reason });
      }}
    >
      <Label htmlFor={`lv-${s.assignment_id}`}>Lý do nghỉ có phép (bắt buộc)</Label>
      <Input
        id={`lv-${s.assignment_id}`}
        maxLength={500}
        placeholder="Ví dụ: ốm, đã báo trước"
        value={reason}
        onChange={(e) => setReason(e.target.value)}
      />
      <div className="flex gap-2">
        <Button size="sm" disabled={m.isPending || !reason.trim()}>
          Lưu nghỉ có phép
        </Button>
        <Button size="sm" type="button" variant="ghost" onClick={onDone}>
          Hủy
        </Button>
        {m.error && (
          <span role="alert" className="text-red-700">
            {m.error}
          </span>
        )}
      </div>
    </form>
  );
}

/** SQL 84: files the violation at once; 15 points the first time, 30 again within 3 months (points from Quy định). */
function NoShowForm({
  s,
  info,
  onDone,
}: {
  s: DayShift;
  info: NonNullable<DayShift["no_show"]>;
  onDone: () => void;
}) {
  const [note, setNote] = useState("");
  const action = useServerFn(markNoShow);
  const m = useSave(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    ["v1-attendance-day", "v1-inbox", "v1-violations", "v1-performance", "v1-raises"],
    onDone,
  );
  return (
    <form
      className={`mt-3 grid gap-2 rounded-lg border p-3 ${info.marked ? "" : "border-red-300 bg-red-50"}`}
      onSubmit={(e) => {
        e.preventDefault();
        m.mutate({ assignment: s.assignment_id, mark: !info.marked, note });
      }}
    >
      {info.marked ? (
        <p>Bỏ đánh dấu thì điểm đã trừ được trả lại. Ca này lại tính là vắng, chờ bạn xử lý.</p>
      ) : (
        <>
          <p>
            <b>{info.repeat ? "Tái phạm trong 3 tháng" : "Lần đầu"}</b>
            {info.points === null ? "" : `: trừ ${info.points} điểm`}
            {info.repeat && ", và app ngừng gợi ý tăng lương một thời gian"}. Biên bản được duyệt
            luôn, {s.name} vẫn gửi giải trình được trong 3 ngày.
          </p>
          <p className="text-muted-foreground">
            Có lý do chính đáng (ốm, tai nạn, việc gia đình gấp) thì bấm Nghỉ có phép, không trừ
            điểm. Có đi làm mà quên quét mã thì bấm Chấm hộ.
          </p>
          <Label htmlFor={`ns-${s.assignment_id}`}>Ghi chú (không bắt buộc)</Label>
          <Input
            id={`ns-${s.assignment_id}`}
            maxLength={500}
            placeholder="Ví dụ: gọi 3 lần không nghe máy"
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
        </>
      )}
      <div className="flex flex-wrap items-center gap-2">
        <Button
          size="sm"
          variant={info.marked ? "default" : "destructive"}
          disabled={m.isPending || (!info.marked && info.points === null)}
        >
          {info.marked ? "Bỏ đánh dấu" : "Ghi tự ý bỏ ca"}
        </Button>
        <Button size="sm" type="button" variant="ghost" onClick={onDone}>
          Hủy
        </Button>
        {!info.marked && info.points === null && (
          <span className="text-red-700">
            Chưa có lỗi “Tự ý bỏ ca” cho cửa hàng này. Vào Vi phạm, mục Quy định để thêm.
          </span>
        )}
        {m.error && (
          <span role="alert" className="text-red-700">
            {m.error}
          </span>
        )}
      </div>
    </form>
  );
}

/** Owner, in Cài đặt: counter-screen links per store. The link is shown once when created. */
export function KioskSettings({
  stores,
}: {
  stores: { id: string; store_name: string; is_active: boolean }[];
}) {
  const fetchList = useServerFn(listKiosks);
  const q = useQuery({ queryKey: ["v1-kiosks"], queryFn: () => fetchList(), retry: false });
  const active = stores.filter((s) => s.is_active);
  const [store, setStore] = useState(active[0]?.id ?? "");
  const [name, setName] = useState("Máy quầy");
  const [link, setLink] = useState("");
  const create = useServerFn(createKiosk);
  const revoke = useServerFn(revokeKiosk);
  const unbind = useServerFn(unbindKiosk);
  const mc = useSave(
    async (d: { store: string; name: string }) => {
      const r = await create({ data: d });
      setLink(`${window.location.origin}/kiosk/${r.token}`);
    },
    ["v1-kiosks"],
  );
  const mr = useSave((id: string) => revoke({ data: { id } }), ["v1-kiosks"]);
  const mu = useSave((id: string) => unbind({ data: { id } }), ["v1-kiosks"]);
  const running = q.data?.filter((x) => !x.revoked_at) ?? [];
  const ended = q.data?.filter((x) => x.revoked_at) ?? [];
  const row = (k: NonNullable<typeof q.data>[number]) => (
    <li
      key={k.id}
      className={`flex flex-wrap items-center justify-between gap-2 rounded-xl border bg-card p-3 text-sm ${k.revoked_at ? "opacity-60" : ""}`}
    >
      <div>
        <b>{k.store_name}</b> · {k.name}
        <div className="text-muted-foreground">
          Tạo {new Date(k.created_at).toLocaleDateString("vi-VN")}
          {k.last_seen_at &&
            ` · mở gần nhất ${new Date(k.last_seen_at).toLocaleString("vi-VN", { timeZone: "Asia/Ho_Chi_Minh" })}`}
          {k.revoked_at && ` · đã thu hồi ${new Date(k.revoked_at).toLocaleDateString("vi-VN")}`}
        </div>
        {!k.revoked_at && (
          <div className="text-muted-foreground">
            {k.bound_at
              ? `Đã gắn với máy quầy lúc ${new Date(k.bound_at).toLocaleString("vi-VN", { timeZone: "Asia/Ho_Chi_Minh" })}`
              : "Chưa gắn máy: máy đầu tiên mở link sẽ thành máy quầy"}
          </div>
        )}
      </div>
      {!k.revoked_at && k.bound_at && (
        <Button size="sm" variant="outline" disabled={mu.isPending} onClick={() => mu.mutate(k.id)}>
          Mở khóa máy
        </Button>
      )}
      {!k.revoked_at && (
        <ConfirmButton
          size="sm"
          variant="outline"
          label="Thu hồi"
          title={`Thu hồi máy quầy “${k.name}”?`}
          disabled={mr.isPending}
          onConfirm={() => mr.mutate(k.id)}
        >
          <p>Máy này ngừng hiện mã QR ngay, nhân viên không quét được nữa.</p>
          <p>Không khôi phục được link cũ, muốn dùng lại phải tạo link mới.</p>
        </ConfirmButton>
      )}
    </li>
  );
  return (
    <section className="space-y-4">
      <Help title="Cách dùng máy chấm công ở quầy">
        <ol className="list-decimal space-y-1 pl-4">
          <li>
            Tạo một <b>link máy quầy</b> cho mỗi cửa hàng, mở link đó trên điện thoại hoặc máy tính
            bảng đặt ở quầy.
          </li>
          <li>
            Màn hình chỉ hiện mã QR chấm công (đổi mỗi 30 giây), không cần đăng nhập, không lộ dữ
            liệu.
          </li>
          <li>
            Link chỉ chạy trên <b>máy đầu tiên mở nó</b>. Khi đổi máy quầy, bấm <b>Mở khóa máy</b>{" "}
            rồi mở lại link trên máy mới ngay.
          </li>
          <li>
            Mất máy hoặc lộ link thì bấm <b>Thu hồi</b>, rồi tạo link mới.
          </li>
        </ol>
      </Help>
      <form
        className="grid items-end gap-2 rounded-xl border bg-card p-4 sm:grid-cols-[1fr_1fr_auto]"
        onSubmit={(e) => {
          e.preventDefault();
          setLink("");
          mc.mutate({ store, name });
        }}
      >
        <div>
          <Label htmlFor="k-store">Cửa hàng</Label>
          <select
            id="k-store"
            className="mt-1 h-9 w-full rounded-md border bg-background px-2"
            value={store}
            onChange={(e) => setStore(e.target.value)}
          >
            {active.map((s) => (
              <option key={s.id} value={s.id}>
                {s.store_name}
              </option>
            ))}
          </select>
        </div>
        <div>
          <Label htmlFor="k-name">Tên máy</Label>
          <Input
            id="k-name"
            maxLength={60}
            required
            value={name}
            onChange={(e) => setName(e.target.value)}
          />
        </div>
        <Button disabled={mc.isPending || !store}>Tạo link máy quầy</Button>
        {mc.error && (
          <p role="alert" className="text-red-700 sm:col-span-3">
            {mc.error}
          </p>
        )}
      </form>
      {link && (
        <div role="status" className="rounded-xl border border-green-400 bg-green-50 p-4 text-sm">
          <p className="font-semibold">
            Link máy quầy (chỉ hiện 1 lần, hãy mở ngay trên máy ở quầy):
          </p>
          <p className="my-2 break-all font-mono">{link}</p>
          <Button size="sm" type="button" onClick={() => void navigator.clipboard?.writeText(link)}>
            Sao chép link
          </Button>
        </div>
      )}
      {q.error && <p role="alert">{q.error.message}</p>}
      <ul className="space-y-2">{running.map(row)}</ul>
      {ended.length > 0 && (
        <FoldCard title={`Link đã thu hồi (${ended.length})`}>
          <ul className="space-y-2">{ended.map(row)}</ul>
        </FoldCard>
      )}
      {mr.error && <p role="alert">{mr.error}</p>}
      {mu.error && <p role="alert">{mu.error}</p>}
    </section>
  );
}
