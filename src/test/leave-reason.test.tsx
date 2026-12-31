import { expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const call = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", () => ({
  useServerFn: (f: string) => (a: { data: unknown }) => call(f, a?.data),
}));
vi.mock("@tanstack/react-router", () => ({
  Link: () => null,
  createFileRoute: () => (o: object) => ({
    options: o,
    useSearch: () => ({ c: "a.b.c" }),
    useNavigate: () => vi.fn(),
  }),
}));
vi.mock("@/lib/attendance.functions", () => ({
  getMyAttendance: "mine",
  punchAttendance: "punch",
  scanAttendance: "scan",
}));
vi.mock("@/lib/shift-revenue.functions", () => ({
  getMyRevenueDue: "due",
  saveMyRevenue: "revenue",
}));
vi.mock("@/components/AppShell", () => ({ PageHeader: () => null }));
vi.mock("@/components/RegisterReminder", () => ({ RegisterReminder: () => null }));
vi.mock("@/components/OtNoteBox", () => ({ OtNoteBox: () => null }));
vi.mock("@/components/LeavingStock", () => ({
  LeavingStock: () => null,
  CountOrLeave: () => null,
}));
vi.mock("@/components/StockMorning", () => ({ MorningPrompt: () => null }));
vi.mock("@/components/StockQuick", () => ({ STOCK: "v1-stock" }));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "u" } }) }));
import { Route } from "@/routes/_authenticated/cham-cong";

it("Ra ca without the reason leads to the empty box instead of a dead button", async () => {
  Element.prototype.scrollIntoView = vi.fn();
  call.mockImplementation((fn: string) =>
    Promise.resolve(
      fn === "scan"
        ? {
            store_name: "Cát Linh",
            today: [],
            stock: true,
            out_outside: 14,
            note_after: 10,
            open: { shift_name: "Ca Chiều 5", start: "12:00", end: "17:00", check_in: null },
          }
        : fn === "mine" || fn === "due"
          ? []
          : { id: "r", check_out: null, paid_minutes: 286 },
    ),
  );
  const Page = Route.options.component!;
  render(
    <QueryClientProvider client={new QueryClient()}>
      <Page />
    </QueryClientProvider>,
  );
  const out = await screen.findByRole("button", { name: "Đã ghi đủ, Ra ca" });
  expect(out).toBeEnabled();
  // A reminder only: nothing to tick, the button works without it.
  expect(screen.getByText("Bạn đã dọn quầy và giao ca chưa?")).toBeInTheDocument();
  expect(screen.queryByRole("checkbox")).toBeNull();
  expect(screen.queryByRole("alert")).toBeNull();
  fireEvent.click(out);
  const box = screen.getByLabelText(/Vì sao bạn ra ca muộn/);
  expect(box).toHaveFocus();
  expect(screen.getByText("Gõ lý do vào ô này rồi bấm Ra ca.")).toBeInTheDocument();
  expect(screen.getByText(/còn 1 ô lý do/)).toBeInTheDocument();
  expect(call).not.toHaveBeenCalledWith("punch", expect.anything());
  fireEvent.change(box, { target: { value: "Khách đông" } });
  expect(screen.queryByRole("alert")).toBeNull();
  fireEvent.click(out);
  await waitFor(() =>
    expect(call).toHaveBeenCalledWith(
      "punch",
      expect.objectContaining({ action: "out", note: "Khách đông" }),
    ),
  );
});

it("Ra ca asks for the revenue of the part that ends, sends it first, or lets it be skipped", async () => {
  Element.prototype.scrollIntoView = vi.fn();
  call.mockReset();
  const due = (slot: string, from: string, to: string) => ({
    store_id: "s",
    store_name: "Cát Linh",
    date: "2027-01-02",
    slot,
    from,
    to,
  });
  call.mockImplementation((fn: string, data: { leaving?: boolean; revenue?: number }) =>
    Promise.resolve(
      fn === "scan"
        ? {
            store_name: "Cát Linh",
            today: [],
            open: { shift_name: "Ca Chiều 5", start: "12:00", end: "17:00", check_in: null },
          }
        : fn === "mine"
          ? []
          : fn === "due"
            ? data.leaving
              ? [due("morning", "07:00", "12:00"), due("afternoon", "12:00", "17:00")]
              : []
            : fn === "revenue"
              ? { saved: true, revenue: data.revenue }
              : { id: "r", check_out: null, paid_minutes: 300 },
    ),
  );
  const Page = Route.options.component!;
  render(
    <QueryClientProvider client={new QueryClient()}>
      <Page />
    </QueryClientProvider>,
  );
  const box = await screen.findByLabelText(/Ca chiều/);
  fireEvent.click(screen.getByRole("button", { name: "Ra ca" }));
  expect(screen.getByText(/còn 2 ô/)).toBeInTheDocument();
  expect(call).not.toHaveBeenCalledWith("punch", expect.anything());
  fireEvent.change(box, { target: { value: "42000" } });
  expect(screen.getByText(/gõ đủ số chưa/)).toBeInTheDocument();
  fireEvent.change(box, { target: { value: "4200000" } });
  expect(box).toHaveValue("4.200.000");
  fireEvent.click(screen.getAllByRole("checkbox")[0]!);
  fireEvent.click(screen.getByRole("button", { name: "Ra ca" }));
  await screen.findByText(/Đã gửi doanh thu Ca chiều/);
  const order = call.mock.calls.map((c) => c[0]).filter((f) => f === "revenue" || f === "punch");
  expect(order).toEqual(["revenue", "punch"]);
  expect(call).toHaveBeenCalledWith("revenue", {
    store: "s",
    date: "2027-01-02",
    slot: "afternoon",
    revenue: 4200000,
  });
});
