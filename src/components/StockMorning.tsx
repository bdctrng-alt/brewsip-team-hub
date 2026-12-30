import { useState } from "react";
import { Link } from "@tanstack/react-router";
import { useServerFn } from "@tanstack/react-start";
import { ChevronRight } from "lucide-react";
import { OperationError } from "./OperationalUI";
import { CountRow, toNextBox } from "./StockCount";
import { CARD, STOCK, useStockDay } from "./StockQuick";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { dm, hm } from "@/lib/checklist";
import { addDays } from "@/lib/schedule";
import { vnTime } from "@/lib/attendance";
import {
  entryHint,
  entryState,
  looseItems,
  morningDue,
  morningText,
  num,
  parseQty,
  type CountDraft,
  type Morning,
  type MorningReport,
  type StockDay,
} from "@/lib/stock";
import { sendMorning } from "@/lib/stock.functions";

const EMPTY = { qty: "", sub: "" };

/**
 * Before opening, ca sáng counts the loose cups on the bar shelf (Owner 2026-12-29). The evening
 * number is not shown here, so what is typed is what was really counted.
 */
export function MorningCount({ store, d, m }: { store: string; d: StockDay; m: Morning }) {
  const [again, setAgain] = useState(false);
  if (m.sent && !again)
    return (
      <section className={CARD} aria-label="Cốc lẻ trên kệ">
        <h2 className="font-semibold text-green-800">Đã đếm cốc lẻ trên kệ</h2>
        <p className="mt-1 text-sm">
          {m.sent.by} gửi lúc {hm(m.sent.at)}.
        </p>
        {m.sent.mine && (
          <p className="mt-1 text-sm">
            {looseItems(d)
              .filter((i) => m.sent!.mine![i.id] !== undefined)
              .map((i) => `${i.name}: ${num(m.sent!.mine![i.id]!)} ${i.unit}`)
              .join(", ")}
          </p>
        )}
        {m.sent.redo && (
          <Button variant="outline" className="mt-2 min-h-11" onClick={() => setAgain(true)}>
            {m.sent.mine ? "Gõ nhầm, sửa lại" : "Đếm lại"}
          </Button>
        )}
      </section>
    );
  // Correcting what was sent stays possible after the 30 minutes for a first count (SQL 109).
  if (!m.open && !m.sent) return null;
  return (
    <section className={CARD} aria-label="Cốc lẻ trên kệ">
      <h2 className="text-lg font-semibold">{TITLE}</h2>
      <p className="mt-1 text-sm text-muted-foreground">
        <How />
      </p>
      <MorningForm store={store} d={d} m={m} onDone={() => setAgain(false)} />
    </section>
  );
}
const TITLE = "Đếm cốc lẻ trên kệ quầy pha";
const How = () => (
  <>
    Đếm trước khi bán ly đầu tiên. Chỉ đếm cốc đã lấy ra kệ, <b>không đếm dây còn nguyên</b>. Hết
    thì gõ 0.
  </>
);

/** Nothing is asked outside the morning, so the pages with the reminder load no more than before. */
function useMorning(store: string) {
  const now = vnTime(new Date().toISOString());
  const d = useStockDay(now >= "05:00" && now < "12:00" ? store : "").data;
  return d && morningDue(d) && !d.must_punch ? d : null;
}

/** Opens by itself right after Vào ca (Owner 2026-12-29: "không các bạn lại quên"), until one person has sent it. */
export function MorningPrompt({ store }: { store: string }) {
  const [later, setLater] = useState(false);
  const d = useMorning(store);
  if (!d) return null;
  if (later) return <MorningReminder store={store} />;
  const close = () => setLater(true);
  return (
    <Dialog open onOpenChange={(o) => !o && close()}>
      <DialogContent className="max-h-[90vh] overflow-y-auto">
        <DialogTitle>{TITLE}</DialogTitle>
        <DialogDescription>
          <How />
        </DialogDescription>
        <div>
          <MorningForm store={store} d={d} m={d.morning!} onDone={close} />
          <Button variant="outline" className="mt-2 min-h-12 w-full" onClick={close}>
            Để sau, đang có khách
          </Button>
        </div>
      </DialogContent>
    </Dialog>
  );
}

