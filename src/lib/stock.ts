import { z } from "zod";
import { pathSchema } from "./operations";

export const ACTIONS = {
  make: "Mẻ đã làm",
  in: "Nhập hàng",
  waste: "Đổ bỏ",
  out: "Chuyển sang quán kia",
  last: "Mở chai cuối, gói cuối",
} as const;
export type Action = keyof typeof ACTIONS;
export const WASTE = {
  expired: "Hết hạn",
  spoiled: "Hỏng",
  wrong: "Làm sai",
  spilled: "Làm đổ",
  other: "Lý do khác",
} as const;
export type Waste = keyof typeof WASTE;
export const TAPS = {
  one: "Ghi luôn 1",
  pick: "Chọn số có sẵn",
  type: "Gõ số",
} as const;
export type Tap = keyof typeof TAPS;

export type RecipeRow = {
  item: string;
  qty: number;
  unit: string;
  /** How many of `unit` are in one unit of the ingredient, when the item itself does not say. */
  per: number | null;
};
export type Item = {
  id: string;
  name: string;
  kind: "bought" | "made";
  area: string;
  unit: string;
  sub_unit: string | null;
  sub_per_unit: number | null;
  tare: number | null;
  count_every: "day" | "week";
  /** false = left out of the closing count (SQL 74). */
  counted: boolean;
  /** Counted in parts too, "1,5 gói" (SQL 105). Missing = the SQL is not there yet: whole numbers only. */
  decimals?: boolean;
  /** Goes into made items and nothing else (SQL 75). Staff always get false. */
  made_only: boolean;
  /** Per batch_unit of a made item, for Quản lý and up only. */
  recipe: RecipeRow[] | null;
  level_qty: number | null;
  supplier: string;
  order_min: number | null;
  /** How much came last time, for Quản lý and above. */
  last_in: number | null;
  batch_unit: string | null;
  tap: Tap | null;
  /** The numbers on the buttons; null = 1 to 6. */
  picks: number[] | null;
  shelf_hours: number | null;
  sort_order: number;
  is_active: boolean;
  /** To be counted tonight: daily items, and weekly ones not counted for 7 days. */
  due: boolean;
  /** Its newest batch, of today or earlier. */
  last_make: Move | null;
  /** Danh sách món chung (SQL 129), for whoever edits the list: the other stores that have this item. */
  shared_with?: string[];
  /** May change name, unit, count way and tare here: the Owner, or anyone while no other store has the item. */
  shared_ok?: boolean;
};
/** An item of the shared list that this store does not have yet (SQL 129). */
export type SharedItem = {
  id: string;
  name: string;
  kind: "bought" | "made";
  unit: string;
  sub_unit: string | null;
  sub_per_unit: number | null;
  tare: number | null;
  decimals: boolean;
  batch_unit: string | null;
  stores: string[];
};
export type Order = {
  id: string;
  item_id: string;
  item: string;
  qty: number;
  unit: string;
  at: string;
  by: string;
};
export type Move = {
  id: string;
  item_id: string;
  item: string;
  action: Action;
  at: string;
  /** When it was typed, if that was later than it happened. */
  entered_at: string | null;
  by: string;
  qty: number;
  sub: number;
  unit: string;
  sub_unit: string | null;
  reason: Waste | null;
  note: string;
  ordered: number | null;
  expires_at: string | null;
  finished: boolean;
  by_bill: boolean;
  can_undo: boolean;
};
export type Bill = {
  id: string;
  date: string;
  at: string;
  entered_at: string | null;
  by: string;
  paths: string[];
  supplier: string;
  done: boolean;
  done_by: string | null;
  can_undo: boolean;
};
export type StockDay = {
  date: string;
  today: string;
  can_manage: boolean;
  /** Danh sách món and recipes: Quản lý and up of this very store (SQL 100). */
  can_edit_items: boolean;
  /** Trưởng ca and up: types the numbers of a bill (SQL 76). */
  can_take_bills: boolean;
  must_punch: boolean;
  items: Item[];
  orders: Order[];
  moves: Move[];
  /** Written down today for yesterday. */
  late: Move[];
  expiring: Move[];
  bills: Bill[];
  count: {
    id: string;
    at: string;
    by: string;
    lines: number;
    /** Only for whoever sent it, until their Ra ca: they may correct these (SQL 78). */
    mine?: MyLine[] | null;
  } | null;
  /** The evening a count sent now belongs to: yesterday while last night's is missing, until 12:00. */
  count_day: string;
  /** Every cup in the store, counted again before opening (SQL 99, 117). null = no item with loose pieces. */
  morning?: Morning | null;
  /** Items the other stores have and this one not, for the Owner (SQL 129, 130). */
  shared?: SharedItem[] | null;
  /** Only the Owner makes items and puts them in a store (SQL 130). Missing = the SQL is not there yet. */
  can_add_items?: boolean;
};
export type Morning = {
  /** From 05:00 until 60 minutes after the first Vào ca of the day (SQL 109). */
  open: boolean;
  items: string[];
  sent: {
    at: string;
    by: string;
    /** The sender for 10 minutes, Quản lý and up until 12:00. */
    redo: boolean;
    /** Only for whoever sent it: item id → loose pieces. */
    mine: Record<string, number> | null;
    /** The same for full dây; null inside = sent by the app of before SQL 117. */
    mine_qty?: Record<string, number | null> | null;
  } | null;
};
/** Ca sáng against ca tối of the evening before. For Quản lý and up. */
export type MorningReport = {
  at: string | null;
  by?: string;
  evening_at?: string | null;
  evening_by?: string | null;
  lines: MorningLine[];
};
export type MorningLine = {
  item_id: string;
  item: string;
  sub_unit: string;
  morning: number;
  /** null = the closing count is missing or left this item blank. */
  evening: number | null;
  /** Thrown away or sent to the other store in between. */
  gone: number;
  diff: number | null;
  /** Full dây (SQL 117); morning_qty null = only the loose cups were counted that morning. */
  unit?: string | null;
  morning_qty?: number | null;
  evening_qty?: number | null;
  gone_qty?: number;
  /** Delivered in between. */
  came?: number;
  came_qty?: number;
  diff_qty?: number | null;
};
/** `sub` and `qty` as typed, so with the empty box when it was weighed. */
export type MyLine = Pick<Line, "item_id" | "item" | "qty" | "sub" | "tare" | "unit" | "sub_unit">;
/** An item the count left blank, as the form to fill it in needs it. */
export type MissingLine = Pick<Line, "item_id" | "item" | "unit" | "sub_unit" | "tare"> & {
  qty?: undefined;
  sub?: undefined;
};
export type Line = {
  item_id: string;
  item: string;
  kind: "bought" | "made";
  area: string;
  qty: number;
  sub: number;
  tare: number;
  unit: string;
  sub_unit: string | null;
  total: number | null;
  used: number | null;
  days: number | null;
  came: number | null;
  gone: number | null;
  usual: number | null;
  odd: "more" | "much" | null;
  /** How many sub_unit are in one unit now. */
  per: number | null;
  made_only: boolean;
  /** What the batches since the count before should have taken, in `unit`. null = in no recipe, or not known. */
  recipe: number | null;
};
export type Need = {
  item_id: string;
  item: string;
  unit: string;
  left: number | null;
  level: number | null;
  /** null: enough left, shown because its supplier delivers something else that is needed. */
  why: "out" | "last" | "low" | null;
  supplier: string;
  last_at: string | null;
  last_by: string | null;
  suggest: number | null;
};
export type Change = {
  id: number;
  what: "move_fix" | "move_undo" | "count_fix" | "count_reopen";
  item: string | null;
  old: string;
  new: string;
  reason: string;
  at: string;
  by: string;
};
/** For whoever sent the count: what was left blank. */
export const notCounted = (d: StockDay): MissingLine[] =>
  d.items
    .filter((i) => i.due && !d.count?.mine?.some((l) => l.item_id === i.id))
    .map((i) => ({
      item_id: i.id,
      item: i.name,
      unit: i.unit,
      sub_unit: i.sub_unit,
      tare: i.tare ?? 0,
    }));
