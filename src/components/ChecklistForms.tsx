import { PersonName } from "@/components/PersonName";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import {
  saveTemplate,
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
import { Textarea } from "./ui/textarea";
import { useChecklistDay } from "./ChecklistDay";
import { PRIORITY, SLOTS, slotOf, type Slot } from "@/lib/checklist";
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
  const day = useChecklistDay(form.store_id);
  const staff = day.data?.staff ?? [];
  const groups = [
    ...new Set(
      ["Vệ sinh", "Nguyên liệu", "Quầy bar", "Thu ngân", "Kiểm tra thiết bị"].concat(
        form.items.flatMap((i) => i.category ?? []),
      ),
    ),
  ];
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
          Nếu hôm nay chưa ai động vào checklist này thì áp dụng ngay hôm nay, còn không thì từ ngày
          mai. Các ngày đã làm vẫn giữ nguyên.
        </DialogDescription>
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            const parsed = templateInput.safeParse(form);
            if (!parsed.success) {
              setValidation("Nhập tên mẫu và ít nhất một việc, việc nào cũng cần có tên.");
              return;
            }
            mutation.mutate({ ...parsed.data, slot: slotOf(parsed.data) });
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
            <span>Checklist của ca nào</span>
            <select
              className={selectClass}
              value={slotOf(form)}
              onChange={(e) => setForm({ ...form, slot: e.target.value as Slot })}
            >
              {Object.entries(SLOTS).map(([k, v]) => (
                <option key={k} value={k}>
                  {v}
                </option>
              ))}
            </select>
            <span className="block text-xs text-muted-foreground">
              Đang dùng thì checklist tự mở mỗi ngày cho ca này.
            </span>
          </label>
          <label className="flex gap-2">
            <input
              type="checkbox"
              checked={form.is_active}
              onChange={(e) => setForm({ ...form, is_active: e.target.checked })}
            />
            Đang dùng mẫu này
          </label>
          {form.items.map((item, index) => (
            <fieldset key={item.id} className="space-y-3 rounded-lg border p-3">
              <legend className="px-1 text-sm">Việc {index + 1}</legend>
              <Input
                aria-label={`Nội dung việc ${index + 1}`}
                value={item.label}
                required
                onChange={(e) => update(item.id, { label: e.target.value })}
              />
              <Textarea
                aria-label={`Hướng dẫn việc ${index + 1}`}
                placeholder="Hướng dẫn cách làm (không bắt buộc)"
                maxLength={2000}
                value={item.guide ?? ""}
                onChange={(e) => update(item.id, { guide: e.target.value || undefined })}
              />
              <div className="grid gap-3 text-sm sm:grid-cols-2">
                <label className="space-y-1">
                  <span>Nhóm việc</span>
                  <Input
                    aria-label={`Nhóm việc ${index + 1}`}
                    list="checklist-groups"
                    maxLength={60}
                    placeholder="Ví dụ: Vệ sinh"
                    value={item.category ?? ""}
                    onChange={(e) => update(item.id, { category: e.target.value || undefined })}
                  />
                </label>
                <label className="space-y-1">
                  <span>Phải xong trước mấy giờ</span>
                  <Input
                    aria-label={`Hạn xong việc ${index + 1}`}
                    maxLength={20}
                    placeholder="Bỏ trống = cuối ca, ví dụ 15h30"
                    value={item.time ?? ""}
                    onChange={(e) => update(item.id, { time: e.target.value || undefined })}
                  />
                </label>
                <label className="space-y-1">
                  <span>Mức ưu tiên</span>
                  <select
                    aria-label={`Mức ưu tiên việc ${index + 1}`}
                    className={selectClass}
                    value={item.priority ?? "normal"}
                    onChange={(e) =>
                      update(item.id, { priority: e.target.value as keyof typeof PRIORITY })
                    }
                  >
                    {Object.entries(PRIORITY).map(([k, v]) => (
                      <option key={k} value={k}>
                        {v}
                      </option>
                    ))}
                  </select>
                </label>
                <label className="space-y-1">
                  <span>Người phụ trách</span>
                  <select
                    aria-label={`Người phụ trách việc ${index + 1}`}
                    className={selectClass}
                    value={item.assignee ?? ""}
                    onChange={(e) => update(item.id, { assignee: e.target.value || undefined })}
                  >
                    <option value="">Cả ca</option>
                    {item.assignee && !staff.some((s) => s.id === item.assignee) && (
                      <option value={item.assignee}>
                        {day.isPending ? "Đang tải…" : "Người đã nghỉ, hãy chọn lại"}
                      </option>
                    )}
                    {staff.map((s) => (
                      <option key={s.id} value={s.id}>
                        {s.name}
                      </option>
                    ))}
                  </select>
                </label>
              </div>
              <label className="flex items-start gap-2 text-sm">
                <input
                  type="checkbox"
                  className="mt-0.5 size-5 shrink-0"
                  checked={item.transferable ?? true}
                  onChange={(e) => update(item.id, { transferable: e.target.checked })}
                />
                <span>
                  Cho chuyển sang ca sau nếu chưa xong
                  <span className="block text-xs text-muted-foreground">
                    Bỏ tick với việc phải xong trong ca như chốt két, đóng cửa.
                  </span>
                </span>
              </label>
              <label className="flex items-start gap-2 text-sm">
                <input
                  type="checkbox"
                  className="mt-0.5 size-5 shrink-0"
                  checked={item.food ?? false}
                  onChange={(e) => update(item.id, { food: e.target.checked || undefined })}
                />
                <span>
                  Việc liên quan nguyên liệu
                  <span className="block text-xs text-muted-foreground">
                    Người làm phải xác nhận đúng định mức, SOP và hạn dùng.
                  </span>
                </span>
              </label>
              {item.food && (
                <div className="grid gap-3 text-sm sm:grid-cols-2">
                  <label className="space-y-1">
                    <span>Định mức, SOP</span>
                    <Input
                      aria-label={`Định mức việc ${index + 1}`}
                      maxLength={1000}
                      placeholder="Ví dụ: 500 g trà, 5 lít nước"
                      value={item.standard ?? ""}
                      onChange={(e) => update(item.id, { standard: e.target.value || undefined })}
                    />
                  </label>
                  <label className="space-y-1">
                    <span>Dùng được trong mấy giờ</span>
                    <Input
                      aria-label={`Số giờ dùng được việc ${index + 1}`}
                      type="number"
                      min={0.5}
                      max={2000}
                      step={0.5}
                      placeholder="Ví dụ: 24"
                      value={item.shelf_hours ?? ""}
                      onChange={(e) =>
                        update(item.id, {
                          shelf_hours: e.target.value ? Number(e.target.value) : undefined,
                        })
                      }
                    />
                  </label>
                </div>
              )}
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
                  Độ quan trọng (điểm)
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
                  Cần chụp ảnh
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
                  Xóa việc này
                </Button>
              </div>
            </fieldset>
          ))}
          <datalist id="checklist-groups">
            {groups.map((g) => (
              <option key={g} value={g} />
            ))}
          </datalist>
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
            Thêm việc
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
  const [noteOpen, setNoteOpen] = useState(!!response?.note);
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
  // One tap saves; the box goes back when the save is refused.
  const store = (change: { completed?: boolean; evidence_paths?: string[] }) =>
    mutation.mutate(
      {
        run_id: run.id,
        item_id: item.id,
        completed: change.completed ?? completed,
        note,
        evidence_paths: change.evidence_paths ?? paths,
      },
      {
        onSuccess: (r) => {
          if (!r.ok) setCompleted(response?.completed ?? false);
        },
      },
    );
  const needsPhoto = item.evidence_required && !paths.length;
  return (
    <article className="space-y-3 rounded-lg border p-4">
      {writable ? (
        <label className="flex min-h-11 cursor-pointer items-center gap-3">
          <input
            type="checkbox"
            aria-label={`Đã làm xong: ${item.label}`}
            className="size-6 shrink-0 accent-primary"
            checked={completed}
            disabled={mutation.isPending || (needsPhoto && !completed)}
            onChange={(e) => {
              setCompleted(e.target.checked);
              store({ completed: e.target.checked });
            }}
          />
          <span className="font-medium">
            {item.time ? `${item.time} · ` : ""}
            {item.label}
          </span>
        </label>
      ) : (
        <h3 className="font-medium">
          {item.time ? `${item.time} · ` : ""}
          {item.label}
        </h3>
      )}
      <p className="text-xs text-muted-foreground">
        {item.required ? "Bắt buộc" : "Không bắt buộc"}
        {` · ${item.weight ?? 2} điểm`}
        {item.evidence_required ? " · Cần chụp ảnh" : ""}
        {weekdayText(item.weekdays) ? ` · Chỉ làm ${weekdayText(item.weekdays)}` : ""}
      </p>
      {writable && needsPhoto && !completed && (
        <p className="text-sm text-amber-800">Tải ảnh lên trước, rồi mới đánh dấu xong được.</p>
      )}
      {response && (
        <p className="text-xs">
          {response.completed ? "Đã xong" : "Chưa xong"} · Người làm:{" "}
          <PersonName id={response.performed_by} /> ·{" "}
          {new Date(response.performed_at).toLocaleString("vi-VN")}
        </p>
      )}
      {!writable && (
        <p className="whitespace-pre-wrap text-sm">{response?.note || "Không có ghi chú."}</p>
      )}
      {writable && item.evidence_required && (
        <FileUpload
          kind="runs"
          id={run.id}
          onUploaded={(p) => {
            const next = [...paths, p];
            setPaths(next);
            store({ evidence_paths: next });
          }}
        />
      )}
      {paths.map((p) => (
        <PrivateFile key={p} path={p} />
      ))}
      <OperationError error={mutation.error} />
      {writable &&
        (noteOpen ? (
          <div className="space-y-2">
            <label className="block space-y-1 text-sm">
              <span>Ghi chú cho {item.label}</span>
              <textarea
                className="min-h-20 w-full rounded-md border bg-background p-2"
                maxLength={2000}
                value={note}
                onChange={(e) => setNote(e.target.value)}
              />
            </label>
            {!item.evidence_required && (
              <FileUpload
                kind="runs"
                id={run.id}
                onUploaded={(p) => {
                  const next = [...paths, p];
                  setPaths(next);
                  store({ evidence_paths: next });
                }}
              />
            )}
            <Button
              variant="outline"
              size="sm"
              disabled={mutation.isPending || note === (response?.note ?? "")}
              onClick={() => store({})}
            >
              Lưu ghi chú
            </Button>
          </div>
        ) : (
          <Button variant="ghost" size="sm" onClick={() => setNoteOpen(true)}>
            Thêm ghi chú hoặc ảnh
          </Button>
        ))}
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
    // Colleagues tick the same list: a fresh copy each minute and when coming back to the tab.
    refetchInterval: 60_000,
    refetchOnWindowFocus: true,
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
          {run
            ? `${run.template_snapshot.name}${run.shift && run.shift !== run.template_snapshot.name ? ` · ${run.shift}` : ""}`
            : "Checklist ca"}
        </DialogTitle>
        <DialogDescription>
          {run
            ? `${run.run_date.split("-").reverse().join("/")} · ${kinds[run.kind]} · ${run.status === "completed" ? "Đã xong" : "Đang làm"}`
            : "Đang tải…"}
        </DialogDescription>
        <p className="text-xs text-muted-foreground">
          Bấm vào ô là lưu ngay. Danh sách tự cập nhật mỗi phút.
        </p>
        <Button
          variant="outline"
          onClick={() => {
            void query.refetch();
          }}
        >
          Tải lại
        </Button>
        {query.isPending ? (
          <p role="status">Đang tải checklist…</p>
        ) : query.error ? (
          <OperationError error={query.error.message} />
        ) : (
          run && (
            <>
              <p className="text-sm">
                Đã xong {query.data.responses.filter((r) => r.completed).length}/
                {run.template_snapshot.items.length} việc
              </p>
              {run.template_snapshot.items.map((item) => {
                const response = query.data.responses.find((r) => r.item_id === item.id);
                return (
                  <ResponseEditor
                    key={`${item.id}:${response?.updated_at ?? response?.performed_at ?? "new"}`}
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
                  Nhân viên đánh dấu từng việc đã làm. Cuối ca, Trưởng ca hoặc Quản lý bấm đóng ca.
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
                  Đóng ca
                </Button>
              )}
              {run.status === "completed" && (
                <p role="status">
                  Ca đã đóng ·{" "}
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
