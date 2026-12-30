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
import { percentage, type Metric } from "@/lib/performance";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
export function usePerformanceWrite<T, R>(
  action: (d: T) => Promise<R>,
  onSaved?: (r: R) => void,
  /** quiet = opening or uploading a photo: no "Đã lưu." notice. */
  quiet = false,
) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const m = useMutation({
    meta: { quiet },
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
/** "1 đã duyệt (trừ 2 điểm) · 1 chờ duyệt", or "Không có". */
export function violationText(approved: number, points: number, pending: number) {
  const parts = [
    approved ? `${approved} đã duyệt (trừ ${points} điểm)` : "",
    pending ? `${pending} chờ duyệt` : "",
  ].filter(Boolean);
  return parts.length ? parts.join(" · ") : "Không có";
}
export function Ratio({ done, total }: { done: number; total: number }) {
  const p = percentage(done, total);
  return <span>{p === null ? "Chưa có" : `${done}/${total} (${p}%)`}</span>;
}
export function MetricCards({
  m,
  violations,
}: {
  m: Metric;
  /** When set, the "Vi phạm" tile opens the Vi phạm page filtered to this person and period. */
  violations?: { employee: string; from: string; to: string };
}) {
  // One line per subject on a phone (a box each made three screens out of eleven people).
  const box =
    "flex min-h-10 items-center justify-between gap-3 py-1.5 sm:block sm:rounded-lg sm:bg-muted sm:p-3";
  const label = "text-muted-foreground sm:font-medium sm:text-foreground";
  const text = violationText(m.approved, m.points, m.pending);
  const none = text === "Không có";
  return (
    <div className="grid divide-y text-sm sm:grid-cols-3 sm:gap-3 sm:divide-y-0">
      <div className={box}>
        <p className={label}>Việc checklist đã làm</p>
        <Ratio done={m.checklist_completed_contributions} total={m.checklist_contributions} />
      </div>
      <div className={box}>
        <p className={label}>Bài đào tạo đã học xong</p>
        <Ratio done={m.training_completed} total={m.training_assigned} />
      </div>
      <div className={box}>
        <p className={label}>Vi phạm</p>
        {violations && !none ? (
          <Link
            to="/vi-pham"
            search={{ tab: "records", status: "", page: 1, ...violations }}
            className="inline-block py-1.5 text-right font-medium text-primary underline underline-offset-2 sm:py-0 sm:text-left"
            aria-label={`Xem biên bản vi phạm của ${m.full_name} trong kỳ`}
          >
            {text}
          </Link>
        ) : (
          <p className="text-right sm:text-left">{text}</p>
        )}
      </div>
    </div>
  );
}
export function ViolationUpload({ id }: { id: string }) {
  const action = useServerFn(uploadViolationEvidence);
  const m = usePerformanceWrite((data: FormData) => action({ data }), undefined, true);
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
        Ảnh tối đa 10 MB, chỉ người có quyền mới xem được.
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
    true,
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
          Xem ảnh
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
        <option value="">{required ? "Chọn nhân viên" : "Tất cả nhân viên"}</option>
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
