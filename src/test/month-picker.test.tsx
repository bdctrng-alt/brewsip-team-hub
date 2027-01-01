import { fireEvent, render, screen } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import { MonthPicker } from "@/components/MonthPicker";
import { monthChoices, shiftMonth } from "@/lib/period";

it("steps over the new year both ways", () => {
  expect(shiftMonth("2027-01", -1)).toBe("2026-12");
  expect(shiftMonth("2026-12", 1)).toBe("2027-01");
});
it("lists months newest first, never past max, always with the picked one", () => {
  const l = monthChoices("2027-01", "2027-01", "2027-01");
  expect(l.slice(0, 2)).toEqual(["2027-01", "2026-12"]);
  expect(monthChoices("2024-02", "2027-01").at(-1)).toBe("2024-02");
});
it("goes to last month with the button and with the list", () => {
  const pick = vi.fn();
  render(<MonthPicker value="2027-01" max="2027-01" onChange={pick} />);
  fireEvent.click(screen.getByRole("button", { name: "Tháng trước" }));
  fireEvent.change(screen.getByLabelText("Tháng"), { target: { value: "2026-12" } });
  expect(pick.mock.calls).toEqual([["2026-12"], ["2026-12"]]);
  expect(screen.getByRole("button", { name: "Tháng sau" })).toHaveProperty("disabled", true);
});
