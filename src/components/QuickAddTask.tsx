import { useRef, useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { addTasksToShifts } from "@/lib/operations.functions";
import { SLOTS, shiftHas, slotKeys, type Slot } from "@/lib/checklist";
import { useChecklistDay } from "./ChecklistDay";
import { OperationError, useOperationalWrite } from "./OperationalUI";
import { Tick } from "./Tick";
import { LevelPicker, ShiftPicker, useTemplatesInUse } from "./ShiftPicker";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";

/** "Thêm việc" outside the templates (Owner 2027-01-01): name it, tick the shifts, done; stays open for the next one. */
export function QuickAddTask({
  storeId,
  storeName,
  onClose,
}: {
  storeId: string;
  storeName: string | undefined;
  onClose: () => void;
}) {
  const [label, setLabel] = useState("");
  const [picked, setPicked] = useState<Slot[]>([]);
  const [weight, setWeight] = useState(2);
  const [inShift, setInShift] = useState(false);
  const [noEarly, setNoEarly] = useState(false);
  const [first, setFirst] = useState(false);
  const [added, setAdded] = useState("");
  const input = useRef<HTMLInputElement>(null);
  const templates = useTemplatesInUse(storeId);
  const levels = useChecklistDay(storeId).data?.report_rules?.levels;
  const name = label.trim();
  // In the order of the day, without the shifts that turned out to have the task already.
  const slots = slotKeys.filter((s) => {
    const there = shiftHas(templates ?? [], s, label);
    return picked.includes(s) && there.template && !there.has;
  });
  const names = slots.map((s) => SLOTS[s].toLowerCase()).join(", ");
  const add = useServerFn(addTasksToShifts);
  const save = useOperationalWrite(
    () => {
      const item = {
        label: name,
        weight,
        required: true,
        evidence_required: false,
        ...(inShift ? { transferable: false } : {}),
        ...(noEarly ? { no_early: true } : {}),
        ...(first ? { priority: "high" as const } : {}),
      };
      return add({
        data: {
          store_id: storeId,
          adds: slots.map((slot) => ({ slot, item: { ...item, id: crypto.randomUUID() } })),
        },
      });
    },
    () => {
      setAdded(`Đã thêm “${name}” vào ${names}.`);
      setLabel("");
      setWeight(2);
      setInShift(false);
      setNoEarly(false);
      setFirst(false);
      input.current?.focus();
    },
  );
  return (
    <Dialog open onOpenChange={(o) => !o && !save.isPending && onClose()}>
      <DialogContent className="max-h-dvh overflow-y-auto">
        <div>
          <DialogTitle>Thêm việc</DialogTitle>
          <DialogDescription>{storeName}</DialogDescription>
        </div>
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            if (name && slots.length && !save.isPending) save.mutate(undefined);
          }}
        >
          {added && (
            <p role="status" className="rounded-lg bg-emerald-100 p-3 text-sm text-emerald-900">
              {added} Gõ tiếp để thêm việc khác.
            </p>
          )}
          <label className="block space-y-1">
            <span className="text-sm font-medium">Tên việc</span>
            <Input
              ref={input}
              className="h-11"
              maxLength={500}
              placeholder="Ví dụ: Bật nhạc"
              value={label}
              onChange={(e) => setLabel(e.target.value)}
            />
          </label>
          <fieldset>
            <legend className="mb-1 text-sm font-medium">Làm ở ca nào (chọn được nhiều ca)</legend>
            {templates ? (
              <ShiftPicker
                templates={templates}
                label={label}
                value={picked}
                onChange={setPicked}
              />
            ) : (
              <p className="text-sm text-muted-foreground">Đang tải các mẫu…</p>
            )}
          </fieldset>
          <fieldset>
            <legend className="mb-1 text-sm font-medium">
              Mức việc{levels ? " (điểm trừ khi bị tính lỗi)" : ""}
            </legend>
            <LevelPicker value={weight} levels={levels} onChange={setWeight} />
          </fieldset>
          <div className="divide-y rounded-lg border px-3">
            <Tick
              checked={inShift}
              onChange={setInShift}
              title="Phải xong trong ca"
              note="Chưa xong thì không chuyển sang ca sau."
            />
            <Tick
              checked={noEarly}
              onChange={setNoEarly}
              title="Không cho làm trước"
              note="Đến ca mới tick được, ca trước không làm hộ."
            />
            <Tick
              checked={first}
              onChange={setFirst}
              title="Ưu tiên cao"
              note="Hiện lên đầu danh sách của nhân viên."
            />
          </div>
          <p className="text-sm text-muted-foreground">
            Việc vào cuối mẫu của từng ca. Cần đổi thứ tự, chụp ảnh hay chọn thứ thì bấm Sửa mẫu.
          </p>
          <OperationError error={save.error} />
          <div className="flex gap-2">
            <Button
              type="button"
              variant="outline"
              className="h-11"
              disabled={save.isPending}
              onClick={onClose}
            >
              Đóng
            </Button>
            <Button
              className="h-11 min-w-0 flex-1"
              disabled={!name || !slots.length || save.isPending}
            >
              {save.isPending
                ? "Đang thêm…"
                : slots.length
                  ? `Thêm vào ${slots.length} ca`
                  : "Thêm việc"}
            </Button>
          </div>
        </form>
      </DialogContent>
    </Dialog>
  );
}
