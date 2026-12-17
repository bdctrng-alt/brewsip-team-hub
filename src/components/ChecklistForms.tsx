import { PersonName } from "@/components/PersonName";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import {
  saveTemplate,
  startShift,
  getShift,
  saveResponse,
  completeShift,
  saveShiftInfo,
} from "@/lib/operations.functions";
import {
  kinds,
  WEEKDAYS,
  weekdayText,
  templateInput,
  completionReady,
  type Template,
  type TemplateInput,
  type Run,
  type ChecklistItem,
  type ItemResponse,
} from "@/lib/operations";
import { Dialog, DialogContent, DialogTitle, DialogDescription } from "./ui/dialog";
import { ShiftKpiPanel } from "./ShiftKpiPanel";
import { weightLabel } from "@/lib/bonus-sheet";
import { Input } from "./ui/input";
import { Button } from "./ui/button";
import { FileUpload, OperationError, PrivateFile, useOperationalWrite } from "./OperationalUI";
import { useAuth } from "./AuthProvider";
import { can } from "@/lib/access";
const selectClass = "h-10 w-full rounded-md border bg-background px-3";
export function TemplateForm({
  template,
  storeId,
  onClose,
}: {
  template: Template | null;
  storeId: string;
  onClose: () => void;
}) {
  const [form, setForm] = useState<TemplateInput>(
    template
      ? { ...template, expected_version: template.version }
      : { store_id: storeId, name: "", kind: "shift", is_active: true, items: [] },
  );
  const [validation, setValidation] = useState("");
  const save = useServerFn(saveTemplate);
  const mutation = useOperationalWrite((data: TemplateInput) => save({ data }), onClose);
  function update(id: string, patch: Partial<ChecklistItem>) {
    setForm({ ...form, items: form.items.map((i) => (i.id === id ? { ...i, ...patch } : i)) });
  }
  function move(index: number, direction: number) {
    const items = [...form.items];
    const current = items[index];
    const other = items[index + direction];
    if (current && other) {
      items[index] = other;
      items[index + direction] = current;
      setForm({ ...form, items });
    }
  }
  return (
    <Dialog
      open
      onOpenChange={(o) => {
        if (!o && !mutation.isPending) onClose();
      }}
    >
      <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-2xl">
        <DialogTitle>{template ? "Sửa mẫu checklist" : "Thêm mẫu checklist"}</DialogTitle>
        <DialogDescription>
          Chỉnh sửa lưu phiên bản mới; các phiên ca cũ giữ nguyên mẫu đã chụp. Không xóa hạng mục đã
          dùng.
        </DialogDescription>
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            const parsed = templateInput.safeParse(form);
            if (!parsed.success) {
              setValidation("Nhập tên mẫu và ít nhất một hạng mục có nội dung.");
              return;
            }
            mutation.mutate(parsed.data);
          }}
        >
          <label className="block space-y-1">
            <span>Tên mẫu checklist</span>
            <Input
              required
              value={form.name}
              onChange={(e) => setForm({ ...form, name: e.target.value })}
            />
          </label>
          <label className="block space-y-1">
            <span>Loại checklist</span>
            <select
              className={selectClass}
              value={form.kind}
              onChange={(e) => setForm({ ...form, kind: e.target.value as TemplateInput["kind"] })}
            >
              {Object.entries(kinds).map(([k, v]) => (
                <option key={k} value={k}>
                  {v}
                </option>
              ))}
            </select>
          </label>
          <label className="flex gap-2">
            <input
              type="checkbox"
              checked={form.is_active}
              onChange={(e) => setForm({ ...form, is_active: e.target.checked })}
            />
            Kích hoạt mẫu
          </label>
          {form.items.map((item, index) => (
            <fieldset key={item.id} className="space-y-3 rounded-lg border p-3">
              <legend className="px-1 text-sm">Hạng mục {index + 1}</legend>
              <Input
                aria-label={`Nội dung hạng mục ${index + 1}`}
                value={item.label}
                required
                onChange={(e) => update(item.id, { label: e.target.value })}
              />
              <label className="block space-y-1 text-sm">
                <span>Giờ làm (tùy chọn, ví dụ 15h30)</span>
                <Input
                  aria-label={`Giờ làm hạng mục ${index + 1}`}
                  maxLength={20}
                  value={item.time ?? ""}
                  onChange={(e) => update(item.id, { time: e.target.value || undefined })}
                />
              </label>
              <div className="space-y-1 text-sm">
                <span>Chỉ làm vào thứ (bỏ trống = ngày nào cũng làm)</span>
                <div className="flex flex-wrap gap-3">
                  {WEEKDAYS.map(([d, text]) => (
                    <label key={d} className="flex gap-1">
                      <input
                        type="checkbox"
                        checked={item.weekdays?.includes(d) ?? false}
                        onChange={(e) => {
                          const rest = (item.weekdays ?? []).filter((x) => x !== d);
                          const next = e.target.checked ? [...rest, d].sort() : rest;
                          update(item.id, { weekdays: next.length ? next : undefined });
                        }}
                      />
                      {text}
                    </label>
                  ))}
                </div>
              </div>
              <div className="flex flex-wrap gap-4 text-sm">
                <label className="flex items-center gap-2">
                  Trọng số KPI
                  <select
                    aria-label={`Trọng số KPI ${item.label}`}
                    className="h-8 rounded-md border bg-background px-2"
                    value={item.weight ?? 2}
                    onChange={(e) => update(item.id, { weight: Number(e.target.value) })}
                  >
                    {[1, 2, 3].map((w) => (
                      <option key={w} value={w}>
                        {weightLabel[w]}
                      </option>
                    ))}
                  </select>
                </label>
                <label className="flex gap-2">
                  <input
                    type="checkbox"
                    checked={item.required}
                    onChange={(e) => update(item.id, { required: e.target.checked })}
                  />
                  Bắt buộc
                </label>
                <label className="flex gap-2">
                  <input
                    type="checkbox"
                    checked={item.evidence_required}
                    onChange={(e) => update(item.id, { evidence_required: e.target.checked })}
                  />
                  Yêu cầu ảnh
                </label>
              </div>
              <div className="flex gap-2">
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  disabled={index === 0}
                  onClick={() => move(index, -1)}
                >
                  Lên
                </Button>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  disabled={index === form.items.length - 1}
                  onClick={() => move(index, 1)}
                >
                  Xuống
                </Button>
                <Button
                  type="button"
                  variant="ghost"
                  size="sm"
                  onClick={() =>
                    setForm({ ...form, items: form.items.filter((i) => i.id !== item.id) })
                  }
                >
                  Xóa hạng mục
                </Button>
              </div>
            </fieldset>
          ))}
          <Button
            type="button"
            variant="outline"
            onClick={() =>
              setForm({
                ...form,
                items: [
                  ...form.items,
                  { id: crypto.randomUUID(), label: "", required: true, evidence_required: false },
                ],
              })
            }
          >
            Thêm hạng mục
          </Button>
          <OperationError error={validation || mutation.error} />
          <div>
            <Button disabled={mutation.isPending}>
              {mutation.isPending ? "Đang lưu…" : "Lưu mẫu checklist"}
            </Button>
          </div>
        </form>
      </DialogContent>
    </Dialog>
  );
}
export function StartShiftForm({
  template,
  date,
  onClose,
  onStarted,
}: {
  template: Template;
  date: string;
  onClose: () => void;
  onStarted: (id: string) => void;
}) {
  const [shift, setShift] = useState(template.kind === "shift" ? template.name : "Ca 1");
  const [runDate, setDate] = useState(date);
  const start = useServerFn(startShift);
  const mutation = useOperationalWrite(
    (data: { template_id: string; run_date: string; shift: string }) => start({ data }),
    (r) => onStarted(r.id),
  );
  return (
    <Dialog
      open
      onOpenChange={(o) => {
        if (!o && !mutation.isPending) onClose();
      }}
    >
      <DialogContent>
        <DialogTitle>Tạo hoặc tham gia phiên ca</DialogTitle>
        <DialogDescription>
          {template.name} · {kinds[template.kind]} · Phiên chung cho mọi nhân viên cùng cửa
          hàng/ngày/ca/loại.
        </DialogDescription>
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            mutation.mutate({ template_id: template.id, run_date: runDate, shift });
          }}
        >
          <label className="block space-y-1">
            <span>Ngày thực hiện</span>
            <Input type="date" required value={runDate} onChange={(e) => setDate(e.target.value)} />
          </label>
          <label className="block space-y-1">
            <span>Tên ca</span>
            <Input
              required
              maxLength={80}
              value={shift}
              onChange={(e) => setShift(e.target.value)}
            />
          </label>
          <OperationError error={mutation.error} />
          <Button disabled={mutation.isPending}>Mở phiên chung</Button>
        </form>
      </DialogContent>
    </Dialog>
  );
}
function ResponseEditor({
  run,
  item,
  response,
  writable,
}: {
  run: Run;
  item: ChecklistItem;
  response: ItemResponse | undefined;
  writable: boolean;
}) {
  const [completed, setCompleted] = useState(response?.completed ?? false);
  const [note, setNote] = useState(response?.note ?? "");
  const [paths, setPaths] = useState(response?.evidence_paths ?? []);
  const save = useServerFn(saveResponse);
  const mutation = useOperationalWrite(
    (data: {
      run_id: string;
      item_id: string;
      completed: boolean;
      note: string;
      evidence_paths: string[];
    }) => save({ data }),
  );
  return (
    <article className="space-y-3 rounded-lg border p-4">
      <h3 className="font-medium">
        {item.time ? `${item.time} · ` : ""}
        {item.label}
      </h3>
      <p className="text-xs text-muted-foreground">
        {item.required ? "Bắt buộc" : "Không bắt buộc"}
        {` · Trọng số ${item.weight ?? 2}`}
        {item.evidence_required ? " · Yêu cầu ảnh bằng chứng" : ""}
        {weekdayText(item.weekdays) ? ` · Chỉ làm ${weekdayText(item.weekdays)}` : ""}
      </p>
      {response && (
        <p className="text-xs">
          {response.completed ? "Đã hoàn thành" : "Chưa hoàn thành"} · Người thực hiện:{" "}
          <PersonName id={response.performed_by} /> ·{" "}
          {new Date(response.performed_at).toLocaleString("vi-VN")}
        </p>
      )}
      {writable ? (
        <>
          <label className="flex gap-2 text-sm">
            <input
              type="checkbox"
              checked={completed}
              onChange={(e) => setCompleted(e.target.checked)}
            />
            Đánh dấu hoàn thành
          </label>
          <label className="block space-y-1 text-sm">
            <span>Ghi chú cho {item.label}</span>
            <textarea
              className="min-h-20 w-full rounded-md border bg-background p-2"
              maxLength={2000}
              value={note}
              onChange={(e) => setNote(e.target.value)}
            />
          </label>
          <FileUpload kind="runs" id={run.id} onUploaded={(p) => setPaths((old) => [...old, p])} />
        </>
      ) : (
        <p className="whitespace-pre-wrap text-sm">{response?.note || "Không có ghi chú."}</p>
      )}
      {paths.map((p) => (
        <PrivateFile key={p} path={p} />
      ))}
      <OperationError error={mutation.error} />
      {writable && (
        <Button
          variant="outline"
          size="sm"
          disabled={mutation.isPending || (completed && item.evidence_required && !paths.length)}
          onClick={() =>
            mutation.mutate({
              run_id: run.id,
              item_id: item.id,
              completed,
              note,
              evidence_paths: paths,
            })
          }
        >
          Lưu hạng mục
        </Button>
      )}
    </article>
  );
}
export function ShiftDetails({ id, onClose }: { id: string; onClose: () => void }) {
  const { access } = useAuth();
  const fetch = useServerFn(getShift);
  const query = useQuery({
    queryKey: ["v1-shift", access?.userId, id],
    queryFn: () => fetch({ data: { id } }),
    retry: false,
    refetchInterval: 15000,
  });
  const complete = useServerFn(completeShift);
  const mutation = useOperationalWrite((data: { id: string }) => complete({ data }));
  const run = query.data?.run;
  const writable = !!run && run.status === "open" && can(access, "checklist.perform", run.store_id);
  return (
    <Dialog
      open
      onOpenChange={(o) => {
        if (!o) onClose();
      }}
    >
      <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-3xl">
        <DialogTitle>
          {run ? `${run.template_snapshot.name} · ${run.shift}` : "Chi tiết phiên checklist"}
        </DialogTitle>
        <DialogDescription>
          {run
            ? `${run.run_date} · ${kinds[run.kind]} · Phiên bản ${run.template_snapshot.version} · ${run.status === "completed" ? "Đã hoàn thành" : "Đang thực hiện"}`
            : "Đang tải phiên ca…"}
        </DialogDescription>
        <p className="text-xs text-muted-foreground">
          Phiên chung cập nhật mỗi 15 giây. Bấm tải lại để xem thay đổi mới nhất.
        </p>
        <Button
          variant="outline"
          onClick={() => {
            void query.refetch();
          }}
        >
          Tải lại phiên ca
        </Button>
        {query.isPending ? (
          <p role="status">Đang tải checklist…</p>
        ) : query.error ? (
          <OperationError error={query.error.message} />
        ) : (
          run && (
            <>
              <p className="text-sm">
                Đã hoàn thành {query.data.responses.filter((r) => r.completed).length}/
                {run.template_snapshot.items.length} hạng mục
              </p>
              {run.template_snapshot.items.map((item) => {
                const response = query.data.responses.find((r) => r.item_id === item.id);
                return (
                  <ResponseEditor
                    key={`${item.id}:${response?.performed_at ?? "new"}`}
                    run={run}
                    item={item}
                    response={response}
                    writable={writable}
                  />
                );
              })}
              <ShiftKpiPanel run={run} items={run.template_snapshot.items} />
              {run.kind === "shift" && (
                <ShiftInfo key={`${run.busy}:${run.note ?? ""}`} run={run} writable={writable} />
              )}
              <OperationError error={mutation.error} />
              {writable && !can(access, "checklist.close", run.store_id) && (
                <p className="text-sm text-muted-foreground">
                  Nhân viên tick từng việc; Trưởng ca hoặc Quản lý xác nhận hoàn thành và đóng ca.
                </p>
              )}
              {writable && can(access, "checklist.close", run.store_id) && (
                <Button
                  disabled={
                    mutation.isPending ||
                    !completionReady(run.template_snapshot.items, query.data.responses)
                  }
                  onClick={() => mutation.mutate({ id })}
                >
                  Xác nhận hoàn thành và đóng ca
                </Button>
              )}
              {run.status === "completed" && (
                <p role="status">
                  Lịch sử đã khóa ·{" "}
                  {run.completed_at ? new Date(run.completed_at).toLocaleString("vi-VN") : ""}
                </p>
              )}
            </>
          )
        )}
      </DialogContent>
    </Dialog>
  );
}
function ShiftInfo({ run, writable }: { run: Run; writable: boolean }) {
  const [busy, setBusy] = useState(run.busy ?? false);
  const [note, setNote] = useState(run.note ?? "");
  const save = useServerFn(saveShiftInfo);
  const mutation = useOperationalWrite((data: { id: string; busy: boolean; note: string }) =>
    save({ data }),
  );
  if (!writable) {
    return (
      <section className="space-y-1 rounded-lg border p-4 text-sm">
        <p>Khách đông: {run.busy ? "Có" : "Không"}</p>
        <p className="whitespace-pre-wrap">Ghi chú ca: {run.note || "Không có ghi chú."}</p>
      </section>
    );
  }
  return (
    <section className="space-y-3 rounded-lg border p-4">
      <h3 className="font-medium">Thông tin ca</h3>
      <label className="flex gap-2 text-sm">
        <input type="checkbox" checked={busy} onChange={(e) => setBusy(e.target.checked)} />
        Khách đông
      </label>
      <label className="block space-y-1 text-sm">
        <span>Ghi chú ca</span>
        <textarea
          className="min-h-20 w-full rounded-md border bg-background p-2"
          maxLength={2000}
          value={note}
          onChange={(e) => setNote(e.target.value)}
        />
      </label>
      <OperationError error={mutation.error} />
      <Button
        variant="outline"
        size="sm"
        disabled={mutation.isPending}
        onClick={() => mutation.mutate({ id: run.id, busy, note })}
      >
        Lưu thông tin ca
      </Button>
    </section>
  );
}
