import "@testing-library/jest-dom/vitest";
import { beforeEach } from "vitest";
import { forgetContracts } from "@/lib/contract.server";

beforeEach(() => forgetContracts());

Object.defineProperty(window, "scrollTo", {
  writable: true,
  value: () => {},
});

Object.defineProperty(window, "matchMedia", {
  writable: true,
  value: (query: string) => ({
    matches: false,
    media: query,
    onchange: null,
    addListener: () => {},
    removeListener: () => {},
    addEventListener: () => {},
    removeEventListener: () => {},
    dispatchEvent: () => {},
  }),
});
