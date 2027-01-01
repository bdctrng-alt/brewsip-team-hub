import { weightLabel } from "@/lib/bonus-sheet";

const tone: Record<number, string> = {
  1: "bg-muted text-muted-foreground",
  2: "bg-secondary text-secondary-foreground",
  3: "bg-amber-100 text-amber-900",
};
/** Nhẹ / Vừa / Nặng of a checklist task; nothing chosen counts as Vừa. */
export function LevelBadge({ weight = 2 }: { weight?: number | undefined }) {
  return (
    <span className={`shrink-0 rounded-full px-2 py-0.5 text-xs font-medium ${tone[weight]}`}>
      {weightLabel[weight]}
    </span>
  );
}
