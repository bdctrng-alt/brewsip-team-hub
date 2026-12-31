import { createFileRoute } from "@tanstack/react-router";
import { useState } from "react";
import { ChevronDown } from "lucide-react";
import { z } from "zod";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import {
  cancelAdvance,
  decideAdvance,
  getAdvanceList,
  getMyAdvance,
  requestAdvance,
  saveAdvanceSettings,
  decidePayroll,
  getMyPayslips,
  getMyPayMonth,
  getPayrollMonth,
  getPayrollSettings,
  reopenPayroll,
  savePayroll,
  savePayrollSettings,
} from "@/lib/payroll.functions";
import {
  ADVANCE_STATUS,
  PAY_STATUS,
  PAY_TYPE,
  lineTotal,
  parseMoney,
  type PayLine,
  type PayMonth,
} from "@/lib/payroll";
import { dots, vnd } from "@/lib/revenue";
import { localDate } from "@/lib/performance";
import { FoldCard, Help } from "@/components/Help";
import { PageHeader } from "@/components/AppShell";
import { PickStoreNotice, useStore } from "@/components/StoreContext";
import { useAuth } from "@/components/AuthProvider";
import { Button } from "@/components/ui/button";
import { ConfirmButton } from "@/components/ConfirmButton";
import { Holidays } from "@/components/Holidays";
import { LoadError } from "@/components/LoadError";
import { MealDays } from "@/components/MealDays";
import { MonthNotOver } from "@/components/MonthNotOver";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { useSave } from "@/components/useSave";

