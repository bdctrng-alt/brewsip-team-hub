import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { SPLASH_SCRIPT } from "@/components/Splash";

const open = (url: string) => {
  delete document.documentElement.dataset["splash"];
  window.history.replaceState(null, "", url);
  new Function(SPLASH_SCRIPT)();
  return document.documentElement.dataset["splash"] !== undefined;
};

describe("opening animation", () => {
  beforeEach(() => sessionStorage.clear());
  afterEach(() => {
    delete document.documentElement.dataset["splash"];
    window.history.replaceState(null, "", "/");
  });

  it("plays once when the app is opened", () => {
    expect(open("/?from=&to=")).toBe(true);
    expect(open("/?from=&to=")).toBe(false);
  });

  it.each([
    "/cham-cong?c=abc",
    "/?from=&to=#tb=%7B%7D",
    "/?from=2026-12-01&to=",
    "/lich-lam#tb=%7B%7D",
    "/kiosk/abc",
    "/login",
  ])("goes straight to %s", (url) => expect(open(url)).toBe(false));
});
