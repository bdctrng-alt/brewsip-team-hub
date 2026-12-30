import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { Link } from "@tanstack/react-router";
import { TriangleAlert } from "lucide-react";
import { getViolationNotice } from "@/lib/performance.functions";
import { vnDateTime } from "@/lib/performance";
import { useAuth } from "@/components/AuthProvider";

function dmy(d: string) {
  const [y, m, day] = d.split("-");
  return `${day}/${m}/${y}`;
}
function until(t: string | null) {
  return t ? vnDateTime(t) : "";
}

/**
 * Owner 2026-12-20 (SQL 42): staff see new violations they can still explain (pending, or up to
 * 3 days after approval); managers see approved violations that were explained afterwards and
 * that they may cancel ("Hủy trừ điểm"). Each line opens the violation.
 */
export function ViolationNotice() {
  const { access } = useAuth();
  const fetch = useServerFn(getViolationNotice);
  const q = useQuery({
    queryKey: ["v1-violations", "notice", access?.userId],
    queryFn: () => fetch(),
    enabled: !!access,
    retry: false,
    staleTime: 60_000,
  });
  const mine = q.data?.mine ?? [];
  const review = q.data?.to_review ?? [];
  if (!mine.length && !review.length) return null;
  return (
    <section
      role="alert"
      aria-label="Biên bản vi phạm cần xem"
      className="mb-5 space-y-2 rounded-xl border border-amber-300 bg-amber-50 p-4 text-sm dark:bg-amber-950/30"
    >
      {mine.length > 0 && (
        <div className="space-y-1">
          <p className="flex items-center gap-2 font-semibold">
            <TriangleAlert className="size-4 shrink-0" /> Bạn có {mine.length} biên bản vi phạm mới.
            Bấm vào để xem và giải trình.
          </p>
          <ul className="space-y-1">
            {mine.map((v) => (
              <li key={v.id}>
                <Link
                  to="/vi-pham"
                  search={{
                    tab: "records",
                    status: "",
                    employee: "",
                    from: "",
                    to: "",
                    page: 1,
                    id: v.id,
                  }}
                  className="underline underline-offset-2"
                >
                  {v.name ?? "Vi phạm"} · ngày {dmy(v.incident_date)}
                  {v.status === "approved"
                    ? ` · đã trừ ${v.points ?? ""} điểm · giải trình trước ${until(v.until)}`
                    : " · đang chờ duyệt"}
                </Link>
              </li>
            ))}
          </ul>
        </div>
      )}
      {review.length > 0 && (
        <div className="space-y-1">
          <p className="flex items-center gap-2 font-semibold">
            <TriangleAlert className="size-4 shrink-0" /> {review.length} biên bản đã duyệt có giải
            trình mới. Xem và quyết định có hủy trừ điểm không.
          </p>
          <ul className="space-y-1">
            {review.map((v) => (
              <li key={v.id}>
                <Link
                  to="/vi-pham"
                  search={{
                    tab: "records",
                    status: "",
                    employee: "",
                    from: "",
                    to: "",
                    page: 1,
                    id: v.id,
                  }}
                  className="underline underline-offset-2"
                >
                  {v.employee} · {v.name ?? "Vi phạm"} · ngày {dmy(v.incident_date)}
                </Link>
              </li>
            ))}
          </ul>
        </div>
      )}
    </section>
  );
}
