import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { Banknote } from "lucide-react";
import { getMyRevenueDue, saveMyRevenue } from "@/lib/shift-revenue.functions";
import {
  draftMissing,
  parseMoney,
  SLOT_LABEL,
  type RevenueDraft,
  type RevenueDue,
  type RevenueSaved,
  type Slot,
} from "@/lib/shift-revenue";
import { dots, vnd } from "@/lib/revenue";
import { useAuth } from "@/components/AuthProvider";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";

export const MY_REVENUE = "v1-my-revenue-due";

/** The parts of today this person is asked for: at Ra ca from 30 minutes before the handover (SQL 112). */
export function useRevenueDue(leaving: boolean, enabled = true) {
  const { access } = useAuth();
  const fetch = useServerFn(getMyRevenueDue);
  return useQuery({
    queryKey: [MY_REVENUE, access?.userId, leaving],
    queryFn: () => fetch({ data: { leaving } }),
    enabled: !!access && enabled,
    retry: false,
    // The card appears by itself when a part ends while the page is open.
    refetchInterval: 3 * 60_000,
  });
}

export const sentText = (slot: Slot, r: RevenueSaved) =>
  r.saved
    ? `Đã gửi doanh thu ${SLOT_LABEL[slot]}: ${vnd(r.revenue)}. Chờ duyệt.`
    : `${r.by ?? "Bạn khác"} đã nhập ${SLOT_LABEL[slot]} rồi: ${vnd(r.revenue)}.`;

/** A slip of a few zeros is the usual mistake. */
function Small({ text }: { text: string }) {
  const n = parseMoney(text);
  return typeof n === "number" && n > 0 && n < 100_000 ? (
    <p className="mt-1 text-sm font-medium text-red-700">Mới là {vnd(n)}. Bạn gõ đủ số chưa?</p>
  ) : null;
}

/** Inside Ra ca: one box per part that ends now. Filled in, or "chưa xem được số" ticked. */
export function RevenueAtOut({
  due,
  value,
  onChange,
  tried,
}: {
  due: RevenueDue[];
  value: RevenueDraft;
  onChange: (v: RevenueDraft) => void;
  tried: boolean;
}) {
  if (!due.length) return null;
  return (
    <section
      aria-label="Doanh thu ca"
      className="mb-4 space-y-3 rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm text-amber-950"
    >
      <div>
        <h3 className="text-base font-semibold">Nhập doanh thu ca</h3>
        <p>Xem doanh thu của ca trên FABi rồi gõ vào đây.</p>
      </div>
      {due.map((d) => {
        const v = value[d.slot] ?? { text: "" };
        const empty = tried && draftMissing(v);
        return (
          <div key={d.slot}>
            <label htmlFor={`rev-${d.slot}`} className="mb-1 block font-semibold">
              {SLOT_LABEL[d.slot]}{" "}
              <span className="font-normal">
                ({d.from}–{d.to})
              </span>
            </label>
            <Input
              id={`rev-${d.slot}`}
              inputMode="numeric"
              autoComplete="off"
              placeholder="Ví dụ: 4.200.000"
              className={`min-h-12 bg-card text-lg text-foreground ${empty ? "border-2 border-red-600" : ""}`}
              aria-invalid={empty}
              disabled={!!v.skip}
              value={v.text}
              onChange={(e) =>
                onChange({ ...value, [d.slot]: { ...v, text: dots(e.target.value) } })
              }
            />
            {!v.skip && <Small text={v.text} />}
            {empty && (
              <p role="alert" className="mt-1 font-semibold text-red-700">
                Gõ doanh thu {SLOT_LABEL[d.slot]} rồi bấm Ra ca.
              </p>
            )}
            <label className="mt-1 flex min-h-11 items-center gap-2">
              <input
                type="checkbox"
                className="size-5"
                checked={!!v.skip}
                onChange={(e) => onChange({ ...value, [d.slot]: { ...v, skip: e.target.checked } })}
              />
              Chưa xem được số, để nhập sau
            </label>
          </div>
        );
      })}
    </section>
  );
}

