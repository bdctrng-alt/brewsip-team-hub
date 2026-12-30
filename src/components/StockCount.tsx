import { useRef, useState, type KeyboardEvent } from "react";
import { flushSync } from "react-dom";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { OperationError } from "./OperationalUI";
import { MyCount } from "./StockMyCount";
import { CARD, STOCK } from "./StockQuick";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import { hm } from "@/lib/checklist";
import {
  countLines,
  notCounted,
  entryHint,
  entryState,
  countBlocks,
  inParts,
  isMeasured,
  isWeighed,
  mustWeigh,
  notMade,
  num,
  parseQty,
  plain,
  stepped,
  type CountDraft,
  type CountEntry,
  type Item,
  type StockDay,
} from "@/lib/stock";
import { sendCount } from "@/lib/stock.functions";

const EMPTY: CountEntry = { qty: "", sub: "" };
type Saved = { id: string; draft: CountDraft };

/** Numbers typed so far stay on this phone, so a locked screen or a lost connection loses nothing. */
function useDraft(store: string, date: string) {
  const { access } = useAuth();
  const key = `brewsip.kiem-hang.${access?.userId}.${store}.${date}`;
  const [saved, setSaved] = useState<Saved>(() => {
    try {
      const s = JSON.parse(window.localStorage.getItem(key) ?? "") as Saved;
      if (s.id && s.draft) return s;
    } catch {
      // Nothing kept yet, or private mode.
    }
    return { id: crypto.randomUUID(), draft: {} };
  });
  const write = (s: Saved | null) => {
    try {
      if (s) window.localStorage.setItem(key, JSON.stringify(s));
      else window.localStorage.removeItem(key);
    } catch {
      // Private mode: the numbers last until the page is closed.
    }
  };
  return {
    ...saved,
    set: (item: string, e: CountEntry) => {
      const next = { ...saved, draft: { ...saved.draft, [item]: e } };
      setSaved(next);
      write(next);
    },
    clear: () => write(null),
  };
}

export function StockCount({
  store,
  d,
  onLate,
}: {
  store: string;
  d: StockDay;
  onLate: () => void;
}) {
  if (d.count) {
    const blank = d.count.mine ? notCounted(d).length : 0;
    return (
      <section className={CARD}>
        <h2 className="text-lg font-semibold text-green-800">
          {blank ? `Đã gửi, còn ${blank} món chưa kiểm` : "Đã gửi kiểm hàng hôm nay"}
        </h2>
        <p className="mt-1 text-sm">
          {d.count.by} gửi lúc {hm(d.count.at)}, {d.count.lines} món.{" "}
          {d.count.mine
            ? "Bấm vào món để điền thêm hoặc sửa, được đến khi bạn Ra ca."
            : "Cần sửa thì nhờ quản lý."}
        </p>
        {d.count.mine && (
          <div className="mt-3">
            <MyCount d={d} />
          </div>
        )}
      </section>
    );
  }
  return <CountForm key={`${store}${d.count_day}`} store={store} d={d} onLate={onLate} />;
}

