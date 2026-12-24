import { Link } from "@tanstack/react-router";
import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import { reasonMissing, type LeavingReasons, type Leaving } from "@/lib/attendance";
import { REASONS, SLOTS, dm, type Reason } from "@/lib/checklist";

/** At Ra ca: the unfinished checklist work this person answers for, each with a reason (SQL 61). */
export function LeavingTasks({
  leaving,
  value,
  onChange,
}: {
  leaving: Leaving;
  value: LeavingReasons;
  onChange: (v: LeavingReasons) => void;
}) {
  const { tasks } = leaving;
  if (!tasks.length) return null;
  const left = tasks.filter((t) => reasonMissing(value[t.id]));
  // The first complete answer can be used for whatever has none yet.
  const first = tasks.map((t) => value[t.id]).find((v) => !reasonMissing(v));
  const pushed = leaving.slot && tasks.some((t) => !t.moved && t.transferable);
  return (
    <div className="mb-3 space-y-3 rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm text-amber-950">
      <div>
        <h3 className="font-semibold">Còn {tasks.length} việc chưa xong</h3>
        <p>
          Chọn lý do cho từng việc rồi mới Ra ca được. Gửi rồi thì không sửa được.
          {pushed && " Bạn là người cuối cùng của ca, nên việc còn lại sẽ chuyển sang ca sau."}
        </p>
      </div>
      <ul className="space-y-3">
        {tasks.map((t) => {
          const v = value[t.id];
          const set = (x: { reason?: Reason; note?: string }) =>
            onChange({ ...value, [t.id]: { note: "", ...v, ...x } });
          return (
            <li key={t.id} className="space-y-2 rounded-md border border-amber-200 bg-card p-3">
              <label htmlFor={`why-${t.id}`} className="block text-foreground">
                <b>{t.label}</b>
                <span className="block text-muted-foreground">
                  {SLOTS[t.slot]} {dm(t.date)}
                  {t.personal && " · giao riêng cho bạn"}
                  {t.done
                    ? " · đã làm xong sau giờ ca"
                    : t.moved && t.transferable
                      ? " · đã chuyển sang ca sau"
                      : ""}
                </span>
              </label>
              <select
                id={`why-${t.id}`}
                className="min-h-11 w-full rounded-md border bg-card px-3 text-base text-foreground"
                value={v?.reason ?? ""}
                onChange={(e) => set({ reason: (e.target.value || undefined) as Reason })}
              >
                <option value="">Vì sao chưa xong?</option>
                {Object.entries(REASONS).map(([k, label]) => (
                  <option key={k} value={k}>
                    {label}
                  </option>
                ))}
              </select>
              {v?.reason && (
                <Textarea
                  aria-label={`Ghi thêm cho việc ${t.label}`}
                  className="text-foreground"
                  rows={2}
                  maxLength={1000}
                  placeholder={
                    v.reason === "other" ? "Ghi rõ lý do (bắt buộc)" : "Ghi thêm (không bắt buộc)"
                  }
                  value={v.note}
                  onChange={(e) => set({ note: e.target.value })}
                />
              )}
              {v && v === first && left.length > 0 && (
                <Button
                  type="button"
                  variant="outline"
                  className="min-h-11 w-full whitespace-normal text-foreground"
                  onClick={() =>
                    onChange({ ...value, ...Object.fromEntries(left.map((x) => [x.id, { ...v }])) })
                  }
                >
                  Dùng lý do này cho {left.length} việc còn lại
                </Button>
              )}
            </li>
          );
        })}
      </ul>
      <p>
        Làm xong rồi mà quên đánh dấu?{" "}
        <Link to="/checklist-ca" className="font-medium underline">
          Mở checklist
        </Link>{" "}
        để đánh dấu, rồi quay lại đây.
      </p>
    </div>
  );
}
