import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { getRunKpi, saveShiftDetail, saveTaskResult } from "@/lib/bonus-sheet.functions";
import type { RunKpi } from "@/lib/bonus-sheet";
import type { ChecklistItem, Run } from "@/lib/operations";
import { dots, vnd } from "@/lib/revenue";

const select = "h-8 rounded-md border bg-background px-2 text-sm";
const results = [
  ["", "Chưa xác nhận"],
  ["done", "Đạt"],
  ["failed", "Không đạt"],
  ["missed", "Không làm"],
  ["exempt", "Miễn (cần lý do)"],
] as const;

function useSave<T>(action: (d: T) => Promise<unknown>) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const m = useMutation({
    mutationFn: async (d: T) => {
      try {
        await action(d);
        return "";
      } catch (e) {
        return e instanceof Error ? e.message : "Không lưu được.";
      }
    },
    onSuccess: async (err) => {
      setError(err);
      if (!err) {
        await client.invalidateQueries({ queryKey: ["v1-run-kpi"] });
        await client.invalidateQueries({ queryKey: ["v1-bonus"] });
      }
    },
  });
  return { run: m.mutate, pending: m.isPending, error };
}

/**
 * KPI layer of a shift: who worked it, the shift's revenue, and per task who is responsible
 * (one person or the whole shift) and the verified result. Trưởng ca and above edit it, also
 * after the shift is closed, until the month's bonus sheet is sent for approval.
 */
export function ShiftKpiPanel({ run, items }: { run: Run; items: ChecklistItem[] }) {
  const { access } = useAuth();
  const fetch = useServerFn(getRunKpi);
  const q = useQuery({
    queryKey: ["v1-run-kpi", access?.userId, run.id],
    queryFn: () => fetch({ data: { run: run.id } }),
    retry: false,
  });
  if (q.isPending || q.error || !q.data) return null;
  return (
    <Panel
      key={JSON.stringify([q.data.staff_ids, q.data.shift_revenue])}
      k={q.data}
      items={items}
    />
  );
}

function Panel({ k, items }: { k: RunKpi; items: ChecklistItem[] }) {
  const [staff, setStaff] = useState<string[]>(k.staff_ids);
  const [revenue, setRevenue] = useState(
    k.shift_revenue === null ? "" : dots(String(k.shift_revenue)),
  );
  const detail = useSave(useServerFn(saveShiftDetail));
  const name = (id: string | null) => k.staff.find((s) => s.employee_id === id)?.full_name ?? "—";
  return (
    <section className="space-y-3 rounded-lg border border-primary/30 p-4" aria-label="KPI ca">
      <h3 className="font-medium">KPI ca: người làm ca, doanh thu, giao việc và xác nhận</h3>
      {k.can_edit ? (
        <>
          <fieldset className="text-sm">
            <legend className="mb-1">Người làm ca này</legend>
            <div className="flex flex-wrap gap-3">
              {k.staff.map((s) => (
                <label key={s.employee_id} className="flex items-center gap-1">
                  <input
                    type="checkbox"
                    checked={staff.includes(s.employee_id)}
                    onChange={(e) =>
                      setStaff(
                        e.target.checked
                          ? [...staff, s.employee_id]
                          : staff.filter((x) => x !== s.employee_id),
                      )
                    }
                  />
                  {s.full_name}
                </label>
              ))}
            </div>
          </fieldset>
          <label className="block text-sm">
            Doanh thu ca (mốc đạt: {vnd(k.target)})
            <Input
              inputMode="numeric"
              className="mt-1 max-w-xs"
              value={revenue}
              onChange={(e) => setRevenue(dots(e.target.value))}
            />
          </label>
          {detail.error && (
            <p role="alert" className="text-sm text-destructive">
              {detail.error}
            </p>
          )}
          <Button
            size="sm"
            variant="outline"
            disabled={detail.pending}
            onClick={() =>
              detail.run({
                data: {
                  run: k.run_id,
                  staff,
                  revenue: revenue ? Number(revenue.replace(/\D/g, "")) : null,
                },
              })
            }
          >
            Lưu người làm ca và doanh thu
          </Button>
        </>
      ) : (
        <p className="text-sm">
          Người làm ca: {k.staff_ids.map(name).join(", ") || "chưa ghi"} · Doanh thu ca:{" "}
          {vnd(k.shift_revenue)} / mốc {vnd(k.target)}
        </p>
      )}
      <div className="space-y-2">
        {items.map((item) => (
          <TaskRow
            key={`${item.id}:${JSON.stringify(k.results.find((r) => r.item_id === item.id) ?? null)}`}
            k={k}
            item={item}
            name={name}
          />
        ))}
      </div>
      <p className="text-xs text-muted-foreground">
        "Cả ca" = việc chung, tính cho mọi người làm ca. Không ai tự xác nhận việc mình chịu trách
        nhiệm. Việc được miễn không tính vào điểm checklist.
      </p>
    </section>
  );
}

