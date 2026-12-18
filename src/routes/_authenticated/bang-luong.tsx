import { createFileRoute } from "@tanstack/react-router";
import { useState } from "react";
import { z } from "zod";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import {
  decidePayroll,
  getMyPayslips,
  getPayrollMonth,
  getPayrollSettings,
  reopenPayroll,
  savePayroll,
  savePayrollSettings,
} from "@/lib/payroll.functions";
import {
  PAY_STATUS,
  PAY_TYPE,
  lineTotal,
  parseMoney,
  type PayLine,
  type PayMonth,
} from "@/lib/payroll";
import { dots, vnd } from "@/lib/revenue";
import { localDate } from "@/lib/performance";
import { PageHeader } from "@/components/AppShell";
import { PickStoreNotice, useStore } from "@/components/StoreContext";
import { useAuth } from "@/components/AuthProvider";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";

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

function useWrite<T>(action: (d: T) => Promise<unknown>, onDone?: () => void) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const m = useMutation({
    mutationFn: async (d: T) => {
      try {
        await action(d);
        return "";
      } catch (e) {
        return e instanceof Error ? e.message : "Không lưu được.";
      }
    },
    onSuccess: async (err) => {
      setError(err);
      if (err) return;
      await client.invalidateQueries({ queryKey: ["v1-payroll"] });
      onDone?.();
    },
  });
  return { ...m, error };
}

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
      <PageHeader
        title="Bảng lương"
        desc="Thực nhận = lương cứng + giờ làm × lương giờ + tăng ca + thưởng tháng + phụ cấp ăn ± cộng/trừ khác"
      />
      <div className="mb-4 flex flex-wrap items-end gap-3">
        <div>
          <Label htmlFor="pay-month">Tháng</Label>
          <Input
            id="pay-month"
            type="month"
            className="w-44"
            value={month}
            onChange={(e) => void navigate({ search: { month: e.target.value } })}
          />
        </div>
      </div>
      <PickStoreNotice what="xem bảng lương" />
      {data.error && <Err text={(data.error as Error).message} />}
      {d && (d.can_prepare || d.can_approve) && <Sheet key={`${store}-${month}`} d={d} />}
      {d && !d.can_prepare && !d.can_approve && d.lines.length > 0 && (
        <section className="mb-6 rounded-xl border bg-card p-4">
          <h2 className="mb-2 font-semibold">Phiếu lương tháng {month}</h2>
          {d.lines.map((l) => (
            <Payslip key={l.employee_id} l={l} />
          ))}
        </section>
      )}
      <MyPayslips />
      <Settings />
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
    <section className="mb-6 rounded-xl border bg-card p-4">
      <div className="mb-3 flex flex-wrap items-start justify-between gap-2">
        <div className="text-sm">
          <h2 className="text-base font-semibold">
            Bảng lương tháng {d.month} ·{" "}
            {sheet ? PAY_STATUS[sheet.status] : "Chưa lưu (số liệu xem trước)"}
          </h2>
          <p className="text-muted-foreground">
            Giờ làm lấy từ "Nhập giờ làm" (KPI & Thưởng). Thưởng tháng:{" "}
            {d.bonus_status
              ? `bảng thưởng ${BONUS_STATUS[d.bonus_status] ?? d.bonus_status}`
              : "chưa có bảng thưởng"}
            {d.bonus_status !== "approved" &&
              " → chưa cộng thưởng (chỉ cộng khi bảng thưởng đã duyệt)"}
            . Phụ cấp ăn {vnd(d.settings.meal_allowance)} / ca từ {d.settings.meal_min_hours} tiếng
            có Vào ca. Tăng ca tính{" "}
            {d.settings.ot_multiplier === 1 ? "như giờ thường" : `× ${d.settings.ot_multiplier}`}.
          </p>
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
      <div className="overflow-x-auto">
        <table className="w-full text-sm">
          <thead className="text-left text-muted-foreground">
            <tr>
              <th className="p-2">Nhân viên</th>
              <th className="p-2">Cách tính</th>
              <th className="p-2 text-right">Giờ làm</th>
              <th className="p-2 text-right">Lương chính</th>
              <th className="p-2 text-right">Tăng ca</th>
              <th className="p-2 text-right">Phụ cấp ăn</th>
              <th className="p-2 text-right">Thưởng</th>
              <th className="p-2">Cộng/trừ khác</th>
              <th className="p-2 text-right">Thực nhận</th>
            </tr>
          </thead>
          <tbody>
            {lines.map((l) => (
              <tr key={l.employee_id} className="border-t align-top">
                <td className="p-2 font-medium">{l.full_name}</td>
                <td className="p-2">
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
                </td>
                <td className="p-2 text-right">
                  {l.hours}
                  {l.ot_hours > 0 && (
                    <div className="text-xs text-muted-foreground">+{l.ot_hours} giờ tăng ca</div>
                  )}
                </td>
                <td className="p-2 text-right">{vnd(l.base_pay)}</td>
                <td className="p-2 text-right">{vnd(l.ot_pay)}</td>
                <td className="p-2 text-right">
                  {vnd(l.meal_pay)}
                  <div className="text-xs text-muted-foreground">{l.meal_count} ca</div>
                </td>
                <td className="p-2 text-right">{vnd(l.bonus)}</td>
                <td className="p-2">
                  {editable ? (
                    <div className="grid gap-1">
                      <Input
                        aria-label={`Cộng/trừ khác ${l.full_name}`}
                        className="w-32"
                        inputMode="numeric"
                        placeholder="-200.000"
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
                <td className="p-2 text-right font-semibold">{vnd(l.total)}</td>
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
            <Button disabled={save.isPending} onClick={() => run(true)}>
              Gửi duyệt
            </Button>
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
              <Button
                disabled={decide.isPending}
                onClick={() => decide.mutate({ data: { id: sheet.id, action: "approve", note } })}
              >
                Duyệt và chốt
              </Button>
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
      <dd>{vnd(l.base_pay)}</dd>
      <dt className="text-muted-foreground">Tăng ca</dt>
      <dd>{vnd(l.ot_pay)}</dd>
      <dt className="text-muted-foreground">Phụ cấp ăn</dt>
      <dd>
        {vnd(l.meal_pay)} ({l.meal_count} ca)
      </dd>
      <dt className="text-muted-foreground">Thưởng tháng</dt>
      <dd>{vnd(l.bonus)}</dd>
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

function MyPayslips() {
  const { access } = useAuth();
  const fetch = useServerFn(getMyPayslips);
  const q = useQuery({
    queryKey: ["v1-payroll", "mine", access?.userId],
    queryFn: () => fetch(),
    enabled: !!access,
    retry: false,
  });
  if (!q.data?.length) return null;
  return (
    <section className="mb-6 rounded-xl border bg-card p-4">
      <h2 className="mb-2 font-semibold">Phiếu lương của bạn</h2>
      {q.data.map((l) => (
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
  s: { meal_allowance: number; meal_min_hours: number; ot_multiplier: number };
}) {
  const [meal, setMeal] = useState(dots(String(s.meal_allowance)));
  const [hours, setHours] = useState(String(s.meal_min_hours));
  const [ot, setOt] = useState(String(s.ot_multiplier));
  const w = useWrite(useServerFn(savePayrollSettings));
  const num = (v: string) => Number(v.replace(",", "."));
  return (
    <section className="mb-6 rounded-xl border bg-card p-4">
      <h2 className="mb-2 font-semibold">Cài đặt tính lương (chỉ Owner sửa)</h2>
      <div className="grid gap-3 sm:grid-cols-3">
        <div>
          <Label htmlFor="pay-meal">Phụ cấp ăn mỗi ca (đ)</Label>
          <Input
            id="pay-meal"
            inputMode="numeric"
            value={meal}
            onChange={(e) => setMeal(dots(e.target.value))}
          />
        </div>
        <div>
          <Label htmlFor="pay-hours">Ca dài từ (giờ) thì có phụ cấp</Label>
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
        Cài đặt mới áp dụng khi bấm "Tính lại và lưu nháp". Bảng lương đã chốt không đổi.
      </p>
    </section>
  );
}
