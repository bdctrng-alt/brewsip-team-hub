import { beforeEach, describe, expect, it, vi } from "vitest";
const caller = vi.hoisted(() => vi.fn());
vi.mock("@/lib/v1.server", () => ({ v1Caller: caller }));
import { cancel, decide, propose, readCandidates, readProposals } from "@/lib/raise.server";
import {
  canDecideRaise,
  canUseRaises,
  decideInput,
  formatVnd,
  proposeInput,
  raisePercent,
} from "@/lib/raise";
import type { Access } from "@/lib/access";

const store = "67b75b42-99e8-40f2-91f2-22dca56a7e19",
  other = "8a1c0e57-3b0a-4f62-9d7e-1f2a3b4c5d6e",
  id = "7eb9b03f-9faa-44b3-ad41-de6d5eb3d640";
const access = (over: Partial<Access> = {}): Access => ({
  userId: id,
  active: true,
  owner: false,
  stores: [
    { id: store, is_active: true, store_name: "TP" },
    { id: other, is_active: true, store_name: "CL" },
  ],
  storeRoles: [],
  ...over,
});
type Mock = ReturnType<typeof vi.fn>;
let rpc: Mock;
let calls: Record<string, unknown>;
beforeEach(() => {
  calls = {};
  rpc = vi.fn(async (name: string, args?: unknown) => {
    calls[name] = args;
    return name === "brewsip_raise_contract" ? { data: 6, error: null } : { data: [], error: null };
  });
  caller.mockResolvedValue({ supabase: { rpc }, access: access() });
});

describe("raise rules (client-safe)", () => {
  it("page is for Owner, Partners, Managers and (2026-12-22) Trưởng ca, not Nhân viên", () => {
    expect(canUseRaises(access({ owner: true }))).toBe(true);
    expect(
      canUseRaises(
        access({
          storeRoles: [{ store_id: store, role: "manager", can_view_compensation: false }],
        }),
      ),
    ).toBe(true);
    for (const role of ["operating_partner", "partner", "shift_leader"] as const)
      expect(
        canUseRaises(
          access({ storeRoles: [{ store_id: store, role, can_view_compensation: false }] }),
        ),
      ).toBe(true);
    for (const role of ["staff"] as const)
      expect(
        canUseRaises(
          access({ storeRoles: [{ store_id: store, role, can_view_compensation: false }] }),
        ),
      ).toBe(false);
    expect(canUseRaises(access({ owner: true, active: false }))).toBe(false);
  });
  it("Owner or a store Partner decides; Manager and Operating Partner never", () => {
    expect(canDecideRaise(access({ owner: true }))).toBe(true);
    expect(
      canDecideRaise(
        access({
          storeRoles: [{ store_id: store, role: "partner", can_view_compensation: false }],
        }),
      ),
    ).toBe(true);
    for (const role of ["manager", "operating_partner", "shift_leader", "staff"] as const)
      expect(
        canDecideRaise(
          access({
            storeRoles: [{ store_id: store, role, can_view_compensation: true, can_approve: true }],
          }),
        ),
      ).toBe(false);
  });
  it("a proposal needs an amount and a reason", () => {
    const base = { employee_id: id, proposed_base_salary: null, reason: "Làm tốt" };
    expect(proposeInput.safeParse({ ...base, proposed_hourly_rate: 26000 }).success).toBe(true);
    expect(proposeInput.safeParse({ ...base, proposed_hourly_rate: null }).success).toBe(false);
    expect(
      proposeInput.safeParse({ ...base, proposed_hourly_rate: 26000, reason: "  " }).success,
    ).toBe(false);
    expect(proposeInput.safeParse({ ...base, proposed_hourly_rate: -1 }).success).toBe(false);
  });
  it("rejecting or asking for changes needs a reason, approving does not", () => {
    expect(
      decideInput.safeParse({ id, action: "approve", note: "", effective_date: "" }).success,
    ).toBe(true);
    for (const action of ["reject", "request_changes"] as const)
      expect(decideInput.safeParse({ id, action, note: "", effective_date: "" }).success).toBe(
        false,
      );
  });
  it("formats money and percentages", () => {
    expect(formatVnd(null)).toBe("—");
    expect(raisePercent(24000, 26000)).toBe(8.3);
    expect(raisePercent(null, 26000)).toBeNull();
    expect(raisePercent(0, 26000)).toBeNull();
  });
});

describe("raise server paths (synthetic client, not live database)", () => {
  it("missing SQL 14 blocks every request", async () => {
    rpc.mockImplementation(async () => ({ data: 4, error: null }));
    await expect(readCandidates({})).rejects.toThrow("đang khóa");
    expect(rpc).toHaveBeenCalledTimes(1);
  });
  it("lists candidates and proposals through RPCs only", async () => {
    await readCandidates({ store });
    expect(calls["brewsip_raise_candidates"]).toEqual({ _store: store });
    rpc.mockImplementation(async (name: string) =>
      name === "brewsip_raise_contract"
        ? { data: 6, error: null }
        : { data: [{ id, total: 21 }], error: null },
    );
    const r = await readProposals({ status: "pending", page: 2 });
    expect(r.count).toBe(21);
  });
  it("proposal sends only amounts and reason; actor comes from the database", async () => {
    await propose({
      employee_id: id,
      proposed_base_salary: null,
      proposed_hourly_rate: 26000,
      reason: "Làm tốt",
    });
    expect(calls["brewsip_propose_raise"]).toEqual({
      _employee: id,
      _base: null,
      _hourly: 26000,
      _reason: "Làm tốt",
    });
  });
  it("a caller who is neither Owner nor Partner cannot reach the decision RPC", async () => {
    await expect(decide({ id, action: "approve", note: "", effective_date: "" })).rejects.toThrow(
      "Chỉ Owner",
    );
    expect(calls["brewsip_decide_raise"]).toBeUndefined();
  });
  it("Owner decision passes an empty date as today (null)", async () => {
    caller.mockResolvedValue({ supabase: { rpc }, access: access({ owner: true }) });
    await decide({ id, action: "approve", note: "", effective_date: "" });
    expect(calls["brewsip_decide_raise"]).toEqual({
      _id: id,
      _action: "approve",
      _note: "",
      _effective: null,
    });
  });
  it("database messages in Vietnamese are shown; others are replaced", async () => {
    rpc.mockImplementation(async (name: string) =>
      name === "brewsip_raise_contract"
        ? { data: 6, error: null }
        : { data: null, error: { message: "Nhân viên này đã có đề xuất đang chờ duyệt" } },
    );
    await expect(
      propose({
        employee_id: id,
        proposed_base_salary: 1,
        proposed_hourly_rate: null,
        reason: "x",
      }),
    ).rejects.toThrow("đang chờ duyệt");
    rpc.mockImplementation(async (name: string) =>
      name === "brewsip_raise_contract"
        ? { data: 6, error: null }
        : { data: null, error: { message: "permission denied for table raise_proposals" } },
    );
    await expect(cancel(id)).rejects.toThrow("Không hủy được đề xuất.");
  });
});