/** SQL 107: an evening without a closing count. skipped = reminded at Ra ca, left anyway. */
export type MissedDay = { date: string; by: string | null; at: string | null; skipped: boolean };
/** SQL 107: a morning whose cups did not match the evening before, and what the manager did. */
export type CupDay = {
  date: string;
  evening_by: string | null;
  morning_by: string | null;
  lines: ({ item: string } & CupDiff)[];
  handled: { note: string; by: string; at: string } | null;
};
/** SQL 111: what came in over some days, per item, newest delivery first. */
export type StockInPeriod = {
  items: (Amount & {
    item_id: string;
    item: string;
    moves: { id: string; date: string; by: string; qty: number; sub: number; supplier: string }[];
  })[];
  /** Bills of those days whose numbers nobody typed yet. */
  waiting: number;
};
export type StockReport = {
  date: string;
  count_id: string | null;
  counted_at: string | null;
  counted_by: string | null;
  last_count: { at: string; date: string; by: string } | null;
  lines: Line[];
  /** Left blank in this count: nobody knows how much there is (SQL 83). */
  missing?: MissingLine[];
  morning?: MorningReport | null;
  need: Need[];
  changes: Change[];
  /** Who left the shift saying that everything is written down; no_count = why the last one skipped the count. */
  outs: { id: string; by: string; at: string; no_count: string | null }[];
};

