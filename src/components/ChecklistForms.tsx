import { useEffect, useRef, useState, type ReactNode } from "react";
import { useServerFn } from "@tanstack/react-start";
import { ArrowDown, ArrowUp, ChevronDown, Plus, Trash2 } from "lucide-react";
import { addTasksToShifts, saveTemplate } from "@/lib/operations.functions";
import {
  WEEKDAYS,
  templateInput,
  type Template,
  type TemplateInput,
  type ChecklistItem,
} from "@/lib/operations";
import { Dialog, DialogContent, DialogTitle, DialogDescription } from "./ui/dialog";
import { Input } from "./ui/input";
import { Textarea } from "./ui/textarea";
import { useChecklistDay } from "./ChecklistDay";
import { PRIORITY, SLOTS, itemNotes, shiftHas, slotOf, type Slot } from "@/lib/checklist";
import { Button } from "./ui/button";
import { OperationError, useOperationalWrite } from "./OperationalUI";
import { LevelBadge } from "./LevelBadge";
import { LevelPicker, ShiftPicker, useTemplatesInUse } from "./ShiftPicker";
const selectClass = "h-11 w-full rounded-md border bg-background px-3 text-base sm:text-sm";

function Tick({
  checked,
  onChange,
  title,
  note,
}: {
  checked: boolean;
  onChange: (on: boolean) => void;
  title: string;
  note?: ReactNode;
}) {
  return (
    <label className="flex min-h-11 cursor-pointer items-start gap-3 py-2.5">
      <input
        type="checkbox"
        className="mt-0.5 size-5 shrink-0 accent-primary"
        aria-label={title}
        checked={checked}
        onChange={(e) => onChange(e.target.checked)}
      />
      <span>
        {title}
        {note && <span className="block text-sm text-muted-foreground">{note}</span>}
      </span>
    </label>
  );
}

