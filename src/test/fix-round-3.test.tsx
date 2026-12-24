import { beforeEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const call = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", () => ({
  useServerFn: (f: unknown) => (a: unknown) => call(f, a),
}));
vi.mock("@/lib/operations.functions", () => ({
  getShift: "shift",
  saveResponse: "save",
  completeShift: "close",
  saveShiftInfo: "info",
  startShift: "start",
  saveChecklist: "template",
  uploadOperationalFile: "upload",
  readOperationalFile: "read",
}));
vi.mock("@/lib/checklist.functions", () => ({}));
vi.mock("@/components/ChecklistDay", () => ({ useChecklistDay: () => ({ data: undefined }) }));
vi.mock("@/components/ShiftKpiPanel", () => ({ ShiftKpiPanel: () => null }));
vi.mock("@/components/PersonName", () => ({ PersonName: () => null }));
vi.mock("@/components/AuthProvider", () => ({
  useAuth: () => ({
    access: {
      userId: "u",
      owner: false,
      active: true,
      stores: [{ id: "s", store_name: "TP", is_active: true }],
      storeRoles: [{ store_id: "s", role: "staff" }],
    },
  }),
}));
import { ShiftDetails } from "@/components/ChecklistForms";
import { isSaved } from "@/lib/saved-toast";

const item = (id: string, evidence: boolean) => ({
  id,
  label: `Việc ${id}`,
  required: true,
  evidence_required: evidence,
  weight: 2,
});
let refuse = false;
beforeEach(() => {
  refuse = false;
  call.mockReset();
  call.mockImplementation((f: string) => {
    if (f === "save") {
      return refuse ? Promise.reject(new Error("Bạn chưa vào ca.")) : Promise.resolve({ saved: 1 });
    }
    return Promise.resolve({
      run: {
        id: "r",
        store_id: "s",
        kind: "opening",
        status: "open",
        run_date: "2026-12-23",
        shift: "Ca 1",
        template_snapshot: { name: "Mở ca", items: [item("a", false), item("b", true)] },
      },
      responses: [],
    });
  });
});
const open = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <ShiftDetails id="r" onClose={vi.fn()} />
    </QueryClientProvider>,
  );

describe("checklist: one tap saves", () => {
  it("saves the item at once", async () => {
    open();
    fireEvent.click(await screen.findByLabelText("Đã làm xong: Việc a"));
    await waitFor(() =>
      expect(call).toHaveBeenCalledWith("save", {
        data: { run_id: "r", item_id: "a", completed: true, note: "", evidence_paths: [] },
      }),
    );
  });
  it("puts the tick back when the save is refused", async () => {
    refuse = true;
    open();
    const box = await screen.findByLabelText("Đã làm xong: Việc a");
    fireEvent.click(box);
    expect(await screen.findByText("Bạn chưa vào ca.")).toBeInTheDocument();
    expect(box).not.toBeChecked();
  });
  it("asks for the photo first when one is needed", async () => {
    open();
    expect(await screen.findByLabelText("Đã làm xong: Việc b")).toBeDisabled();
    expect(screen.getByText(/Tải ảnh lên trước/)).toBeInTheDocument();
  });
});

it("the 'Đã lưu.' notice shows for saves only", () => {
  expect([isSaved(""), isSaved({ ok: true }), isSaved({ saved: true })]).toEqual([
    true,
    true,
    true,
  ]);
  expect(
    [undefined, "Không lưu được.", { ok: false }, { saved: false }, { temp_password: "x" }].some(
      isSaved,
    ),
  ).toBe(false);
});