function CountForm({ store, d, onLate }: { store: string; d: StockDay; onLate: () => void }) {
  const items = d.items.filter((i) => i.due);
  const { id, draft, set, clear } = useDraft(store, d.count_day);
  const [check, setCheck] = useState<string[]>([]);
  const [tried, setTried] = useState(false);
  // Asked once: made items that nobody wrote down today.
  const lastNight = d.count_day !== d.today;
  const forgotten = lastNight ? [] : notMade(d);
  const [ask, setAsk] = useState<"no" | "open" | "done">("no");
  const [find, setFind] = useState("");
  const form = useRef<HTMLDivElement>(null);
  const top = useRef<HTMLDivElement>(null);
  const box = useRef<HTMLInputElement>(null);
  const fn = useServerFn(sendCount);
  const client = useQueryClient();
  // Not useSave: "look at these numbers again" is not saved yet, so no "Đã lưu." then.
  const save = useMutation({
    mutationFn: async (sure: boolean) => {
      try {
        const r = await fn({ data: { id, store, lines: countLines(items, draft), sure } });
        return { ok: !!r.ok, check: r.check ?? [], error: "" };
      } catch (e) {
        return { ok: false, check: [], error: e instanceof Error ? e.message : "Không gửi được." };
      }
    },
    onSuccess: async (r) => {
      setCheck(r.check);
      if (!r.ok) return;
      clear();
      await client.invalidateQueries({ queryKey: [STOCK] });
    },
  });
  const state = (i: Item) => entryState(i, draft[i.id]);
  const blank = items.filter((i) => state(i) === "empty");
  // A blank item may stay blank (Owner 2026-12-26); a wrong number may not.
  const wrong = items.filter((i) => !["ok", "empty"].includes(state(i)));
  if (!items.length)
    return (
      <p className={`${CARD} text-sm text-muted-foreground`}>
        Chưa có món nào cần kiểm. Quản lý thêm ở mục Danh sách món.
      </p>
    );
  const blocks = countBlocks(items);
  // Only what is shown gets shorter; every number typed stays and is sent.
  const word = plain(find);
  const shown = blocks
    .map((b) => ({ ...b, hits: b.list.filter((i) => plain(i.name).includes(word)) }))
    .filter((b) => b.hits.length);
  const search = (text: string) => {
    setFind(text);
    // From far down the list, the first match would otherwise be hidden above.
    if (top.current && top.current.getBoundingClientRect().top < 0)
      top.current.scrollIntoView({ block: "start" });
  };
  return (
    <div
      ref={form}
      className="space-y-5 pb-24"
      onKeyDown={(e) => {
        const from = e.target;
        toNextBox(e);
        // After the last match: back to the search box, ready for the next item.
        if (e.key === "Enter" && word && from !== box.current && document.activeElement !== from)
          if (!form.current?.querySelector("[data-item] input:focus")) box.current?.focus();
      }}
    >
      {/* Only here, where the numbers go: the morning shift is not reminded elsewhere (Owner 2026-12-25). */}
      {lastNight && (
        <p role="note" className="rounded-xl border border-amber-300 bg-amber-50 p-4 text-sm">
          <b>Tối qua chưa kiểm hàng.</b> Kiểm bù trước khi bán nhé, số này tính cho tối qua.
        </p>
      )}
      <p className="rounded-lg bg-muted p-3 text-sm">
        Món phải cân: chỗ ghi <b>cân cả vỏ</b> thì app tự trừ vỏ. Món còn lại đếm{" "}
        <b>hộp, chai, gói</b>
        {items.some((i) => inParts(i) && !mustWeigh(i)) && (
          <>
            , đang dùng dở thì gõ số lẻ, ví dụ <b>1,5</b>
          </>
        )}
        . Hết thì bấm <b>−</b> để ra số 0, <b>chưa kiểm thì để trống</b>. Gõ xong bấm <b>Tiếp</b>{" "}
        (mũi tên) trên bàn phím để xuống ô dưới.
      </p>
      <div ref={top} className="scroll-mt-14" />
      <div className="sticky top-14 z-[5] -mx-4 !mt-0 flex gap-2 bg-background px-4 py-2">
        <Input
          ref={box}
          aria-label="Tìm món để kiểm"
          placeholder="Gõ vài chữ để tìm món"
          enterKeyHint="next"
          autoComplete="off"
          autoCorrect="off"
          className="h-12 bg-card"
          value={find}
          onFocus={(e) => e.target.select()}
          onChange={(e) => search(e.target.value)}
        />
        {find && (
          <Button
            variant="outline"
            className="h-12 shrink-0"
            onClick={() => {
              search("");
              box.current?.focus();
            }}
          >
            Xóa
          </Button>
        )}
      </div>
      {!shown.length && (
        <p role="status" className="text-sm text-muted-foreground">
          Không có món nào tên “{find.trim()}”.
        </p>
      )}
      {shown.map(({ key, title, list, hits }) => (
        <section key={key} aria-label={title}>
          <h2 className="mb-2 font-semibold">
            {title} ({word ? `${hits.length}/${list.length}` : list.length} món)
          </h2>
          <ul className="divide-y rounded-xl border bg-card px-4">
            {hits.map((i) => (
              <CountRow
                key={i.id}
                i={i}
                e={draft[i.id] ?? EMPTY}
                warn={
                  check.includes(i.id)
                    ? "Số này lạ, xem lại giúp"
                    : tried && state(i) !== "empty"
                      ? entryHint(state(i), i)
                      : ""
                }
                light={state(i) === "light"}
                onChange={(e) => {
                  setCheck((c) => c.filter((x) => x !== i.id));
                  set(i.id, e);
                }}
              />
            ))}
          </ul>
        </section>
      ))}
      <div className="sticky bottom-[var(--bottom-bar)] -mx-4 space-y-2 border-t bg-background p-4">
        <OperationError error={save.data?.error ?? ""} />
        {check.length > 0 && (
          <p role="alert" className="text-sm text-amber-800">
            Có {check.length} món số lạ, đã đánh dấu ở trên. Gõ nhầm thì sửa, đúng rồi thì gửi luôn.
          </p>
        )}
        {tried && wrong.length > 0 && (
          <p role="alert" className="text-sm text-red-700">
            Số chưa đúng:{" "}
            {wrong
              .slice(0, 3)
              .map((i) => i.name)
              .join(", ")}
            {wrong.length > 3 && ` và ${wrong.length - 3} món nữa`}
          </p>
        )}
        {blank.length > 0 && blank.length < items.length && (
          <p className="text-sm text-muted-foreground">
            {blank.length} món để trống sẽ ghi là chưa kiểm, gửi xong vẫn điền thêm được.
          </p>
        )}
        <Button
          className="min-h-12 w-full"
          disabled={save.isPending || d.must_punch || blank.length === items.length}
          onClick={() => {
            setTried(true);
            // Everything back on the screen, so no marked number stays hidden by the search.
            if (find) flushSync(() => setFind(""));
            if (!wrong.length) {
              if (forgotten.length && ask === "no") return setAsk("open");
              return save.mutate(check.length > 0);
            }
            const first = blocks.flatMap((b) => b.list).find((i) => wrong.includes(i));
            form.current
              ?.querySelector(`[data-item="${first?.id}"]`)
              ?.scrollIntoView({ block: "center", behavior: "smooth" });
          }}
        >
          {save.isPending
            ? "Đang gửi…"
            : check.length
              ? "Số đúng rồi, gửi"
              : `Gửi (${items.length - blank.length}/${items.length} món)`}
        </Button>
        <Dialog open={ask === "open"} onOpenChange={(o) => !o && setAsk("no")}>
          <DialogContent>
            <DialogTitle>Hôm nay có làm mấy món này không?</DialogTitle>
            <DialogDescription>
              Chưa ai ghi. Số kiểm hàng vừa nhập vẫn giữ nguyên.
            </DialogDescription>
            <ul className="list-disc pl-5">
              {forgotten.map((i) => (
                <li key={i.id}>{i.name}</li>
              ))}
            </ul>
            <Button
              className="min-h-12 w-full"
              onClick={() => {
                setAsk("done");
                save.mutate(check.length > 0);
              }}
            >
              Không làm, gửi kiểm hàng
            </Button>
            <Button variant="outline" className="min-h-12 w-full" onClick={onLate}>
              Có làm, để ghi bù
            </Button>
          </DialogContent>
        </Dialog>
        {d.must_punch && (
          <p className="text-sm text-amber-800">Quét QR ở quầy và bấm Vào ca trước đã.</p>
        )}
      </div>
    </div>
  );
}
/** "Tiếp" on the phone keyboard (Enter) goes to the next box, its old number selected; after the last one the keyboard closes. */
export function toNextBox(e: KeyboardEvent<HTMLDivElement>) {
  if (e.key !== "Enter" || !(e.target instanceof HTMLInputElement)) return;
  e.preventDefault();
  const boxes = [...e.currentTarget.querySelectorAll<HTMLInputElement>("[data-item] input")];
  const next = boxes[boxes.indexOf(e.target) + 1];
  if (!next) return e.target.blur();
  next.focus({ preventScroll: true });
  next.select();
  next.scrollIntoView({ block: "center", behavior: "smooth" });
}
export function CountRow({
  i,
  e,
  warn,
  light,
  onChange,
}: {
  i: Item;
  e: CountEntry;
  warn: string;
  light: boolean;
  onChange: (e: CountEntry) => void;
}) {
  const gross = parseQty(i.sub_unit ? e.sub : e.qty) ?? 0;
  const unit = i.sub_unit ?? i.unit;
  const box = (label: string, k: keyof CountEntry) => {
    const whole = !isMeasured(label);
    // Whole pieces: − and + for the usual small numbers, the box for the rest. Weights are only typed.
    const step = (by: 1 | -1) => (
      <Button
        variant="outline"
        className="size-12 shrink-0 px-0 text-2xl"
        aria-label={`${i.name}, ${by > 0 ? "thêm" : "bớt"} 1 ${label}`}
        disabled={by < 0 && parseQty(e[k]) === 0}
        onClick={() => onChange({ ...e, [k]: stepped(e[k], by) })}
      >
        {by > 0 ? "+" : "−"}
      </Button>
    );
    return (
      <span className="flex items-center gap-1.5 text-sm text-muted-foreground">
        {whole && step(-1)}
        <Input
          inputMode={whole && !inParts(i) ? "numeric" : "decimal"}
          enterKeyHint="next"
          aria-label={`${i.name}, ${label}`}
          className={`h-12 px-1 text-center text-lg font-semibold text-foreground ${whole ? "w-14" : "w-[9.75rem]"} ${warn ? "border-amber-500" : ""}`}
          value={e[k]}
          onChange={(x) => onChange({ ...e, [k]: x.target.value })}
        />
        {whole && step(1)}
        <span className="w-9">{label}</span>
      </span>
    );
  };
  return (
    <li className="py-3" data-item={i.id}>
      <div className="flex flex-wrap items-center justify-between gap-2">
        <span className="min-w-28 flex-1 font-medium">
          {i.name}
          {i.sub_unit && !isMeasured(i.sub_unit) && (
            <span className="block text-xs font-normal text-muted-foreground">
              đếm cả {i.sub_unit} lẻ
            </span>
          )}
          {i.decimals === false && !i.sub_unit && !isMeasured(i.unit) && (
            <span className="block text-xs font-normal text-muted-foreground">
              chỉ đếm {i.unit} chưa mở
            </span>
          )}
          {unit === "g" && (
            <span className="block text-xs font-normal text-muted-foreground">
              {i.sub_unit && "phần đang mở, "}
              {isWeighed(i) ? "cân cả vỏ" : "không tính vỏ"}
            </span>
          )}
        </span>
        <span className="ml-auto flex flex-col items-end gap-2">
          {box(i.unit, "qty")}
          {i.sub_unit && box(i.sub_unit, "sub")}
        </span>
      </div>
      {isWeighed(i) && gross > 0 && !light && (
        <p className="mt-1 text-right text-xs text-green-800">
          trừ vỏ {num(i.tare!)}, còn {num(gross - i.tare!)} {unit}
        </p>
      )}
      {warn && <p className="mt-1 text-right text-xs text-amber-800">{warn}</p>}
    </li>
  );
}
