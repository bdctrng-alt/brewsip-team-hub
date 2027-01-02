import { gridDayLabel, isoWeekday, weekDays, weekLabel, type ScheduleWeek } from "@/lib/schedule";

// Owner 2027-01-02: a phone screenshot of Lịch làm cuts off the last days, so the whole week is drawn
// as one picture to send to staff. The picture leaves the app: no leave reasons, no "đã xem".

export type DayPart = "sang" | "chieu" | "toi";
export function dayPart(start: string): DayPart {
  const h = Number(start.slice(0, 2));
  return h < 12 ? "sang" : h < 17 ? "chieu" : "toi";
}

export type ImageShift = { name: string; time: string; part: DayPart | "leave" };
export type ImageRow = { name: string; position: string; cells: ImageShift[][] };

/** Same people, order and shifts as the Lịch làm table. */
export function weekImageRows(d: ScheduleWeek): ImageRow[] {
  const days = weekDays(d.week_start);
  return d.employees
    .map((e) => {
      const own = d.assignments
        .filter((a) => a.employee_id === e.id)
        .sort((a, b) => a.start.localeCompare(b.start));
      return {
        name: e.name,
        position: e.position ?? "",
        cells: days.map((day) =>
          own
            .filter((a) => a.date === day)
            .map((a) => ({
              name: a.shift_name,
              time: a.leave_reason ? "Nghỉ phép" : `${a.start} – ${a.end}`,
              part: a.leave_reason ? ("leave" as const) : dayPart(a.start),
            })),
        ),
      };
    })
    .filter((r) => r.cells.some((c) => c.length > 0));
}

const COLOR: Record<ImageShift["part"], { bg: string; line: string; text: string }> = {
  sang: { bg: "#fffbeb", line: "#fcd34d", text: "#78350f" },
  chieu: { bg: "#f0f9ff", line: "#7dd3fc", text: "#0c4a6e" },
  toi: { bg: "#f5f3ff", line: "#c4b5fd", text: "#4c1d95" },
  leave: { bg: "#f1f5f9", line: "#cbd5e1", text: "#475569" },
};
const FONT = '"Be Vietnam Pro", system-ui, sans-serif';
const SCALE = 2;
const PAD = 24;
const TOP = 92;
const HEAD = 48;
const COL_W = 138;
const CARD_H = 46;
const GAP = 5;

export async function drawWeekImage(d: ScheduleWeek, storeName: string): Promise<Blob> {
  const days = weekDays(d.week_start);
  const rows = weekImageRows(d);
  const title = `Lịch làm ${storeName}`;
  const draft = d.status !== "published";
  // Web fonts load per letter group: ask for the letters used, or Vietnamese marks fall back.
  const text = JSON.stringify(rows) + title + "Tuần Nhân viên Bản nháp, chưa công bố";
  await Promise.all(
    [400, 600, 700].map((w) => document.fonts?.load(`${w} 16px ${FONT}`, text).catch(() => [])),
  );

  const canvas = document.createElement("canvas");
  const c = canvas.getContext("2d");
  if (!c) throw new Error("Máy này không tạo được ảnh.");
  // The given name comes last in a Vietnamese name, so the column fits the longest one.
  c.font = `600 16px ${FONT}`;
  const longest = Math.max(0, ...rows.map((r) => c.measureText(r.name).width));
  const NAME_W = Math.min(320, Math.max(150, Math.ceil(longest) + 26));

  const heights = rows.map((r) => {
    const most = Math.max(1, ...r.cells.map((c) => c.length));
    return most * (CARD_H + GAP) + GAP + 4;
  });
  const tableW = NAME_W + COL_W * 7;
  const tableH = HEAD + heights.reduce((a, b) => a + b, 0);
  const width = PAD * 2 + tableW;
  const height = TOP + tableH + PAD;
  canvas.width = width * SCALE;
  canvas.height = height * SCALE;
  c.scale(SCALE, SCALE);
  c.textBaseline = "middle";

  const write = (
    s: string,
    x: number,
    y: number,
    size: number,
    weight: number,
    color: string,
    max: number,
    align: CanvasTextAlign = "left",
  ) => {
    c.font = `${weight} ${size}px ${FONT}`;
    c.fillStyle = color;
    c.textAlign = align;
    let t = s;
    while (t.length > 1 && c.measureText(t).width > max) t = `${t.replace(/…$/, "").slice(0, -1)}…`;
    c.fillText(t, x, y);
  };
  const line = (x1: number, y1: number, x2: number, y2: number) => {
    c.strokeStyle = "#e2e8f0";
    c.lineWidth = 1;
    c.beginPath();
    c.moveTo(x1, y1);
    c.lineTo(x2, y2);
    c.stroke();
  };

  c.fillStyle = "#ffffff";
  c.fillRect(0, 0, width, height);
  write(title, PAD, 36, 24, 700, "#123f8f", tableW);
  write(`Tuần ${weekLabel(d.week_start)}`, PAD, 66, 17, 600, "#334155", tableW / 2);
  if (draft)
    write("Bản nháp, chưa công bố", width - PAD, 66, 16, 600, "#b45309", tableW / 2, "right");

  c.fillStyle = "#f1f5f9";
  c.fillRect(PAD, TOP, tableW, HEAD);
  write("Nhân viên", PAD + 12, TOP + HEAD / 2, 15, 600, "#475569", NAME_W - 20);
  days.forEach((day, i) =>
    write(
      gridDayLabel(day),
      PAD + NAME_W + COL_W * (i + 0.5),
      TOP + HEAD / 2,
      15,
      600,
      isoWeekday(day) === 7 ? "#dc2626" : "#334155",
      COL_W - 8,
      "center",
    ),
  );

  let y = TOP + HEAD;
  rows.forEach((r, n) => {
    const h = heights[n]!;
    const mid = y + h / 2;
    write(r.name, PAD + 12, r.position ? mid - 9 : mid, 16, 600, "#0f172a", NAME_W - 20);
    if (r.position) write(r.position, PAD + 12, mid + 12, 13, 400, "#64748b", NAME_W - 20);
    r.cells.forEach((cell, i) =>
      cell.forEach((s, k) => {
        const x = PAD + NAME_W + COL_W * i + 4;
        const top = y + GAP + 2 + k * (CARD_H + GAP);
        const col = COLOR[s.part];
        c.beginPath();
        c.roundRect(x, top, COL_W - 8, CARD_H, 7);
        c.fillStyle = col.bg;
        c.fill();
        c.strokeStyle = col.line;
        c.lineWidth = 1.2;
        c.stroke();
        write(s.name, x + 9, top + 15, 14, 600, col.text, COL_W - 24);
        write(s.time, x + 9, top + 33, 13.5, 400, col.text, COL_W - 24);
      }),
    );
    y += h;
    line(PAD, y, PAD + tableW, y);
  });
  for (let i = 0; i < 7; i++) {
    const x = PAD + NAME_W + COL_W * i;
    line(x, TOP, x, TOP + tableH);
  }
  c.strokeStyle = "#cbd5e1";
  c.strokeRect(PAD, TOP, tableW, tableH);

  return new Promise((ok, fail) =>
    canvas.toBlob((b) => (b ? ok(b) : fail(new Error("Không tạo được ảnh."))), "image/png"),
  );
}
