import { describe, expect, it } from "vitest";
import {
  bySupplier,
  orderText,
  amount,
  byArea,
  countCsv,
  countLines,
  entryHint,
  entryState,
  countBlocks,
  logInput,
  logText,
  looseItems,
  moved,
  mustWeigh,
  netAmount,
  notMade,
  num,
  readRecipe,
  recipeText,
  parsePicks,
  parseQty,
  shiftNotes,
  stepped,
} from "@/lib/stock";
import type { Item, Line, Move, StockDay } from "@/lib/stock";

const ID = "0b9a1c1e-3f64-4c1f-9d2a-6f0d5a0c1b11";
describe("Kho", () => {
  it("reads numbers the way people type them", () => {
    expect([" 2,5 ", "2.5", "0", "", "abc", "-1", "1,234", "1e5"].map(parseQty)).toEqual([
      2.5,
      2.5,
      0,
      undefined,
      undefined,
      undefined,
      undefined,
      undefined,
    ]);
  });
  it("says what was just written", () => {
    const phin = { name: "Phin", unit: "g", sub_unit: null, batch_unit: "phin" };
    const cup = { name: "Cốc M", unit: "dây", sub_unit: "cái", batch_unit: null };
    expect(logText(phin, { action: "make", qty: 4 })).toBe("Đã ghi Phin: 4 phin");
    expect(logText(phin, { action: "waste", qty: 300 })).toBe("Đã ghi đổ bỏ Phin: 300 g");
    expect(logText(cup, { action: "in", qty: 2, sub: 10 })).toBe("Đã nhập Cốc M: 2 dây + 10 cái");
    expect(logText(cup, { action: "last" })).toBe("Đã báo sắp hết: Cốc M");
  });
  it("weighs some items and counts the others in whole numbers", () => {
    const i = (unit: string, sub_unit: string | null = null) => ({ unit, sub_unit, tare: null });
    expect([i("g"), i("gói", "g"), i("Lít"), i("kg")].every(mustWeigh)).toBe(true);
    expect([i("hộp"), i("dây", "cái"), i("gói")].some(mustWeigh)).toBe(false);
    expect(entryState(i("chai"), { qty: "2,5", sub: "" })).toBe("part");
    expect(entryState(i("chai"), { qty: "2", sub: "" })).toBe("ok");
    expect(entryState(i("gói", "g"), { qty: "1,5", sub: "20" })).toBe("part");
    expect(entryState(i("gói", "g"), { qty: "1", sub: "20,5" })).toBe("ok");
    expect(entryState(i("dây", "cái"), { qty: "3", sub: "1,5" })).toBe("part");
    expect(entryState(i("kg"), { qty: "1,5", sub: "" })).toBe("ok");
  });
  it("takes 1,5 where the item allows it, never for loose cups", () => {
    const i = (unit: string, sub_unit: string | null, decimals: boolean) => ({
      ...{ unit, sub_unit, decimals, tare: null },
    });
    for (const qty of ["1,5", "1.5", "0,25"])
      expect(entryState(i("gói", null, true), { qty, sub: "" })).toBe("ok");
    expect(entryState(i("gói", null, false), { qty: "1,5", sub: "" })).toBe("part");
    expect(entryState(i("dây", "cái", true), { qty: "1,5", sub: "" })).toBe("part");
    expect(entryState(i("gói", "g", true), { qty: "1,5", sub: "20" })).toBe("part");
    const cup = { id: "c", ...i("dây", "cái", true) } as Item;
    const morning = { items: ["c"] } as NonNullable<StockDay["morning"]>;
    const loose = looseItems({ items: [cup], morning })[0];
    expect(entryState(loose!, { qty: "1,5", sub: "" })).toBe("part");
    expect(amount({ qty: 1.25, sub: 0, unit: "gói", sub_unit: null })).toBe("1,25 gói");
  });
  it("says when a late entry happened and finds made items nobody wrote down", () => {
    const phin = { name: "Phin", unit: "g", sub_unit: null, batch_unit: "phin" };
    expect(logText(phin, { action: "make", qty: 4, back: { days: 1, time: "09:00" } })).toBe(
      "Đã ghi Phin: 4 phin, hôm qua lúc 09:00",
    );
    const base = { store: ID, id: ID, item: ID, action: "make" };
    expect(logInput.safeParse({ ...base, back: { days: 0, time: "08:10" } }).success).toBe(true);
    for (const back of [
      { days: 2, time: "08:10" },
      { days: 1, time: "" },
      { days: 1, time: "24:00" },
    ])
      expect(logInput.safeParse({ ...base, back }).success).toBe(false);
    const i = (id: string, kind: string, is_active = true) => ({ id, kind, is_active });
    const day = {
      items: [i("a", "made"), i("b", "made"), i("c", "made", false), i("d", "bought")] as Item[],
      moves: [
        { item_id: "a", action: "make" },
        { item_id: "b", action: "waste" },
      ] as Move[],
    };
    expect(notMade(day).map((x) => x.id)).toEqual(["b"]);
  });
  it("steps a number up and down at closing", () => {
    expect([stepped("", 1), stepped("", -1), stepped("3", 1), stepped("0", -1)]).toEqual([
      "1",
      "0",
      "4",
      "0",
    ]);
    expect([stepped("2,5", 1), stepped("2,5", -1), stepped("x", 1)]).toEqual(["3", "2", "1"]);
  });
  it("sums up at Ra ca what the shift wrote down", () => {
    const m = (item: string, action: string, qty: number, unit: string, more = {}) => ({
      ...{ item_id: item, item, action, qty, sub: 0, unit, sub_unit: null, by_bill: false },
      ...{ at: "2026-12-25T02:00:00Z", entered_at: null, ...more },
    });
    const day = {
      moves: [
        m("Kem mặn", "make", 1, "mẻ"),
        m("Phin", "make", 3, "phin"),
        m("Phin", "make", 1, "phin"),
        m("Phin", "make", 6, "phin", { at: "2026-12-24T23:00:00Z" }),
        m("Sữa", "in", 10, "hộp", { by_bill: true }),
        m("Chanh", "waste", 2, "quả"),
      ],
      late: [
        m("Đào", "in", 1, "chai", {
          at: "2026-12-24T09:00:00Z",
          entered_at: "2026-12-25T03:00:00Z",
        }),
      ],
      bills: [{ at: "2026-12-25T01:30:00Z", entered_at: null }],
    } as unknown as StockDay;
    expect(shiftNotes(day, "2026-12-25T00:00:00Z")).toEqual({
      in: "1 bill · 1 chai Đào",
      make: "4 phin · 1 mẻ Kem mặn",
      out: "2 quả Chanh",
    });
    expect(shiftNotes(day, "2026-12-25T04:00:00Z")).toEqual({ in: "", make: "", out: "" });
  });
  it("puts weighed items first and the others by shelf", () => {
    const i = (id: string, unit: string, area: string) => ({ id, unit, area, sub_unit: null });
    const list = [i("a", "hộp", "Tủ"), i("b", "g", "Tủ"), i("c", "gói", ""), i("d", "chai", "Tủ")];
    expect(
      countBlocks(list as Item[]).map((b) => [b.title, b.list.map((x) => x.id).join("")]),
    ).toEqual([
      ["Phải cân", "b"],
      ["Tủ", "ad"],
      ["Khác", "c"],
    ]);
    expect(moved(["a", "b", "c"], 2, 0)).toEqual(["c", "a", "b"]);
    expect(moved(["a", "b", "c"], 0, 1)).toEqual(["b", "a", "c"]);
  });
  it("reads the numbers for the buttons", () => {
    expect(parsePicks("8,2, 4  2;0.5")).toEqual([0.5, 2, 4, 8]);
    for (const bad of ["", "a", "0", "1, -2", "2000", "1 2 3 4 5 6 7 8 9 10 11 12 13"])
      expect(parsePicks(bad)).toBeUndefined();
  });
  it("writes amounts", () => {
    const m = { unit: "gói", sub_unit: "g" };
    expect(amount({ ...m, qty: 4, sub: 120 })).toBe("4 gói + 120 g");
    expect(amount({ ...m, qty: 0, sub: 120 })).toBe("120 g");
    expect(amount({ ...m, qty: 0, sub: 0 })).toBe("0 gói");
    expect(netAmount({ qty: 640, sub: 0, unit: "g", sub_unit: null, tare: 180 })).toBe("460 g");
    expect(netAmount({ ...m, qty: 4, sub: 130, tare: 10 })).toBe("4 gói + 120 g");
    expect([num(0.46), num(-0.04), num(12)]).toEqual(["0,5", "0", "12"]);
  });
  it("blank is not zero, and lighter than the box is asked about", () => {
    const kem = { unit: "g", sub_unit: null, tare: 180 };
    const e = (qty: string, sub = "") => ({ qty, sub });
    expect(entryState(kem, undefined)).toBe("empty");
    expect(entryState(kem, e("0"))).toBe("ok");
    expect(entryState(kem, e("90"))).toBe("light");
    expect(entryState(kem, e("640"))).toBe("ok");
    const matcha = { unit: "gói", sub_unit: "g", tare: 10 };
    expect(entryState(matcha, e("4"))).toBe("ok");
    expect(entryState(matcha, e("", "120"))).toBe("ok");
    expect(entryState(matcha, e("4", "x"))).toBe("bad");
    expect(entryState(matcha, e("4", "5"))).toBe("light");
  });
  it("sends every item, blank halves as 0", () => {
    const items = [
      { id: "a", sub_unit: "g" },
      { id: "b", sub_unit: null },
      { id: "blank", sub_unit: null },
    ] as Item[];
    expect(countLines(items, { a: { qty: "", sub: "12,5" }, b: { qty: "3", sub: "9" } })).toEqual({
      a: { qty: 0, sub: 12.5 },
      b: { qty: 3, sub: 0 },
    });
  });
  it("keeps the order of the shelves", () => {
    expect(
      byArea([{ area: "B" }, { area: "A" }, { area: "B" }]).map(([a, l]) => [a, l.length]),
    ).toEqual([
      ["B", 2],
      ["A", 1],
    ]);
  });
  it("Excel file: letters, quotes, no formulas", () => {
    const l = {
      item: '=1+1 "x"',
      qty: 2.5,
      sub: 0,
      tare: 0,
      unit: "hộp",
      sub_unit: null,
      total: 2.5,
    };
    expect(countCsv({ lines: [l as Line] })).toBe(
      '\uFEFF"Tên món";"Đơn vị";"Số lượng còn";"Chi tiết"\r\n"\'=1+1 ""x""";"hộp";"2,5";"2,5 hộp"',
    );
  });
});

