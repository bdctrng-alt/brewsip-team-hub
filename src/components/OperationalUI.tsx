import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { readOperationalFile, uploadOperationalFile } from "@/lib/operations.functions";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { useState } from "react";
export function useOperationalWrite<T, R>(
  action: (data: T) => Promise<R>,
  onSaved?: (result: R) => void,
) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const mutation = useMutation({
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
        ["v1-training", "v1-checklists", "v1-shift", "v1-dashboard", "v1-progress"].map((key) =>
          client.invalidateQueries({ queryKey: [key] }),
        ),
      );
      onSaved?.(result.result);
    },
  });
  return { ...mutation, error, clearError: () => setError("") };
}
export function FileUpload({
  kind,
  id,
  onUploaded,
}: {
  kind: "materials" | "runs";
  id: string;
  onUploaded: (path: string) => void;
}) {
  const upload = useServerFn(uploadOperationalFile);
  const mutation = useOperationalWrite(
    (data: FormData) => upload({ data }),
    (r) => onUploaded(r.path),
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
            mutation.mutate(data);
          }
          e.target.value = "";
        }}
      />
      <p className="text-xs text-muted-foreground">
        Tệp private · tối đa 50 MB. Tải xong, bấm lưu để gắn tệp vào bản ghi.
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
        Mở tệp {path.split("/").pop()?.slice(-12)}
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
            Xem tệp (liên kết hiệu lực 60 giây)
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
        {count} bản ghi · Trang {page}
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
