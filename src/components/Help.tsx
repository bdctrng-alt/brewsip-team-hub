import type { ReactNode } from "react";
import { ChevronDown, CircleHelp } from "lucide-react";

/**
 * Explanations sit behind one line, so that a page opens on what there is to do and not on how it
 * works (Owner 2026-12-31: "dễ nhìn, dễ hiểu nhất có thể").
 */
export function Help({ title, children }: { title: string; children: ReactNode }) {
  return (
    <details className="group text-sm">
      <summary className="inline-flex min-h-10 cursor-pointer list-none items-center gap-1.5 text-primary [&::-webkit-details-marker]:hidden">
        <CircleHelp aria-hidden className="size-4" />
        {title}
        <ChevronDown
          aria-hidden
          className="size-4 transition-transform group-open:rotate-180 motion-reduce:transition-none"
        />
      </summary>
      <div className="mb-2 max-w-2xl space-y-2 rounded-lg bg-muted p-3 leading-relaxed">
        {children}
      </div>
    </details>
  );
}

/** Things used once in a while (settings, old entries): a closed card with its name on it. */
export function FoldCard({
  title,
  note,
  open,
  children,
}: {
  title: ReactNode;
  note?: ReactNode;
  open?: boolean;
  children: ReactNode;
}) {
  return (
    <details className="group rounded-xl border bg-card" open={open}>
      <summary className="flex min-h-14 cursor-pointer list-none items-center gap-3 px-4 py-2 [&::-webkit-details-marker]:hidden">
        <span className="min-w-0 flex-1">
          <span className="block font-semibold">{title}</span>
          {note && <span className="block text-sm text-muted-foreground">{note}</span>}
        </span>
        <ChevronDown
          aria-hidden
          className="size-4 shrink-0 text-muted-foreground transition-transform group-open:rotate-180 motion-reduce:transition-none"
        />
      </summary>
      <div className="px-4 pb-4">{children}</div>
    </details>
  );
}
