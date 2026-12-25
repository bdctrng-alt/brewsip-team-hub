import { cleanup, render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, expect, it, vi } from "vitest";
import type { Birthday } from "@/lib/birthdays";

const load = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", () => ({ useServerFn: (f: unknown) => f }));
vi.mock("@/lib/birthdays.functions", () => ({ getBirthdaysToday: load }));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "u1" } }) }));
import { BirthdayNotice } from "@/components/BirthdayNotice";

const who = (full_name: string, store_name: string, is_me = false): Birthday => ({
  id: full_name,
  full_name,
  store_name,
  is_me,
});
const show = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <BirthdayNotice />
    </QueryClientProvider>,
  );
afterEach(cleanup);

it("tells everybody whose birthday it is", async () => {
  load.mockResolvedValue([
    who("An", "Cát Linh"),
    who("Bình", "Thái Phiên"),
    who("Chi", "Thái Phiên"),
  ]);
  show();
  const box = await screen.findByLabelText("Sinh nhật hôm nay");
  expect(box.textContent).toContain(
    "Hôm nay là sinh nhật của An (Cát Linh), Bình (Thái Phiên) và Chi (Thái Phiên).",
  );
});
it("greets the person whose birthday it is", async () => {
  load.mockResolvedValue([who("An", "Cát Linh", true)]);
  show();
  expect((await screen.findByLabelText("Sinh nhật hôm nay")).textContent).toBe(
    "Chúc mừng sinh nhật bạn!",
  );
});
it("shows nothing on other days or when loading fails", async () => {
  load.mockResolvedValueOnce([]).mockRejectedValueOnce(new Error("x"));
  for (const n of [1, 2]) {
    const v = show();
    await vi.waitFor(() => expect(load.mock.results.length).toBeGreaterThanOrEqual(n));
    await new Promise((r) => setTimeout(r, 20));
    expect(v.container.textContent).toBe("");
    v.unmount();
  }
});