/** Stays until somebody has counted. */
export function MorningReminder({ store }: { store: string }) {
  const d = useMorning(store);
  if (!d) return null;
  return (
    <Link
      to="/kho"
      search={{ tab: "kiem-hang" }}
      className="mb-4 flex min-h-14 items-center gap-2 rounded-xl border border-amber-400 bg-amber-50 p-4 text-amber-950"
    >
      <span>
        <span className="block font-semibold">Chưa đếm cốc lẻ trên kệ</span>
        <span className="block text-sm">
          Xong khách là đếm ngay. Quá 30 phút từ lúc mở quán thì không gửi được nữa.
        </span>
      </span>
      <ChevronRight className="ml-auto size-5 shrink-0" />
    </Link>
  );
}

function MorningForm({
  store,
  d,
  m,
  onDone,
}: {
  store: string;
  d: StockDay;
  m: Morning;
  onDone: () => void;
}) {
  const items = looseItems(d);
  // Sent again after a lost connection it keeps its id, so it is written once.
  const [id] = useState(() => crypto.randomUUID());
  const [draft, setDraft] = useState<CountDraft>(() =>
    Object.fromEntries(
      Object.entries(m.sent?.mine ?? {}).map(([k, n]) => [k, { qty: num(n), sub: "" }]),
    ),
  );
  const [tried, setTried] = useState(false);
  const fn = useServerFn(sendMorning);
  const save = useSave(
    (lines: Record<string, number>) => fn({ data: { id, store, lines } }),
    [STOCK],
    onDone,
  );
  const wrong = items.filter((i) => entryState(i, draft[i.id]) !== "ok");
  return (
    <div onKeyDown={toNextBox}>
      <ul className="mt-2 divide-y">
        {items.map((i) => (
          <CountRow
            key={i.id}
            i={i}
            e={draft[i.id] ?? EMPTY}
            warn={tried ? entryHint(entryState(i, draft[i.id]), i) : ""}
            light={false}
            onChange={(e) => setDraft((x) => ({ ...x, [i.id]: e }))}
          />
        ))}
      </ul>
      <OperationError error={save.error} />
      <Button
        className="mt-3 min-h-12 w-full"
        disabled={save.pending || d.must_punch}
        onClick={() => {
          setTried(true);
          if (!wrong.length)
            save.run(Object.fromEntries(items.map((i) => [i.id, parseQty(draft[i.id]!.qty)!])));
        }}
      >
        {save.pending ? "Đang gửi…" : "Gửi số cốc"}
      </Button>
      {d.must_punch && (
        <p className="mt-2 text-sm text-amber-800">Quét QR ở quầy và bấm Vào ca trước đã.</p>
      )}
    </div>
  );
}

/** Khớp or how many off, with both names, for Quản lý and up. */
export function MorningResult({
  r,
  date,
  today,
}: {
  r: MorningReport | null | undefined;
  date: string;
  today: boolean;
}) {
  if (!r || (!r.at && !today)) return null;
  const night = dm(addDays(date, -1));
  return (
    <section className={CARD} aria-label="Cốc lẻ trên kệ" data-jump="cup_diff" data-plain>
      <h2 className="text-lg font-semibold">Cốc lẻ trên kệ: sáng so với tối</h2>
      {!r.at ? (
        <p className="text-sm text-muted-foreground">Sáng nay chưa ai đếm.</p>
      ) : (
        <>
          <p className="text-sm text-muted-foreground">
            Sáng: {r.by}, {hm(r.at)}.{" "}
            {r.evening_at
              ? `Tối ${night}: ${r.evening_by}, ${hm(r.evening_at)}.`
              : `Tối ${night} chưa kiểm hàng nên không có số để so.`}
          </p>
          <ul className="mt-2 divide-y">
            {r.lines.map((l) => (
              <li key={l.item_id} className="flex items-center justify-between gap-3 py-2">
                <span className="min-w-0">
                  {l.item}
                  <span className="block text-sm text-muted-foreground">
                    {l.evening !== null && `Tối còn ${num(l.evening)}, `}
                    {l.evening !== null && l.gone > 0 && `đã ghi bỏ ${num(l.gone)}, `}
                    {l.evening !== null ? "sáng" : "Sáng"} đếm {num(l.morning)}
                  </span>
                </span>
                <b
                  className={`shrink-0 text-right ${l.diff === null ? "text-sm font-normal text-muted-foreground" : l.diff === 0 ? "text-green-700" : "text-lg text-red-700"}`}
                >
                  {morningText(l)}
                </b>
              </li>
            ))}
          </ul>
        </>
      )}
    </section>
  );
}
