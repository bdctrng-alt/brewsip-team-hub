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
  GRADED,
  NO_REASON,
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
/** The first group adds up to "Tổng"; the second counts some of the same tasks again. */
const KINDS: [string, (c: Counts) => number][] = [
  ["Đúng ca", (c) => c.on_time],
  ["Làm trước cho ca khác", (c) => c.early],
  ["Đã làm nhưng quên tick", (c) => c.forgot],
  ["Khách quan", (c) => c.objective],
  ["Chủ quan", (c) => c.subjective],
  ["Chờ xác nhận", (c) => c.waiting],
  ["Chưa hết ca", (c) => c.open],
];
const WITHIN: [string, (c: Counts) => number][] = [
  ["Chuyển ca", (c) => c.moved],
  ["Còn tồn", (c) => c.undone],
];
const COLS: [string, (c: Counts) => number][] = [["Tổng", (c) => c.assigned], ...KINDS, ...WITHIN];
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
          <option value="none">{NO_REASON}</option>
          <option value="graded">{GRADED}</option>
        </select>
      </div>
      {q.error ? (
        <LoadError text={q.error.message} onRetry={() => void q.refetch()} />
      ) : !r ? (
        <p role="status">Đang tải báo cáo…</p>
      ) : (
        <div className={q.isPlaceholderData ? "opacity-60" : ""}>
          <section className="mb-5" aria-label="Tổng hợp">
            <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
              <Stat label="Tổng số việc" value={r.total.assigned} note="mỗi việc tính một lần" />
              {KINDS.map(([h, v]) => (
                <Stat
                  key={h}
                  label={h}
                  value={v(r.total)}
                  note={share(v(r.total), r.total.assigned)}
                />
              ))}
            </div>
            <p className="my-2 text-xs text-muted-foreground">
              Bảy ô sau cộng lại bằng Tổng số việc. Trong đó:
            </p>
            <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
              <Stat
                label="Chuyển ca"
                value={r.total.moved}
                note="chuyển nhiều lần vẫn tính một việc"
              />
              <Stat label="Còn tồn" value={r.total.undone} note="đến giờ vẫn chưa xong" />
              <Stat label="Điểm chủ động" value={r.total.points} note="Quản lý đã cộng" />
            </div>
          </section>
          <CountTable title="Theo cửa hàng" rows={r.stores.map((s) => ({ ...s, label: s.name }))} />
          <CountTable
            title="Theo ca"
            rows={r.slots.map((s) => ({ ...s, label: SLOTS[s.key as Slot] }))}
          />
          <section className="mb-5" aria-label="Theo nhân viên">
            <h2 className="mb-1 font-semibold">Theo nhân viên</h2>
            <p className="mb-2 text-xs text-muted-foreground">
              Việc giao riêng thì tính cho người đó. Việc giao cả ca thì tính cho từng người trong
              ca, nên cộng các dòng có thể lớn hơn Tổng số việc.
            </p>
            <Table
              head={[
                "Nhân viên",
                "Việc của ca mình",
                ...[...KINDS, ...WITHIN].map(([h]) =>
                  h === "Làm trước cho ca khác" ? "Ca khác làm trước giúp" : h,
                ),
                "Tự tay làm xong",
                "Làm trước cho ca khác",
                "Xử lý việc tồn",
                "Điểm chủ động",
              ]}
              rows={[
                ...r.people.map((p) => [
                  p.name,
                  ...COLS.map(([, v]) => v(p)),
                  p.done,
                  p.ahead,
                  p.rescued,
                  p.points,
                ]),
                ...(r.nobody
                  ? [["Chưa rõ ai làm ca đó", ...COLS.map(([, v]) => v(r.nobody!)), "", "", "", ""]]
                  : []),
              ]}
            />
          </section>
          <CountTable
            title="Theo nhóm việc"
            rows={r.categories.map((c) => ({ ...c, label: c.key || "Chưa xếp nhóm" }))}
          />
          <section className="mb-5" aria-label="Lý do chưa xong">
            <h2 className="mb-1 font-semibold">Lý do chưa xong</h2>
            <p className="mb-2 text-xs text-muted-foreground">
              Cột đầu là lý do được ghi. Khách quan hay chủ quan là kết luận riêng của quản lý.
            </p>
            <Table
              head={["Lý do", "Số việc", "Khách quan", "Chủ quan", "Chờ xác nhận"]}
              rows={r.reasons.map((x) => [
                reasonText(x.key),
                x.missed,
                x.objective,
                x.subjective,
                x.waiting,
              ])}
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

function Stat({ label, value, note }: { label: string; value: number; note: string }) {
  return (
    <div className="rounded-xl border bg-card p-3">
      <p className="text-xs text-muted-foreground">{label}</p>
      <p className="text-2xl font-bold tabular-nums">{value}</p>
      <p className="text-xs text-muted-foreground">{note}</p>
    </div>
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