export const Route = createFileRoute("/_authenticated/bang-luong")({
  validateSearch: z.object({ month: z.string().default("").catch("") }),
  head: () => ({
    meta: [
      { title: "Bảng lương — Brewsip Staff" },
      { name: "description", content: "Bảng lương tháng và phiếu lương tại Brewsip" },
      { property: "og:title", content: "Bảng lương — Brewsip Staff" },
      { property: "og:description", content: "Bảng lương tháng và phiếu lương tại Brewsip" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Payroll,
});

const BONUS_STATUS: Record<string, string> = {
  approved: "đã duyệt",
  submitted: "đang chờ duyệt",
  draft: "đang nháp",
  changes_requested: "cần sửa lại",
};

const useWrite = <T,>(action: (d: T) => Promise<unknown>, onDone?: () => void) =>
  useSave(action, ["v1-payroll"], onDone);

function Err({ text }: { text: string }) {
  return text ? (
    <p role="alert" className="text-sm text-red-700">
      {text}
    </p>
  ) : null;
}

function Payroll() {
  const { access } = useAuth();
  const { store } = useStore();
  const s = Route.useSearch();
  const navigate = Route.useNavigate();
  const month = /^\d{4}-(0[1-9]|1[0-2])$/.test(s.month) ? s.month : localDate().slice(0, 7);
  const fetchMonth = useServerFn(getPayrollMonth);
  const data = useQuery({
    queryKey: ["v1-payroll", "month", access?.userId, store, month],
    queryFn: () => fetchMonth({ data: { store, month } }),
    enabled: !!access && store !== "all",
    retry: false,
  });
  const d = data.data;
  return (
    <>
      <PageHeader title="Bảng lương" desc="Lương từng tháng, ứng lương và phiếu lương" />
      <div className="mb-4 flex flex-wrap items-end gap-3">
        <div>
          <Label htmlFor="pay-month">Tháng</Label>
          <Input
            id="pay-month"
            type="month"
            className="w-56"
            value={month}
            onChange={(e) => void navigate({ search: { month: e.target.value } })}
          />
        </div>
      </div>
      <MyPay month={month} />
      <PickStoreNotice what="xem bảng lương" />
      {store !== "all" && <MyAdvance store={store} />}
      {d && (d.can_prepare || d.can_approve) && <AdvanceAdmin store={store} month={month} />}
      {data.error && <Err text={(data.error as Error).message} />}
      {d && (d.can_prepare || d.can_approve) && <Sheet key={`${store}-${month}`} d={d} />}
      <MyPayslips />
      <Holidays />
      <Settings />
    </>
  );
}

/** What the person is about to send or lock, with the usual reasons a total is wrong. */
function SheetSummary({
  lines,
  sum,
  bonusApproved,
}: {
  lines: PayMonth["lines"];
  sum: number;
  bonusApproved: boolean;
}) {
  const names = (l: PayMonth["lines"]) => l.map((x) => x.full_name).join(", ");
  const noPay = lines.filter((l) => l.pay_type === "none");
  const noHours = lines.filter((l) => l.pay_type === "hourly" && !l.hours);
  return (
    <>
      <p>
        {lines.length} người, tổng {vnd(sum)}.
      </p>
      {noPay.length > 0 && <p className="text-amber-700">Chưa nhập lương: {names(noPay)}.</p>}
      {noHours.length > 0 && <p className="text-amber-700">0 giờ làm: {names(noHours)}.</p>}
      {!bonusApproved && (
        <p className="text-amber-700">Bảng thưởng chưa duyệt nên chưa cộng thưởng.</p>
      )}
    </>
  );
}

function Sheet({ d }: { d: PayMonth }) {
  const sheet = d.sheet;
  const locked = sheet?.status === "submitted" || sheet?.status === "approved";
  const editable = d.can_prepare && !locked;
  const [adj, setAdj] = useState<Record<string, { adjust: string; reason: string }>>(() =>
    Object.fromEntries(
      d.lines.map((l) => [
        l.employee_id,
        {
          adjust: l.adjust ? (l.adjust < 0 ? "-" : "") + dots(String(Math.abs(l.adjust))) : "",
          reason: l.adjust_reason ?? "",
        },
      ]),
    ),
  );
  const save = useWrite(useServerFn(savePayroll));
  const decide = useWrite(useServerFn(decidePayroll));
  const reopen = useWrite(useServerFn(reopenPayroll));
  const [note, setNote] = useState("");
  const [open, setOpen] = useState("");
  const lines = d.lines.map((l) => {
    const a = editable ? parseMoney(adj[l.employee_id]?.adjust ?? "") : l.adjust;
    return { ...l, adjust: a, total: lineTotal({ ...l, adjust: a }) };
  });
  const sum = lines.reduce((t, l) => t + l.total, 0);
  const run = (submit: boolean) =>
    save.mutate({
      data: {
        store: d.store_id,
        month: d.month,
        submit,
        adjust: d.lines.map((l) => ({
          employee_id: l.employee_id,
          adjust: parseMoney(adj[l.employee_id]?.adjust ?? ""),
          reason: adj[l.employee_id]?.reason ?? "",
        })),
      },
    });
  return (
    <section
      className="mb-6 rounded-xl border bg-card p-4"
      data-jump={sheet?.status === "submitted" ? "payroll" : undefined}
    >
      <div className="mb-3 flex flex-wrap items-start justify-between gap-2">
        <div className="text-sm">
          <h2 className="text-base font-semibold">
            Bảng lương tháng {d.month.split("-").reverse().join("/")} ·{" "}
            {sheet ? PAY_STATUS[sheet.status] : "Chưa lưu (số liệu xem trước)"}
          </h2>
          {d.bonus_status !== "approved" && (
            <p className="text-amber-700">
              {d.bonus_status
                ? `Bảng thưởng ${BONUS_STATUS[d.bonus_status] ?? d.bonus_status}`
                : "Chưa có bảng thưởng"}
              , chưa cộng thưởng.
            </p>
          )}
          {sheet?.prepared_by_name && (
            <p>
              Người lập: {sheet.prepared_by_name} ·{" "}
              {new Date(sheet.prepared_at).toLocaleString("vi-VN")}
            </p>
          )}
          {sheet?.decision_note && <p>Ghi chú duyệt: {sheet.decision_note}</p>}
          {sheet?.reopen_reason && <p>Mở lại: {sheet.reopen_reason}</p>}
        </div>
        <p className="text-lg font-semibold">Tổng: {vnd(sum)}</p>
      </div>
      <Help title="Lương tính thế nào?">
        <p>
          <b>Thực nhận</b> = lương cứng + giờ làm × lương giờ + tăng ca + thưởng tháng + phụ cấp ăn
          − đã ứng ± cộng/trừ khác.
        </p>
        <ul className="list-disc space-y-1 pl-4">
          <li>
            Giờ làm tự lấy từ chấm công QR (nếu đã bấm "Lưu giờ làm" ở KPI & Thưởng thì dùng số đã
            lưu).
          </li>
          <li>Thưởng tháng chỉ cộng khi bảng thưởng đã duyệt.</li>
          <li>
            Phụ cấp ăn {vnd(d.settings.meal_allowance)} cho mỗi {d.settings.meal_min_hours} tiếng
            làm liền. Các ca nối liền nhau được cộng giờ; giờ ngoài lịch được tính khi quản lý đã
            duyệt.
          </li>
          <li>
            Tăng ca tính{" "}
            {d.settings.ot_multiplier === 1 ? "như giờ thường" : `× ${d.settings.ot_multiplier}`}.
          </li>
        </ul>
      </Help>
      <div className="overflow-x-auto">
        <table className="stack-table stack-fold w-full text-sm">
          <thead className="text-left text-muted-foreground">
            <tr>
              <th className="p-2">Nhân viên</th>
              <th className="p-2">Cách tính</th>
              <th className="p-2 text-right">Giờ làm</th>
              <th className="p-2 text-right">Lương chính</th>
              <th className="p-2 text-right">Tăng ca</th>
              <th className="p-2 text-right">Phụ cấp ăn</th>
              <th className="p-2 text-right">Thưởng</th>
              <th className="p-2 text-right">Đã ứng</th>
              <th className="p-2">Cộng/trừ khác</th>
              <th className="p-2 text-right">Thực nhận</th>
            </tr>
          </thead>
          <tbody>
            {lines.map((l) => (
              <tr
                key={l.employee_id}
                className="border-t align-top"
                data-open={open === l.employee_id ? "" : undefined}
              >
                <td className="stack-title p-2 font-medium">
                  <span className="hidden md:inline">{l.full_name}</span>
                  {/* Phones: name and Thực nhận on one line, a tap opens the rest of that person. */}
                  <button
                    type="button"
                    aria-expanded={open === l.employee_id}
                    className="flex min-h-11 w-full items-center gap-2 text-left md:hidden"
                    onClick={() => setOpen(open === l.employee_id ? "" : l.employee_id)}
                  >
                    <ChevronDown
                      aria-hidden
                      className={`size-4 shrink-0 text-muted-foreground transition-transform ${open === l.employee_id ? "rotate-180" : ""}`}
                    />
                    <span className="min-w-0">
                      {l.full_name}
                      <span
                        className={`block text-sm font-normal ${l.pay_type === "none" ? "text-amber-700" : "text-muted-foreground"}`}
                      >
                        {l.pay_type === "none" ? PAY_TYPE.none : `${l.hours} giờ`}
                      </span>
                    </span>
                  </button>
                </td>
                <td className="p-2" data-label="Cách tính">
                  {PAY_TYPE[l.pay_type]}
                  <div className="text-xs text-muted-foreground">
                    {l.pay_type === "none"
                      ? "Nhập lương ở Nhân sự"
                      : [
                          l.base_salary ? `${vnd(l.base_salary)} cứng` : "",
                          l.hourly_rate ? `${vnd(l.hourly_rate)}/giờ` : "",
                        ]
                          .filter(Boolean)
                          .join(" + ")}
                  </div>
                  {l.pay_note && (
                    <div className="max-w-56 text-xs text-amber-700">{l.pay_note}</div>
                  )}
                </td>
                <td className="p-2 text-right" data-label="Giờ làm">
                  {l.hours}
                  {l.ot_hours > 0 && (
                    <div className="text-xs text-muted-foreground">+{l.ot_hours} giờ tăng ca</div>
                  )}
                </td>
                <td className="whitespace-nowrap p-2 text-right" data-label="Lương chính">
                  {vnd(l.base_pay)}
                </td>
                <td className="whitespace-nowrap p-2 text-right" data-label="Tăng ca">
                  {vnd(l.ot_pay)}
                </td>
                <td className="whitespace-nowrap p-2 text-right" data-label="Phụ cấp ăn">
                  {vnd(l.meal_pay)}
                  <MealDays l={l} store={d.store_id} month={d.month} />
                </td>
                <td className="whitespace-nowrap p-2 text-right" data-label="Thưởng">
                  {vnd(l.bonus)}
                </td>
                <td className="whitespace-nowrap p-2 text-right" data-label="Đã ứng">
                  {l.advance ? `−${vnd(l.advance)}` : "—"}
                </td>
                <td className="p-2" data-label="Cộng/trừ khác">
                  {editable ? (
                    <div className="stack-fields grid gap-1">
                      <Input
                        aria-label={`Cộng/trừ khác ${l.full_name}`}
                        className="w-32"
                        inputMode="numeric"
                        placeholder="0"
                        value={adj[l.employee_id]?.adjust ?? ""}
                        onChange={(e) => {
                          const raw = e.target.value;
                          const v = (/^\s*-/.test(raw) ? "-" : "") + dots(raw);
                          setAdj((a) => ({
                            ...a,
                            [l.employee_id]: { reason: a[l.employee_id]?.reason ?? "", adjust: v },
                          }));
                        }}
                      />
                      <Input
                        aria-label={`Lý do cộng/trừ ${l.full_name}`}
                        className="w-44"
                        placeholder="Lý do (vd tạm ứng)"
                        maxLength={500}
                        value={adj[l.employee_id]?.reason ?? ""}
                        onChange={(e) =>
                          setAdj((a) => ({
                            ...a,
                            [l.employee_id]: {
                              adjust: a[l.employee_id]?.adjust ?? "",
                              reason: e.target.value,
                            },
                          }))
                        }
                      />
                    </div>
                  ) : (
                    <>
                      {l.adjust ? vnd(l.adjust) : "—"}
                      {l.adjust_reason && (
                        <div className="text-xs text-muted-foreground">{l.adjust_reason}</div>
                      )}
                    </>
                  )}
                </td>
                <td
                  className="stack-key whitespace-nowrap p-2 text-right font-semibold"
                  data-label="Thực nhận"
                >
                  {vnd(l.total)}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <Err text={save.error || decide.error || reopen.error} />
      <div className="mt-3 flex flex-wrap gap-2">
        {editable && (
          <>
            <Button variant="outline" disabled={save.isPending} onClick={() => run(false)}>
              Tính lại và lưu nháp
            </Button>
            <ConfirmButton
              label="Gửi duyệt"
              title={`Gửi duyệt bảng lương tháng ${d.month.split("-").reverse().join("/")}?`}
              disabled={save.isPending}
              onConfirm={() => run(true)}
            >
              <MonthNotOver month={d.month} />
              <SheetSummary lines={lines} sum={sum} bonusApproved={d.bonus_status === "approved"} />
            </ConfirmButton>
          </>
        )}
        {d.can_approve && sheet?.status === "submitted" && (
          <div className="grid w-full gap-2 sm:max-w-xl">
            <Label htmlFor="pay-note">Ghi chú (bắt buộc khi yêu cầu sửa)</Label>
            <Textarea id="pay-note" value={note} onChange={(e) => setNote(e.target.value)} />
            <div className="flex gap-2">
              <Button
                variant="outline"
                disabled={decide.isPending}
                onClick={() =>
                  decide.mutate({ data: { id: sheet.id, action: "request_changes", note } })
                }
              >
                Yêu cầu sửa lại
              </Button>
              <ConfirmButton
                label="Duyệt và chốt"
                title={`Chốt bảng lương tháng ${d.month.split("-").reverse().join("/")}?`}
                disabled={decide.isPending}
                onConfirm={() => decide.mutate({ data: { id: sheet.id, action: "approve", note } })}
              >
                <SheetSummary
                  lines={lines}
                  sum={sum}
                  bonusApproved={d.bonus_status === "approved"}
                />
                <p>Chốt xong, nhân viên thấy phiếu lương của mình.</p>
              </ConfirmButton>
            </div>
          </div>
        )}
        {d.can_approve && sheet?.status === "approved" && (
          <div className="grid w-full gap-2 sm:max-w-xl">
            <Label htmlFor="pay-reopen">Lý do mở lại</Label>
            <Input id="pay-reopen" value={note} onChange={(e) => setNote(e.target.value)} />
            <Button
              variant="outline"
              disabled={reopen.isPending || !note.trim()}
              onClick={() => reopen.mutate({ data: { id: sheet.id, reason: note } })}
            >
              Mở lại để sửa
            </Button>
          </div>
        )}
      </div>
    </section>
  );
}

function Payslip({ l }: { l: PayLine }) {
  const { access } = useAuth();
  const store = access?.stores.find((s) => s.store_name === l.store_name)?.id;
  return (
    <dl className="grid grid-cols-2 gap-x-4 gap-y-1 border-t py-2 text-sm first:border-t-0 sm:grid-cols-4">
      {l.month && (
        <div className="col-span-2 font-medium sm:col-span-4">
          Tháng {l.month}
          {l.store_name ? ` · ${l.store_name}` : ""}
        </div>
      )}
      <dt className="text-muted-foreground">Giờ làm</dt>
      <dd>
        {l.hours} giờ{l.ot_hours ? ` + ${l.ot_hours} giờ tăng ca` : ""}
      </dd>
      <dt className="text-muted-foreground">Lương chính</dt>
      <dd>
        {vnd(l.base_pay)}
        {l.pay_note && <span className="block text-xs text-muted-foreground">{l.pay_note}</span>}
      </dd>
      <dt className="text-muted-foreground">Tăng ca</dt>
      <dd>{vnd(l.ot_pay)}</dd>
      <dt className="text-muted-foreground">Phụ cấp ăn</dt>
      <dd>
        {vnd(l.meal_pay)}
        <MealDays l={l} store={store} month={l.month} />
      </dd>
      <dt className="text-muted-foreground">Thưởng tháng</dt>
      <dd>{vnd(l.bonus)}</dd>
      <dt className="text-muted-foreground">Đã ứng</dt>
      <dd>{l.advance ? `−${vnd(l.advance)}` : "—"}</dd>
      <dt className="text-muted-foreground">Cộng/trừ khác</dt>
      <dd>
        {l.adjust ? vnd(l.adjust) : "—"}
        {l.adjust_reason ? ` (${l.adjust_reason})` : ""}
      </dd>
      <dt className="font-semibold">Thực nhận</dt>
      <dd className="font-semibold">{vnd(l.total)}</dd>
    </dl>
  );
}

// The signed-in person's pay earned up to today, every store they work at (SQL 35); it grows each day
// they work. Shown whatever store is picked: staff with an extra store usually cannot pick that store.
function MyPay({ month }: { month: string }) {
  const { access } = useAuth();
  const fetch = useServerFn(getMyPayMonth);
  const q = useQuery({
    queryKey: ["v1-payroll", "my-pay", access?.userId, month],
    queryFn: () => fetch({ data: { month } }),
    enabled: !!access,
    retry: false,
  });
  const rows = q.data ?? [];
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  if (!rows.length) return null;
  const many = rows.length > 1;
  const upTo = (rows[0]?.up_to ?? "").split("-").reverse().join("/");
  const sum = rows.reduce((t, r) => t + r.earned, 0);
  return (
    <section className="mb-6 rounded-xl border bg-card p-4">
      <h2 className="font-semibold">Lương của bạn đã làm đến {upTo}</h2>
      <p className="text-3xl font-bold">{vnd(sum)}</p>
      <p className="mb-2 text-sm text-muted-foreground">
        Tự cộng thêm mỗi ngày bạn đi làm (giờ lấy từ chấm công QR).
      </p>
      {rows.map((r) => (
        <dl
          key={r.store_id}
          className="grid grid-cols-2 gap-x-4 gap-y-1 border-t py-2 text-sm sm:grid-cols-4"
        >
          <div className="col-span-2 font-medium sm:col-span-4">
            {r.store_name}
            {many && (r.home ? " (cửa hàng chính)" : " (làm thêm)")}
            {r.position ? ` · ${r.position}` : ""}
          </div>
          {r.base_salary > 0 && (
            <>
              <dt className="text-muted-foreground">
                Lương cứng ({r.days}/{r.days_in_month} ngày)
              </dt>
              <dd>
                {vnd(r.base_earned)}{" "}
                <span className="text-muted-foreground">/ {vnd(r.base_salary)} cả tháng</span>
              </dd>
            </>
          )}
          {(r.hourly_rate > 0 || r.hours > 0) && (
            <>
              <dt className="text-muted-foreground">Theo giờ</dt>
              <dd>
                {/* Two rates in one month (thử việc, a raise): no single "giờ × mức", the note below explains. */}
                {r.hours} giờ
                {Math.abs(r.hours * r.hourly_rate - r.hour_pay) <= 1 &&
                  ` × ${vnd(r.hourly_rate)}`}{" "}
                = {vnd(r.hour_pay)}
              </dd>
            </>
          )}
          {r.ot_hours > 0 && (
            <>
              <dt className="text-muted-foreground">Tăng ca đã duyệt</dt>
              <dd>
                {r.ot_hours} giờ = {vnd(r.ot_pay)}
              </dd>
            </>
          )}
          {r.pay_note && (
            <div className="col-span-2 text-xs text-muted-foreground sm:col-span-4">
              {r.pay_note}
            </div>
          )}
          {many && (
            <>
              <dt className="font-semibold">Cộng</dt>
              <dd className="font-semibold">{vnd(r.earned)}</dd>
            </>
          )}
          {r.advance > 0 && (
            <>
              <dt className="text-muted-foreground">Đã ứng (trừ cuối tháng)</dt>
              <dd>−{vnd(r.advance)}</dd>
            </>
          )}
        </dl>
      ))}
    </section>
  );
}

function MyPayslips() {
  const { access } = useAuth();
  const fetch = useServerFn(getMyPayslips);
  const q = useQuery({
    queryKey: ["v1-payroll", "mine", access?.userId],
    queryFn: () => fetch(),
    enabled: !!access,
    retry: false,
  });
  // People without pay (e.g. a Partner's own record) get no empty payslip.
  const slips = (q.data ?? []).filter((l) => l.total !== 0 || l.hours > 0);
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  if (!slips.length) return null;
  return (
    <section className="mb-6 rounded-xl border bg-card p-4">
      <h2 className="mb-2 font-semibold">Phiếu lương của bạn</h2>
      {slips.map((l) => (
        <Payslip key={`${l.month}-${l.employee_id}`} l={l} />
      ))}
    </section>
  );
}

function Settings() {
  const { access } = useAuth();
  const fetch = useServerFn(getPayrollSettings);
  const q = useQuery({
    queryKey: ["v1-payroll", "settings", access?.userId],
    queryFn: () => fetch(),
    enabled: !!access,
    retry: false,
  });
  if (!q.data?.can_edit) return null;
  return <SettingsForm key={JSON.stringify(q.data)} s={q.data} />;
}

function SettingsForm({
  s,
}: {
  s: {
    meal_allowance: number;
    meal_min_hours: number;
    ot_multiplier: number;
    advance_percent?: number;
    advance_from_day?: number;
    advance_per_month?: number;
  };
}) {
  const [pct, setPct] = useState(String(s.advance_percent ?? 50));
  const [fromDay, setFromDay] = useState(String(s.advance_from_day ?? 15));
  const [perMonth, setPerMonth] = useState(String(s.advance_per_month ?? 1));
  const adv = useWrite(useServerFn(saveAdvanceSettings));
  const [meal, setMeal] = useState(dots(String(s.meal_allowance)));
  const [hours, setHours] = useState(String(s.meal_min_hours));
  const [ot, setOt] = useState(String(s.ot_multiplier));
  const w = useWrite(useServerFn(savePayrollSettings));
  const num = (v: string) => Number(v.replace(",", "."));
  return (
    <FoldCard title="Cài đặt tính lương (Owner)" note="Phụ cấp ăn, tăng ca, ứng lương">
      <div className="grid gap-3 sm:grid-cols-3">
        <div>
          <Label htmlFor="pay-meal">Phụ cấp ăn mỗi bữa (đ)</Label>
          <Input
            id="pay-meal"
            inputMode="numeric"
            value={meal}
            onChange={(e) => setMeal(dots(e.target.value))}
          />
        </div>
        <div>
          <Label htmlFor="pay-hours">Mỗi bao nhiêu giờ làm liền thì có 1 bữa</Label>
          <Input id="pay-hours" value={hours} onChange={(e) => setHours(e.target.value)} />
        </div>
        <div>
          <Label htmlFor="pay-ot">Hệ số tăng ca</Label>
          <Input id="pay-ot" value={ot} onChange={(e) => setOt(e.target.value)} />
        </div>
      </div>
      <Err text={w.error} />
      <Button
        className="mt-3"
        variant="outline"
        disabled={w.isPending}
        onClick={() =>
          w.mutate({
            data: {
              meal_allowance: parseMoney(meal),
              meal_min_hours: num(hours),
              ot_multiplier: num(ot),
            },
          })
        }
      >
        Lưu cài đặt
      </Button>
      <p className="mt-2 text-xs text-muted-foreground">
        Bữa ăn tính theo giờ làm thật: muộn hoặc về sớm quá 10 phút là không tính tròn ca, quên Ra
        ca thì chưa có bữa cho tới khi quản lý xác nhận giờ. Chấm công ngoài lịch chỉ tính số giờ
        quản lý đã duyệt. Cài đặt mới áp dụng khi bấm "Tính lại và lưu nháp". Bảng lương đã chốt
        không đổi.
      </p>
      {s.advance_percent !== undefined && (
        <>
          <h3 className="mb-2 mt-4 font-semibold">Ứng lương</h3>
          <div className="grid gap-3 sm:grid-cols-3">
            <div>
              <Label htmlFor="adv-pct">Được ứng tối đa (% lương đã làm)</Label>
              <Input id="adv-pct" value={pct} onChange={(e) => setPct(e.target.value)} />
            </div>
            <div>
              <Label htmlFor="adv-day">Được ứng từ ngày</Label>
              <Input id="adv-day" value={fromDay} onChange={(e) => setFromDay(e.target.value)} />
            </div>
            <div>
              <Label htmlFor="adv-times">Số lần mỗi tháng</Label>
              <Input
                id="adv-times"
                value={perMonth}
                onChange={(e) => setPerMonth(e.target.value)}
              />
            </div>
          </div>
          <Err text={adv.error} />
          <Button
            className="mt-3"
            variant="outline"
            disabled={adv.isPending}
            onClick={() =>
              adv.mutate({
                data: {
                  percent: num(pct),
                  from_day: Math.round(num(fromDay)),
                  per_month: Math.round(num(perMonth)),
                },
              })
            }
          >
            Lưu cài đặt ứng lương
          </Button>
        </>
      )}
    </FoldCard>
  );
}

/** Ứng lương: staff ask for part of the pay earned so far this month (Owner rules, SQL 20). */
function MyAdvance({ store }: { store: string }) {
  const { access } = useAuth();
  const fetch = useServerFn(getMyAdvance);
  const q = useQuery({
    queryKey: ["v1-payroll", "advance-mine", access?.userId, store],
    queryFn: () => fetch({ data: { store } }),
    enabled: !!access,
    retry: false,
  });
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState("");
  const send = useWrite(useServerFn(requestAdvance), () => {
    setAmount("");
    setReason("");
  });
  const cancel = useWrite(useServerFn(cancelAdvance));
  if (!q.data?.employee) return null;
  const { quote, requests } = q.data;
  // People without pay this month (e.g. no salary entered) see nothing to ask for.
  if (quote.earned <= 0 && requests.length === 0) return null;
  const n = parseMoney(amount);
  return (
    <section className="mb-6 rounded-xl border bg-card p-4">
      <h2 className="mb-1 font-semibold">Ứng lương</h2>
      <p className="text-sm text-muted-foreground">
        Được ứng tối đa {quote.percent}% lương đã làm trong tháng, {quote.per_month} lần/tháng, từ
        ngày {quote.from_day}. Khoản đã duyệt sẽ tự trừ vào lương cuối tháng.
      </p>
      <p className="mt-2 text-sm">
        Lương đã làm tháng {quote.month.split("-").reverse().join("/")} (đến hôm nay):{" "}
        <b>{vnd(quote.earned)}</b> · Được ứng tối đa: <b>{vnd(quote.limit)}</b>
      </p>
      {quote.can_request ? (
        <form
          className="mt-3 grid gap-2 sm:grid-cols-3"
          onSubmit={(e) => {
            e.preventDefault();
            send.mutate({ data: { store, amount: n, reason } });
          }}
        >
          <div>
            <Label htmlFor="adv-amount">Số tiền muốn ứng (đ)</Label>
            <Input
              id="adv-amount"
              inputMode="numeric"
              value={amount}
              onChange={(e) => setAmount(dots(e.target.value))}
            />
          </div>
          <div className="sm:col-span-2">
            <Label htmlFor="adv-reason">Lý do (không bắt buộc)</Label>
            <Input
              id="adv-reason"
              maxLength={500}
              value={reason}
              onChange={(e) => setReason(e.target.value)}
            />
          </div>
          <div className="flex items-center gap-2 sm:col-span-3">
            <Button disabled={send.isPending || n < 1000 || n > quote.limit}>
              Gửi yêu cầu ứng lương
            </Button>
            {n > quote.limit && (
              <span className="text-sm text-red-700">Vượt quá số được ứng tối đa.</span>
            )}
          </div>
        </form>
      ) : (
        <p className="mt-2 rounded-lg bg-muted p-2 text-sm">{quote.blocked_reason}</p>
      )}
      <Err text={send.error || cancel.error} />
      {requests.length > 0 && (
        <ul className="mt-3 space-y-1 text-sm">
          {requests.map((a) => (
            <li key={a.id} className="flex flex-wrap items-center gap-2 border-t pt-1">
              Tháng {a.month} · {vnd(a.amount)} · <b>{ADVANCE_STATUS[a.status]}</b>
              {a.decision_note && (
                <span className="text-muted-foreground">“{a.decision_note}”</span>
              )}
              {a.status === "pending" && (
                <Button
                  size="sm"
                  variant="ghost"
                  disabled={cancel.isPending}
                  onClick={() => cancel.mutate({ data: { id: a.id } })}
                >
                  Hủy yêu cầu
                </Button>
              )}
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

function AdvanceAdmin({ store, month }: { store: string; month: string }) {
  const { access } = useAuth();
  const fetch = useServerFn(getAdvanceList);
  const q = useQuery({
    queryKey: ["v1-payroll", "advance-list", access?.userId, store, month],
    queryFn: () => fetch({ data: { store, month } }),
    enabled: !!access,
    retry: false,
  });
  const [notes, setNotes] = useState<Record<string, string>>({});
  const decide = useWrite(useServerFn(decideAdvance));
  if (!q.data) return null;
  const first = q.data.requests.find((a) => a.status === "pending");
  return (
    <section className="mb-6 rounded-xl border bg-card p-4">
      <h2 className="mb-2 font-semibold">
        Yêu cầu ứng lương tháng {month.split("-").reverse().join("/")}
      </h2>
      {q.data.requests.length === 0 ? (
        <p className="text-sm text-muted-foreground">Chưa có yêu cầu nào.</p>
      ) : (
        <ul className="space-y-2 text-sm">
          {q.data.requests.map((a) => (
            <li
              key={a.id}
              className="rounded-lg border p-2"
              data-jump={a === first ? "advance" : undefined}
            >
              <b>{a.full_name}</b> xin ứng <b>{vnd(a.amount)}</b> ·{" "}
              {new Date(a.requested_at).toLocaleString("vi-VN")} · {ADVANCE_STATUS[a.status]}
              <div className="text-xs text-muted-foreground">
                Lương đã làm lúc gửi: {vnd(a.earned)} · tối đa {vnd(a.limit)}
                {a.reason ? ` · Lý do: ${a.reason}` : ""}
                {a.decided_by_name ? ` · Người duyệt: ${a.decided_by_name}` : ""}
                {a.decision_note ? ` · “${a.decision_note}”` : ""}
              </div>
              {a.status === "pending" && q.data.can_decide && (
                <div className="mt-2 flex flex-wrap items-center gap-2">
                  <Input
                    aria-label={`Ghi chú ứng lương ${a.full_name}`}
                    className="w-64"
                    placeholder="Ghi chú (bắt buộc khi từ chối)"
                    value={notes[a.id] ?? ""}
                    onChange={(e) => setNotes((n) => ({ ...n, [a.id]: e.target.value }))}
                  />
                  <Button
                    size="sm"
                    disabled={decide.isPending}
                    onClick={() =>
                      decide.mutate({ data: { id: a.id, approve: true, note: notes[a.id] ?? "" } })
                    }
                  >
                    Duyệt ứng
                  </Button>
                  <Button
                    size="sm"
                    variant="outline"
                    disabled={decide.isPending}
                    onClick={() =>
                      decide.mutate({ data: { id: a.id, approve: false, note: notes[a.id] ?? "" } })
                    }
                  >
                    Từ chối
                  </Button>
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
      <Err text={decide.error} />
    </section>
  );
}
