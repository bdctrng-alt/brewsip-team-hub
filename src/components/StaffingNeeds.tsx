import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { Plus, Trash2 } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { useSchedulePlan } from "@/components/useSchedulePlan";
import { useUnsavedWarning } from "@/components/useUnsavedWarning";
import { saveStaffingNeeds } from "@/lib/schedule.functions";
import { needsInput, type DayKind, type StaffingNeed } from "@/lib/staffing";

// Số người cần theo giờ (Owner 2026-12-25): the numbers behind "Gợi ý lịch", per store, changed by
// Quản lý trở lên. Changing them never touches a schedule that is already there.

type Row = { key: number; start: string; end: string; want: string; min: string };
type Rows = Record<DayKind, Row[]>;
let nextKey = 1;
const toRows = (needs: StaffingNeed[], kind: DayKind): Row[] =>
  needs
    .filter((n) => n.day_kind === kind)
    .map((n) => ({
      key: nextKey++,
      start: n.start,
      end: n.end,
      want: String(n.want),
      min: String(n.min),
    }));
const copy = (rows: Row[]) => rows.map((r) => ({ ...r, key: nextKey++ }));
const num = (s: string) => (s.trim() === "" ? NaN : Number(s));

export function StaffingNeeds({ store, week }: { store: string; week: string }) {
  const plan = useSchedulePlan(store, week);
  if (plan.error)
    return (
      <p role="alert" className="text-sm text-red-700">
        {plan.error.message}
      </p>
    );
  if (!plan.data) return <p className="text-sm text-muted-foreground">Đang tải…</p>;
  return <NeedsForm store={store} needs={plan.data.needs} />;
}

function NeedsForm({ store, needs }: { store: string; needs: StaffingNeed[] }) {
  const [rows, setRows] = useState<Rows>(() => ({
    weekday: toRows(needs, "weekday"),
    weekend: toRows(needs, "weekend"),
  }));
  const [own, setOwn] = useState(rows.weekend.length > 0);
  const [dirty, setDirty] = useState(false);
  const [error, setError] = useState("");
  useUnsavedWarning(dirty);
  const client = useQueryClient();
  const action = useServerFn(saveStaffingNeeds);
  const save = useMutation({
    mutationFn: (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    onSuccess: async () => {
      setDirty(false);
      await client.invalidateQueries({ queryKey: ["v1-schedule-plan"] });
    },
    onError: (e) => setError(e instanceof Error ? e.message : "Không lưu được số người cần."),
  });
  const change = (kind: DayKind, next: Row[]) => {
    setDirty(true);
    setError("");
    setRows((r) => ({ ...r, [kind]: next }));
  };
  const submit = () => {
    const kinds: DayKind[] = own ? ["weekday", "weekend"] : ["weekday"];
    if (own && rows.weekend.length === 0) {
      setError("Chưa có khung giờ nào cho Thứ Bảy, Chủ Nhật. Thêm khung giờ hoặc bỏ dấu tích.");
      return;
    }
    const input = needsInput.safeParse({
      store,
      items: kinds.flatMap((day_kind) =>
        rows[day_kind].map((r) => ({
          day_kind,
          start: r.start,
          end: r.end,
          want: num(r.want),
          min: num(r.min),
        })),
      ),
    });
    if (!input.success) {
      setError(input.error.issues[0]!.message);
      return;
    }
    setError("");
    save.mutate(input.data);
  };
  const table = (kind: DayKind) => (
    <NeedRows rows={rows[kind]} onChange={(next) => change(kind, next)} />
  );
  return (
    <form
      className="space-y-3 rounded-xl border bg-card p-4"
      onSubmit={(e) => {
        e.preventDefault();
        submit();
      }}
    >
      <div>
        <h3 className="font-semibold">Số người cần</h3>
        <p className="text-sm text-muted-foreground">
          App dựa vào đây để gợi ý lịch. Dưới mức “ít nhất” thì app báo đỏ. Sửa ở đây không làm đổi
          lịch đã xếp.
        </p>
      </div>
      <div className="space-y-2">
        {own && <h4 className="text-sm font-medium">Thứ Hai đến Thứ Sáu</h4>}
        {table("weekday")}
      </div>
      <label className="flex items-center gap-2 text-sm">
        <input
          type="checkbox"
          className="size-4"
          checked={own}
          onChange={(e) => {
            setOwn(e.target.checked);
            setDirty(true);
            setError("");
            // Start from the weekday numbers: usually only one or two differ.
            if (e.target.checked && rows.weekend.length === 0)
              setRows((r) => ({ ...r, weekend: copy(r.weekday) }));
          }}
        />
        Thứ Bảy, Chủ Nhật cần số người khác
      </label>
      {own && (
        <div className="space-y-2">
          <h4 className="text-sm font-medium">Thứ Bảy, Chủ Nhật</h4>
          {table("weekend")}
        </div>
      )}
      <div className="flex flex-wrap items-center gap-3">
        <Button size="sm" disabled={save.isPending || !dirty}>
          Lưu số người cần
        </Button>
        {error ? (
          <span role="alert" className="text-sm text-red-700">
            {error}
          </span>
        ) : dirty ? (
          <span className="text-sm text-amber-700">Chưa lưu</span>
        ) : (
          save.isSuccess && <span className="text-sm text-green-700">Đã lưu.</span>
        )}
      </div>
    </form>
  );
}

function NeedRows({ rows, onChange }: { rows: Row[]; onChange: (next: Row[]) => void }) {
  const set = (key: number, part: Partial<Row>) =>
    onChange(rows.map((r) => (r.key === key ? { ...r, ...part } : r)));
  const people = (r: Row, part: "want" | "min", label: string) => (
    <label className="flex items-center gap-2 text-sm">
      {label}
      <Input
        className="w-12 text-center"
        inputMode="numeric"
        required
        value={r[part]}
        onChange={(e) => set(r.key, { [part]: e.target.value })}
      />
    </label>
  );
  const time = (r: Row, part: "start" | "end", label: string) => (
    <Input
      className="w-32"
      type="time"
      aria-label={label}
      required
      value={r[part]}
      onChange={(e) => set(r.key, { [part]: e.target.value })}
    />
  );
  return (
    <>
      {rows.map((r) => (
        <div
          key={r.key}
          className="flex flex-wrap items-center gap-x-4 gap-y-2 border-b pb-2 sm:border-0 sm:pb-0"
        >
          <div className="flex items-center gap-2 text-sm">
            {time(r, "start", "Từ giờ")}
            đến
            {time(r, "end", "Đến giờ")}
          </div>
          <div className="flex items-center gap-3">
            {people(r, "want", "Muốn có")}
            {people(r, "min", "Ít nhất")}
            <Button
              type="button"
              variant="ghost"
              size="icon"
              aria-label="Xóa khung giờ"
              onClick={() => onChange(rows.filter((x) => x.key !== r.key))}
            >
              <Trash2 className="size-4" />
            </Button>
          </div>
        </div>
      ))}
      <Button
        type="button"
        size="sm"
        variant="outline"
        onClick={() =>
          onChange([
            ...rows,
            {
              key: nextKey++,
              start: rows[rows.length - 1]?.end ?? "07:00",
              end: "",
              want: "2",
              min: "1",
            },
          ])
        }
      >
        <Plus className="size-4" /> Thêm khung giờ
      </Button>
    </>
  );
}
