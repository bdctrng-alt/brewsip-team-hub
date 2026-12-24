import { useState, type ReactNode } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { LoadError } from "./LoadError";
import { OperationError } from "./OperationalUI";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { getChecklistReport, saveCrew } from "@/lib/checklist.functions";
import {
  dm,
  GRADED,
  NO_REASON,
  period,
  REASONS,
  reasonText,
  SLOTS,
  type Counts,
  type Report,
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
  ["Không tính lỗi", (c) => c.objective],
  ["Tính lỗi", (c) => c.subjective],
  ["Chờ xác minh", (c) => c.waiting],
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
          <NoCrew r={r} />
          <section className="mb-5" aria-label="Theo nhân viên">
            <h2 className="mb-1 font-semibold">Theo nhân viên</h2>
            <p className="mb-2 text-xs text-muted-foreground">
              Việc giao riêng thì tính cho người đó. Việc giao cả ca thì tính cho từng người trong
              ca, nên cộng các dòng có thể lớn hơn Tổng số việc.
              {r.nobody > 0 &&
                ` Bảng này không gồm ${r.nobody} việc chưa rõ ai phụ trách (ca chưa có người, hoặc chưa ghi ai làm).`}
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
              Cột đầu là lý do được ghi. Tính lỗi hay không là kết luận riêng của quản lý.
            </p>
            <Table
              head={["Lý do", "Số việc", "Không tính lỗi", "Tính lỗi", "Chờ xác minh"]}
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

/** Work of shifts nobody is known for is a gap in the data, not somebody's result: it is fixed here, not shown as a person. */
function NoCrew({ r }: { r: Report }) {
  const [all, setAll] = useState(false);
  if (!r.no_crew.length) return null;
  const tasks = r.no_crew.reduce((n, x) => n + x.tasks, 0);
  const shown = all ? r.no_crew : r.no_crew.slice(0, 5);
  return (
    <section
      className="mb-5 rounded-xl border border-amber-400 bg-amber-50 p-3"
      aria-label="Ca chưa ghi người làm"
    >
      <h2 className="font-semibold">
        Ca chưa ghi người làm ({r.no_crew.length} ca, {tasks} việc)
      </h2>
      <p className="mb-3 text-sm">
        Các ca này không có chấm công, không có lịch làm và việc không giao riêng ai. Chọn người đã
        làm ca để việc được tính đúng người.
      </p>
      <div className="space-y-2">
        {shown.map((x) => (
          <CrewForm
            key={`${x.store}${x.date}${x.slot}`}
            x={x}
            staff={r.crew.filter((c) => c.store === x.store)}
            showStore={r.stores.length > 1}
          />
        ))}
      </div>
      {r.no_crew.length > 5 && (
        <Button variant="outline" className="mt-2 min-h-11 w-full" onClick={() => setAll(!all)}>
          {all ? "Thu gọn" : `Xem thêm ${r.no_crew.length - 5} ca`}
        </Button>
      )}
    </section>
  );
}

function CrewForm({
  x,
  staff,
  showStore,
}: {
  x: Report["no_crew"][number];
  staff: Report["crew"];
  showStore: boolean;
}) {
  const client = useQueryClient();
  const save = useServerFn(saveCrew);
  const [open, setOpen] = useState(false);
  const [who, setWho] = useState<string[]>([]);
  const m = useMutation({
    meta: { quiet: true },
    mutationFn: () => save({ data: { store: x.store, date: x.date, slot: x.slot, staff: who } }),
    onSuccess: () =>
      Promise.all(
        ["v1-checklist-report", "v1-run-kpi", "v1-bonus"].map((k) =>
          client.invalidateQueries({ queryKey: [k] }),
        ),
      ),
  });
  const title = `${SLOTS[x.slot]} ${dm(x.date)}`;
  return (
    <div className="rounded-lg border bg-card p-3 text-sm">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <p>
          <b>{title}</b>
          {showStore ? ` · ${x.store_name}` : ""} · {x.tasks} việc
        </p>
        {x.can_fill && !open && (
          <Button
            variant="outline"
            className="min-h-11"
            aria-label={`Chọn người làm ${title}`}
            onClick={() => setOpen(true)}
          >
            Chọn người làm
          </Button>
        )}
      </div>
      {open && (
        <div className="mt-2 space-y-2">
          <fieldset className="grid gap-1 sm:grid-cols-2">
            <legend className="mb-1">Ai đã làm ca này?</legend>
            {staff.map((s) => (
              <label key={s.id} className="flex min-h-11 items-center gap-3 rounded-md border px-3">
                <input
                  type="checkbox"
                  className="size-5 accent-primary"
                  checked={who.includes(s.id)}
                  onChange={(e) =>
                    setWho(e.target.checked ? [...who, s.id] : who.filter((i) => i !== s.id))
                  }
                />
                {s.name}
              </label>
            ))}
          </fieldset>
          <OperationError error={m.error?.message ?? ""} />
          <div className="flex gap-2">
            <Button
              className="min-h-11 flex-1"
              disabled={!who.length || m.isPending}
              onClick={() => m.mutate()}
            >
              {m.isPending ? "Đang lưu…" : "Lưu"}
            </Button>
            <Button variant="outline" className="min-h-11" onClick={() => setOpen(false)}>
              Đóng
            </Button>
          </div>
        </div>
      )}
    </div>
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