function TaskRow({
  k,
  item,
  name,
}: {
  k: RunKpi;
  item: ChecklistItem;
  name: (id: string | null) => string;
}) {
  const cur = k.results.find((r) => r.item_id === item.id);
  const [assigned, setAssigned] = useState(cur?.assigned_to ?? "");
  const [result, setResult] = useState<string>(cur?.result ?? "");
  const [reason, setReason] = useState(cur?.reason ?? "");
  const save = useSave(useServerFn(saveTaskResult));
  const label = results.find(([v]) => v === (cur?.result ?? ""))?.[1];
  if (!k.can_edit)
    return (
      <p className="text-sm">
        {item.label} · trọng số {item.weight ?? 2} ·{" "}
        {cur?.assigned_to ? name(cur.assigned_to) : "Cả ca"} · <b>{label}</b>
        {cur?.reason ? ` (${cur.reason})` : ""}
        {cur?.verified_by_name ? ` · xác nhận: ${cur.verified_by_name}` : ""}
      </p>
    );
  return (
    <div className="flex flex-wrap items-center gap-2 rounded-md border p-2 text-sm">
      <span className="min-w-40 flex-1">
        {item.label} <span className="text-muted-foreground">· trọng số {item.weight ?? 2}</span>
      </span>
      <select
        aria-label={`Người chịu trách nhiệm ${item.label}`}
        className={select}
        value={assigned}
        onChange={(e) => setAssigned(e.target.value)}
      >
        <option value="">Cả ca</option>
        {k.staff.map((s) => (
          <option key={s.employee_id} value={s.employee_id}>
            {s.full_name}
          </option>
        ))}
      </select>
      <select
        aria-label={`Kết quả ${item.label}`}
        className={select}
        value={result}
        onChange={(e) => setResult(e.target.value)}
      >
        {results.map(([v, l]) => (
          <option key={v} value={v}>
            {l}
          </option>
        ))}
      </select>
      {(result === "exempt" || result === "failed") && (
        <Input
          aria-label={`Lý do ${item.label}`}
          placeholder="Lý do"
          className="h-8 w-48"
          value={reason}
          onChange={(e) => setReason(e.target.value)}
        />
      )}
      <Button
        size="sm"
        variant="outline"
        disabled={save.pending}
        onClick={() =>
          save.run({
            data: {
              run: k.run_id,
              item: item.id,
              assigned: assigned || null,
              result: (result || null) as "done" | "failed" | "missed" | "exempt" | null,
              reason,
            },
          })
        }
      >
        Lưu
      </Button>
      {cur?.verified_by_name && (
        <span className="text-xs text-muted-foreground">Xác nhận: {cur.verified_by_name}</span>
      )}
      {save.error && (
        <span role="alert" className="w-full text-destructive">
          {save.error}
        </span>
      )}
    </div>
  );
}
