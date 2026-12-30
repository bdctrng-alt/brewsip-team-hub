import { useState, type ReactNode } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { BULK_MAX, type BulkResult } from "@/lib/bulk";
import { Button } from "@/components/ui/button";

export type BulkItem = { id: string; text: ReactNode };

/** "Duyệt nhiều một lần": tick the ones you agree with. Nothing is ticked for you; refusing stays one by one. */
export function BulkApprove({
  items,
  what,
  run,
  keys,
}: {
  items: BulkItem[];
  /** e.g. "biên bản", "yêu cầu" */
  what: string;
  run: (ids: string[]) => Promise<BulkResult>;
  keys: string[];
}) {
  const client = useQueryClient();
  const [open, setOpen] = useState(false);
  const [picked, setPicked] = useState<string[]>([]);
  const [failed, setFailed] = useState<BulkResult["failed"]>([]);
  const [message, setMessage] = useState("");
  const shown = items.slice(0, BULK_MAX);
  // Someone else may have decided one meanwhile: only what is still listed counts.
  const ids = picked.filter((id) => shown.some((i) => i.id === id));
  const m = useMutation({
    meta: { quiet: true },
    mutationFn: run,
    onSuccess: async (r) => {
      setPicked([]);
      setFailed(r.failed);
      setMessage(
        `Đã duyệt ${r.done.length} ${what}.${r.failed.length ? ` ${r.failed.length} ${what} chưa duyệt được:` : ""}`,
      );
      await Promise.all(keys.map((k) => client.invalidateQueries({ queryKey: [k] })));
    },
    onError: (e) => {
      setFailed([]);
      setMessage(`Chưa duyệt được: ${e.message}`);
    },
  });
  if (items.length < 2 && !message) return null;
  return (
    <section
      className={open || message ? "rounded-xl border border-amber-400 bg-card p-3 text-sm" : ""}
      aria-label={`Duyệt nhiều ${what}`}
    >
      {items.length > 1 && (
        <Button size="sm" variant="outline" onClick={() => setOpen((v) => !v)} aria-expanded={open}>
          {open ? "Đóng" : `Duyệt nhiều ${what} một lần`}
        </Button>
      )}
      {message && (
        <div role="status" className="mt-2">
          <p>{message}</p>
          <ul className="list-disc pl-5 text-red-700">
            {failed.map((f) => (
              <li key={f.id}>
                {items.find((i) => i.id === f.id)?.text} {f.error}
              </li>
            ))}
          </ul>
        </div>
      )}
      {open && items.length > 1 && (
        <>
          <label className="mt-3 flex items-center gap-2 font-medium">
            <input
              type="checkbox"
              className="size-5"
              checked={ids.length === shown.length}
              onChange={(e) => setPicked(e.target.checked ? shown.map((i) => i.id) : [])}
            />
            Chọn tất cả ({shown.length})
          </label>
          <ul className="mt-1 divide-y">
            {shown.map((i) => (
              <li key={i.id}>
                <label className="flex cursor-pointer items-start gap-2 py-2">
                  <input
                    type="checkbox"
                    className="mt-0.5 size-5 shrink-0"
                    checked={ids.includes(i.id)}
                    onChange={(e) =>
                      setPicked(e.target.checked ? [...ids, i.id] : ids.filter((x) => x !== i.id))
                    }
                  />
                  <span className="min-w-0">{i.text}</span>
                </label>
              </li>
            ))}
          </ul>
          {items.length > BULK_MAX && (
            <p className="text-muted-foreground">
              Mỗi lần duyệt tối đa {BULK_MAX}. Còn {items.length - BULK_MAX} {what} nữa sẽ hiện sau.
            </p>
          )}
          <Button
            size="sm"
            className="mt-2"
            disabled={!ids.length || m.isPending}
            onClick={() => m.mutate(ids)}
          >
            {m.isPending ? "Đang duyệt…" : `Duyệt ${ids.length} ${what} đã chọn`}
          </Button>
        </>
      )}
    </section>
  );
}
