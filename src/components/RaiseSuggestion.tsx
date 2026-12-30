import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { dots } from "@/lib/revenue";
import { saveRaiseSettings } from "@/lib/raise.functions";
import {
  LEVEL_LABEL,
  addText,
  num1,
  summarize,
  type RaiseSettings,
  type Suggestion,
} from "@/lib/raise-suggest";
import { FoldCard } from "@/components/Help";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Button } from "@/components/ui/button";

const TONE = {
  excellent: "bg-green-100 text-green-800",
  very_good: "bg-blue-100 text-blue-800",
  good: "bg-amber-100 text-amber-800",
  none: "bg-muted text-muted-foreground",
} as const;
const day = (d: string) => d.split("-").reverse().join("/");

/** What the app suggests, in one line. */
export function SuggestionLine({ s }: { s: Suggestion }) {
  return (
    <p className="flex flex-wrap items-center gap-2 text-sm">
      <span className="text-muted-foreground">App gợi ý:</span>
      <span
        className={`rounded-full px-2.5 py-0.5 font-semibold ${s.no_show ? "bg-red-100 text-red-800" : TONE[s.level]}`}
      >
        {s.no_show
          ? "Tạm ngừng gợi ý"
          : s.level === "none"
            ? "Chưa đủ để tăng"
            : LEVEL_LABEL[s.level]}
      </span>
      {addText(s) && <b>{addText(s)}</b>}
      {s.months_used && (
        <span className="text-muted-foreground">(xét {s.months_used} tháng gần nhất)</span>
      )}
      {s.level !== "none" && s.pay_kind === "none" && (
        <span className="text-muted-foreground">Chưa nhập lương nên chưa có mức tăng</span>
      )}
    </p>
  );
}

/** Label + numbers the label comes from. `count` = how many finished months to show. */
export function SuggestionBox({
  s,
  count,
  bare = false,
}: {
  s: Suggestion;
  count: number;
  /** The label already stands above. */
  bare?: boolean;
}) {
  const r = summarize(s, count);
  const now = s.months.find((m) => !m.done);
  return (
    <div className="mt-2 rounded-lg border p-3 text-sm">
      {!bare && <SuggestionLine s={s} />}
      {s.level === "none" && s.missing.length > 0 && (
        <ul
          className={`mt-2 list-disc pl-5 ${s.no_show ? "text-red-800" : "text-muted-foreground"}`}
        >
          {s.missing.map((m) => (
            <li key={m}>{m}</li>
          ))}
        </ul>
      )}
      {r.months > 0 ? (
        <dl className="mt-3 grid grid-cols-2 gap-2 sm:grid-cols-5">
          {(
            [
              [`Điểm trung bình (${r.scored} tháng)`, r.avg === null ? "Chưa có" : num1(r.avg)],
              ["Tháng thấp nhất", r.low === null ? "Chưa có" : num1(r.low)],
              ["Giờ làm mỗi tháng", r.hours === null ? "Chưa có" : num1(r.hours)],
              ["Số vi phạm", String(r.violations)],
              ["Số lần đi muộn", String(r.late)],
            ] as const
          ).map(([k, v]) => (
            <div key={k}>
              <dt className="text-muted-foreground">{k}</dt>
              <dd className="font-semibold tabular-nums">{v}</dd>
            </div>
          ))}
        </dl>
      ) : (
        <p className="mt-2 text-muted-foreground">
          Chưa có tháng nào làm trọn{s.since ? ` kể từ ${day(s.since)}` : ""}.
        </p>
      )}
      {now && (
        <p className="mt-2 text-xs text-muted-foreground">
          Tháng này (chưa hết, chưa tính):{" "}
          {now.kpi === null ? "chưa có điểm" : `${num1(Number(now.kpi))} điểm`} ·{" "}
          {num1(Number(now.hours))} giờ · {now.violations} vi phạm
        </p>
      )}
    </div>
  );
}

