import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import {
  decideBonusSplit,
  decideRevenueTarget,
  getMyBonusHistory,
  getRevenueMonth,
  saveBonusSplit,
  setRevenueActual,
  setRevenueTarget,
} from "@/lib/revenue.functions";
import {
  BIRTHDAY_BONUS,
  decidedLine,
  dots,
  parsePercent,
  poolFromRate,
  progressLines,
  rateFromPool,
  REVENUE_MAX,
  splitEditable,
  splitStatusLabel,
  suggestedRate,
  targetStatusLabel,
  tierRevenue,
  vnd,
  type DecisionAction,
  type MonthProgress,
  type RevenueKpi,
  type StoreMonth,
  type Tier,
} from "@/lib/revenue";
import { useSave } from "@/components/useSave";

const useWrite = <T,>(action: (d: T) => Promise<unknown>, onDone?: () => void) =>
  useSave(action, ["v1-revenue"], onDone);
const toNumber = (v: string) => Number(v.replace(/[^\d]/g, "") || 0);
const Err = ({ text }: { text: string }) =>
  text ? (
    <p role="alert" className="text-sm text-destructive">
      {text}
    </p>
  ) : null;

export function RevenueBonus({ month, store }: { month: string; store: string }) {
  const { access } = useAuth();
  const fetch = useServerFn(getRevenueMonth);
  const data = { month, ...(store && store !== "all" ? { store } : {}) };
  const query = useQuery({
    queryKey: ["v1-revenue", access?.userId, data],
    queryFn: () => fetch({ data }),
    enabled: !!access,
    retry: false,
  });
  return (
    <section aria-label="KPI doanh thu và thưởng" className="mb-8 space-y-4">
      <div>
        <h2 className="text-lg font-semibold">Mục tiêu doanh thu tháng {monthLabel(month)}</h2>
        <p className="text-sm text-muted-foreground">
          {month >= "2027-01"
            ? "Quản lý hoặc Partner đặt mục tiêu, Owner duyệt. Doanh thu tháng là tổng doanh thu các ca đã duyệt."
            : "Quản lý hoặc Partner đặt mục tiêu, Owner duyệt. Cuối tháng Quản lý nhập doanh thu thực tế."}
        </p>
      </div>
      {query.isPending && <p role="status">Đang tải…</p>}
      {query.error && <Err text={query.error.message} />}
      {query.data?.length === 0 && (
        <p className="rounded-xl border p-6 text-center text-muted-foreground">
          Bạn chưa được xem mục tiêu doanh thu của cửa hàng nào.
        </p>
      )}
      {!access?.owner && <MyBonusHistory />}
      {query.data?.map((s) => (
        <StoreCard
          key={`${s.store_id}-${month}-${s.kpi?.id ?? "new"}-${s.kpi?.target_status ?? ""}-${s.kpi?.split_status ?? ""}-${s.kpi?.actual_revenue ?? ""}`}
          s={s}
          month={month}
          owner={!!access?.owner}
          me={access?.userId ?? ""}
        />
      ))}
    </section>
  );
}

