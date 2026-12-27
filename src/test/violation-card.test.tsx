import { fireEvent, render, screen } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import { ViolationCard } from "@/components/ViolationCard";
import type { Violation } from "@/lib/performance";

const record = (status: Violation["status"]) =>
  ({
    id: "r1",
    status,
    incident_date: "2026-12-23",
    description: "Đến lúc 7:20",
    employee_explanation: null,
    rule_snapshot: { violation_name: "Đi muộn 16–30 phút", severity: "V1", point_deduction: 5 },
  }) as Violation;

it.each([
  ["pending", "Chưa trừ"],
  ["approved", "Đã trừ"],
  ["rejected", "Không trừ"],
] as const)("a %s report shows who and how many points (%s)", (status, note) => {
  const open = vi.fn();
  render(<ViolationCard record={record(status)} name="Lan" selected={false} onOpen={open} />);
  const card = screen.getByRole("button", { name: /Lan/ });
  expect(card.textContent).toContain(`${note}5điểm`);
  expect(card.textContent).toContain("23/12/2026");
  fireEvent.click(card);
  expect(open).toHaveBeenCalledOnce();
});