/** "2,5" and "2.5" are the same number; undefined = not a number. */
export function parseQty(text: string): number | undefined {
  const t = text.trim().replace(",", ".");
  return /^\d{1,6}(\.\d{1,2})?$/.test(t) ? Number(t) : undefined;
}
export const num = (n: number) =>
  String(Math.round(n * 10) / 10)
    .replace("-0", "0")
    .replace(".", ",");
/** As typed, up to two decimals: "1,25" must not come back as "1,3". */
export const numTyped = (n: number) => String(Math.round(n * 100) / 100).replace(".", ",");
export const PICKS = [1, 2, 3, 4, 5, 6];
/** "2,4, 6 8" as numbers from small to large; undefined = not a list of 1 to 12 numbers. Here a comma only separates. */
export function parsePicks(text: string) {
  const list = text
    .split(/[\s,;]+/)
    .filter(Boolean)
    .map(parseQty);
  if (!list.length || list.length > 12 || list.some((n) => !n || n > 1000)) return undefined;
  return [...new Set(list as number[])].sort((a, b) => a - b);
}
type Amount = { qty: number; sub: number; unit: string; sub_unit: string | null };
export function amount(a: Amount) {
  const sub = a.sub > 0 ? `${numTyped(a.sub)} ${a.sub_unit ?? ""}` : "";
  return a.qty > 0 || !sub ? `${numTyped(a.qty)} ${a.unit}${sub ? ` + ${sub}` : ""}` : sub;
}
/** The notice after one entry of "Ghi nhanh": "Đã ghi Phin: 4 phin". */
export function logText(
  i: Pick<Item, "name" | "unit" | "sub_unit" | "batch_unit">,
  d: {
    action: Action;
    qty?: number | undefined;
    sub?: number | undefined;
    back?: Back | undefined;
  },
) {
  if (d.action === "last") return `Đã báo sắp hết: ${i.name}`;
  const made = d.action === "make";
  const unit = made ? (i.batch_unit ?? "") : i.unit;
  const much = amount({
    qty: d.qty ?? 0,
    sub: made ? 0 : (d.sub ?? 0),
    unit,
    sub_unit: i.sub_unit,
  });
  const what = { make: "ghi", in: "nhập", waste: "ghi đổ bỏ", out: "ghi chuyển quán" }[d.action];
  return `Đã ${what} ${i.name}: ${much}${d.back ? `, ${backText(d.back)}` : ""}`;
}
/** What is really left of a counted item: the box is taken off what the scale showed. */
export const netAmount = (l: Amount & { tare: number }) =>
  amount(
    l.sub_unit
      ? { ...l, sub: Math.max(0, l.sub - l.tare) }
      : { ...l, qty: Math.max(0, l.qty - l.tare) },
  );