describe("orders", () => {
  it("groups by supplier, items without one last", () => {
    const g = bySupplier([
      { supplier: "" },
      { supplier: "Uy Vũ" },
      { supplier: "Sữa A" },
      { supplier: "uy vũ " },
    ]);
    expect(g.map((x) => [x.supplier, x.rows.length])).toEqual([
      ["Uy Vũ", 2],
      ["Sữa A", 1],
      ["", 1],
    ]);
  });
  it("writes the message for the supplier", () =>
    expect(orderText("Cát Linh", [{ item: "Sữa tươi", qty: 10, unit: "hộp" }])).toBe(
      "Cát Linh đặt hàng:\n- Sữa tươi: 10 hộp",
    ));
});

describe("recipes of made items", () => {
  const coffee = {
    id: "c",
    name: "Cà phê",
    unit: "gói",
    sub_unit: "g",
    sub_per_unit: 1000,
  } as Item;
  const rich = { id: "r", name: "Rich", unit: "hộp", sub_unit: null, sub_per_unit: null } as Item;
  const row = (x: object) => ({ item: "c", qty: "200", unit: "g", per: "", made_only: true, ...x });
  it("reads the typed rows, or says which one is wrong", () => {
    const read = (...rows: object[]) => readRecipe(rows.map(row), [coffee, rich]);
    expect(read()).toEqual([]);
    expect(read({})).toEqual([{ item: "c", qty: 200, unit: "g", per: null, made_only: true }]);
    expect(read({ item: "" })).toMatch("chọn nguyên liệu");
    expect(read({}, {})).toMatch("hai lần");
    expect(read({ qty: "0" })).toMatch("nhập lượng");
    expect(read({ item: "r", unit: "ml" })).toMatch("1 hộp Rich là bao nhiêu ml");
    expect(read({ item: "r", unit: "ml", per: "907" })).toMatchObject([{ per: 907 }]);
  });
  it("says lệch only for an ingredient used for nothing else", () => {
    const l = { unit: "gói", sub_unit: "g", per: 1000, made_only: true, recipe: 0.8, used: 1 };
    expect(recipeText(l)).toEqual({
      text: "Theo công thức 800 g, thực tế 1000 g, lệch thiếu 200 g",
      off: true,
    });
    expect(recipeText({ ...l, used: 0.82 })).toMatchObject({ off: false });
    expect(recipeText({ ...l, used: 0.5 })?.text).toMatch("lệch dư 300 g");
    expect(recipeText({ ...l, used: null })?.text).toBe("Theo công thức 800 g");
    expect(recipeText({ ...l, made_only: false })).toEqual({
      text: "trong đó làm món 800 g",
      off: false,
    });
    expect(recipeText({ ...l, recipe: null })).toBeNull();
  });
  it("says what is wrong with a corrected number", () => {
    const milk = { unit: "hộp", sub_unit: null, tare: null };
    const kem = { unit: "g", sub_unit: null, tare: 180 };
    const say = (i: typeof milk | typeof kem, qty: string) =>
      entryHint(entryState(i, { qty, sub: "" }), i);
    expect([
      say(milk, "3"),
      say(milk, "2,5"),
      say(milk, "x"),
      say(milk, ""),
      say(kem, "90"),
    ]).toEqual([
      "",
      "Chỉ đếm số nguyên hộp",
      "Số chưa đúng",
      "Gõ số, hết thì gõ 0",
      "Nhẹ hơn cả vỏ hộp 180 g",
    ]);
  });
});
