/**
 * Owner 2026-12-26: tapping a notice goes to the very thing to handle, not just to its page.
 * The page marks it with data-jump="key" (several keys separated by spaces); jumpTo waits until it
 * is loaded, scrolls to it and outlines it for a few seconds (styles.css, [data-jumped]).
 */
const TICK = 100;
const WAIT = 15_000;
/** Cards above may still load and push it away: keep it in place this long, unless the person scrolls. */
const HOLD = 2_000;
const SHOW = 6_000;

let fading: ReturnType<typeof setTimeout> | undefined;
const clearOutline = () => {
  clearTimeout(fading);
  document.querySelectorAll("[data-jumped]").forEach((el) => el.removeAttribute("data-jumped"));
};
let current: { key: string; stop: () => void } | null = null;

/** True while a jump to this key is still looking for it or holding it in place. */
export const isJumping = (key: string) => current?.key === key;

export function jumpTo(key: string) {
  current?.stop();
  clearOutline(); // only the newest one is outlined
  const started = Date.now();
  let found = 0;
  let top: number | null = null;
  let marked: Element | null = null;
  const events = ["wheel", "touchstart", "pointerdown", "keydown"] as const;
  const stop = () => {
    clearInterval(timer);
    events.forEach((e) => window.removeEventListener(e, release));
    if (current?.stop === stop) current = null;
    clearTimeout(fading);
    fading = setTimeout(clearOutline, SHOW);
  };
  // The person takes over: once it is found, any touch or scroll of theirs ends the holding.
  const release = () => {
    if (found) stop();
  };
  const tick = () => {
    const now = Date.now();
    if (found ? now - found > HOLD : now - started > WAIT) return stop();
    const el = document.querySelector(`[data-jump~="${key}"]`);
    if (!el) return;
    if (!found) found = now;
    const fold = el.closest("details");
    if (fold && !fold.open) fold.open = true;
    if (el !== marked) {
      clearOutline();
      el.setAttribute("data-jumped", "");
      marked = el;
      top = null;
    }
    if (top === null || Math.abs(el.getBoundingClientRect().top - top) > 4) {
      el.scrollIntoView?.({ block: "start" });
      top = el.getBoundingClientRect().top;
    }
  };
  const timer = setInterval(tick, TICK);
  current = { key, stop };
  events.forEach((e) => window.addEventListener(e, release, { passive: true }));
}