function StoreCard({
  s,
  month,
  owner,
  me,
}: {
  s: StoreMonth;
  month: string;
  owner: boolean;
  me: string;
}) {
  const k = s.kpi;
  const [editing, setEditing] = useState(false);
  if (s.view === "self") return <OwnBonus s={s} />;
  const locked = k && (k.split_status === "submitted" || k.split_status === "approved");
  const canEditTarget = s.can_set && !locked && (!k || k.target_status !== "approved" || owner);
  return (
    <article
      className="space-y-4 rounded-xl border bg-card p-4 sm:p-5"
      data-jump={k?.target_status === "pending" ? "kpi_target" : undefined}
    >
      <header className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="font-semibold">{s.store_name}</h3>
        {k && (
          <span className="text-sm text-muted-foreground">
            Mục tiêu: {targetStatusLabel[k.target_status]}
            {k.split_status !== "none" ? ` · Chia thưởng: ${splitStatusLabel[k.split_status]}` : ""}
          </span>
        )}
      </header>
      <BirthdayBonus s={s} />
      {!k && !editing && (
        <p className="text-sm text-muted-foreground">Tháng này chưa đặt mục tiêu doanh thu.</p>
      )}
      {k && !editing && (
        <div className="space-y-2 text-sm">
          <p>
            Mục tiêu: <strong>{vnd(k.target_revenue)}</strong>
          </p>
          <TierTable tiers={k.tiers} target={k.target_revenue} reached={k.reached?.tier ?? null} />
          {k.set_by_name && (
            <p className="text-xs text-muted-foreground">Người đặt: {k.set_by_name}</p>
          )}
          {k.target_status !== "draft" && k.target_status !== "pending" && (
            <p className="text-xs text-muted-foreground">
              {decidedLine(
                k.target_status,
                k.target_decided_by_name,
                k.target_decided_role,
                k.target_decided_at,
              )}
            </p>
          )}
          {k.target_note && (
            <p className="text-muted-foreground">Ghi chú của người duyệt: {k.target_note}</p>
          )}
        </div>
      )}
      {canEditTarget && !editing && (
        <Button variant="outline" onClick={() => setEditing(true)}>
          {k ? "Sửa mục tiêu" : "Đặt mục tiêu tháng"}
        </Button>
      )}
      {editing && (
        <TargetForm
          store={s.store_id}
          month={month}
          initial={k ? { target: k.target_revenue, tiers: k.tiers } : null}
          owner={owner}
          max={s.revenue_max ?? REVENUE_MAX}
          onDone={() => setEditing(false)}
        />
      )}
      {k &&
        s.can_approve &&
        (owner || k.set_by !== me) &&
        k.target_status === "pending" &&
        !editing && <Decision kind="target" id={k.id} approveLabel="Duyệt mục tiêu" />}
      {k && s.view !== "leader" && k.target_status === "approved" && <ActualBlock s={s} />}
      {k && s.view === "leader" && k.target_status === "approved" && k.progress && (
        <Progress k={k} p={k.progress} />
      )}
      {k && s.view === "leader" && !k.progress && k.reached && (
        <p className="text-sm">
          Cửa hàng đạt {k.reached.percent_achieved}% mục tiêu
          {k.reached.tier ? ` · mốc ${k.reached.tier.percent}%` : ""}.
        </p>
      )}
      {s.view === "leader" && <YourShare s={s} />}
      {/* Owner 2026-12-17: the revenue fund is now split automatically on "Bảng thưởng tháng".
          The manual split stays visible only for months that already used it. */}
      {k && s.view !== "leader" && k.split_status !== "none" && (
        <SplitBlock s={s} approver={!!s.can_approve && (owner || k.split_by !== me)} />
      )}
      {k && s.view !== "leader" && k.split_status === "none" && (
        <p className="text-sm text-muted-foreground">
          Tiền thưởng từng người được app tự tính, xem ở tab{" "}
          <a className="underline" href="/kpi-thuong?tab=bang-thuong">
            Bảng thưởng tháng
          </a>
          .
        </p>
      )}
    </article>
  );
}

/**
 * Owner 2027-01-02: the month revenue screen, the same for every role. The main line is the progress
 * against the day-by-day plan; the bar shows the revenue (blue), the plan to date (dark line) and the
 * bonus tiers (green lines).
 */
function Progress({ k, p }: { k: RevenueKpi; p: MonthProgress }) {
  const l = progressLines(p, k.target_revenue, k.month);
  const top = Math.max(100, p.month_percent, ...k.tiers.map((t) => t.percent));
  const at = (pct: number) => `${Math.min(100, Math.max(0, (pct * 100) / top))}%`;
  const plan = k.target_revenue > 0 ? (p.plan_to_date * 100) / k.target_revenue : 0;
  return (
    <div className="space-y-2 rounded-lg border p-3 text-sm">
      <p className="font-medium">Doanh thu tháng {monthLabel(k.month)}</p>
      <p className="text-base font-semibold">{l.main}</p>
      <div
        role="img"
        aria-label={`Đã đạt ${p.month_percent}% mục tiêu tháng`}
        className="relative h-3 w-full rounded-full bg-muted"
      >
        <div className="h-3 rounded-full bg-primary" style={{ width: at(p.month_percent) }} />
        {k.tiers.map((t) => (
          <span
            key={t.percent}
            className="absolute -top-1 h-5 w-0.5 bg-green-600"
            style={{ left: at(t.percent) }}
            title={`Mốc ${t.percent}%`}
          />
        ))}
        {p.days_left > 0 && p.plan_to_date > 0 && (
          <span
            className="absolute -top-1 h-5 w-0.5 bg-foreground"
            style={{ left: at(plan) }}
            title="Kế hoạch đến hết hôm qua"
          />
        )}
      </div>
      <ul className="space-y-1">
        <li>
          <strong>Đã đạt:</strong> {l.done}
        </li>
        {l.perDay && (
          <li>
            <strong>Mỗi ngày còn lại cần:</strong> {l.perDay}
          </li>
        )}
        <li>
          <strong>Mốc thưởng gần nhất:</strong> {l.tier}
        </li>
      </ul>
      <p className="text-xs text-muted-foreground">{l.note}</p>
    </div>
  );
}