/** One line per task; only the task being changed is open (Owner 2027-01-01: "rất khó nhìn"). */
export function TemplateForm({
  template,
  storeId,
  storeName,
  onClose,
}: {
  template: Template | null;
  storeId: string;
  storeName?: string | undefined;
  onClose: () => void;
}) {
  const [form, setForm] = useState<TemplateInput>(
    template
      ? {
          ...template,
          expected_version: template.version,
          // Tasks have no hour any more: due by the end of their shift.
          items: template.items.map(({ time: _, ...i }) => i),
        }
      : { store_id: storeId, name: "", kind: "shift", is_active: true, items: [] },
  );
  const [start] = useState(form);
  const [openId, setOpenId] = useState<string>();
  const [leaving, setLeaving] = useState(false);
  const [validation, setValidation] = useState("");
  const row = useRef<HTMLLIElement>(null);
  const day = useChecklistDay(form.store_id);
  const staff = day.data?.staff ?? [];
  const levels = day.data?.report_rules?.levels;
  const groups = [
    ...new Set(
      ["Vệ sinh", "Nguyên liệu", "Quầy bar", "Thu ngân", "Kiểm tra thiết bị"].concat(
        form.items.flatMap((i) => i.category ?? []),
      ),
    ),
  ];
  // Two templates on for one shift: staff would get two lists, so say it before it is saved.
  const others = useTemplatesInUse(form.store_id, form.is_active)?.filter(
    (t) => t.id !== template?.id,
  );
  const inUse = others?.find((t) => slotOf(t) === slotOf(form));
  /** Other shifts ticked for a task; they get it when the form is saved. */
  const [shared, setShared] = useState<Record<string, Slot[]>>({});
  const addsOf = (item: ChecklistItem) =>
    form.is_active
      ? (shared[item.id] ?? []).filter((s) => {
          const there = shiftHas(others ?? [], s, item.label);
          return s !== slotOf(form) && there.template && !there.has;
        })
      : [];
  const save = useServerFn(saveTemplate);
  const share = useServerFn(addTasksToShifts);
  const mutation = useOperationalWrite(async (data: TemplateInput) => {
    const adds = data.items.flatMap((item) => addsOf(item).map((slot) => ({ slot, item })));
    // First the other shifts: sent again after an error, they get nothing twice.
    if (adds.length) await share({ data: { store_id: data.store_id, adds } });
    return save({ data });
  }, onClose);
  // The task that was open above closes, so the one just tapped would jump off the screen.
  useEffect(() => {
    if (openId) row.current?.scrollIntoView?.({ block: "nearest" });
  }, [openId]);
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
  function add() {
    const id = crypto.randomUUID();
    setForm({
      ...form,
      items: [...form.items, { id, label: "", required: true, evidence_required: false }],
    });
    setOpenId(id);
  }
  function close() {
    if (mutation.isPending) return;
    if ((form === start && !form.items.some((i) => addsOf(i).length)) || leaving) onClose();
    else setLeaving(true);
  }
  function submit() {
    setLeaving(false);
    setValidation("");
    const unnamed = form.items.find((i) => !i.label.trim());
    if (unnamed) {
      setOpenId(unnamed.id);
      setValidation(`Việc ${form.items.indexOf(unnamed) + 1} chưa có tên.`);
      return;
    }
    const parsed = templateInput.safeParse(form);
    if (!parsed.success) {
      setValidation(
        !form.name.trim()
          ? "Nhập tên mẫu checklist."
          : !form.items.length
            ? "Thêm ít nhất một việc."
            : "Có ô nhập chưa đúng, hãy xem lại.",
      );
      return;
    }
    const end = day.data?.slots.find((s) => s.slot === slotOf(parsed.data))?.end;
    const late = parsed.data.items.find((i) => i.open_from && end && i.open_from >= end);
    if (late) {
      setOpenId(late.id);
      setValidation(`Việc “${late.label}”: giờ được làm phải trước khi hết ca (${end}).`);
      return;
    }
    mutation.mutate({ ...parsed.data, slot: slotOf(parsed.data) });
  }
  return (
    <Dialog
      open
      onOpenChange={(o) => {
        if (!o) close();
      }}
    >
      <DialogContent
        className="flex h-dvh max-h-dvh flex-col gap-0 overflow-hidden border-0 p-0 outline-none sm:h-auto sm:max-h-[90vh] sm:max-w-2xl sm:border"
        onInteractOutside={(e) => e.preventDefault()}
        // No keyboard over the list as soon as the form opens on a phone.
        onOpenAutoFocus={(e) => {
          e.preventDefault();
          (e.currentTarget as HTMLElement).focus();
        }}
      >
        <div className="border-b px-4 py-3 pr-12">
          <DialogTitle>{template ? "Sửa mẫu checklist" : "Thêm mẫu checklist"}</DialogTitle>
          {storeName && <p className="text-sm text-muted-foreground">{storeName}</p>}
          <DialogDescription className="sr-only">
            Chạm vào một việc để sửa, xong thì bấm Lưu.
          </DialogDescription>
        </div>
        <form
          noValidate
          className="flex min-h-0 flex-1 flex-col"
          onSubmit={(e) => {
            e.preventDefault();
            submit();
          }}
        >
          <div className="min-h-0 flex-1 space-y-5 overflow-y-auto px-4 py-4">
            <section className="space-y-3">
              <div className="grid gap-3 sm:grid-cols-2">
                <label className="block space-y-1">
                  <span className="text-sm font-medium">Tên mẫu</span>
                  <Input
                    className="h-11"
                    maxLength={200}
                    value={form.name}
                    onChange={(e) => setForm({ ...form, name: e.target.value })}
                  />
                </label>
                <label className="block space-y-1">
                  <span className="text-sm font-medium">Dùng cho</span>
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
                </label>
              </div>
              <Tick
                checked={form.is_active}
                onChange={(is_active) => setForm({ ...form, is_active })}
                title="Đang dùng mẫu này"
                note={
                  form.is_active
                    ? "Checklist tự mở mỗi ngày cho ca này."
                    : "Checklist không mở nữa. Lưu xong, nút Xóa mẫu hiện ngoài danh sách."
                }
              />
              {form.is_active && inUse && (
                <p role="alert" className="rounded-lg bg-amber-100 p-3 text-sm text-amber-900">
                  {SLOTS[slotOf(form)]} của quán này đang dùng mẫu “{inUse.name}” (
                  {inUse.items.length} việc). Muốn thay thì vào mẫu đó bỏ tick Đang dùng trước, để
                  ca không có hai checklist.
                </p>
              )}
            </section>
            <section>
              <h3 className="font-semibold">Các việc ({form.items.length})</h3>
              {!!form.items.length && (
                <p className="text-sm text-muted-foreground">Chạm vào một việc để sửa.</p>
              )}
              <ol className="mt-2 divide-y overflow-hidden rounded-xl border empty:hidden">
                {form.items.map((item, index) => {
                  const open = item.id === openId;
                  const notes = itemNotes(item);
                  const person = staff.find((s) => s.id === item.assignee)?.name;
                  if (person) notes.push(person);
                  const adds = addsOf(item);
                  if (adds.length)
                    notes.push(`Thêm vào ${adds.map((s) => SLOTS[s].toLowerCase()).join(", ")}`);
                  return (
                    <li key={item.id} ref={open ? row : undefined}>
                      <button
                        type="button"
                        aria-expanded={open}
                        className={`flex min-h-14 w-full cursor-pointer items-center gap-3 px-3 py-2.5 text-left ${open ? "bg-secondary" : "bg-card hover:bg-muted"}`}
                        onClick={() => setOpenId(open ? undefined : item.id)}
                      >
                        <span className="w-6 shrink-0 text-center text-sm text-muted-foreground">
                          {index + 1}
                        </span>
                        <span className="min-w-0 flex-1">
                          <span className="block break-words font-medium">
                            {item.label || "Việc mới"}
                          </span>
                          {!!notes.length && (
                            <span className="block text-sm text-muted-foreground">
                              {notes.join(" · ")}
                            </span>
                          )}
                        </span>
                        <LevelBadge weight={item.weight} />
                        <ChevronDown
                          aria-hidden
                          className={`size-4 shrink-0 text-muted-foreground ${open ? "rotate-180" : ""}`}
                        />
                      </button>
                      {open && (
                        <div className="space-y-4 border-t bg-card p-4">
                          <label className="block space-y-1">
                            <span className="text-sm font-medium">Tên việc</span>
                            <Input
                              className="h-11"
                              maxLength={500}
                              autoFocus={!item.label}
                              placeholder="Ví dụ: Lau kính"
                              value={item.label}
                              onChange={(e) => update(item.id, { label: e.target.value })}
                            />
                          </label>
                          {form.is_active && others && (
                            <fieldset>
                              <legend className="mb-1 text-sm font-medium">
                                Ca nào cũng làm việc này? Chọn thêm ca
                              </legend>
                              <ShiftPicker
                                templates={others}
                                label={item.label}
                                own={slotOf(form)}
                                value={adds}
                                onChange={(v) => setShared({ ...shared, [item.id]: v })}
                              />
                              {!!adds.length && (
                                <p className="mt-1 text-sm text-muted-foreground">
                                  Bấm Lưu là việc này vào cuối mẫu của các ca đã chọn, cùng mức việc
                                  và tùy chọn, trừ người phụ trách và giờ được làm.
                                </p>
                              )}
                            </fieldset>
                          )}
                          <fieldset>
                            <legend className="mb-1 text-sm font-medium">
                              Mức việc{levels ? " (điểm trừ khi bị tính lỗi)" : ""}
                            </legend>
                            <LevelPicker
                              value={item.weight ?? 2}
                              levels={levels}
                              onChange={(weight) => update(item.id, { weight })}
                            />
                          </fieldset>
                          <fieldset>
                            <legend className="mb-1 text-sm font-medium">
                              Làm vào thứ mấy{" "}
                              <span className="font-normal text-muted-foreground">
                                {item.weekdays?.length
                                  ? "(chỉ các ngày đã chọn)"
                                  : "(chưa chọn = ngày nào cũng làm)"}
                              </span>
                            </legend>
                            <div className="grid grid-cols-7 gap-1">
                              {WEEKDAYS.map(([d, text]) => {
                                const on = item.weekdays?.includes(d) ?? false;
                                return (
                                  <Button
                                    key={d}
                                    type="button"
                                    className="h-11 px-0"
                                    variant={on ? "default" : "outline"}
                                    aria-pressed={on}
                                    onClick={() => {
                                      const rest = (item.weekdays ?? []).filter((x) => x !== d);
                                      const next = on ? rest : [...rest, d].sort();
                                      update(item.id, {
                                        weekdays: next.length ? next : undefined,
                                      });
                                    }}
                                  >
                                    {text}
                                  </Button>
                                );
                              })}
                            </div>
                          </fieldset>
                          <div className="divide-y rounded-lg border px-3">
                            <Tick
                              checked={item.evidence_required}
                              onChange={(evidence_required) =>
                                update(item.id, { evidence_required })
                              }
                              title="Cần chụp ảnh"
                            />
                            <Tick
                              checked={item.transferable ?? true}
                              onChange={(transferable) => update(item.id, { transferable })}
                              title="Chưa xong thì chuyển sang ca sau"
                              note="Bỏ tick với việc phải xong trong ca, như chốt két."
                            />
                            <div>
                              <Tick
                                checked={item.no_early ?? false}
                                onChange={(on) =>
                                  update(item.id, {
                                    no_early: on || undefined,
                                    open_from: undefined,
                                  })
                                }
                                title="Không cho làm trước"
                                note="Đến ca mới tick được, như kiểm két."
                              />
                              {item.no_early && (
                                <label className="block space-y-1 pb-3 pl-8 text-sm">
                                  <span>Từ mấy giờ (bỏ trống = từ đầu ca)</span>
                                  <Input
                                    type="time"
                                    className="h-11 w-36"
                                    value={item.open_from ?? ""}
                                    onChange={(e) =>
                                      update(item.id, { open_from: e.target.value || undefined })
                                    }
                                  />
                                </label>
                              )}
                            </div>
                          </div>
                          <details className="group rounded-lg border">
                            <summary className="flex min-h-11 cursor-pointer list-none items-center gap-2 px-3 [&::-webkit-details-marker]:hidden">
                              <span className="flex-1 py-2">
                                Thêm tùy chọn
                                <span className="block text-sm text-muted-foreground">
                                  Hướng dẫn, người phụ trách, nhóm việc, ưu tiên
                                </span>
                              </span>
                              <ChevronDown
                                aria-hidden
                                className="size-4 shrink-0 text-muted-foreground group-open:rotate-180"
                              />
                            </summary>
                            <div className="space-y-3 border-t p-3">
                              <label className="block space-y-1">
                                <span className="text-sm font-medium">Hướng dẫn cách làm</span>
                                <Textarea
                                  maxLength={2000}
                                  value={item.guide ?? ""}
                                  onChange={(e) =>
                                    update(item.id, { guide: e.target.value || undefined })
                                  }
                                />
                              </label>
                              <label className="block space-y-1">
                                <span className="text-sm font-medium">Người phụ trách</span>
                                <select
                                  className={selectClass}
                                  value={item.assignee ?? ""}
                                  onChange={(e) =>
                                    update(item.id, { assignee: e.target.value || undefined })
                                  }
                                >
                                  <option value="">Cả ca</option>
                                  {item.assignee && !person && (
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
                              <div className="grid grid-cols-2 gap-3">
                                <label className="space-y-1">
                                  <span className="text-sm font-medium">Nhóm việc</span>
                                  <Input
                                    className="h-11"
                                    list="checklist-groups"
                                    maxLength={60}
                                    placeholder="Ví dụ: Vệ sinh"
                                    value={item.category ?? ""}
                                    onChange={(e) =>
                                      update(item.id, { category: e.target.value || undefined })
                                    }
                                  />
                                </label>
                                <label className="space-y-1">
                                  <span className="text-sm font-medium">Ưu tiên</span>
                                  <select
                                    className={selectClass}
                                    value={item.priority ?? "normal"}
                                    onChange={(e) =>
                                      update(item.id, {
                                        priority: e.target.value as keyof typeof PRIORITY,
                                      })
                                    }
                                  >
                                    {Object.entries(PRIORITY).map(([k, v]) => (
                                      <option key={k} value={k}>
                                        {v}
                                      </option>
                                    ))}
                                  </select>
                                </label>
                              </div>
                              <Tick
                                checked={item.food ?? false}
                                onChange={(on) => update(item.id, { food: on || undefined })}
                                title="Việc liên quan nguyên liệu"
                                note="Người làm phải xác nhận đúng định mức, SOP và hạn dùng."
                              />
                              {item.food && (
                                <div className="grid gap-3 sm:grid-cols-2">
                                  <label className="space-y-1">
                                    <span className="text-sm font-medium">Định mức, SOP</span>
                                    <Input
                                      className="h-11"
                                      maxLength={1000}
                                      placeholder="Ví dụ: 500 g trà, 5 lít nước"
                                      value={item.standard ?? ""}
                                      onChange={(e) =>
                                        update(item.id, { standard: e.target.value || undefined })
                                      }
                                    />
                                  </label>
                                  <label className="space-y-1">
                                    <span className="text-sm font-medium">
                                      Dùng được trong mấy giờ
                                    </span>
                                    <Input
                                      className="h-11"
                                      type="number"
                                      min={0.5}
                                      max={2000}
                                      step={0.5}
                                      placeholder="Ví dụ: 24"
                                      value={item.shelf_hours ?? ""}
                                      onChange={(e) =>
                                        update(item.id, {
                                          shelf_hours: e.target.value
                                            ? Number(e.target.value)
                                            : undefined,
                                        })
                                      }
                                    />
                                  </label>
                                </div>
                              )}
                            </div>
                          </details>
                          <div className="flex gap-2">
                            <Button
                              type="button"
                              variant="outline"
                              className="h-11"
                              disabled={index === 0}
                              onClick={() => move(index, -1)}
                            >
                              <ArrowUp aria-hidden /> Lên
                            </Button>
                            <Button
                              type="button"
                              variant="outline"
                              className="h-11"
                              disabled={index === form.items.length - 1}
                              onClick={() => move(index, 1)}
                            >
                              <ArrowDown aria-hidden /> Xuống
                            </Button>
                            <Button
                              type="button"
                              variant="ghost"
                              className="ml-auto h-11 text-destructive"
                              onClick={() =>
                                setForm({
                                  ...form,
                                  items: form.items.filter((i) => i.id !== item.id),
                                })
                              }
                            >
                              <Trash2 aria-hidden /> Xóa việc
                            </Button>
                          </div>
                        </div>
                      )}
                    </li>
                  );
                })}
              </ol>
              <datalist id="checklist-groups">
                {groups.map((g) => (
                  <option key={g} value={g} />
                ))}
              </datalist>
              <Button type="button" variant="outline" className="mt-3 h-11 w-full" onClick={add}>
                <Plus aria-hidden /> Thêm việc
              </Button>
            </section>
            <p className="text-sm text-muted-foreground">
              Nếu hôm nay chưa ai động vào checklist này thì áp dụng ngay hôm nay, còn không thì từ
              ngày mai. Các ngày đã làm vẫn giữ nguyên.
            </p>
          </div>
          <div className="space-y-2 border-t bg-background px-4 pt-3 pb-[calc(0.75rem+env(safe-area-inset-bottom))]">
            <OperationError error={validation || mutation.error} />
            {leaving && (
              <p role="alert" className="text-sm font-medium">
                Bạn chưa lưu thay đổi.
              </p>
            )}
            <div className="flex gap-2">
              <Button type="button" variant="outline" className="h-11" onClick={close}>
                {leaving ? "Bỏ thay đổi" : "Đóng"}
              </Button>
              <Button className="h-11 flex-1" disabled={mutation.isPending}>
                {mutation.isPending ? "Đang lưu…" : "Lưu mẫu checklist"}
              </Button>
            </div>
          </div>
        </form>
      </DialogContent>
    </Dialog>
  );
}