/** Cups are counted as "3 dây + 20 cái" but read as 170 cái, once one dây has its number (Owner 2026-12-25). null = not such an item. */
export const pieces = (l: Pick<Line, "sub_unit" | "per">, units: number | null) =>
  units !== null && l.sub_unit && l.per && !isMeasured(l.sub_unit)
    ? Math.round(units * l.per)
    : null;
/** The number typed is the box plus what is in it. */
export const isWeighed = (i: Pick<Item, "tare">) => (i.tare ?? 0) > 0;

export type CountEntry = { qty: string; sub: string };
export type CountDraft = Record<string, CountEntry>;
/** Units read off a scale or a measuring jug; everything else is counted in whole pieces. */
export const isMeasured = (unit: string | null) =>
  /^(g|gr|gam|gram|kg|l|lít|ml)$/i.test((unit ?? "").trim().normalize("NFC"));
/** Two kinds of items at closing (Owner 2026-12-25): weighed, or counted. */
export const mustWeigh = (i: Pick<Item, "unit" | "sub_unit">) => isMeasured(i.sub_unit ?? i.unit);
/** "1,5 gói" may be typed: set per item (Owner 2026-12-30). With a small unit (dây + cái) the rest goes there instead. */
export const inParts = (i: Pick<Countable, "sub_unit" | "decimals">) => !!i.decimals && !i.sub_unit;
type Countable = Pick<Item, "unit" | "sub_unit" | "tare"> & { decimals?: boolean | undefined };
/** One line of a recipe as it is typed. */
export type RecipeDraft = {
  item: string;
  qty: string;
  unit: string;
  per: string;
  made_only: boolean;
};
export const recipeUnits = (i: Pick<Item, "unit" | "sub_unit">) => [
  ...new Set([i.sub_unit, i.unit, "g", "ml"].filter((u): u is string => !!u)),
];
/** "1 gói là bao nhiêu g?" is asked only when the item itself does not say it. */
export const asksPer = (i: Pick<Item, "unit" | "sub_unit" | "sub_per_unit">, unit: string) =>
  unit !== i.unit && !(unit === i.sub_unit && i.sub_per_unit);