/** "2026-12" → "12/2026". */
function monthLabel(m: string) {
  const [y, mm] = m.split("-");
  return y && mm ? `${mm}/${y}` : m;
}

function TierTable({
  tiers,
  target,
  reached,
}: {
  tiers: Tier[];
  target: number;
  reached: Tier | null;
}) {
  return (
    <table className="w-full max-w-md text-sm [&_td:not(:first-child)]:text-right [&_th:not(:first-child)]:text-right">
      <thead>
        <tr className="text-left text-muted-foreground">
          <th className="py-1 font-medium">Mốc</th>
          <th className="font-medium">Doanh thu cần đạt</th>
          <th className="font-medium">Thưởng cả cửa hàng</th>
        </tr>
      </thead>
      <tbody>
        {tiers.map((t) => (
          <tr
            key={t.percent}
            className={reached?.percent === t.percent ? "font-semibold text-primary" : ""}
          >
            <td className="py-1">{t.percent}%</td>
            <td>{vnd(tierRevenue(target, t.percent))}</td>
            <td>{vnd(t.pool)}</td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}

const percentText = (n: number) => String(n).replace(".", ",");

const suggested = (percent: number) => {
  const rate = suggestedRate(percent);
  return rate === null ? "" : percentText(rate);
};

export function TargetForm({
  store,
  month,
  initial,
  owner,
  max = REVENUE_MAX,
  onDone,
}: {
  store: string;
  month: string;
  initial: { target: number; tiers: Tier[] } | null;
  owner: boolean;
  /** Most the whole store can get; a % is a % of this. */
  max?: number;
  onDone: () => void;
}) {
  const [target, setTarget] = useState(initial ? String(initial.target) : "");
  // Nothing typed yet (or every amount 0) → start from the proportional suggestion.
  const typed = initial?.tiers.some((t) => t.pool > 0) ? initial.tiers : null;
  const [tiers, setTiers] = useState(
    typed
      ? typed.map((t) => ({
          percent: percentText(t.percent),
          pool: String(t.pool),
          rate: percentText(rateFromPool(max, t.pool)),
        }))
      : (initial?.tiers.map((t) => t.percent) ?? [90, 100, 120]).map((p) => ({
          percent: percentText(p),
          pool: "0",
          rate: suggested(p),
        })),
  );
  // How the bonus is typed; what is saved is always the amount in đồng. Saved amounts that are
  // not a round % open as amounts, so opening and saving never changes them.
  const [byRate, setByRate] = useState(
    () => !typed || typed.every((t) => poolFromRate(max, rateFromPool(max, t.pool)) === t.pool),
  );
  const goal = toNumber(target);
  const edit = (i: number, patch: Partial<(typeof tiers)[number]>) =>
    setTiers(tiers.map((x, j) => (j === i ? { ...x, ...patch } : x)));
  const poolOf = (t: (typeof tiers)[number]) =>
    byRate ? poolFromRate(max, t.rate.trim() ? parsePercent(t.rate) : 0) : toNumber(t.pool);
  const overMax = tiers.some((t) => poolOf(t) > max);
  // Switching keeps the amounts already typed.
  const switchTo = (next: boolean) => {
    if (next === byRate) return;
    setTiers(
      tiers.map((t) => {
        const pool = poolOf(t);
        return next
          ? { ...t, rate: percentText(rateFromPool(max, pool)) }
          : { ...t, pool: pool > 0 ? String(pool) : "0" };
      }),
    );
    setByRate(next);
  };
  const action = useServerFn(setRevenueTarget);
  const w = useWrite((d: Parameters<typeof action>[0]["data"]) => action({ data: d }), onDone);
  return (
    <form
      className="space-y-3 rounded-lg border p-4"
      onSubmit={(e) => {
        e.preventDefault();
        const submitter = (e.nativeEvent as SubmitEvent).submitter as HTMLButtonElement | null;
        w.run({
          store,
          month,
          target: goal,
          tiers: tiers.map((t) => ({ percent: parsePercent(t.percent), pool: poolOf(t) })),
          submit: submitter?.value !== "draft",
        });
      }}
    >
      <Label htmlFor={`target-${store}`}>Mục tiêu doanh thu tháng (đồng)</Label>
      <Input
        id={`target-${store}`}
        inputMode="numeric"
        required
        value={dots(target)}
        onChange={(e) => setTarget(e.target.value)}
        placeholder="Ví dụ 300.000.000"
      />
      <p className="text-sm font-medium">
        Các mốc thưởng (đạt bao nhiêu % thì cả cửa hàng được bao nhiêu)
      </p>
      <p className="text-sm text-muted-foreground">
        Tối đa {vnd(max)} một tháng cho cả cửa hàng. Cuối tháng trả theo mốc cao nhất đạt được.
      </p>
      <div role="group" aria-label="Cách nhập tiền thưởng" className="flex flex-wrap gap-2">
        <Button
          type="button"
          size="sm"
          variant={byRate ? "outline" : "default"}
          aria-pressed={!byRate}
          onClick={() => switchTo(false)}
        >
          Tự nhập số tiền
        </Button>
        <Button
          type="button"
          size="sm"
          variant={byRate ? "default" : "outline"}
          aria-pressed={byRate}
          onClick={() => switchTo(true)}
        >
          Theo % của {vnd(max)}
        </Button>
      </div>
      {tiers.map((t, i) => {
        const percent = parsePercent(t.percent);
        const known = goal > 0 && percent > 0;
        const pool = poolOf(t);
        const rate = rateFromPool(max, pool);
        return (
          <div key={i} className="grid grid-cols-[1fr_1fr_auto] items-start gap-2">
            <div>
              <Label htmlFor={`tier-p-${store}-${i}`}>Đạt (% mục tiêu)</Label>
              <Input
                id={`tier-p-${store}-${i}`}
                inputMode="decimal"
                value={t.percent}
                aria-describedby={`tier-p-hint-${store}-${i}`}
                onChange={(e) =>
                  edit(i, {
                    percent: e.target.value,
                    // The suggestion follows the tier until someone types their own %.
                    ...(byRate && t.rate === suggested(percent)
                      ? { rate: suggested(parsePercent(e.target.value)) }
                      : {}),
                  })
                }
              />
              <p
                id={`tier-p-hint-${store}-${i}`}
                className="mt-1 min-h-4 text-xs text-muted-foreground"
              >
                {known ? `= ${vnd(tierRevenue(goal, percent))}` : ""}
              </p>
            </div>
            <div>
              <Label htmlFor={`tier-v-${store}-${i}`}>
                {byRate ? "Thưởng (%)" : "Thưởng (đồng)"}
              </Label>
              <Input
                id={`tier-v-${store}-${i}`}
                inputMode={byRate ? "decimal" : "numeric"}
                placeholder={byRate ? "Ví dụ 90" : "0"}
                value={byRate ? t.rate : dots(t.pool)}
                aria-describedby={`tier-v-hint-${store}-${i}`}
                onChange={(e) =>
                  edit(i, byRate ? { rate: e.target.value } : { pool: e.target.value })
                }
              />
              <p
                id={`tier-v-hint-${store}-${i}`}
                className={`mt-1 min-h-4 text-xs ${pool > max ? "text-destructive" : "text-muted-foreground"}`}
              >
                {pool > max
                  ? `Tối đa ${vnd(max)}`
                  : !(pool > 0)
                    ? ""
                    : byRate
                      ? `= ${vnd(pool)}`
                      : `≈ ${percentText(rate)}%`}
              </p>
            </div>
            <Button
              type="button"
              variant="ghost"
              className="mt-5"
              disabled={tiers.length <= 1}
              onClick={() => setTiers(tiers.filter((_, j) => j !== i))}
            >
              Xóa
            </Button>
          </div>
        );
      })}
      <Button
        type="button"
        variant="outline"
        disabled={tiers.length >= 10}
        onClick={() => setTiers([...tiers, { percent: "", pool: "", rate: "" }])}
      >
        Thêm mốc
      </Button>
      <Err text={w.error} />
      <div className="flex gap-2">
        <Button type="submit" value="draft" variant="outline" disabled={w.pending || overMax}>
          Lưu nháp
        </Button>
        <Button type="submit" value="submit" disabled={w.pending || overMax}>
          {owner ? "Lưu chỉ tiêu" : "Gửi duyệt"}
        </Button>
        <Button type="button" variant="ghost" onClick={onDone}>
          Hủy
        </Button>
      </div>
    </form>
  );
}

function Decision({
  kind,
  id,
  approveLabel,
}: {
  kind: "target" | "split";
  id: string;
  approveLabel: string;
}) {
  const [note, setNote] = useState("");
  const target = useServerFn(decideRevenueTarget);
  const split = useServerFn(decideBonusSplit);
  const action = kind === "target" ? target : split;
  const w = useWrite((d: { id: string; action: DecisionAction; note: string }) =>
    action({ data: d }),
  );
  return (
    <div className="space-y-2 rounded-lg bg-muted p-3">
      <Label htmlFor={`note-${kind}-${id}`}>
        Ghi chú (bắt buộc nếu từ chối hoặc yêu cầu sửa lại)
      </Label>
      <Input id={`note-${kind}-${id}`} value={note} onChange={(e) => setNote(e.target.value)} />
      <Err text={w.error} />
      <div className="flex flex-wrap gap-2">
        <Button disabled={w.pending} onClick={() => w.run({ id, action: "approve", note })}>
          {approveLabel}
        </Button>
        <Button
          variant="outline"
          disabled={w.pending || !note.trim()}
          onClick={() => w.run({ id, action: "request_changes", note })}
        >
          Yêu cầu sửa lại
        </Button>
        <Button
          variant="outline"
          disabled={w.pending || !note.trim()}
          onClick={() => w.run({ id, action: "reject", note })}
        >
          Từ chối
        </Button>
      </div>
    </div>
  );
}

function ActualBlock({ s }: { s: StoreMonth }) {
  const k = s.kpi!;
  const [value, setValue] = useState(k.actual_revenue === null ? "" : String(k.actual_revenue));
  const action = useServerFn(setRevenueActual);
  const w = useWrite((d: { id: string; actual: number }) => action({ data: d }));
  // Owner 2027-01-02 (SQL 128): from 01/2027 no hand-typed month revenue, only approved shifts.
  const editable = s.can_split && splitEditable(k.split_status) && k.month < "2027-01";
  return (
    <div className="space-y-2 text-sm">
      {k.progress && <Progress k={k} p={k.progress} />}
      {k.reached && (
        <p>
          {k.actual_source === "shifts" ? "Doanh thu (tổng ca đã duyệt)" : "Doanh thu thực tế"}:{" "}
          <strong>{vnd(k.actual_revenue)}</strong> · đạt{" "}
          <strong>{k.reached.percent_achieved}%</strong> ·{" "}
          {k.reached.tier ? (
            <>
              mốc {k.reached.tier.percent}%, thưởng cả cửa hàng{" "}
              <strong>{vnd(k.reached.pool)}</strong>
            </>
          ) : (
            "chưa đạt mốc thưởng nào"
          )}
        </p>
      )}
      {editable && (
        <form
          className="flex flex-wrap items-end gap-2"
          onSubmit={(e) => {
            e.preventDefault();
            w.run({ id: k.id, actual: toNumber(value) });
          }}
        >
          <div>
            <Label htmlFor={`actual-${k.id}`}>Doanh thu thực tế (đồng)</Label>
            <Input
              id={`actual-${k.id}`}
              inputMode="numeric"
              required
              value={dots(value)}
              onChange={(e) => setValue(e.target.value)}
            />
          </div>
          <Button type="submit" variant="outline" disabled={w.pending}>
            Lưu doanh thu
          </Button>
          <Err text={w.error} />
        </form>
      )}
    </div>
  );
}

function SplitBlock({ s, approver }: { s: StoreMonth; approver: boolean }) {
  const k = s.kpi!;
  const pool = k.reached?.pool ?? 0;
  const editable = s.can_split && splitEditable(k.split_status);
  const initial = new Map(s.shares.map((x) => [x.employee_id, x]));
  const [rows, setRows] = useState(
    // R4: Quản lý, Operating Partner, Partner (and Owner) are never in the store pool.
    s.staff
      .filter((e) => e.eligible !== false)
      .map((e) => ({
        employee_id: e.employee_id,
        name: e.full_name,
        position: e.position,
        birthday: !!e.birthday,
        amount: String(initial.get(e.employee_id)?.amount ?? ""),
        note: initial.get(e.employee_id)?.note ?? "",
      })),
  );
  const action = useServerFn(saveBonusSplit);
  const w = useWrite((d: Parameters<typeof action>[0]["data"]) => action({ data: d }));
  const total = rows.reduce((sum, r) => sum + toNumber(r.amount), 0);
  if (!editable)
    return (
      <div
        className="space-y-2 text-sm"
        data-jump={k.split_status === "submitted" ? "kpi_split" : undefined}
      >
        <p className="font-medium">Bảng chia thưởng · {splitStatusLabel[k.split_status]}</p>
        {k.split_by_name && (
          <p className="text-xs text-muted-foreground">Người chia: {k.split_by_name}</p>
        )}
        {k.split_status !== "submitted" && (
          <p className="text-xs text-muted-foreground">
            {decidedLine(
              k.split_status,
              k.split_decided_by_name,
              k.split_decided_role,
              k.split_decided_at,
            )}
          </p>
        )}
        {k.split_note && (
          <p className="text-muted-foreground">Ghi chú của người duyệt: {k.split_note}</p>
        )}
        <ul className="space-y-1">
          {s.shares.map((x) => (
            <li key={x.employee_id} className="flex justify-between gap-4">
              <span>{x.employee_name}</span>
              <span>{vnd(x.amount)}</span>
            </li>
          ))}
        </ul>
        {approver && k.split_status === "submitted" && (
          <Decision kind="split" id={k.id} approveLabel="Duyệt chia thưởng" />
        )}
      </div>
    );
  const save = (submit: boolean) =>
    w.run({
      id: k.id,
      submit,
      shares: rows
        .filter((r) => toNumber(r.amount) > 0)
        .map((r) => ({ employee_id: r.employee_id, amount: toNumber(r.amount), note: r.note })),
    });
  return (
    <div className="space-y-3 text-sm">
      <p className="font-medium">
        Tiền cần chia {vnd(pool)} · đã chia {vnd(total)} · còn lại {vnd(pool - total)}
      </p>
      {(k.split_status === "rejected" || k.split_status === "changes_requested") && (
        <p className="rounded-md bg-amber-50 p-2 text-amber-900">
          {splitStatusLabel[k.split_status]} ·{" "}
          {decidedLine(
            k.split_status,
            k.split_decided_by_name,
            k.split_decided_role,
            k.split_decided_at,
          )}
          {k.split_note ? ` · Lý do: ${k.split_note}` : ""}. Sửa rồi gửi duyệt lại.
        </p>
      )}
      <p className="text-xs text-muted-foreground">
        Quản lý, Operating Partner và Partner không được chia khoản này.
      </p>
      {rows.length === 0 && (
        <p className="text-muted-foreground">Cửa hàng chưa có nhân viên đang làm.</p>
      )}
      {rows.map((r, i) => (
        <div key={r.employee_id} className="grid grid-cols-[2fr_1fr_2fr] items-center gap-2">
          <span>
            {r.name}
            {r.position ? <span className="text-muted-foreground"> · {r.position}</span> : null}
            {r.birthday ? (
              <span className="text-muted-foreground"> · +{vnd(BIRTHDAY_BONUS)} sinh nhật</span>
            ) : null}
          </span>
          <Input
            aria-label={`Thưởng ${r.name}`}
            inputMode="numeric"
            placeholder="0"
            value={dots(r.amount)}
            onChange={(e) =>
              setRows(rows.map((x, j) => (j === i ? { ...x, amount: e.target.value } : x)))
            }
          />
          <Input
            aria-label={`Ghi chú ${r.name}`}
            placeholder="Ghi chú"
            value={r.note}
            onChange={(e) =>
              setRows(rows.map((x, j) => (j === i ? { ...x, note: e.target.value } : x)))
            }
          />
        </div>
      ))}
      {total > pool && <p className="text-destructive">Chia nhiều hơn số tiền có.</p>}
      <Err text={w.error} />
      <div className="flex gap-2">
        <Button variant="outline" disabled={w.pending} onClick={() => save(false)}>
          Lưu nháp
        </Button>
        <Button disabled={w.pending || total > pool} onClick={() => save(true)}>
          Gửi duyệt
        </Button>
      </div>
    </div>
  );
}

/** Trưởng ca: their own approved share only (L2). */
function YourShare({ s }: { s: StoreMonth }) {
  const mine = s.shares[0];
  return (
    <p className="rounded-lg bg-muted p-3 text-sm">
      {mine ? (
        <>
          Thưởng doanh thu của bạn: <strong>{vnd(mine.amount)}</strong>
          {mine.note ? ` · ${mine.note}` : ""}
        </>
      ) : (
        "Tiền thưởng của bạn xem ở tab “Bảng thưởng tháng” (có sau khi chốt cuối tháng)."
      )}
    </p>
  );
}

/**
 * Nhân viên (N5): the store's approved target, tiers and reached tier, plus their own bonus.
 * Never other people's shares. Owner 2027-01-02: staff also see the month's progress and revenue.
 */
function OwnBonus({ s }: { s: StoreMonth }) {
  const mine = s.shares[0];
  const birthday = s.staff.some((e) => e.birthday);
  const k = s.kpi;
  return (
    <article className="space-y-3 rounded-xl border bg-card p-5 text-sm">
      <h3 className="font-semibold">{s.store_name}</h3>
      {k ? (
        <div className="space-y-2">
          <p>
            Mục tiêu doanh thu cửa hàng: <strong>{vnd(k.target_revenue)}</strong>
          </p>
          <TierTable tiers={k.tiers} target={k.target_revenue} reached={k.reached?.tier ?? null} />
          <p className="text-muted-foreground">
            Cửa hàng đạt mục tiêu thì có thưởng. App tự chia cho từng người theo giờ làm và điểm
            KPI, xem ở tab “Bảng thưởng tháng”.
          </p>
          {k.progress ? (
            <Progress k={k} p={k.progress} />
          ) : (
            k.reached && (
              <p>
                Cửa hàng đạt <strong>{k.reached.percent_achieved}%</strong> mục tiêu
                {k.reached.tier ? ` · mốc ${k.reached.tier.percent}%` : " · chưa đạt mốc thưởng"}.
              </p>
            )
          )}
        </div>
      ) : (
        <p className="text-muted-foreground">Mục tiêu tháng này chưa được duyệt.</p>
      )}
      {mine && (
        <p>
          Thưởng doanh thu của bạn: <strong>{vnd(mine.amount)}</strong>
        </p>
      )}
      {mine?.note && <p className="text-muted-foreground">Ghi chú: {mine.note}</p>}
      {birthday && (
        <p>
          Thưởng sinh nhật: <strong>{vnd(BIRTHDAY_BONUS)}</strong>
        </p>
      )}
    </article>
  );
}

/** N5: the caller's own approved bonuses month by month. */
function MyBonusHistory() {
  const { access } = useAuth();
  const fetch = useServerFn(getMyBonusHistory);
  const q = useQuery({
    queryKey: ["v1-revenue", "my-history", access?.userId],
    queryFn: () => fetch(),
    enabled: !!access,
    retry: false,
  });
  if (!q.data?.length) return null;
  return (
    <details className="rounded-xl border bg-card p-4 text-sm">
      <summary className="cursor-pointer font-medium">
        Thưởng doanh thu các tháng trước của bạn
      </summary>
      <ul className="mt-2 space-y-1">
        {q.data.map((h) => (
          <li key={`${h.month}-${h.store_name}`} className="flex justify-between gap-4">
            <span>
              Tháng {monthLabel(h.month)} · {h.store_name}
            </span>
            <span>{vnd(h.amount)}</span>
          </li>
        ))}
      </ul>
    </details>
  );
}

function BirthdayBonus({ s }: { s: StoreMonth }) {
  const people = s.staff.filter((e) => e.birthday);
  if (!people.length) return null;
  return (
    <div className="rounded-lg bg-muted p-3 text-sm">
      <p className="font-medium">
        Thưởng sinh nhật tháng này: {vnd(BIRTHDAY_BONUS)} mỗi người · tổng{" "}
        {vnd(BIRTHDAY_BONUS * people.length)}
      </p>
      <ul className="mt-1 list-disc pl-5">
        {people.map((e) => (
          <li key={e.employee_id}>
            {e.full_name}
            {e.birth_day ? ` (ngày ${e.birth_day})` : ""}
          </li>
        ))}
      </ul>
      <p className="mt-1 text-xs text-muted-foreground">
        Khoản này tính riêng, không lấy từ thưởng doanh thu.
      </p>
    </div>
  );
}
