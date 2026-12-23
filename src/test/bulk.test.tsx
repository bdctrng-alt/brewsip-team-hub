import { beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { BulkApprove } from "@/components/BulkApprove";
import { BULK_MAX, runBulk, type BulkResult } from "@/lib/bulk";
import { approveRequestsInput } from "@/lib/requests";
import { overviewTotal, type StoreLine } from "@/lib/overview";

const items = ["a", "b", "c"].map((id) => ({ id, text: `Biên bản ${id}` }));
const show = (run: (ids: string[]) => Promise<BulkResult>, list = items) =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <BulkApprove items={list} what="biên bản" run={run} keys={["k"]} />
    </QueryClientProvider>,
  );
beforeEach(cleanup);

describe("approving several at once", () => {
  it("goes on after a refused item and says which one and why", async () => {
    const r = await runBulk([{ id: "a" }, { id: "b" }, { id: "c" }], async ({ id }) => {
      if (id === "b") throw new Error("Đã xử lý rồi");
    });
    expect(r).toEqual({
      ok: false,
      done: ["a", "c"],
      failed: [{ id: "b", error: "Đã xử lý rồi" }],
    });
  });
  it("limits one request and needs at least one", () => {
    const id = "7eb9b03f-9faa-44b3-ad41-de6d5eb3d640";
    expect(approveRequestsInput.safeParse({ ids: [] }).success).toBe(false);
    expect(approveRequestsInput.safeParse({ ids: Array(BULK_MAX + 1).fill(id) }).success).toBe(
      false,
    );
  });
  it("ticks nothing by itself and sends only what was ticked", async () => {
    const run = vi.fn(async (ids: string[]) => ({
      ok: false,
      done: [ids[0]!],
      failed: [{ id: "c", error: "Phiên bản đã thay đổi." }],
    }));
    show(run);
    fireEvent.click(screen.getByText("Duyệt nhiều biên bản một lần"));
    const send = screen.getByText("Duyệt 0 biên bản đã chọn") as HTMLButtonElement;
    expect(send.disabled).toBe(true);
    fireEvent.click(screen.getByLabelText("Biên bản a"));
    fireEvent.click(screen.getByLabelText("Biên bản c"));
    fireEvent.click(screen.getByText("Duyệt 2 biên bản đã chọn"));
    await waitFor(() => expect(screen.getByRole("status").textContent).toContain("Đã duyệt 1"));
    expect(run.mock.calls[0]![0]).toEqual(["a", "c"]);
    expect(screen.getByRole("status").textContent).toContain("Phiên bản đã thay đổi.");
  });
  it("picks all shown, at most the limit", async () => {
    const run = vi.fn(async (ids: string[]) => ({ ok: true, done: ids, failed: [] }));
    const many = Array.from({ length: BULK_MAX + 5 }, (_, i) => ({ id: `i${i}`, text: `x${i}` }));
    show(run, many);
    fireEvent.click(screen.getByText("Duyệt nhiều biên bản một lần"));
    fireEvent.click(screen.getByLabelText(/Chọn tất cả/));
    fireEvent.click(screen.getByText(`Duyệt ${BULK_MAX} biên bản đã chọn`));
    await waitFor(() => expect(run.mock.calls[0]![0]).toHaveLength(BULK_MAX));
  });
  it("stays hidden for a single item", () => {
    show(vi.fn(), items.slice(0, 1));
    expect(screen.queryByText(/Duyệt nhiều/)).toBeNull();
  });
});

it("adds the stores up for the total line", () => {
  const line = (pay: number, hours: number) =>
    ({
      store_id: "s",
      store_name: "S",
      staff: 1,
      no_pay: 0,
      hours,
      pay,
      late: 1,
      violations: 0,
      points: 0,
      checklists: 2,
      checklists_done: 1,
    }) as StoreLine;
  expect(overviewTotal([line(1000, 2.5), line(500, 3)])).toMatchObject({
    pay: 1500,
    hours: 5.5,
    staff: 2,
    checklists_done: 2,
  });
});