/**
 * On Tổng quan and Chấm công while working: a long shift (Full sáng, Full tối) types the part that just
 * ended without leaving (Owner 2026-12-31). Gone once somebody typed it.
 */
export function RevenueDueCard() {
  const q = useRevenueDue(false);
  const [sent, setSent] = useState<{ d: RevenueDue; r: RevenueSaved }[]>([]);
  const due = (q.data ?? []).filter(
    (d) => !sent.some((x) => x.d.slot === d.slot && x.d.date === d.date),
  );
  if (!due.length && !sent.length) return null;
  return (
    <section
      aria-label="Nhập doanh thu ca"
      className="mb-5 space-y-3 rounded-xl border border-amber-400 bg-amber-50 p-4 text-sm text-amber-950"
    >
      <h2 className="flex items-center gap-2 text-base font-semibold">
        <Banknote className="size-5" /> Nhập doanh thu ca
      </h2>
      {sent.map(({ d, r }) => (
        <Sent
          key={`${d.date}-${d.slot}`}
          d={d}
          r={r}
          onSent={(n) => setSent((s) => s.map((x) => (x.d === d ? { d, r: n } : x)))}
        />
      ))}
      {due.length > 0 && (
        <p>Xem trên FABi rồi gõ vào đây. Một người nhập là đủ, không cần Ra ca.</p>
      )}
      {due.map((d) => (
        <OneForm
          key={`${d.date}-${d.slot}`}
          d={d}
          onSent={(r) => setSent((s) => [...s, { d, r }])}
        />
      ))}
    </section>
  );
}

function Sent({
  d,
  r,
  onSent,
}: {
  d: RevenueDue;
  r: RevenueSaved;
  onSent: (r: RevenueSaved) => void;
}) {
  const [edit, setEdit] = useState(false);
  if (edit)
    return (
      <OneForm
        d={d}
        start={dots(String(r.revenue))}
        onSent={(n) => {
          setEdit(false);
          onSent(n);
        }}
      />
    );
  return (
    <div className="flex items-center justify-between gap-2">
      <p role="status" className="font-medium text-green-800">
        {sentText(d.slot, r)}
      </p>
      {r.saved && (
        <Button size="sm" variant="outline" className="min-h-11" onClick={() => setEdit(true)}>
          Sửa
        </Button>
      )}
    </div>
  );
}

function OneForm({
  d,
  start = "",
  onSent,
}: {
  d: RevenueDue;
  start?: string;
  onSent: (r: RevenueSaved) => void;
}) {
  const client = useQueryClient();
  const save = useServerFn(saveMyRevenue);
  const [text, setText] = useState(start);
  const n = parseMoney(text);
  const m = useMutation({
    mutationFn: (revenue: number) =>
      save({ data: { store: d.store_id, date: d.date, slot: d.slot, revenue } }),
    onSuccess: (r) => {
      onSent(r);
      void client.invalidateQueries({ queryKey: [MY_REVENUE] });
    },
  });
  const id = `due-${d.date}-${d.slot}`;
  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        if (typeof n === "number" && n > 0) m.mutate(n);
      }}
    >
      <label htmlFor={id} className="mb-1 block font-semibold">
        {SLOT_LABEL[d.slot]}{" "}
        <span className="font-normal">
          ({d.from}–{d.to}) · {d.store_name}
        </span>
      </label>
      <div className="flex gap-2">
        <Input
          id={id}
          inputMode="numeric"
          autoComplete="off"
          placeholder="Ví dụ: 4.200.000"
          className="min-h-12 bg-card text-lg text-foreground"
          value={text}
          onChange={(e) => setText(dots(e.target.value))}
        />
        <Button
          type="submit"
          className="min-h-12"
          disabled={typeof n !== "number" || n <= 0 || m.isPending}
        >
          Gửi
        </Button>
      </div>
      <Small text={text} />
      {m.error && (
        <p role="alert" className="mt-1 text-red-700">
          {m.error.message}
        </p>
      )}
    </form>
  );
}
