import { v1Caller } from "./v1.server";
import { fail } from "./db-error";
import type {
  BillDoneInput,
  BillInput,
  CountFixInput,
  CountInput,
  CupDay,
  HandleCupInput,
  FixInput,
  ItemInput,
  SortInput,
  AddSharedInput,
  ChainSetInput,
  LogInput,
  MissedDay,
  MorningInput,
  OrderInput,
  StockChain,
  StockDay,
  StockInPeriod,
  StockReport,
} from "./stock";

/** Every rule (store, role, on shift, who may correct) is checked by the database functions of SQL 65. */
async function call<T>(name: string, args: Record<string, unknown>, message: string): Promise<T> {
  const ctx = await v1Caller();
  const r = await ctx.supabase.rpc(name, args);
  fail(r.error, message);
  return r.data as T;
}
const SAVE = "Không lưu được. Tải lại trang rồi thử lại.";
const saved = async (name: string, args: Record<string, unknown>) => {
  await call(name, args, SAVE);
  return { ok: true };
};
export const readDay = (d: { store: string; date?: string | undefined }) =>
  call<StockDay>(
    "brewsip_stock_day",
    { _store: d.store, _date: d.date ?? null },
    "Không tải được kho.",
  );
export const readReport = (d: { store: string; date?: string | undefined }) =>
  call<StockReport>(
    "brewsip_stock_report",
    { _store: d.store, _date: d.date ?? null },
    "Không tải được kho.",
  );
export const stockIn = (d: { store: string; from: string; to: string }) =>
  call<StockInPeriod>(
    "brewsip_stock_in",
    { _store: d.store, _from: d.from, _to: d.to },
    "Không tải được hàng đã nhập.",
  );
/** Lists of SQL 107; on a database without it there is no list, and no error either. */
async function list<T>(name: string, store: string, message: string): Promise<T[] | null> {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc(name, { _store: store });
  if (r.error?.code === "PGRST202") return null;
  fail(r.error, message);
  return r.data as T[];
}
export const missed = (store: string) =>
  list<MissedDay>("brewsip_stock_missed", store, "Không tải được những tối không kiểm hàng.");
export const cupDays = (store: string) =>
  list<CupDay>("brewsip_stock_cup_days", store, "Không tải được những ngày cốc lệch.");
export const cupHandle = (d: HandleCupInput) =>
  saved("brewsip_stock_cup_handle", { _store: d.store, _date: d.date, _note: d.note });
export const morning = (d: MorningInput) =>
  saved("brewsip_stock_morning", { _id: d.id, _store: d.store, _lines: d.lines });
export const log = ({ id, store, ...data }: LogInput) =>
  saved("brewsip_stock_log", { _id: id, _store: store, _data: data });
export const batchDone = (move: string) => saved("brewsip_stock_batch_done", { _move: move });
export const fix = (d: FixInput) =>
  saved("brewsip_stock_fix", {
    _move: d.move,
    _reason: d.reason,
    _qty: d.qty ?? null,
    _sub: d.sub ?? null,
  });
export const count = (d: CountInput) =>
  call<{ ok?: true; check?: string[] }>(
    "brewsip_stock_count",
    { _id: d.id, _store: d.store, _lines: d.lines, _sure: d.sure },
    "Không gửi được. Số đã gõ vẫn còn, thử lại sau.",
  );
export const countFix = (d: CountFixInput) =>
  saved("brewsip_stock_count_fix", {
    _count: d.count,
    _item: d.item,
    _qty: d.qty,
    _sub: d.sub,
    _reason: d.reason,
  });
export const countReopen = (d: { count: string; reason: string }) =>
  saved("brewsip_stock_count_reopen", { _count: d.count, _reason: d.reason });
export const order = (d: OrderInput) =>
  saved("brewsip_stock_order", { _store: d.store, _lines: d.lines });
export const orderCancel = (id: string) => saved("brewsip_stock_order_cancel", { _order: id });
export const itemSave = ({ id, store, ...data }: ItemInput) =>
  saved("brewsip_stock_item_save", { _id: id, _store: store, _data: data });
export const itemSort = (d: SortInput) =>
  saved("brewsip_stock_sort", { _store: d.store, _items: d.items });
/** Danh sách món chung (SQL 129): the chosen items, with the unit of the list and the settings of the store that had them first. */
export const addShared = (d: AddSharedInput) =>
  saved("brewsip_stock_add_shared", { _store: d.store, _items: d.items });
/** The Owner's list of both stores at once (SQL 130). */
export const readChain = () =>
  call<StockChain>("brewsip_stock_chain", {}, "Không tải được danh sách món.");
export const chainSet = (d: ChainSetInput) =>
  saved("brewsip_stock_chain_set", { _item: d.item, _store: d.store, _on: d.on });
export const billAdd = (d: BillInput) =>
  saved("brewsip_stock_bill_add", {
    _id: d.id,
    _store: d.store,
    _paths: d.paths,
    _back: d.back ?? null,
  });
export const billDone = (d: BillDoneInput) =>
  saved("brewsip_stock_bill_done", { _bill: d.bill, _lines: d.lines, _supplier: d.supplier });
export const billVoid = (id: string) => saved("brewsip_stock_bill_void", { _bill: id });
