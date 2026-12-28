import { z } from "zod";
import { slotSchema, type Slot } from "./checklist";

/** SQL 87, Owner 2026-12-28: a mistake with a customer costs points only when it was found, never when the person owned up. */
export const MISTAKES = {
  missing: "Thiếu topping hoặc thiếu món",
  wrong: "Làm sai món",
  quality: "Pha chưa đạt",
  service: "Phục vụ chậm hoặc thái độ",
  other: "Lỗi khác với khách",
} as const;
export type MistakeKind = keyof typeof MISTAKES;
export const FOUND_BY = {
  self: "Tự báo",
  manager: "Quản lý phát hiện",
  customer: "Khách phản ánh",
} as const;
export type FoundBy = keyof typeof FOUND_BY;

export const mistakesInput = z.object({
  store: z.uuid(),
  month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/),
});
export const mistakeInput = z.object({
  store: z.uuid(),
  employee: z.uuid(),
  date: z.iso.date(),
  slot: slotSchema,
  kind: z.enum(["missing", "wrong", "quality", "service", "other"]),
  found_by: z.enum(["self", "manager", "customer"]),
  note: z.string().trim().max(1000),
});
export type MistakeInput = z.infer<typeof mistakeInput>;

export type Mistake = {
  id: string;
  employee_id: string;
  name: string;
  date: string;
  slot: Slot;
  kind: MistakeKind;
  found_by: FoundBy;
  note: string;
  at: string;
  by_name: string | null;
  mine: boolean;
  violation_id: string | null;
  status: "pending" | "approved" | "rejected" | null;
  points: number | null;
};
export type MistakesData = {
  /** Trưởng ca and up: may write about somebody else. */
  can_report: boolean;
  /** Quản lý and up: points come off at once, and a line may be removed. */
  can_manage: boolean;
  now_slot: Slot;
  /** The caller's own profile at this store. */
  me: string | null;
  points: { manager: number | null; customer: number | null };
  shift_bonus: number;
  people: { id: string; name: string }[];
  items: Mistake[];
};

const money = (n: number) => `${n.toLocaleString("vi-VN")}đ`;

/** What a choice in the form leads to, said before it is saved. */
export function mistakeEffect(
  found_by: FoundBy,
  d: Pick<MistakesData, "points" | "shift_bonus" | "can_manage">,
) {
  if (found_by === "self") return "Không trừ điểm, vẫn được thưởng ca.";
  const p = d.points[found_by];
  if (p === null) return "Cửa hàng chưa bật lỗi này trong Danh sách lỗi và điểm trừ.";
  return `Trừ ${p} điểm và mất thưởng ca ${money(d.shift_bonus)} của ca đó${
    d.can_manage ? "" : ", sau khi quản lý duyệt"
  }. Các bạn cùng ca không bị ảnh hưởng.`;
}

/** What a saved line means now. */
export function mistakeResult(m: Pick<Mistake, "found_by" | "status" | "points">) {
  if (m.found_by === "self") return "Không trừ điểm";
  if (m.status === "approved") return `Đã trừ ${m.points ?? "?"} điểm, mất thưởng ca này`;
  return m.status === "pending" ? "Chờ quản lý duyệt, chưa trừ điểm" : "Không trừ điểm";
}

/** The person already owned up to this very mistake: the manager should know before taking points. */
export function ownedUp(
  items: Mistake[],
  f: { employee: string; date: string; slot: string; kind: string },
) {
  return items.find(
    (m) =>
      m.found_by === "self" &&
      m.employee_id === f.employee &&
      m.date === f.date &&
      m.slot === f.slot &&
      m.kind === f.kind,
  );
}
