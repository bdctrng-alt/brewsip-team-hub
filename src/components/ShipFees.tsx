import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { formatDay } from "@/lib/employee-labels";
import { vnd } from "@/lib/revenue";
import { getShipFees, removeShipFee } from "@/lib/ship-fee.functions";
import { useAuth } from "./AuthProvider";
import { ConfirmButton } from "./ConfirmButton";
import { useSave } from "./useSave";

/**
 * The items shipped again to customers in one month and what comes off the bonus (SQL 114).
 * On Vi phạm: everybody for Quản lý and up, own ones for staff. On Tổng quan (`mine`): own ones.
 * Nothing when there is none or when it cannot be loaded.
 */
export function ShipFees({
  month,
  store,
  mine = false,
}: {
  month: string;
  store?: string | undefined;
  mine?: boolean;
}) {
  const { access } = useAuth();
  const fetch = useServerFn(getShipFees);
  const q = useQuery({
    queryKey: ["v1-ship-fees", access?.userId, month, store ?? ""],
    queryFn: () => fetch({ data: { month, ...(store ? { store } : {}) } }),
    enabled: !!access,
    retry: false,
  });
  const remove = useSave(useServerFn(removeShipFee), ["v1-ship-fees", "v1-bonus"]);
  const list = (q.data ?? []).filter((f) => !mine || f.mine);
  if (!list.length) return null;
  const many = new Set(list.map((f) => f.store_id)).size > 1;
  const [y, m] = month.split("-");
  return (
    <section aria-label="Ship bù cho khách" className="mb-4 rounded-xl border bg-card p-4">
      <h2 className="font-semibold">
        Ship bù cho khách tháng {Number(m)}/{y}
      </h2>
      <p className="text-sm text-muted-foreground">
        Không trừ điểm, vẫn giữ thưởng ca. Chỉ giảm trong tiền thưởng của tháng, không trừ vào
        lương.
      </p>
      <ul className="mt-2 divide-y">
        {list.map((f) => (
          <li key={f.id} className="flex items-start gap-3 py-2 text-sm">
            <div className="min-w-0 flex-1">
              <p className="break-words font-medium">
                {mine ? formatDay(f.date) : `${f.name}${f.mine ? " (bạn)" : ""}`}
              </p>
              <p className="break-words text-muted-foreground">
                {[
                  mine ? "" : formatDay(f.date),
                  many ? f.store_name : "",
                  `ship ${vnd(f.fee)}`,
                  f.cut < f.fee ? `quán chịu ${vnd(f.fee - f.cut)}` : "",
                  f.note,
                ]
                  .filter(Boolean)
                  .join(" · ")}
              </p>
            </div>
            <div className="shrink-0 text-right">
              <p className="whitespace-nowrap font-semibold">−{vnd(f.cut)}</p>
              {!mine && f.can_remove && (
                <ConfirmButton
                  label="Xóa"
                  title={`Xóa lần ship bù của ${f.name}?`}
                  size="sm"
                  variant="ghost"
                  disabled={remove.pending}
                  onConfirm={() => remove.run({ data: { id: f.id } })}
                >
                  <p>
                    Tiền thưởng của {f.name} sẽ không bị giảm {vnd(f.cut)} nữa.
                  </p>
                </ConfirmButton>
              )}
            </div>
          </li>
        ))}
      </ul>
      {remove.error && (
        <p role="alert" className="text-sm text-destructive">
          {remove.error}
        </p>
      )}
    </section>
  );
}
