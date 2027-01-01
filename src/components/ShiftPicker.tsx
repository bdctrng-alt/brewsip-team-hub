import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { listChecklists } from "@/lib/operations.functions";
import type { Template } from "@/lib/operations";
import { weightLabel } from "@/lib/bonus-sheet";
import { SLOTS, shiftHas, slotKeys, type Slot } from "@/lib/checklist";
import { Button } from "./ui/button";

/** The lists in use at a store (the ones in use come first, so the first page holds them all). */
export function useTemplatesInUse(store: string, enabled = true) {
  const list = useServerFn(listChecklists);
  return useQuery({
    queryKey: ["v1-checklists", "in-use", store],
    queryFn: () => list({ data: { store } }),
    enabled,
    retry: false,
  }).data?.templates.filter((t) => t.is_active);
}

/** Ca sáng / Ca chiều / Ca tối to tick for one task; a shift that has the task, or has no list, cannot be ticked. */
export function ShiftPicker({
  templates,
  label,
  own,
  value,
  onChange,
}: {
  templates: Template[];
  label: string;
  /** The shift of the template being edited. */
  own?: Slot;
  value: Slot[];
  onChange: (slots: Slot[]) => void;
}) {
  return (
    <div className="grid grid-cols-3 gap-2">
      {slotKeys.map((s) => {
        const there = shiftHas(templates, s, label);
        const note =
          s === own ? "mẫu này" : !there.template ? "chưa có mẫu" : there.has ? "đã có" : "";
        const on = s === own || there.has || (!note && value.includes(s));
        return (
          <Button
            key={s}
            type="button"
            className="h-auto min-h-11 flex-col gap-0 px-1 py-1.5"
            variant={on ? "default" : "outline"}
            aria-pressed={on}
            disabled={!!note}
            onClick={() => onChange(on ? value.filter((x) => x !== s) : [...value, s])}
          >
            {SLOTS[s]}
            {note && <span className="text-xs font-normal">{note}</span>}
          </Button>
        );
      })}
    </div>
  );
}

export function LevelPicker({
  value,
  levels,
  onChange,
}: {
  value: number;
  /** Points per level, when they are known. */
  levels?: number[] | null | undefined;
  onChange: (weight: number) => void;
}) {
  return (
    <div className="grid grid-cols-3 gap-2">
      {[1, 2, 3].map((w) => (
        <Button
          key={w}
          type="button"
          className="h-11 px-2"
          variant={value === w ? "default" : "outline"}
          aria-pressed={value === w}
          onClick={() => onChange(w)}
        >
          {weightLabel[w]}
          {levels ? ` −${levels[w - 1]}` : ""}
        </Button>
      ))}
    </div>
  );
}
