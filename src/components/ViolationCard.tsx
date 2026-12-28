import { formatDay } from "@/lib/employee-labels";
import type { Violation } from "@/lib/performance";
import { cn } from "@/lib/utils";

type Status = Violation["status"];
export const statusLabels = { pending: "Chờ duyệt", approved: "Đã duyệt", rejected: "Từ chối" };
const badge: Record<Status, string> = {
  pending: "bg-amber-100 text-amber-900 dark:bg-amber-950 dark:text-amber-200",
  approved: "bg-red-100 text-red-800 dark:bg-red-950 dark:text-red-200",
  rejected: "bg-muted text-muted-foreground",
};
const box: Record<Status, string> = {
  pending:
    "border-amber-300 bg-amber-50 text-amber-900 dark:border-amber-800 dark:bg-amber-950/40 dark:text-amber-200",
  approved:
    "border-red-300 bg-red-50 text-red-700 dark:border-red-800 dark:bg-red-950/40 dark:text-red-200",
  rejected: "border-border bg-muted text-muted-foreground",
};

export function StatusBadge({ status }: { status: Status }) {
  return (
    <span
      className={cn(
        "inline-block whitespace-nowrap rounded-full px-2.5 py-0.5 text-xs font-medium",
        badge[status],
      )}
    >
      {statusLabels[status]}
    </span>
  );
}

/** What the points mean right now: only an approved report really takes points. */
export function pointsNote(status: Status) {
  if (status === "approved") return "Đã trừ";
  return status === "pending" ? "Chưa trừ" : "Không trừ";
}

/** The big number of points. A rejected or cancelled report shows it crossed out. */
export function PointsBox({
  points,
  status,
  large = false,
}: {
  points: number | null | undefined;
  status: Status;
  large?: boolean;
}) {
  return (
    <div
      className={cn(
        "flex shrink-0 flex-col items-center justify-center rounded-lg border text-center",
        large ? "min-w-24 px-3 py-2" : "min-w-20 px-2 py-1.5",
        box[status],
      )}
    >
      <span className="text-xs">{pointsNote(status)}</span>
      <span
        className={cn(
          "font-bold leading-tight tabular-nums",
          large ? "text-4xl" : "text-2xl",
          status === "rejected" && "line-through",
        )}
      >
        {points ?? "?"}
      </span>
      <span className="text-xs">điểm</span>
    </div>
  );
}

/** One report in the list: who, how many points, which rule. The whole card opens it. */
export function ViolationCard({
  record: r,
  name,
  store,
  selected,
  onOpen,
}: {
  record: Violation;
  name: string;
  store?: string | undefined;
  selected: boolean;
  onOpen: () => void;
}) {
  return (
    <article>
      <button
        type="button"
        onClick={onOpen}
        aria-current={selected || undefined}
        className={cn(
          "flex w-full items-start gap-3 rounded-xl border bg-card p-4 text-left transition-colors hover:bg-accent/50 focus-visible:outline-2 focus-visible:outline-ring",
          selected && "border-primary ring-1 ring-primary",
        )}
      >
        <span className="min-w-0 flex-1 space-y-1">
          <span className="block break-words text-lg font-semibold leading-snug">{name}</span>
          <span className="block break-words text-sm font-medium">
            {r.rule_snapshot?.violation_name ?? "Vi phạm"}
          </span>
          <span className="block text-sm text-muted-foreground">
            {formatDay(r.incident_date)}
            {store ? ` · ${store}` : ""}
          </span>
          <span className="line-clamp-2 break-words text-sm text-muted-foreground">
            {r.description}
          </span>
          <span className="flex flex-wrap items-center gap-2 pt-1">
            <StatusBadge status={r.status} />
            {r.employee_explanation && (
              <span className="text-xs text-muted-foreground">Đã có giải trình</span>
            )}
            <span className="text-sm text-primary underline underline-offset-2">Xem biên bản</span>
          </span>
        </span>
        <PointsBox points={r.rule_snapshot?.point_deduction} status={r.status} />
      </button>
    </article>
  );
}
