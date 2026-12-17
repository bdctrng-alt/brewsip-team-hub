import { Link } from "@tanstack/react-router";
import { useStore } from "./StoreContext";
import { useAuth } from "./AuthProvider";
import { useState } from "react";
import { useMutation, useQueryClient, useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import {
  openViolationEvidence,
  uploadViolationEvidence,
  getPerformanceEmployees,
} from "@/lib/performance.functions";
import { percentage, employeeScore, SCORE_RULES, type Metric } from "@/lib/performance";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
export function usePerformanceWrite<T, R>(action: (d: T) => Promise<R>, onSaved?: (r: R) => void) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const m = useMutation({
    mutationFn: async (d: T) => {
      try {
        return { ok: true as const, result: await action(d) };
      } catch (e) {
        return {
          ok: false as const,
          error: e instanceof Error ? e.message : "Không lưu được dữ liệu.",
        };
      }
    },
    onSuccess: async (r) => {
      if (!r.ok) {
        setError(r.error);
        return;
      }
      setError("");
      await Promise.all(
        [
          "v1-violations",
          "v1-violation",
          "v1-performance",
          "v1-reviews",
          "v1-dashboard",
          "v1-progress",
        ].map((k) => client.invalidateQueries({ queryKey: [k] })),
      );
      onSaved?.(r.result);
    },
  });
  return { ...m, error };
}
export function Ratio({ done, total }: { done: number; total: number }) {
  const p = percentage(done, total);
  return (
    <span>
      {done}/{total} · {p === null ? "Chưa có dữ liệu" : `${p}%`}
    </span>
  );
}
export function ScoreBadge({ m }: { m: Metric }) {
  const s = employeeScore(m);
  const tone =
    s.total >= s.base
      ? "border-emerald-300 bg-emerald-50 text-emerald-800"
      : s.total >= 70
        ? "border-amber-300 bg-amber-50 text-amber-800"
        : "border-red-300 bg-red-50 text-red-800";
  return (
    <div
      className={`mb-3 flex flex-wrap items-center gap-x-4 gap-y-1 rounded-lg border p-3 text-sm ${tone}`}
      aria-label={`Tổng điểm của ${m.full_name}: ${s.total}`}
    >
      <p>
        <span className="font-medium">Tổng điểm: </span>
        <span className="text-2xl font-bold tabular-nums">{s.total}</span>
      </p>
      <p className="tabular-nums">
        {s.base} gốc · +{s.checklist} checklist · −{s.violations} vi phạm
      </p>
    </div>
  );
}
export function ScoreRuleNote() {
  return (
    <p className="mt-2">
      Tổng điểm: mỗi kỳ bắt đầu {SCORE_RULES.base} điểm, trừ điểm vi phạm đã duyệt, cộng{" "}
      {SCORE_RULES.perChecklistItem} điểm cho mỗi việc checklist tự tích hoàn thành (tối đa +
      {SCORE_RULES.checklistBonusCap}), thấp nhất {SCORE_RULES.min}. Chỉ để xem, chưa ảnh hưởng tiền
      thưởng.
    </p>
  );
}
export function MetricCards({
  m,
  violations,
}: {
  m: Metric;
  /** When set, the "Vi phạm" tile opens the Vi phạm page filtered to this person and period. */
  violations?: { employee: string; from: string; to: string };
}) {
  const tile = (
    <>
      <p className="font-medium">Vi phạm</p>
      <p>
        {m.pending} chờ · {m.approved} đã duyệt · {m.points} điểm
      </p>
    </>
  );
  return (
    <div className="grid gap-3 sm:grid-cols-3 text-sm">
      <div className="rounded-lg bg-muted p-3">
        <p className="font-medium">Checklist · đóng góp</p>
        <Ratio done={m.checklist_completed_contributions} total={m.checklist_contributions} />
      </div>
      <div className="rounded-lg bg-muted p-3">
        <p className="font-medium">Đào tạo hiện hành</p>
        <Ratio done={m.training_completed} total={m.training_assigned} />
        <p>{m.training_historical_completed} phiên bản đã học trong kỳ (lịch sử)</p>
      </div>
      {violations ? (
        <Link
          to="/vi-pham"
          search={{ tab: "records", status: "", page: 1, ...violations }}
          className="block rounded-lg bg-muted p-3 transition-colors hover:bg-accent focus-visible:outline-2"
          aria-label={`Xem biên bản vi phạm của ${m.full_name} trong kỳ`}
        >
          {tile}
          <p className="mt-1 text-xs text-primary underline">Xem biên bản →</p>
        </Link>
      ) : (
        <div className="rounded-lg bg-muted p-3">{tile}</div>
      )}
    </div>
  );
}
export function ViolationUpload({ id }: { id: string }) {
  const action = useServerFn(uploadViolationEvidence);
  const m = usePerformanceWrite((data: FormData) => action({ data }));
  return (
    <div className="space-y-2">
      <Input
        aria-label="Tải ảnh vi phạm"
        type="file"
        accept="image/jpeg,image/png,image/webp"
        disabled={m.isPending}
        onChange={(e) => {
          const f = e.target.files?.[0];
          if (f) {
            const d = new FormData();
            d.set("id", id);
            d.set("file", f);
            m.mutate(d);
          }
          e.target.value = "";
        }}
      />
      <p className="text-xs text-muted-foreground">
        Ảnh private · tối đa 10 MB · lưu tự động vào lịch sử.
      </p>
      {m.isPending && <p role="status">Đang tải ảnh…</p>}
      {m.error && <p role="alert">{m.error}</p>}
    </div>
  );
}
export function EvidenceButton({ id }: { id: string }) {
  const action = useServerFn(openViolationEvidence);
  const [url, setUrl] = useState("");
  const m = usePerformanceWrite(
    (data: { id: string }) => action({ data }),
    (r) => setUrl(r.url),
  );
  return (
    <div>
      <Button variant="outline" size="sm" disabled={m.isPending} onClick={() => m.mutate({ id })}>
        Mở ảnh bằng chứng
      </Button>
      {m.error && <p role="alert">{m.error}</p>}
      {url && (
        <a
          className="ml-2 text-sm text-primary underline"
          href={url}
          target="_blank"
          rel="noopener noreferrer"
        >
          Xem ảnh (liên kết 60 giây)
        </a>
      )}
    </div>
  );
}
export function EmployeeSelect({
  value,
  onChange,
  label,
  disabled = false,
  required = false,
}: {
  value: string;
  onChange: (v: string) => void;
  label: string;
  disabled?: boolean;
  required?: boolean;
}) {
  const { store } = useStore();
  const { access } = useAuth();
  const fetch = useServerFn(getPerformanceEmployees);
  const q = useQuery({
    queryKey: ["v1-performance", "people", access?.userId, store],
    queryFn: () => fetch({ data: store === "all" ? {} : { store } }),
    retry: false,
    enabled: !!access && !!store,
  });
  return (
    <div>
      <select
        aria-label={label}
        required={required}
        disabled={disabled || q.isPending}
        className="h-10 w-full rounded-md border bg-background px-3 text-sm"
        value={value}
        onChange={(e) => onChange(e.target.value)}
      >
        <option value="">{required ? "Chọn nhân viên" : "Tất cả trong phạm vi"}</option>
        {q.data?.map((v) => (
          <option key={v.id} value={v.id}>
            {v.full_name}
          </option>
        ))}
        {value && !q.data?.some((v) => v.id === value) && (
          <option value={value}>Hồ sơ đã chọn</option>
        )}
      </select>
      {q.error && (
        <p role="alert" className="text-xs">
          {q.error.message}
        </p>
      )}
    </div>
  );
}