/** The rows to save, or the message for the first wrong one. */
export function readRecipe(rows: RecipeDraft[], items: Item[]) {
  const out: NonNullable<ItemInput["recipe"]> = [];
  for (const r of rows) {
    const i = items.find((x) => x.id === r.item);
    if (!i) return "Công thức: chọn nguyên liệu, hoặc bấm Bỏ ở dòng trống";
    if (out.some((x) => x.item === i.id)) return `Công thức: ${i.name} đang ghi hai lần`;
    const qty = parseQty(r.qty);
    if (!qty) return `Công thức: nhập lượng ${i.name}`;
    const per = asksPer(i, r.unit) ? parseQty(r.per) : null;
    if (per === undefined || per === 0)
      return `Công thức: nhập 1 ${i.unit} ${i.name} là bao nhiêu ${r.unit}`;
    out.push({ item: i.id, qty, unit: r.unit, per, made_only: r.made_only });
  }
  return out;
}
/** Recipe against what is really gone. Only an ingredient used for nothing else can be "lệch". */
export function recipeText(
  l: Pick<Line, "unit" | "sub_unit" | "per" | "made_only" | "recipe" | "used">,
) {
  if (l.recipe === null) return null;
  const small = l.sub_unit && l.per ? { unit: l.sub_unit, per: l.per } : { unit: l.unit, per: 1 };
  const show = (n: number) => `${num(Math.round(n * small.per * 100) / 100)} ${small.unit}`;
  if (!l.made_only)
    return l.recipe > 0 ? { text: `trong đó làm món ${show(l.recipe)}`, off: false } : null;
  const need = `Theo công thức ${show(l.recipe)}`;
  if (l.used === null || l.used < 0) return { text: need, off: false };
  const gap = l.used - l.recipe;
  // Weighing is never exact: within 5% is the same.
  if (Math.abs(gap) <= l.recipe * 0.05)
    return { text: `${need}, thực tế ${show(l.used)}, khớp`, off: false };
  return {
    text: `${need}, thực tế ${show(l.used)}, lệch ${gap > 0 ? "thiếu" : "dư"} ${show(Math.abs(gap))}`,
    off: gap > 0,
  };
}
/** The + and - next to a number at closing. Minus on a blank box gives 0: "hết" is one tap. */
export function stepped(text: string, by: 1 | -1) {
  const n = parseQty(text);
  return String(
    Math.max(0, n === undefined ? (by > 0 ? 1 : 0) : by > 0 ? Math.floor(n) + 1 : Math.ceil(n) - 1),
  );
}
/** Blank is not "0": an item counts as filled when one of its boxes has a number and none is wrong. */
export function entryState(i: Countable, e: CountEntry | undefined) {
  const parts = i.sub_unit ? [e?.qty ?? "", e?.sub ?? ""] : [e?.qty ?? ""];
  const filled = parts.filter((p) => p.trim());
  if (!filled.length) return "empty" as const;
  if (filled.some((p) => parseQty(p) === undefined)) return "bad" as const;
  const units = [i.unit, i.sub_unit];
  if (!inParts(i) && parts.some((p, k) => !isMeasured(units[k]!) && (parseQty(p) ?? 0) % 1 !== 0))
    return "part" as const;
  const weighed = parseQty(parts[parts.length - 1]!) ?? 0;
  return weighed > 0 && weighed < (i.tare ?? 0) ? ("light" as const) : ("ok" as const);
}
export const entryHint = (
  s: ReturnType<typeof entryState>,
  i: Pick<Item, "unit" | "sub_unit" | "tare">,
) =>
  s === "empty"
    ? "Gõ số, hết thì gõ 0"
    : s === "bad"
      ? "Số chưa đúng"
      : s === "part"
        ? `Chỉ đếm số nguyên${i.sub_unit ? "" : ` ${i.unit}`}`
        : s === "light"
          ? `Nhẹ hơn cả vỏ hộp ${num(i.tare ?? 0)} g`
          : "";
/** Only what was filled in is sent: a blank item is "chưa kiểm", never 0 (SQL 83). */
export function countLines(items: Item[], draft: CountDraft) {
  const filled = items.filter((i) => entryState(i, draft[i.id]) !== "empty");
  return Object.fromEntries(
    filled.map((i) => [
      i.id,
      {
        qty: parseQty(draft[i.id]?.qty ?? "") ?? 0,
        sub: i.sub_unit ? (parseQty(draft[i.id]?.sub ?? "") ?? 0) : 0,
      },
    ]),
  );
}
/** In the order of the shelves, so nobody walks back and forth. */
export function byArea<T extends { area: string }>(list: T[]) {
  const m = new Map<string, T[]>();
  for (const x of list) m.set(x.area, [...(m.get(x.area) ?? []), x]);
  return [...m.entries()];
}
/** The closing count as staff walk it: weighed items next to the scale, the others by shelf. */
export function countBlocks(items: Item[]) {
  const weigh = items.filter(mustWeigh);
  const areas = byArea(items.filter((i) => !mustWeigh(i)));
  return [
    ...(weigh.length ? [{ key: "weigh", title: "Phải cân", list: weigh }] : []),
    ...areas.map(([a, list]) => ({ key: `area:${a}`, title: a || "Khác", list })),
  ];
}
/** The cups still have to be counted this morning. */
export const morningDue = (d: Pick<StockDay, "morning"> | undefined) =>
  !!d?.morning?.open && !d.morning.sent;
