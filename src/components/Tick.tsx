import type { ReactNode } from "react";

/** A tick box with a line of explanation, big enough for a thumb. */
export function Tick({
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