/** Owner changes every threshold (Owner 2026-12-22: "sau có sửa được không?"). */
export function RaiseSettingsCard({ settings }: { settings: RaiseSettings }) {
  const client = useQueryClient();
  const save = useServerFn(saveRaiseSettings);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [f, setF] = useState(() => ({
    full: String(settings.full_time_hours),
    part: String(settings.part_time_hours),
    noShow: settings.no_show_months === undefined ? null : String(settings.no_show_months),
    gap: settings.gap_months === undefined ? null : String(settings.gap_months),
    levels: settings.levels.map((l) => ({
      key: l.key,
      months: String(l.months),
      avg_min: String(l.avg_min),
      month_min: String(l.month_min),
      max_violations: l.max_violations === null ? "" : String(l.max_violations),
      max_late: l.max_late == null ? "" : String(l.max_late),
      max_self: l.max_self == null ? "" : String(l.max_self),
      hourly_add: dots(String(l.hourly_add)),
      base_pct: String(l.base_pct),
    })),
  }));
  const dec = (v: string) => (v.trim() === "" ? NaN : Number(v.replace(",", ".")));
  const m = useMutation({
    mutationFn: () =>
      save({
        data: {
          full_time_hours: dec(f.full),
          part_time_hours: dec(f.part),
          ...(f.noShow === null ? {} : { no_show_months: dec(f.noShow) }),
          ...(f.gap === null ? {} : { gap_months: dec(f.gap) }),
          levels: f.levels.map((l) => ({
            key: l.key,
            months: dec(l.months),
            avg_min: dec(l.avg_min),
            month_min: dec(l.month_min),
            max_violations: l.max_violations.trim() === "" ? null : dec(l.max_violations),
            max_late: l.max_late.trim() === "" ? null : dec(l.max_late),
            max_self: l.max_self.trim() === "" ? null : dec(l.max_self),
            hourly_add: Number(l.hourly_add.replace(/\D/g, "")),
            base_pct: dec(l.base_pct),
          })),
        },
      }),
    onSuccess: async () => {
      setMsg({ ok: true, text: "Đã lưu cài đặt. Gợi ý đã tính lại." });
      await client.invalidateQueries({ queryKey: ["v1-raises"] });
    },
    onError: (e) =>
      setMsg({
        ok: false,
        text:
          /[À-ỹ]/.test(e.message) && !e.message.startsWith("[")
            ? e.message
            : "Kiểm tra lại các ô: số tháng từ 1 đến 6, điểm từ 0 đến 100, không để trống.",
      }),
  });
  type Field = Exclude<keyof (typeof f.levels)[number], "key">;
  const fields: [Field, string][] = [
    ["months", "Số tháng liền"],
    ["avg_min", "Điểm trung bình từ"],
    ["month_min", "Tháng thấp nhất từ"],
    ["max_violations", "Vi phạm tối đa (trống = không giới hạn)"],
    ["max_late", "Đi muộn tối đa mỗi tháng (trống = không giới hạn)"],
    ["max_self", "Tự báo lỗi với khách tối đa mỗi tháng"],
    ["hourly_add", "Tăng mỗi giờ (đ)"],
    ["base_pct", "Tăng lương tháng (%)"],
  ];
  return (
    <FoldCard title="Cài đặt xét tăng lương (Owner)" note="Mức điểm, giờ làm và số tiền tăng">
      <form
        className="space-y-5"
        onSubmit={(e) => {
          e.preventDefault();
          setMsg(null);
          m.mutate();
        }}
      >
        {f.levels.map((l, i) => (
          <fieldset key={l.key}>
            <legend className="mb-2 font-medium">{LEVEL_LABEL[l.key]}</legend>
            <div className="grid grid-cols-2 items-end gap-3 lg:grid-cols-4">
              {fields.map(([k, label]) => (
                <div key={k}>
                  <Label htmlFor={`rs-${l.key}-${k}`}>{label}</Label>
                  <Input
                    id={`rs-${l.key}-${k}`}
                    inputMode="decimal"
                    value={l[k]}
                    onChange={(e) => {
                      const v = k === "hourly_add" ? dots(e.target.value) : e.target.value;
                      setF({
                        ...f,
                        levels: f.levels.map((x, j) => (j === i ? { ...x, [k]: v } : x)),
                      });
                    }}
                  />
                </div>
              ))}
            </div>
          </fieldset>
        ))}
        <fieldset>
          <legend className="mb-2 font-medium">Giờ làm trung bình mỗi tháng, ít nhất</legend>
          <div className="grid grid-cols-2 gap-3 lg:grid-cols-6">
            <div>
              <Label htmlFor="rs-full">Full-time</Label>
              <Input
                id="rs-full"
                inputMode="decimal"
                value={f.full}
                onChange={(e) => setF({ ...f, full: e.target.value })}
              />
            </div>
            <div>
              <Label htmlFor="rs-part">Part-time</Label>
              <Input
                id="rs-part"
                inputMode="decimal"
                value={f.part}
                onChange={(e) => setF({ ...f, part: e.target.value })}
              />
            </div>
          </div>
        </fieldset>
        {f.gap !== null && (
          <fieldset>
            <legend className="mb-2 font-medium">Khoảng cách giữa hai lần tăng</legend>
            <Label htmlFor="rs-gap">Ít nhất mấy tháng (0 = không giới hạn)</Label>
            <Input
              id="rs-gap"
              className="max-w-32"
              inputMode="numeric"
              value={f.gap}
              onChange={(e) => setF({ ...f, gap: e.target.value })}
            />
          </fieldset>
        )}
        {f.noShow !== null && (
          <fieldset>
            <legend className="mb-2 font-medium">Tự ý bỏ ca 2 lần trong 3 tháng</legend>
            <Label htmlFor="rs-noshow">Ngừng gợi ý tăng lương mấy tháng (0 = không ngừng)</Label>
            <Input
              id="rs-noshow"
              className="max-w-32"
              inputMode="numeric"
              value={f.noShow}
              onChange={(e) => setF({ ...f, noShow: e.target.value })}
            />
          </fieldset>
        )}
        {msg && (
          <p role={msg.ok ? "status" : "alert"} className={msg.ok ? "text-green-700" : ""}>
            {msg.text}
          </p>
        )}
        <Button disabled={m.isPending}>Lưu cài đặt</Button>
      </form>
    </FoldCard>
  );
}
