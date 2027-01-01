import { ChevronDown } from "lucide-react";
import { SLOTS, itemNotes, slotOf } from "@/lib/checklist";
import type { Template } from "@/lib/operations";
import { LevelBadge } from "./LevelBadge";

/** A template in the list: name, shift, in use or not; the tasks behind one tap. */
export function TemplateSummary({ t, storeName }: { t: Template; storeName: string | undefined }) {
  return (
    <>
      <div className="flex items-start justify-between gap-3">
        <div>
          <h2 className="font-semibold">{t.name}</h2>
          <p className="text-sm text-muted-foreground">
            {storeName} · {SLOTS[slotOf(t)]}
          </p>
        </div>
        <span
          className={`shrink-0 rounded-full px-2 py-0.5 text-xs font-medium ${t.is_active ? "bg-emerald-100 text-emerald-900" : "bg-muted text-muted-foreground"}`}
        >
          {t.is_active ? "Đang dùng" : "Ngừng dùng"}
        </span>
      </div>
      <details className="group">
        <summary className="flex min-h-11 cursor-pointer list-none items-center gap-1.5 text-primary [&::-webkit-details-marker]:hidden">
          Xem {t.items.length} việc
          <ChevronDown aria-hidden className="size-4 group-open:rotate-180" />
        </summary>
        <ol className="divide-y text-sm">
          {t.items.map((i, n) => (
            <li key={i.id} className="flex items-center gap-3 py-2">
              <span className="w-5 shrink-0 text-center text-muted-foreground">{n + 1}</span>
              <span className="min-w-0 flex-1">
                {i.label}
                {!!itemNotes(i).length && (
                  <span className="block text-muted-foreground">{itemNotes(i).join(" · ")}</span>
                )}
              </span>
              <LevelBadge weight={i.weight} />
            </li>
          ))}
        </ol>
      </details>
    </>
  );
}
