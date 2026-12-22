import { Button } from "./ui/button";

/** A box that failed to load says so, instead of looking like there is nothing to show. */
export function LoadError({ text, onRetry }: { text: string; onRetry: () => void }) {
  return (
    <section
      role="alert"
      className="mb-5 flex flex-wrap items-center gap-3 rounded-xl border border-red-300 bg-red-50 p-4 text-sm text-red-900"
    >
      <span>{text}</span>
      <Button size="sm" variant="outline" onClick={onRetry}>
        Thử lại
      </Button>
    </section>
  );
}