/** Full dây and loose pieces, like the closing count: one box each, whole numbers. */
export const cupItems = (d: Pick<StockDay, "items" | "morning">): Item[] =>
  (d.morning?.items ?? []).flatMap((id) => {
    const i = d.items.find((x) => x.id === id);
    return i?.sub_unit ? [{ ...i, tare: null, decimals: false }] : [];
  });
/** Every cup has to be counted, so a blank dây or cái is asked for; "hết" is a 0. */
export const cupHint = (i: Item, e: CountEntry | undefined) =>
  !e?.qty.trim() || !e.sub.trim()
    ? `Gõ cả số ${i.unit} và số ${i.sub_unit}, hết thì gõ 0`
    : entryHint(entryState(i, e), i);
export type CupDiff = Pick<MorningLine, "diff" | "sub_unit" | "diff_qty" | "unit">;
export const cupsOff = (l: CupDiff) => !!l.diff || !!l.diff_qty;
/** "Thiếu 1 dây, dư 3 cái" */
export const morningText = (l: CupDiff) => {
  if (l.diff === null) return "Không có số để so";
  const one = (n: number, unit: string) => `${n < 0 ? "thiếu" : "dư"} ${num(Math.abs(n))} ${unit}`;
  const text = [
    ...(l.diff_qty ? [one(l.diff_qty, l.unit ?? "")] : []),
    ...(l.diff ? [one(l.diff, l.sub_unit)] : []),
  ].join(", ");
  return text ? text[0]!.toUpperCase() + text.slice(1) : "Khớp";
};
/** Made items nobody wrote down today: asked about before the closing count is sent. */
export const notMade = (d: Pick<StockDay, "items" | "moves">) =>
  d.items.filter(
    (i) =>
      i.kind === "made" &&
      i.is_active &&
      !d.moves.some((m) => m.item_id === i.id && m.action === "make"),
  );
