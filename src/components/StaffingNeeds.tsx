import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { Plus, Trash2 } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { useSchedulePlan } from "@/components/useSchedulePlan";
import { useUnsavedWarning } from "@/components/useUnsavedWarning";
import { saveStaffingNeeds } from "@/lib/schedule.functions";
import { WEEKDAYS, weekdayText } from "@/lib/operations";
import { needsInput, type StaffingNeed } from "@/lib/staffing";

// Số người cần theo giờ (Owner 2026-12-25): the numbers behind "Gợi ý lịch", per store, changed by
// Quản lý trở lên. Changing them never touches a schedule that is already there.

type Row = { key: number; start: string; end: string; want: string; min: string };
/** Days with the same numbers. A day is in one group at most. */
type Group = { key: number; days: number[]; rows: Row[] };
let nextKey = 1;
const emptyRow = (start = "07:00"): Row => ({
  key: nextKey++,
  start,
  end: "",
  want: "2",
  min: "1",
});
function toGroups(needs: StaffingNeed[]): Group[] {
  const groups = new Map<string, Group>();
  for (const n of needs) {
    const id = n.days.join();
    const group = groups.get(id) ?? { key: nextKey++, days: n.days, rows: [] };
    group.rows.push({
      key: nextKey++,
      start: n.start,
      end: n.end,
      want: String(n.want),
      min: String(n.min),
    });
    groups.set(id, group);
  }
  if (groups.size === 0)
    return [{ key: nextKey++, days: WEEKDAYS.map(([day]) => day), rows: [emptyRow()] }];
  return [...groups.values()];
}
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
  const [groups, setGroups] = useState(() => toGroups(needs));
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
  const change = (next: Group[]) => {
    setDirty(true);
    setError("");
    setGroups(next);
  };
  const set = (key: number, part: Partial<Group>) =>
    change(groups.map((g) => (g.key === key ? { ...g, ...part } : g)));
  /** Turns a day on or off in a group; turned on, it leaves the group it was in. */
  const toggle = (key: number, day: number) =>
    change(
      groups.map((g) => {
        const rest = g.days.filter((x) => x !== day);
        return {
          ...g,
          days: g.key === key && rest.length === g.days.length ? [...rest, day].sort() : rest,
        };
      }),
    );
  const free = WEEKDAYS.map(([day]) => day).filter(
    (day) => !groups.some((g) => g.days.includes(day)),
  );
  const submit = () => {
    if (groups.some((g) => g.days.length === 0)) {
      setError("Có nhóm chưa chọn ngày. Bấm chọn ngày hoặc xóa nhóm đó.");
      return;
    }
    // Removing every range is how a store stops using it, so only a group beside others needs one.
    if (groups.length > 1 && groups.some((g) => g.rows.length === 0)) {
      setError("Có nhóm chưa có khung giờ nào. Thêm khung giờ hoặc xóa nhóm đó.");
      return;
    }
    const input = needsInput.safeParse({
      store,
      items: groups.flatMap((g) =>
        g.rows.map((r) => ({
          days: g.days,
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
          App dựa vào đây để gợi ý lịch. Bấm chọn các ngày dùng chung số người; ngày nào khác thì
          thêm nhóm. Dưới mức “ít nhất” thì app báo đỏ. Sửa ở đây không làm đổi lịch đã xếp.
        </p>
      </div>
      {groups.map((g) => (
        <div key={g.key} className="space-y-3 rounded-lg border p-3">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div role="group" aria-label="Áp dụng cho ngày" className="flex flex-wrap gap-1">
              {WEEKDAYS.map(([day, label]) => (
                <Button
                  key={day}
                  type="button"
                  size="sm"
                  className="w-9 px-0"
                  variant={g.days.includes(day) ? "default" : "outline"}
                  aria-pressed={g.days.includes(day)}
                  onClick={() => toggle(g.key, day)}
                >
                  {label}
                </Button>
              ))}
            </div>
            {groups.length > 1 && (
              <Button
                type="button"
                size="sm"
                variant="ghost"
                onClick={() => change(groups.filter((x) => x.key !== g.key))}
              >
                Xóa nhóm
              </Button>
            )}
          </div>
          <NeedRows rows={g.rows} onChange={(rows) => set(g.key, { rows })} />
        </div>
      ))}
      {free.length > 0 && (
        <p className="text-sm text-amber-700">
          {weekdayText(free) || "Các ngày"} chưa có số người, app sẽ không gợi ý ca cho ngày đó.
        </p>
      )}
      {groups.length < WEEKDAYS.length && (
        <div>
          <Button
            type="button"
            size="sm"
            variant="outline"
            onClick={() =>
              // Start from the numbers above: usually only one or two differ.
              change([
                ...groups,
                {
                  key: nextKey++,
                  days: free,
                  rows: groups[groups.length - 1]!.rows.map((r) => ({ ...r, key: nextKey++ })),
                },
              ])
            }
          >
            <Plus className="size-4" /> Thêm nhóm ngày khác
          </Button>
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
        onClick={() => onChange([...rows, emptyRow(rows[rows.length - 1]?.end)])}
      >
        <Plus className="size-4" /> Thêm khung giờ
      </Button>
    </>
  );
}
