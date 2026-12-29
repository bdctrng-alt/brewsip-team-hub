import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { hm } from "@/lib/checklist";
import type { PayLine } from "@/lib/payroll";
import { getMealDays } from "@/lib/payroll.functions";
import { vnd } from "@/lib/revenue";
import { dayLabel } from "@/lib/schedule";
import { useAuth } from "./AuthProvider";
import { LoadError } from "./LoadError";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";

type Line = Pick<PayLine, "employee_id" | "full_name" | "meal_count" | "meal_pay">;

/** "3 bữa": tap it to see on which days (Owner 2026-12-29). */
export function MealDays({
  l,
  store,
  month,
}: {
  l: Line;
  store: string | undefined;
  month: string | undefined;
}) {
  const [open, setOpen] = useState(false);
  if (!l.meal_count || !store || !month)
    return <div className="text-xs text-muted-foreground">{l.meal_count} bữa</div>;
  return (
    <div>
      <Button
        variant="link"
        className="h-auto min-h-9 px-0 py-1 text-sm"
        aria-label={`Xem ${l.meal_count} bữa ăn của ${l.full_name}`}
        onClick={() => setOpen(true)}
      >
        {l.meal_count} bữa, xem ngày
      </Button>
      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent className="max-h-[85dvh] overflow-y-auto">
          <DialogTitle>Phụ cấp ăn của {l.full_name}</DialogTitle>
          <DialogDescription>
            Tháng {month.split("-").reverse().join("/")}: {l.meal_count} bữa, {vnd(l.meal_pay)}
          </DialogDescription>
          {open && <Days l={l} store={store} month={month} />}
        </DialogContent>
      </Dialog>
    </div>
  );
}

function Days({ l, store, month }: { l: Line; store: string; month: string }) {
  const { access } = useAuth();
  const fetch = useServerFn(getMealDays);
  const q = useQuery({
    queryKey: ["v1-payroll", "meals", access?.userId, store, month, l.employee_id],
    queryFn: () => fetch({ data: { store, month, employee: l.employee_id } }),
    retry: false,
  });
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  if (!q.data) return <p role="status">Đang tải…</p>;
  const now = q.data.reduce((n, d) => n + d.meals, 0);
  return (
    <>
      {/* A saved sheet keeps its number when the hours are corrected afterwards. */}
      {now !== l.meal_count && (
        <p role="note" className="rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm">
          Giờ công đã sửa sau khi lưu bảng lương: bảng đang ghi {l.meal_count} bữa, theo giờ công
          bây giờ là {now} bữa.
        </p>
      )}
      <ul className="divide-y text-sm">
        {q.data.map((d) => (
          <li key={d.from} className="flex items-center justify-between gap-3 py-2">
            <span>
              <span className="block text-base">{dayLabel(d.date)}</span>
              <span className="text-muted-foreground">
                Làm liền {hm(d.from)} đến {hm(d.to)}
              </span>
            </span>
            <b className="shrink-0">{d.meals} bữa</b>
          </li>
        ))}
      </ul>
    </>
  );
}