/** What the shift wrote down since `since`, one short text per line of the Ra ca page; "" = nothing. */
export function shiftNotes(d: Pick<StockDay, "moves" | "late" | "bills">, since: string) {
  const from = Date.parse(since);
  const here = (x: { at: string; entered_at: string | null }) =>
    Date.parse(x.entered_at ?? x.at) >= from;
  const list = [...d.moves, ...d.late].filter(here).reverse();
  const text = (...actions: Action[]) => {
    const sums = new Map<string, Move>();
    for (const m of list.filter((x) => actions.includes(x.action) && !x.by_bill)) {
      const key = `${m.item_id} ${m.unit} ${m.sub_unit}`;
      const old = sums.get(key);
      sums.set(key, old ? { ...old, qty: old.qty + m.qty, sub: old.sub + m.sub } : m);
    }
    // "4 phin", not "4 phin Phin".
    return [...sums.values()].map((m) =>
      plain(m.item) === plain(m.unit) ? amount(m) : `${amount(m)} ${m.item}`,
    );
  };
  const bills = d.bills.filter(here).length;
  return {
    in: [...(bills ? [`${bills} bill`] : []), ...text("in")].join(" · "),
    make: text("make").join(" · "),
    out: text("waste", "out").join(" · "),
  };
}
/** The same list with the thing at `from` standing at `to`. */
export function moved<T>(list: T[], from: number, to: number) {
  const next = [...list];
  next.splice(to, 0, ...next.splice(from, 1));
  return next;
}
/** Opens in Excel with Vietnamese letters; text starting with = + - @ must not become a formula. */
export function countCsv(r: Pick<StockReport, "lines" | "missing">) {
  const cell = (v: string) => `"${(/^[=+\-@]/.test(v) ? `'${v}` : v).replaceAll('"', '""')}"`;
  const rows = r.lines.map((l) => [
    cell(l.item),
    cell(l.unit),
    cell(l.total === null ? "" : String(Math.round(l.total * 100) / 100).replace(".", ",")),
    cell(netAmount(l)),
  ]);
  for (const l of r.missing ?? []) rows.push([l.item, l.unit, "", "chưa kiểm"].map(cell));
  return (
    "\uFEFF" +
    [["Tên món", "Đơn vị", "Số lượng còn", "Chi tiết"].map(cell), ...rows]
      .map((x) => x.join(";"))
      .join("\r\n")
  );
}

const qty = z.number().min(0).max(1_000_000);
export const handleCupInput = z.object({
  store: z.uuid(),
  date: z.iso.date(),
  note: z.string().trim().min(1).max(300),
});
export type HandleCupInput = z.infer<typeof handleCupInput>;
export const missedInput = z.object({ store: z.uuid() });
export const inInput = z.object({ store: z.uuid(), from: z.iso.date(), to: z.iso.date() });
export const dayInput = z.object({ store: z.uuid(), date: z.iso.date().optional() });
/** "Ghi bù": it happened earlier, today (0) or yesterday (1). The day of the shop runs from 05:00 to 05:00. */
const back = z.object({
  days: z.union([z.literal(0), z.literal(1)]),
  time: z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/),
});
export type Back = z.infer<typeof back>;
export const backText = (b: Back) => `${b.days ? "hôm qua" : "hôm nay"} lúc ${b.time}`;
export const logInput = z.object({
  id: z.uuid(),
  store: z.uuid(),
  item: z.uuid(),
  action: z.enum(["make", "in", "waste", "out", "last"]),
  qty: qty.optional(),
  sub: qty.optional(),
  reason: z.enum(["expired", "spoiled", "wrong", "spilled", "other"]).optional(),
  note: z.string().max(500).optional(),
  batch: z.uuid().optional(),
  order: z.uuid().optional(),
  back: back.optional(),
});
export type LogInput = z.infer<typeof logInput>;
/** Without qty the entry is taken back. */
export const fixInput = z.object({
  move: z.uuid(),
  reason: z.string().max(500),
  qty: qty.optional(),
  sub: qty.optional(),
});
export type FixInput = z.infer<typeof fixInput>;
export const countInput = z.object({
  id: z.uuid(),
  store: z.uuid(),
  lines: z.record(z.uuid(), z.object({ qty, sub: qty })),
  sure: z.boolean(),
});
export type CountInput = z.infer<typeof countInput>;
export const morningInput = z.object({
  id: z.uuid(),
  store: z.uuid(),
  // A plain number comes from a page opened before SQL 117: loose cups only.
  lines: z.record(z.uuid(), z.union([z.object({ qty: qty.int(), sub: qty.int() }), qty.int()])),
});
export type MorningInput = z.infer<typeof morningInput>;
export const countFixInput = z.object({
  count: z.uuid(),
  item: z.uuid(),
  qty,
  sub: qty,
  /** Blank only from whoever sent the count, before Ra ca; the database checks. */
  reason: z.string().trim().max(500),
});
export type CountFixInput = z.infer<typeof countFixInput>;
export const reopenInput = z.object({
  count: z.uuid(),
  reason: z.string().trim().min(1).max(500),
});
export const orderInput = z.object({
  store: z.uuid(),
  lines: z
    .array(z.object({ item: z.uuid(), qty: qty.positive() }))
    .min(1)
    .max(200),
});
export type OrderInput = z.infer<typeof orderInput>;
export const billInput = z.object({
  id: z.uuid(),
  store: z.uuid(),
  paths: z.array(pathSchema).min(1).max(6),
  back: back.optional(),
});
export const billDoneInput = z.object({
  bill: z.uuid(),
  supplier: z.string().trim().max(60),
  lines: z.array(z.object({ item: z.uuid(), qty, order: z.uuid().optional() })).max(200),
});
export type BillInput = z.infer<typeof billInput>;
export type BillDoneInput = z.infer<typeof billDoneInput>;
const pos = z.number().positive().max(1_000_000).nullable();
const unit = z.string().trim().min(1).max(20);
const recipeInput = z.array(
  z.object({
    item: z.uuid(),
    qty: z.number().positive().max(1_000_000),
    unit,
    per: pos,
    made_only: z.boolean(),
  }),
);
export const itemInput = z.object({
  id: z.uuid(),
  store: z.uuid(),
  name: z.string().trim().min(1).max(80),
  kind: z.enum(["bought", "made"]),
  area: z.string().trim().max(40),
  unit,
  sub_unit: unit.nullable(),
  sub_per_unit: pos,
  tare: pos,
  count_every: z.enum(["day", "week"]),
  counted: z.boolean(),
  decimals: z.boolean(),
  level_qty: pos,
  supplier: z.string().trim().max(60),
  order_min: pos,
  batch_unit: unit.nullable(),
  tap: z.enum(["one", "pick", "type"]).nullable(),
  picks: z.array(z.number().positive().max(1000)).min(1).max(12).nullable(),
  shelf_hours: z.number().min(0.5).max(2000).nullable(),
  is_active: z.boolean(),
  /** The whole recipe of a made item; left out = unchanged. */
  recipe: recipeInput.max(30).optional(),
  /** A new item made from the list of both stores: the other stores that get it too (SQL 130). */
  also: z.array(z.uuid()).max(20).optional(),
});
export type ItemInput = z.infer<typeof itemInput>;
export const sortInput = z.object({ store: z.uuid(), items: z.array(z.uuid()).min(1).max(1000) });
export type SortInput = z.infer<typeof sortInput>;
export const addSharedInput = z.object({
  store: z.uuid(),
  items: z.array(z.uuid()).min(1).max(500),
});
export type AddSharedInput = z.infer<typeof addSharedInput>;
export const chainSetInput = z.object({ item: z.uuid(), store: z.uuid(), on: z.boolean() });
export type ChainSetInput = z.infer<typeof chainSetInput>;
/** What one store does with an item of the chain (SQL 130). */
export type ChainAt = {
  item_id: string;
  is_active: boolean;
  counted: boolean;
  level_qty: number | null;
  area: string;
  supplier: string;
};
/** The Owner's list of both stores at once (SQL 130): item of the chain → store id → its settings there. */
export type StockChain = {
  stores: { id: string; name: string }[];
  items: (Omit<SharedItem, "stores"> & { area: string | null; at: Record<string, ChainAt> })[];
};
/** "Cát Linh" / "Cát Linh và Thái Phiên" / "A, B và C". */
export const storeList = (names: string[]) =>
  names.length < 2
    ? (names[0] ?? "")
    : `${names.slice(0, -1).join(", ")} và ${names[names.length - 1]}`;

/** One block per supplier in the order of the list; items without a supplier come last. */
export function bySupplier<T extends { supplier: string }>(list: T[]) {
  const m = new Map<string, { supplier: string; rows: T[] }>();
  for (const x of list) {
    const k = x.supplier.trim().toLowerCase();
    if (!m.has(k)) m.set(k, { supplier: x.supplier.trim(), rows: [] });
    m.get(k)!.rows.push(x);
  }
  return [...m.values()].sort((a, b) => Number(!a.supplier) - Number(!b.supplier));
}
/** The message a manager pastes into Zalo. */
export const orderText = (store: string, lines: { item: string; qty: number; unit: string }[]) =>
  [`${store} đặt hàng:`, ...lines.map((l) => `- ${l.item}: ${num(l.qty)} ${l.unit}`)].join("\n");

/** Search text: "Siro đào" and "siro dao" are the same. */
export const plain = (s: string) =>
  s
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .replace(/[đĐ]/g, "d")
    .toLowerCase()
    .trim();
