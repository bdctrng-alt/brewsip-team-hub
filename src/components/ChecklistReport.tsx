import { useState, type ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { LoadError } from "./LoadError";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { getChecklistReport } from "@/lib/checklist.functions";
import {
  dm,
  period,
  REASONS,
  reasonText,
  SLOTS,
  type Counts,
  type ReportInput,
  type Slot,
} from "@/lib/checklist";
import { localDate } from "@/lib/performance";

const SELECT = "h-11 w-full rounded-md border bg-background px-3";
const PERIODS = { day: "Ngày", week: "Tuần", month: "Tháng" } as const;
const COLS: [string, (c: Counts) => ReactNode][] = [
  ["Tổng", (c) => c.assigned],
  ["Đúng ca", (c) => c.on_time],
  ["Ca khác làm trước", (c) => c.early],
  ["Chuyển ca", (c) => c.moved],
  ["Còn tồn", (c) => c.undone],
  ["Khách quan", (c) => c.objective],
  ["Chủ quan", (c) => c.subjective],
  ["Chờ xác nhận", (c) => c.waiting],
];
const share = (n: number, total: number) => (total ? `${Math.round((n / total) * 100)}%` : "—");

/** store "all" adds up every store the person manages. */
export function ChecklistReport({ store }: { store: string }) {
  const { access } = useAuth();
  const [kind, setKind] = useState<keyof typeof PERIODS>("month");
  const [date, setDate] = useState(localDate());
  const [f, setF] = useState<Pick<ReportInput, "employee" | "slot" | "category" | "reason">>({});
  const range = period(kind, date);
  const data: ReportInput = { ...range, ...f, ...(store !== "all" ? { store } : {}) };
  const fetch = useServerFn(getChecklistReport);
  const q = useQuery({
    queryKey: ["v1-checklist-report", access?.userId, data],
    queryFn: () => fetch({ data }),
    enabled: !!access && !!store,
    retry: false,
    placeholderData: (old) => old,
  });
  const set = (k: keyof typeof f, v: string) => setF((x) => ({ ...x, [k]: v || undefined }));
  const r = q.data;
  return (
    <>
      <div className="mb-3 flex flex-wrap items-end gap-2">
        {Object.entries(PERIODS).map(([k, v]) => (
          <Button
            key={k}
            className="min-h-11"
            variant={kind === k ? "default" : "outline"}
            onClick={() => setKind(k as keyof typeof PERIODS)}
          >
            {v}
          </Button>
        ))}
        <Input
          type={kind === "month" ? "month" : "date"}
          aria-label="Chọn thời gian"
          className="h-11 w-44"
          value={kind === "month" ? date.slice(0, 7) : date}
          onChange={(e) =>
            e.target.value && setDate(kind === "month" ? `${e.target.value}-01` : e.target.value)
          }
        />
        <p className="py-3 text-sm text-muted-foreground">
          {range.from === range.to ? dm(range.from) : `${dm(range.from)} đến ${dm(range.to)}`}
        </p>
      </div>
      <div className="mb-4 grid grid-cols-2 gap-2 lg:grid-cols-4">
        <select
          aria-label="Lọc nhân viên"
          className={SELECT}
          value={f.employee ?? ""}
          onChange={(e) => set("employee", e.target.value)}
        >
          <option value="">Tất cả nhân viên</option>
          {r?.filters.people.map((p) => (
            <option key={p.id} value={p.id}>
              {p.name}
            </option>
          ))}
        </select>
        <select
          aria-label="Lọc ca"
          className={SELECT}
          value={f.slot ?? ""}
          onChange={(e) => set("slot", e.target.value)}
        >
          <option value="">Tất cả các ca</option>
          {Object.entries(SLOTS).map(([k, v]) => (
            <option key={k} value={k}>
              {v}
            </option>
          ))}
        </select>
        <select
          aria-label="Lọc nhóm việc"
          className={SELECT}
          value={f.category ?? ""}
          onChange={(e) => set("category", e.target.value)}
        >
          <option value="">Tất cả nhóm việc</option>
          {r?.filters.categories.map((c) => (
            <option key={c} value={c}>
              {c}
            </option>
          ))}
        </select>
        <select
          aria-label="Lọc lý do"
          className={SELECT}
          value={f.reason ?? ""}
          onChange={(e) => set("reason", e.target.value)}
        >
          <option value="">Tất cả lý do</option>
          {Object.entries(REASONS).map(([k, v]) => (
            <option key={k} value={k}>
              {v}
            </option>
          ))}
          <option value="none">Chưa ghi lý do</option>
        </select>
      </div>
      {q.error ? (
        <LoadError text={q.error.message} onRetry={() => void q.refetch()} />
      ) : !r ? (
        <p role="status">Đang tải báo cáo…</p>
      ) : (
        <div className={q.isPlaceholderData ? "opacity-60" : ""}>
          <section className="mb-5 grid grid-cols-2 gap-2 sm:grid-cols-4" aria-label="Tổng hợp">
            {(
              [
                ["Tổng số việc", r.total.assigned, ""],
                ["Đúng ca", r.total.on_time, share(r.total.on_time, r.total.assigned)],
                ["Ca khác làm trước", r.total.early, share(r.total.early, r.total.assigned)],
                ["Phải chuyển ca", r.total.moved, share(r.total.moved, r.total.assigned)],
                ["Khách quan", r.total.objective, "không trừ điểm"],
                ["Chủ quan", r.total.subjective, "đã xác nhận"],
                ["Chờ xác nhận", r.total.waiting, ""],
                ["Điểm chủ động", r.total.points, "Quản lý đã cộng"],
              ] as const
            ).map(([label, value, note]) => (
              <div key={label} className="rounded-xl border bg-card p-3">
                <p className="text-xs text-muted-foreground">{label}</p>
                <p className="text-2xl font-bold tabular-nums">{value}</p>
                {note && <p className="text-xs text-muted-foreground">{note}</p>}
              </div>
            ))}
          </section>
          {store === "all" && (
            <CountTable
              title="Theo cửa hàng"
              rows={r.stores.map((s) => ({ ...s, label: s.name }))}
            />
          )}
          <CountTable
            title="Theo ca"
            rows={r.slots.map((s) => ({ ...s, label: SLOTS[s.key as Slot] }))}
          />
          <section className="mb-5" aria-label="Theo nhân viên">
            <h2 className="mb-1 font-semibold">Theo nhân viên</h2>
            <p className="mb-2 text-xs text-muted-foreground">
              “Việc của ca mình” tính cho người được giao, hoặc cả ca nếu không giao riêng ai.
            </p>
            <Table
              head={[
                "Nhân viên",
                "Việc của ca mình",
                "Đúng ca",
                "Chưa xong",
                "Khách quan",
                "Chủ quan",
                "Tự tay làm xong",
                "Làm trước cho ca khác",
                "Xử lý việc tồn",
                "Điểm chủ động",
              ]}
              rows={r.people.map((p) => [
                p.name,
                p.assigned,
                p.assigned ? `${p.on_time} (${share(p.on_time, p.assigned)})` : 0,
                p.missed,
                p.objective,
                p.subjective,
                p.done,
                p.early,
                p.rescued,
                p.points,
              ])}
            />
          </section>
          <CountTable
            title="Theo nhóm việc"
            rows={r.categories.map((c) => ({ ...c, label: c.key || "Chưa xếp nhóm" }))}
          />
          <section className="mb-5" aria-label="Lý do chưa xong">
            <h2 className="mb-2 font-semibold">Lý do chưa xong</h2>
            <Table
              head={["Lý do", "Số lần"]}
              rows={r.reasons.map((x) => [reasonText(x.key), x.count])}
            />
          </section>
          <section className="mb-5" aria-label="Việc hay bị tồn">
            <h2 className="mb-2 font-semibold">Việc hay bị tồn</h2>
            <Table
              head={["Việc", "Số lần tồn", "Chuyển nhiều ca", "Tổng số lần giao"]}
              rows={r.tasks.map((t) => [t.name, t.missed, t.repeated, t.assigned])}
            />
          </section>
        </div>
      )}
    </>
  );
}

function CountTable({ title, rows }: { title: string; rows: (Counts & { label: string })[] }) {
  return (
    <section className="mb-5" aria-label={title}>
      <h2 className="mb-2 font-semibold">{title}</h2>
      <Table
        head={["", ...COLS.map(([h]) => h)]}
        rows={rows.map((r) => [r.label, ...COLS.map(([, v]) => v(r))])}
      />
    </section>
  );
}

function Table({ head, rows }: { head: string[]; rows: ReactNode[][] }) {
  if (!rows.length)
    return <p className="rounded-xl border p-4 text-sm text-muted-foreground">Chưa có dữ liệu.</p>;
  return (
    <div className="overflow-x-auto rounded-xl border">
      <table className="w-full text-sm">
        <thead className="bg-muted/60 text-left text-xs">
          <tr>
            {head.map((h, i) => (
              <th
                key={i}
                scope="col"
                className={`p-2 font-medium ${i ? "text-right" : "sticky left-0 bg-muted"}`}
              >
                {h}
              </th>
            ))}
          </tr>
        </thead>
        <tbody className="divide-y">
          {rows.map((r, i) => (
            <tr key={i}>
              {r.map((c, j) => (
                <td
                  key={j}
                  className={`p-2 ${j ? "text-right tabular-nums" : "sticky left-0 min-w-32 bg-card font-medium"}`}
                >
                  {c}
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
