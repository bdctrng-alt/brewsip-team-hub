import { useEffect, useMemo, useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { useStore as useStoreCtx } from "./StoreContext";
import { FoldCard, Help } from "./Help";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import { Textarea } from "./ui/textarea";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import {
  Table,
  TableBody,
  TableCell,
  TableFooter,
  TableHead,
  TableHeader,
  TableRow,
} from "./ui/table";
import {
  decideBonusSheet,
  getBonusMonth,
  getBonusSettings,
  reopenBonusSheet,
  saveBonusSettings,
  saveBonusSheet,
  saveTimesheet,
  setProbation,
} from "@/lib/bonus-sheet.functions";
import {
  kindLabel as kindLabels,
  kindLabel,
  resultLabel,
  weightLabel,
  sheetStatusLabel,
  type BonusPerson,
  type BonusSettings,
  type Kind,
  type StoreBonus,
} from "@/lib/bonus-sheet";
import { formatDay } from "@/lib/employee-labels";
import { dots, vnd } from "@/lib/revenue";
import { getAttendanceMonth } from "@/lib/attendance.functions";
import { HOURS_COLS, hoursPayload, hoursRow, withQr, type HoursField } from "@/lib/hours-form";
import { ConfirmButton } from "./ConfirmButton";
import { MonthNotOver } from "./MonthNotOver";
import { useSave } from "@/components/useSave";

const select = "h-9 rounded-md border bg-background px-3 text-sm";
const hrs = (n: number) => new Intl.NumberFormat("vi-VN", { maximumFractionDigits: 2 }).format(n);
const pct = (n: number | null) =>
  n === null ? "—" : new Intl.NumberFormat("vi-VN", { maximumFractionDigits: 2 }).format(n);
const coefText = (n: number) =>
  new Intl.NumberFormat("vi-VN", { minimumFractionDigits: 1 }).format(n);
const toNumber = (v: string) => Number(v.replace(/[^\d]/g, "") || 0);
const toDecimal = (v: string) => Number(v.replace(",", ".")) || 0;

const useWrite = <T,>(action: (d: T) => Promise<unknown>, onDone?: () => void) =>
  useSave(action, ["v1-bonus"], onDone);
const Err = ({ text }: { text: string }) =>
  text ? (
    <p role="alert" className="text-sm text-destructive">
      {text}
    </p>
  ) : null;

export type BonusFilters = { employee: string; kind: string };

export function BonusSheetView({
  month,
  store,
  filters,
}: {
  month: string;
  store: string;
  filters: BonusFilters;
}) {
  const { access } = useAuth();
  const fetch = useServerFn(getBonusMonth);
  const q = useQuery({
    queryKey: ["v1-bonus", access?.userId, store, month],
    queryFn: () => fetch({ data: { month, ...(store !== "all" ? { store } : {}) } }),
    enabled: !!access && !!store,
    retry: false,
  });
  if (q.isPending) return <p role="status">Đang tải bảng thưởng…</p>;
  if (q.error)
    return (
      <div role="alert" className="rounded-xl border p-4 text-sm">
        {q.error.message}{" "}
        <Button variant="outline" onClick={() => q.refetch()}>
          Thử lại
        </Button>
      </div>
    );
  if (!q.data.length)
    return (
      <p className="rounded-xl border p-8 text-center text-muted-foreground">
        Không có cửa hàng nào.
      </p>
    );
  return (
    <div className="space-y-8">
      {q.data.map((s) => (
        <StoreSheet key={s.store_id} s={s} month={month} filters={filters} />
      ))}
    </div>
  );
}

function StoreSheet({
  s,
  month,
  filters,
}: {
  s: StoreBonus;
  month: string;
  filters: BonusFilters;
}) {
  const [open, setOpen] = useState<BonusPerson | null>(null);
  const [hours, setHours] = useState(false);
  const [decide, setDecide] = useState(false);
  const [reopen, setReopen] = useState(false);
  const saved = s.sheet;
  const frozen = saved && (saved.status === "submitted" || saved.status === "approved");
  const people = (frozen ? saved.lines : s.live?.people) ?? saved?.lines ?? [];
  const settings = (frozen ? saved.settings : s.live?.settings) ?? saved?.settings;
  // SQL 85 (Owner 2026-12-28): one fund for hiệu suất + chuyên cần; the old attendance fund is 0.
  const merged = Number(settings?.attendance_fund ?? 0) === 0;
  const levels = settings?.checklist_points;
  const shown = people.filter(
    (p) =>
      (!filters.employee || p.employee_id === filters.employee) &&
      (!filters.kind || p.kind === filters.kind),
  );
  const save = useWrite(useServerFn(saveBonusSheet));

  if (s.view === "self") {
    const mine = saved?.lines[0];
    return (
      <section
        className="rounded-xl border bg-card p-4"
        aria-label={`Thưởng của tôi ${s.store_name}`}
      >
        <h2 className="text-lg font-semibold">{s.store_name}</h2>
        {!mine ? (
          <p className="mt-2 text-sm text-muted-foreground">
            Bảng thưởng tháng {month.split("-").reverse().join("/")} chưa được duyệt. Duyệt xong,
            tiền thưởng của bạn sẽ hiện ở đây.
          </p>
        ) : (
          <>
            <PersonSummary p={mine} />
            <Button className="mt-3" variant="outline" onClick={() => setOpen(mine)}>
              Xem chi tiết cách tính
            </Button>
          </>
        )}
        {open && saved && (
          <PersonDetail p={open} settings={saved.settings} own onClose={() => setOpen(null)} />
        )}
      </section>
    );
  }

  const totals = people.reduce(
    (t, p) => ({
      hours: t.hours + p.hours,
      perf: t.perf + p.performance_bonus,
      rev: t.rev + p.revenue_bonus,
      shift: t.shift + p.shift_bonus,
      att: t.att + p.attendance_bonus,
      total: t.total + p.total,
    }),
    { hours: 0, perf: 0, rev: 0, shift: 0, att: 0, total: 0 },
  );
  const revenueReached = frozen ? saved.revenue_reached : s.live?.revenue_reached;
  const revenueActual = frozen ? saved.revenue_actual : s.live?.revenue_actual;
  const revenueFund =
    settings?.revenue_fund_month ?? (revenueReached ? (settings?.revenue_fund ?? 0) : 0);
  return (
    <section
      aria-label={`Bảng thưởng ${s.store_name}`}
      data-jump={saved?.status === "submitted" ? "bonus_sheet" : undefined}
    >
      <div className="mb-3 flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-lg font-semibold">{s.store_name}</h2>
          <p className="text-sm text-muted-foreground">
            Trạng thái:{" "}
            <b>{saved ? sheetStatusLabel[saved.status] : "Chưa lưu (số liệu đang tạm tính)"}</b>
            {saved?.prepared_by_name && ` · Lập bởi ${saved.prepared_by_name}`}
            {saved?.decided_at &&
              ` · ${saved.status === "approved" ? "Duyệt" : "Trả lại"} bởi ${saved.decided_by_name ?? "—"}${
                saved.decided_role === "operating_partner"
                  ? " (Operating Partner, được Owner ủy quyền)"
                  : ""
              } · ${new Date(saved.decided_at).toLocaleString("vi-VN")}`}
          </p>
          {saved?.decision_note && <p className="text-sm">Ghi chú duyệt: {saved.decision_note}</p>}
          {saved?.reopen_reason && (
            <p className="text-sm">
              Mở lại bởi {saved.reopened_by_name} (
              {new Date(saved.reopened_at ?? "").toLocaleString("vi-VN")}): {saved.reopen_reason}
            </p>
          )}
        </div>
        <div className="flex flex-wrap gap-2">
          {!frozen && (
            <>
              <Button variant="outline" onClick={() => setHours(true)}>
                Nhập giờ làm
              </Button>
              <Button
                variant="outline"
                disabled={save.pending}
                onClick={() => save.run({ data: { store: s.store_id, month, submit: false } })}
              >
                Lưu nháp
              </Button>
              <ConfirmButton
                label="Gửi duyệt"
                title={`Gửi duyệt bảng thưởng ${s.store_name}, tháng ${month.split("-").reverse().join("/")}?`}
                disabled={save.pending}
                onConfirm={() => save.run({ data: { store: s.store_id, month, submit: true } })}
              >
                <MonthNotOver month={month} />
                <p>
                  {people.filter((p) => p.has_hours).length} người đã có giờ làm, tổng thưởng{" "}
                  {vnd(totals.total)}.
                </p>
                <p>Gửi xong thì không sửa được giờ làm nữa, trừ khi bị trả lại.</p>
              </ConfirmButton>
            </>
          )}
          {saved?.status === "submitted" && s.can_approve && (
            <Button onClick={() => setDecide(true)}>Duyệt / trả lại</Button>
          )}
          {saved?.status === "approved" && s.is_owner && (
            <Button variant="outline" onClick={() => setReopen(true)}>
              Mở lại để sửa
            </Button>
          )}
        </div>
      </div>
      <Err text={save.error} />
      {settings && (
        <div className="mb-3 grid grid-cols-2 gap-2 text-sm sm:grid-cols-4">
          <Fact label="Tổng giờ cả cửa hàng" value={`${hrs(totals.hours)} giờ`} />
          <Fact
            label={merged ? "Quỹ hiệu suất và chuyên cần" : "Quỹ thưởng hiệu suất"}
            value={`${vnd(totals.perf)} / ${vnd(settings.performance_fund)}`}
          />
          <Fact
            label={`Quỹ thưởng doanh thu (${revenueReached ? "đạt mục tiêu" : revenueFund > 0 ? "đạt mốc thưởng" : "chưa đạt mục tiêu"})`}
            value={`${vnd(totals.rev)} / ${vnd(revenueFund)}`}
            hint={`Doanh thu thực tế: ${vnd(revenueActual ?? null)}`}
          />
          {!merged && (
            <Fact
              label="Quỹ thưởng chuyên cần"
              value={`${vnd(totals.att)} / ${vnd(settings.attendance_fund)}`}
            />
          )}
        </div>
      )}
      <Help title="Điểm và tiền thưởng tính thế nào?">
        <p>
          <b>Tổng điểm (KPI)</b> = Điểm checklist − Điểm trừ vi phạm đã duyệt + Điểm chủ động. Thấp
          nhất là 0, có thể vượt 100. Chưa được giao việc thì điểm checklist tạm tính 100.
        </p>
        {levels && (
          <p>
            <b>Điểm checklist</b> = 100 trừ điểm của các việc bị tính lỗi: việc nhẹ {levels[0]}, vừa{" "}
            {levels[1]}, nặng {levels[2]}.
          </p>
        )}
        <p>Tiền thưởng chỉ tính khi đã nhập giờ làm.</p>
        <p>
          Quản lý, Partner, Operating Partner không được chia các quỹ thưởng này. Quỹ không tăng khi
          có người hệ số trên 1: phần thêm lấy từ tiền quỹ còn dư, thiếu thì mọi người giảm đều theo
          tỷ lệ.
        </p>
      </Help>
      <p className="mb-2 text-sm text-muted-foreground">
        Bấm vào một người để xem chi tiết và cách tính từng khoản.
      </p>
      <div className="overflow-x-auto rounded-xl border bg-card">
        <Table className="stack-table stack-fold">
          <TableHeader>
            <TableRow>
              <TableHead>Nhân viên</TableHead>
              <TableHead className="text-right">Giờ làm</TableHead>
              <TableHead className="text-right">Điểm checklist</TableHead>
              <TableHead className="text-right">Số lần vi phạm</TableHead>
              <TableHead className="text-right">Điểm trừ VP</TableHead>
              <TableHead className="text-right">Tổng điểm (KPI)</TableHead>
              <TableHead className="text-right">Hệ số</TableHead>
              <TableHead>Chuyên cần</TableHead>
              <TableHead className="text-right">
                {merged ? "Hiệu suất và chuyên cần" : "Thưởng hiệu suất"}
              </TableHead>
              <TableHead className="text-right">Thưởng doanh thu tháng</TableHead>
              <TableHead className="text-right">Thưởng doanh thu ca</TableHead>
              <TableHead className="text-right">
                {merged ? "Sinh nhật" : "Chuyên cần + sinh nhật"}
              </TableHead>
              <TableHead className="text-right">Tổng thưởng</TableHead>
            </TableRow>
          </TableHeader>
          <TableBody>
            {shown.map((p) => (
              <TableRow
                key={p.employee_id}
                className="cursor-pointer"
                onClick={() => setOpen(p)}
                aria-label={`Xem chi tiết ${p.full_name}`}
              >
                <TableCell className="stack-title font-medium md:min-w-40 underline-offset-2 hover:underline">
                  {p.full_name}
                  <span className="block text-sm font-normal text-muted-foreground">
                    {kindLabel[p.kind]}
                    <span className="md:hidden">
                      {" "}
                      · {hrs(p.hours)} giờ
                      {p.checklist_score !== null && ` · ${pct(p.kpi_score)} điểm`}
                    </span>
                  </span>
                  {!p.eligible && p.ineligible_reason && (
                    <span className="block text-xs text-muted-foreground">
                      {p.ineligible_reason}
                    </span>
                  )}
                </TableCell>
                <TableCell data-label="Giờ làm" className="text-right">
                  {hrs(p.hours)}
                </TableCell>
                <TableCell data-label="Điểm checklist" className="text-right">
                  {p.checklist_score === null ? (
                    <span className="text-xs text-muted-foreground">chưa giao việc</span>
                  ) : (
                    pct(p.checklist_score)
                  )}
                </TableCell>
                <TableCell data-label="Số lần vi phạm" className="text-right">
                  {p.violation_count}
                </TableCell>
                <TableCell data-label="Điểm trừ VP" className="text-right">
                  {p.violation_points > 0 ? `−${p.violation_points}` : "0"}
                </TableCell>
                <TableCell data-label="Tổng điểm (KPI)" className="text-right">
                  {p.checklist_score === null ? (
                    <span className="text-xs text-muted-foreground">chưa có</span>
                  ) : (
                    <>
                      <b>{pct(p.kpi_score)}</b>
                      <span className="block text-xs text-muted-foreground">
                        {pct(p.checklist_score)} − {p.violation_points}
                        {p.initiative_points ? ` + ${p.initiative_points}` : ""}
                      </span>
                    </>
                  )}
                </TableCell>
                <TableCell data-label="Hệ số" className="text-right">
                  {coefText(p.coef)}
                </TableCell>
                <TableCell data-label="Chuyên cần">
                  {merged
                    ? p.no_show_repeat
                      ? "Tái phạm bỏ ca (không thưởng tháng này)"
                      : p.no_show
                        ? "Tự ý bỏ ca (mất thưởng hiệu suất)"
                        : "Đủ"
                    : p.attendance_ok
                      ? "Đủ"
                      : `Không đủ${p.attendance_reason ? ` · ${p.attendance_reason}` : ""}`}
                </TableCell>
                <TableCell data-label="Thưởng hiệu suất" className="text-right whitespace-nowrap">
                  {vnd(p.performance_bonus)}
                </TableCell>
                <TableCell
                  data-label="Thưởng doanh thu tháng"
                  className="text-right whitespace-nowrap"
                >
                  {vnd(p.revenue_bonus)}
                </TableCell>
                <TableCell
                  data-label="Thưởng doanh thu ca"
                  className="text-right whitespace-nowrap"
                >
                  {vnd(p.shift_bonus)}
                </TableCell>
                <TableCell
                  data-label="Chuyên cần + sinh nhật"
                  className="text-right whitespace-nowrap"
                >
                  {vnd(p.attendance_bonus + p.birthday_bonus)}
                </TableCell>
                <TableCell
                  data-label="Tổng thưởng"
                  className="stack-key whitespace-nowrap text-right font-semibold"
                >
                  {vnd(p.total)}
                  {!!p.ship_cut && (
                    <span className="block text-xs font-normal text-muted-foreground">
                      đã giảm {vnd(p.ship_cut)} ship bù
                    </span>
                  )}
                </TableCell>
              </TableRow>
            ))}
            {!shown.length && (
              <TableRow>
                <TableCell
                  colSpan={12}
                  className="stack-title p-6 text-center text-muted-foreground"
                >
                  Chưa có nhân viên phù hợp bộ lọc.
                </TableCell>
              </TableRow>
            )}
          </TableBody>
          {shown.length > 0 && (
            <TableFooter>
              <TableRow>
                <TableCell className="stack-title">Tổng cửa hàng</TableCell>
                <TableCell data-label="Giờ làm" className="text-right">
                  {hrs(totals.hours)}
                </TableCell>
                <TableCell colSpan={6} />
                <TableCell data-label="Thưởng hiệu suất" className="text-right whitespace-nowrap">
                  {vnd(totals.perf)}
                </TableCell>
                <TableCell
                  data-label="Thưởng doanh thu tháng"
                  className="text-right whitespace-nowrap"
                >
                  {vnd(totals.rev)}
                </TableCell>
                <TableCell
                  data-label="Thưởng doanh thu ca"
                  className="text-right whitespace-nowrap"
                >
                  {vnd(totals.shift)}
                </TableCell>
                <TableCell
                  data-label="Chuyên cần + sinh nhật"
                  className="text-right whitespace-nowrap"
                >
                  {vnd(totals.att + people.reduce((t, p) => t + p.birthday_bonus, 0))}
                </TableCell>
                <TableCell
                  data-label="Tổng thưởng"
                  className="stack-key whitespace-nowrap text-right font-semibold"
                >
                  {vnd(totals.total)}
                </TableCell>
              </TableRow>
            </TableFooter>
          )}
        </Table>
      </div>
      {open && settings && (
        <PersonDetail p={open} settings={settings} onClose={() => setOpen(null)} />
      )}
      {hours && (
        <HoursDialog
          store={s.store_id}
          month={month}
          people={people}
          onClose={() => setHours(false)}
        />
      )}
      {decide && saved && <DecideDialog id={saved.id} onClose={() => setDecide(false)} />}
      {reopen && saved && <ReopenDialog id={saved.id} onClose={() => setReopen(false)} />}
    </section>
  );
}

function Fact({ label, value, hint }: { label: string; value: string; hint?: string }) {
  return (
    <div className="rounded-lg border bg-card p-3">
      <p className="text-[13px] text-muted-foreground">{label}</p>
      <p className="font-semibold">{value}</p>
      {hint && <p className="text-xs text-muted-foreground">{hint}</p>}
    </div>
  );
}

function PersonSummary({ p }: { p: BonusPerson }) {
  return (
    <dl className="mt-3 grid grid-cols-2 gap-2 text-sm sm:grid-cols-4">
      <Fact label="Giờ làm" value={`${hrs(p.hours)} giờ`} />
      <Fact label="Điểm checklist và vi phạm" value={pct(p.kpi_score)} />
      <Fact label="Vi phạm" value={`${p.violation_count} lần · ${p.violation_points} điểm`} />
      <Fact label="Tổng thưởng" value={vnd(p.total)} />
    </dl>
  );
}

function PersonDetail({
  p,
  settings,
  own = false,
  onClose,
}: {
  p: BonusPerson;
  settings: BonusSettings;
  /** The person's own page: amounts without the coefficient, which also counts points they are not told about (Owner 2026-12-24). */
  own?: boolean;
  onClose: () => void;
}) {
  const merged = Number(settings.attendance_fund ?? 0) === 0;
  const share = (fund: number, coef: number, amount: number, ok: boolean, why: string | null) =>
    ok
      ? own
        ? vnd(amount)
        : `${vnd(fund)} × ${hrs(p.hours)} giờ / tổng giờ cả cửa hàng × hệ số ${coefText(coef)} = ${vnd(amount)}`
      : `0 đ${why ? ` (${why})` : ""}`;
  return (
    <Dialog open onOpenChange={(o) => !o && onClose()}>
      <DialogContent className="max-h-[90vh] max-w-3xl overflow-y-auto">
        <DialogTitle>{p.full_name}</DialogTitle>
        <DialogDescription>
          {p.employee_code} · {kindLabel[p.kind]} · {hrs(p.hours)} giờ (OT {hrs(p.ot_hours)} giờ) ·
          đi muộn {p.late_count} lần / {p.late_minutes} phút · nghỉ không phép {p.absences} · bỏ ca{" "}
          {p.abandoned}
        </DialogDescription>
        <h3 className="mt-2 font-semibold">
          1. {own ? "Điểm checklist và vi phạm" : "Tổng điểm (KPI)"}
        </h3>
        <ul className="list-disc pl-5 text-sm">
          <li>
            Điểm checklist ={" "}
            {p.checklist_score === null
              ? "chưa có việc được giao, chưa đủ dữ liệu (hệ số thưởng tạm tính như 100)"
              : p.checklist_lost != null
                ? `100 − ${p.checklist_lost} = ${p.checklist_score} (${p.tasks_assigned - p.tasks_done} việc bị tính lỗi trong ${p.tasks_assigned} việc)`
                : `${pct(p.checklist_score)} (làm xong ${p.tasks_done}/${p.tasks_assigned} việc${p.checklist_score < 100 ? ", việc nặng tính nhiều hơn" : ""})`}
          </li>
          <li>Tổng điểm vi phạm (đã duyệt) = {p.violation_points}</li>
          {!own && !!p.initiative_points && (
            <li>Điểm chủ động (Quản lý cộng, nhân viên không thấy) = {p.initiative_points}</li>
          )}
          <li>
            {own ? "Còn lại" : "Tổng điểm (KPI)"} = {pct(p.checklist_score ?? 100)} −{" "}
            {p.violation_points}
            {p.initiative_points ? ` + ${p.initiative_points}` : ""} = <b>{pct(p.kpi_score)}</b>
            {!own && (
              <>
                {" → "}hệ số <b>{coefText(p.coef)}</b>
              </>
            )}
            {!p.eligible && p.ineligible_reason
              ? ` (không xét thưởng: ${p.ineligible_reason})`
              : ""}
          </li>
        </ul>
        <h3 className="mt-2 font-semibold">2. Các khoản thưởng</h3>
        <ul className="list-disc pl-5 text-sm">
          <li>
            {merged ? "Hiệu suất và chuyên cần" : "Hiệu suất"}:{" "}
            {share(
              settings.performance_fund,
              p.coef,
              p.performance_bonus,
              p.eligible && !p.no_show,
              p.no_show_repeat
                ? "tái phạm tự ý bỏ ca trong tháng"
                : p.no_show
                  ? "tự ý bỏ ca trong tháng"
                  : p.ineligible_reason,
            )}
          </li>
          <li>
            Doanh thu tháng:{" "}
            {p.revenue_bonus > 0
              ? share(
                  settings.revenue_fund_month ?? settings.revenue_fund,
                  p.coef,
                  p.revenue_bonus,
                  true,
                  null,
                )
              : p.no_show_repeat
                ? "0 đ (tái phạm tự ý bỏ ca trong tháng)"
                : "0 đ (cửa hàng chưa đạt mốc thưởng doanh thu hoặc người này chưa đủ điều kiện)"}
          </li>
          {!merged && (
            <li>
              Chuyên cần:{" "}
              {share(
                settings.attendance_fund,
                p.attendance_coef,
                p.attendance_bonus,
                p.attendance_ok,
                p.attendance_reason,
              )}
            </li>
          )}
          <li>
            Doanh thu ca: {vnd(p.shift_bonus)} ({p.shift_awards.filter((a) => a.amount > 0).length}{" "}
            ca đạt)
          </li>
          {p.birthday_bonus > 0 && <li>Sinh nhật: {vnd(p.birthday_bonus)}</li>}
          {!!p.ship_fees?.length && (
            <li>
              Ship bù món thiếu cho khách: giảm {vnd(p.ship_cut ?? 0)}
              <ul className="list-disc pl-5 text-muted-foreground">
                {p.ship_fees.map((f, i) => (
                  <li key={i}>
                    {formatDay(f.date)}: ship {vnd(f.fee)}, giảm {vnd(f.cut)}
                    {f.note && ` (${f.note})`}
                  </li>
                ))}
              </ul>
              {(p.ship_cut ?? 0) < p.ship_fees.reduce((t, f) => t + f.cut, 0) &&
                "Thưởng tháng này không đủ để giảm hết, phần còn lại quán chịu."}
            </li>
          )}
          <li>
            <b>Tổng: {vnd(p.total)}</b>
          </li>
        </ul>
        {p.shift_awards.length > 0 && (
          <>
            <h3 className="mt-2 font-semibold">3. Thưởng doanh thu theo ca</h3>
            <ul className="text-sm">
              {p.shift_awards.map((a) => (
                <li key={a.run_id}>
                  {a.date} · {a.shift} · doanh thu {vnd(a.revenue)} / mốc {vnd(a.target)} →{" "}
                  {a.amount > 0 ? vnd(a.amount) : `0 đ (${a.reason})`}
                </li>
              ))}
            </ul>
          </>
        )}
        <h3 className="mt-2 font-semibold">4. Checklist được giao ({p.tasks.length} việc)</h3>
        {p.tasks.length ? (
          <ul className="max-h-60 overflow-y-auto text-sm">
            {p.tasks.map((t, i) => (
              <li key={i}>
                {t.date} · {t.shift} · {t.label}
                {t.weight === 2 ? "" : ` (${weightLabel[t.weight]?.toLowerCase()})`} ·{" "}
                <b>{resultLabel[t.result]}</b>
                {t.lost ? ` · −${t.lost} điểm` : ""}
                {t.reason ? ` (${t.reason})` : ""}
                {t.verified ? " · đã xác nhận" : ""}
              </li>
            ))}
          </ul>
        ) : (
          <p className="text-sm text-muted-foreground">Chưa có việc nào được giao trong tháng.</p>
        )}
        <h3 className="mt-2 font-semibold">5. Vi phạm đã duyệt</h3>
        {p.violations.length ? (
          <ul className="text-sm">
            {p.violations.map((v, i) => (
              <li key={i}>
                {v.date} · {v.name} · −{v.points} điểm
                {v.disqualifies ? " · loại khỏi xét thưởng" : ""}
              </li>
            ))}
          </ul>
        ) : (
          <p className="text-sm text-muted-foreground">Không có vi phạm.</p>
        )}
      </DialogContent>
    </Dialog>
  );
}

function HoursDialog({
  store,
  month,
  people,
  onClose,
}: {
  store: string;
  month: string;
  people: BonusPerson[];
  onClose: () => void;
}) {
  const [rows, setRows] = useState(() => people.map(hoursRow));
  const [started] = useState(() => new Map(rows.map((r) => [r.employee_id, r.probation])));
  const [problems, setProblems] = useState<string[]>([]);
  const saveHours = useServerFn(saveTimesheet);
  const saveTrial = useServerFn(setProbation);
  // "Thử việc" is saved together with the hours: nothing changes before "Lưu giờ làm".
  const trial = rows
    .filter((r) => !r.self && r.probation !== started.get(r.employee_id))
    .map((r) => ({ employee: r.employee_id, on: r.probation }));
  const save = useWrite(
    async (d: { rows: ReturnType<typeof hoursPayload>["rows"]; trial: typeof trial }) => {
      if (d.rows.length) await saveHours({ data: { store, month, rows: d.rows } });
      for (const t of d.trial) await saveTrial({ data: t });
    },
    onClose,
  );
  const fromAttendance = useServerFn(getAttendanceMonth);
  const [pull, setPull] = useState<{ pending: boolean; text: string; error: string }>({
    pending: true,
    text: "",
    error: "",
  });
  // On opening: fills people with nothing saved yet. The button also replaces saved or typed numbers.
  const pullFromAttendance = async (overwrite: boolean) => {
    setPull({ pending: true, text: "", error: "" });
    try {
      const data = await fromAttendance({ data: { store, month } });
      setRows((rs) => withQr(rs, data, overwrite));
      setPull({
        pending: false,
        error: "",
        text: `Đã lấy số liệu chấm công QR của ${data.filter((d) => d.records || d.shifts).length} người. Kiểm tra rồi bấm Lưu giờ làm.`,
      });
    } catch (e) {
      setPull({
        pending: false,
        text: "",
        error: e instanceof Error ? e.message : "Không lấy được chấm công QR.",
      });
    }
  };
  const first = useRef(false);
  useEffect(() => {
    if (first.current) return;
    first.current = true;
    void pullFromAttendance(false);
  });
  const set = (i: number, k: HoursField | "probation", v: string | boolean) =>
    setRows((r) => r.map((x, j) => (j === i ? { ...x, [k]: v } : x)));
  const waiting = rows.filter((r) => r.pending > 0);
  return (
    <Dialog open onOpenChange={(o) => !o && onClose()}>
      <DialogContent className="max-h-[90vh] max-w-5xl overflow-y-auto">
        <DialogTitle>Nhập giờ làm tháng {month}</DialogTitle>
        <DialogDescription>
          Giờ đã lưu ở đây được dùng để tính thưởng và lương thay cho giờ QR, kể cả khi sau đó có
          thêm ca mới. Nên lưu khi tháng đã kết thúc. Người để trống hết các ô thì không lưu, lương
          vẫn theo giờ QR.
        </DialogDescription>
        <div className="flex flex-wrap items-center gap-2">
          <Button
            variant="outline"
            disabled={pull.pending}
            onClick={() => void pullFromAttendance(true)}
          >
            {pull.pending ? "Đang lấy…" : "Lấy lại từ chấm công QR"}
          </Button>
          {pull.text && <span className="text-sm text-green-800">{pull.text}</span>}
          {pull.error && (
            <span role="alert" className="text-sm text-red-700">
              {pull.error}
            </span>
          )}
        </div>
        {waiting.length > 0 && (
          <p className="rounded-lg border border-amber-300 bg-amber-50 p-2 text-sm">
            Còn lượt chấm công chờ duyệt nên chưa tự điền:{" "}
            {waiting.map((r) => `${r.full_name} (${r.pending})`).join(", ")}. Duyệt ở Lịch làm →
            Duyệt công rồi mở lại.
          </p>
        )}
        <div className="overflow-x-auto">
          <Table className="stack-table">
            <TableHeader>
              <TableRow>
                <TableHead>Nhân viên</TableHead>
                <TableHead>Thử việc</TableHead>
                {HOURS_COLS.map(([k, l]) => (
                  <TableHead key={k}>{l}</TableHead>
                ))}
              </TableRow>
            </TableHeader>
            <TableBody>
              {rows.map((r, i) => (
                <TableRow key={r.employee_id}>
                  <TableCell className="font-medium">
                    {r.full_name}
                    {r.self && (
                      <span className="block text-xs text-muted-foreground">
                        Giờ của bạn: người khác nhập
                      </span>
                    )}
                  </TableCell>
                  <TableCell data-label="Thử việc">
                    <input
                      type="checkbox"
                      aria-label={`Thử việc ${r.full_name}`}
                      className="size-5 accent-primary"
                      checked={r.probation}
                      disabled={r.self}
                      onChange={(e) => set(i, "probation", e.target.checked)}
                    />
                  </TableCell>
                  {HOURS_COLS.map(([k, l]) => (
                    <TableCell key={k} data-label={l}>
                      <Input
                        aria-label={`${l} ${r.full_name}`}
                        inputMode="decimal"
                        className="w-20"
                        disabled={r.self}
                        value={r[k]}
                        onChange={(e) => set(i, k, e.target.value)}
                      />
                      {k === "hours" &&
                        r.qr !== null &&
                        r.hours.trim() !== "" &&
                        Number(r.hours.replace(",", ".")) !== r.qr && (
                          <span className="block text-xs text-amber-700">QR: {hrs(r.qr)}</span>
                        )}
                    </TableCell>
                  ))}
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </div>
        {problems.length > 0 && (
          <ul role="alert" className="text-sm text-destructive">
            {problems.map((p) => (
              <li key={p}>{p}</li>
            ))}
          </ul>
        )}
        <Err text={save.error} />
        <div className="flex justify-end gap-2">
          <Button variant="outline" onClick={onClose}>
            Hủy
          </Button>
          <Button
            disabled={save.pending || pull.pending}
            onClick={() => {
              const p = hoursPayload(rows);
              const errors =
                p.errors.length || p.rows.length || trial.length ? p.errors : ["Chưa có gì để lưu"];
              setProblems(errors);
              if (!errors.length) save.run({ rows: p.rows, trial });
            }}
          >
            Lưu giờ làm
          </Button>
        </div>
      </DialogContent>
    </Dialog>
  );
}

function DecideDialog({ id, onClose }: { id: string; onClose: () => void }) {
  const [note, setNote] = useState("");
  const w = useWrite(useServerFn(decideBonusSheet), onClose);
  return (
    <Dialog open onOpenChange={(o) => !o && onClose()}>
      <DialogContent>
        <DialogTitle>Duyệt bảng thưởng</DialogTitle>
        <DialogDescription>
          Duyệt xong là chốt, không ai sửa được nữa. Chỉ Owner mở lại được (phải ghi lý do).
        </DialogDescription>
        <Label htmlFor="bonus-note">Ghi chú (bắt buộc khi trả lại)</Label>
        <Textarea id="bonus-note" value={note} onChange={(e) => setNote(e.target.value)} />
        <Err text={w.error} />
        <div className="flex justify-end gap-2">
          <Button
            variant="outline"
            disabled={w.pending}
            onClick={() => w.run({ data: { id, action: "request_changes", note } })}
          >
            Trả lại để sửa
          </Button>
          <Button
            disabled={w.pending}
            onClick={() => w.run({ data: { id, action: "approve", note } })}
          >
            Duyệt và chốt
          </Button>
        </div>
      </DialogContent>
    </Dialog>
  );
}

function ReopenDialog({ id, onClose }: { id: string; onClose: () => void }) {
  const [reason, setReason] = useState("");
  const w = useWrite(useServerFn(reopenBonusSheet), onClose);
  return (
    <Dialog open onOpenChange={(o) => !o && onClose()}>
      <DialogContent>
        <DialogTitle>Mở lại bảng thưởng đã chốt</DialogTitle>
        <DialogDescription>Lý do sẽ được lưu lại.</DialogDescription>
        <Label htmlFor="reopen-reason">Lý do</Label>
        <Textarea id="reopen-reason" value={reason} onChange={(e) => setReason(e.target.value)} />
        <Err text={w.error} />
        <div className="flex justify-end">
          <Button disabled={w.pending} onClick={() => w.run({ data: { id, reason } })}>
            Mở lại
          </Button>
        </div>
      </DialogContent>
    </Dialog>
  );
}

/** Owner: edit the chain-wide bonus settings. */
export function BonusSettingsCard({ settings }: { settings: BonusSettings }) {
  const [f, setF] = useState(() => ({
    performance_fund: dots(String(settings.performance_fund)),
    revenue_fund: dots(String(settings.revenue_fund)),
    revenue_target: dots(String(settings.revenue_target)),
    shift_bonus: dots(String(settings.shift_bonus)),
    shift_target: dots(String(settings.shift_target)),
    shift_target_evening: dots(String(settings.shift_target_evening)),
    attendance_fund: dots(String(settings.attendance_fund)),
    full_time_hours: String(settings.full_time_hours),
    part_time_min_hours: String(settings.part_time_min_hours),
    attendance_late_step: String(Math.round(Number(settings.attendance_late_step) * 100)),
    attendance_zero_on_absence: settings.attendance_zero_on_absence,
    levels: (settings.checklist_points ?? [1, 2, 3]).map(String),
    bands: settings.coef_bands.map((b) => ({ min: String(b.min), coef: String(b.coef) })),
  }));
  const [done, setDone] = useState(false);
  const w = useWrite(useServerFn(saveBonusSettings), () => setDone(true));
  const money: [keyof typeof f, string][] = [
    ["performance_fund", "Quỹ hiệu suất / cửa hàng / tháng"],
    ["revenue_fund", "Quỹ thưởng doanh thu tháng (tối đa)"],
    ["revenue_target", "Doanh thu mục tiêu tháng (mặc định)"],
    ["attendance_fund", "Quỹ chuyên cần / cửa hàng / tháng (chia như hiệu suất, cần đủ giờ)"],
    ["shift_bonus", "Thưởng mỗi người khi ca đạt doanh thu"],
    ["shift_target", "Mốc doanh thu ca (ca sáng, chiều…)"],
    ["shift_target_evening", "Mốc doanh thu ca tối"],
  ];
  return (
    <FoldCard title="Cài đặt thưởng (Owner)" note="Quỹ thưởng, mốc doanh thu ca, thang điểm">
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
        {money.map(([k, l]) => (
          <div key={k}>
            <Label htmlFor={`cfg-${k}`}>{l}</Label>
            <Input
              id={`cfg-${k}`}
              inputMode="numeric"
              value={f[k] as string}
              onChange={(e) => setF({ ...f, [k]: dots(e.target.value) })}
            />
          </div>
        ))}
        <div>
          <Label htmlFor="cfg-ft">Full-time tối thiểu (giờ) để xét chuyên cần</Label>
          <Input
            id="cfg-ft"
            value={f.full_time_hours}
            onChange={(e) => setF({ ...f, full_time_hours: e.target.value })}
          />
        </div>
        <div>
          <Label htmlFor="cfg-pt">Part-time tối thiểu (giờ) để xét chuyên cần</Label>
          <Input
            id="cfg-pt"
            value={f.part_time_min_hours}
            onChange={(e) => setF({ ...f, part_time_min_hours: e.target.value })}
          />
        </div>
        <div>
          <Label htmlFor="cfg-late">
            Mỗi lần đi muộn trừ (% chuyên cần, chỉ tháng trước 01/2027)
          </Label>
          <Input
            id="cfg-late"
            value={f.attendance_late_step}
            onChange={(e) => setF({ ...f, attendance_late_step: e.target.value })}
          />
        </div>
      </div>
      <label className="mt-3 flex items-center gap-2 text-sm">
        <input
          type="checkbox"
          checked={f.attendance_zero_on_absence}
          onChange={(e) => setF({ ...f, attendance_zero_on_absence: e.target.checked })}
        />
        Nghỉ không phép hoặc tự ý bỏ ca thì mất thưởng chuyên cần
      </label>
      {settings.checklist_points && (
        <>
          <h3 className="mt-4 text-sm font-semibold">
            Checklist: mỗi việc bị tính lỗi trừ mấy điểm
          </h3>
          <div className="mt-2 flex flex-wrap items-center gap-4 text-sm">
            {f.levels.map((v, i) => (
              <label key={i} className="flex items-center gap-2">
                Việc {weightLabel[i + 1]?.toLowerCase()}
                <Input
                  className="w-16"
                  inputMode="numeric"
                  value={v}
                  onChange={(e) =>
                    setF({ ...f, levels: f.levels.map((x, j) => (j === i ? e.target.value : x)) })
                  }
                />
              </label>
            ))}
            <span className="text-muted-foreground">
              Tính từ tháng 01/2027. Việc nào nhẹ, vừa hay nặng thì chọn trong Sửa mẫu checklist.
            </span>
          </div>
        </>
      )}
      <h3 className="mt-4 text-sm font-semibold">
        Thang hệ số KPI (điểm từ … trở lên → hệ số, tối đa 1,5)
      </h3>
      <div className="mt-2 flex flex-wrap gap-3">
        {f.bands.map((b, i) => (
          <div key={i} className="flex items-center gap-1 text-sm">
            <Input
              aria-label={`Điểm từ, mốc ${i + 1}`}
              className="w-16"
              value={b.min}
              onChange={(e) =>
                setF({
                  ...f,
                  bands: f.bands.map((x, j) => (j === i ? { ...x, min: e.target.value } : x)),
                })
              }
            />
            <span>→</span>
            <Input
              aria-label={`Hệ số, mốc ${i + 1}`}
              className="w-16"
              value={b.coef}
              onChange={(e) =>
                setF({
                  ...f,
                  bands: f.bands.map((x, j) => (j === i ? { ...x, coef: e.target.value } : x)),
                })
              }
            />
          </div>
        ))}
        <span className="self-center text-sm text-muted-foreground">
          Dưới mốc thấp nhất: hệ số 0. Tính từ tháng 01/2027, các tháng trước giữ thang cũ.
        </span>
      </div>
      <Err text={w.error} />
      {done && !w.error && <p className="mt-2 text-sm text-green-700">Đã lưu cài đặt.</p>}
      <Button
        className="mt-3"
        disabled={w.pending}
        onClick={() => {
          setDone(false);
          w.run({
            data: {
              performance_fund: toNumber(f.performance_fund),
              revenue_fund: toNumber(f.revenue_fund),
              revenue_target: toNumber(f.revenue_target),
              shift_bonus: toNumber(f.shift_bonus),
              shift_target: toNumber(f.shift_target),
              shift_target_evening: toNumber(f.shift_target_evening),
              attendance_fund: toNumber(f.attendance_fund),
              full_time_hours: toDecimal(f.full_time_hours),
              part_time_min_hours: toDecimal(f.part_time_min_hours),
              attendance_late_step: toDecimal(f.attendance_late_step) / 100,
              attendance_zero_on_absence: f.attendance_zero_on_absence,
              ...(settings.checklist_points
                ? { checklist_points: f.levels.map((x) => toDecimal(x)) }
                : {}),
              coef_bands: f.bands.map((b) => ({ min: toDecimal(b.min), coef: toDecimal(b.coef) })),
            },
          });
        }}
      >
        Lưu cài đặt
      </Button>
    </FoldCard>
  );
}

export function useBonusPeople(data: StoreBonus[] | undefined) {
  return useMemo(
    () =>
      (data ?? []).flatMap((s) =>
        (
          (s.sheet?.status === "submitted" || s.sheet?.status === "approved"
            ? s.sheet.lines
            : s.live?.people) ?? []
        ).map((p) => ({ id: p.employee_id, name: p.full_name, kind: p.kind as Kind })),
      ),
    [data],
  );
}

/** Tab "Bảng thưởng tháng" of the KPI & Thưởng page. */
export function BonusTab({
  month,
  employee,
  kind,
  onFilter,
}: {
  month: string;
  employee: string;
  kind: string;
  onFilter: (f: Partial<BonusFilters>) => void;
}) {
  const { access } = useAuth();
  const { store } = useStoreCtx();
  const fetch = useServerFn(getBonusMonth);
  const q = useQuery({
    queryKey: ["v1-bonus", access?.userId, store, month],
    queryFn: () => fetch({ data: { month, ...(store !== "all" ? { store } : {}) } }),
    enabled: !!access && !!store,
    retry: false,
  });
  const fetchSettings = useServerFn(getBonusSettings);
  const cfg = useQuery({
    queryKey: ["v1-bonus", "settings", access?.userId],
    queryFn: () => fetchSettings(),
    enabled: !!access?.owner,
    retry: false,
  });
  const people = useBonusPeople(q.data);
  const full = q.data?.some((x) => x.view === "full");
  return (
    <>
      {full && (
        <div className="mb-4 grid grid-cols-2 gap-2 sm:gap-3">
          <select
            aria-label="Nhân viên"
            className={select}
            value={employee}
            onChange={(e) => onFilter({ employee: e.target.value })}
          >
            <option value="">Tất cả nhân viên</option>
            {people.map((p) => (
              <option key={p.id} value={p.id}>
                {p.name}
              </option>
            ))}
          </select>
          <select
            aria-label="Loại nhân viên"
            className={select}
            value={kind}
            onChange={(e) => onFilter({ kind: e.target.value })}
          >
            <option value="">Mọi loại nhân viên</option>
            {Object.entries(kindLabels).map(([k, l]) => (
              <option key={k} value={k}>
                {l}
              </option>
            ))}
          </select>
        </div>
      )}
      <BonusSheetView month={month} store={store} filters={{ employee, kind }} />
      {access?.owner && cfg.data && (
        <div className="mt-6">
          <BonusSettingsCard key={JSON.stringify(cfg.data)} settings={cfg.data} />
        </div>
      )}
    </>
  );
}
