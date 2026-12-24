import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { readOperationalFile, uploadOperationalFile } from "@/lib/operations.functions";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { useState } from "react";
export function useOperationalWrite<T, R>(
  action: (data: T) => Promise<R>,
  onSaved?: (result: R) => void,
  /** quiet = opening or uploading a file: no "Đã lưu." notice. */
  quiet = false,
) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const mutation = useMutation({
    meta: { quiet },
    mutationFn: async (data: T) => {
      try {
        return { ok: true as const, result: await action(data) };
      } catch (e) {
        return {
          ok: false as const,
          error: e instanceof Error ? e.message : "Không lưu được dữ liệu.",
        };
      }
    },
    onSuccess: async (result) => {
      if (!result.ok) {
        setError(result.error);
        return;
      }
      setError("");
      await Promise.all(
        [
          "v1-training",
          "v1-checklists",
          "v1-shift",
          "v1-dashboard",
          "v1-progress",
          "v1-checklist-day",
        ].map((key) => client.invalidateQueries({ queryKey: [key] })),
      );
      onSaved?.(result.result);
    },
  });
  return { ...mutation, error, clearError: () => setError("") };
}
export function FileUpload({
  kind,
  id,
  store,
  onUploaded,
}: {
  kind: "materials" | "runs" | "initiative";
  id: string;
  /** Only for "initiative", which has no record yet. */
  store?: string;
  onUploaded: (path: string) => void;
}) {
  const upload = useServerFn(uploadOperationalFile);
  const mutation = useOperationalWrite(
    (data: FormData) => upload({ data }),
    (r) => onUploaded(r.path),
    true,
  );
  return (
    <div className="space-y-2">
      <Input
        type="file"
        aria-label={kind === "materials" ? "Tải tài liệu" : "Tải ảnh bằng chứng"}
        accept={
          kind === "materials"
            ? "application/pdf,image/jpeg,image/png,image/webp,video/mp4,video/webm"
            : "image/jpeg,image/png,image/webp"
        }
        disabled={mutation.isPending}
        onChange={(e) => {
          const file = e.target.files?.[0];
          if (file) {
            const data = new FormData();
            data.set("file", file);
            data.set("kind", kind);
            data.set("id", id);
            if (store) data.set("store", store);
            mutation.mutate(data);
          }
          e.target.value = "";
        }}
      />
      <p className="text-xs text-muted-foreground">
        {kind !== "materials"
          ? "Ảnh tự lưu sau khi tải xong."
          : "Tệp tối đa 50 MB. Tải xong nhớ bấm Lưu."}
      </p>
      {mutation.isPending && <p role="status">Đang tải tệp…</p>}
      {mutation.error && <p role="alert">{mutation.error}</p>}
    </div>
  );
}
export function PrivateFile({ path }: { path: string }) {
  const read = useServerFn(readOperationalFile);
  const [url, setUrl] = useState("");
  const mutation = useOperationalWrite(
    (data: { path: string }) => read({ data }),
    (r) => setUrl(r.url),
    true,
  );
  return (
    <div className="space-y-2">
      <Button
        type="button"
        variant="outline"
        size="sm"
        disabled={mutation.isPending}
        onClick={() => mutation.mutate({ path })}
      >
        Mở tệp đính kèm
      </Button>
      {mutation.error && <p role="alert">{mutation.error}</p>}
      {url && (
        <>
          <a
            href={url}
            target="_blank"
            rel="noopener noreferrer"
            className="block text-sm text-primary underline"
          >
            Xem tệp
          </a>
          {/\.(mp4|webm)$/.test(path) && (
            <video className="aspect-video w-full rounded-lg" controls preload="none" src={url} />
          )}
          {/\.(jpg|png|webp)$/.test(path) && (
            <img
              src={url}
              alt="Tệp đính kèm"
              width={640}
              height={480}
              loading="lazy"
              className="max-h-72 w-full rounded-lg object-contain"
            />
          )}
        </>
      )}
    </div>
  );
}
export function OperationError({ error }: { error: string }) {
  return error ? (
    <p
      role="alert"
      className="rounded-lg border border-destructive/40 p-3 text-sm text-destructive"
    >
      {error}
    </p>
  ) : null;
}
export function Pagination({
  page,
  count,
  onPage,
}: {
  page: number;
  count: number;
  onPage: (page: number) => void;
}) {
  return (
    <div className="mt-4 flex flex-wrap items-center justify-between gap-2 text-sm">
      <span>
        Trang {page} · {count} mục
      </span>
      <div className="flex gap-2">
        <Button variant="outline" disabled={page <= 1} onClick={() => onPage(page - 1)}>
          Trang trước
        </Button>
        <Button variant="outline" disabled={page * 20 >= count} onClick={() => onPage(page + 1)}>
          Trang sau
        </Button>
      </div>
    </div>
  );
}
