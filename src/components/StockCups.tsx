import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { ChevronRight } from "lucide-react";
import { useAuth } from "./AuthProvider";
import { LoadError } from "./LoadError";
import { HistoryCard } from "./StockMissed";
import { STOCK } from "./StockQuick";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { dm, dmhm } from "@/lib/checklist";
import { num, type CupDay } from "@/lib/stock";
import { getCupDays, handleCups } from "@/lib/stock.functions";

function useCupDays(store: string) {
  const { access } = useAuth();
  const fetch = useServerFn(getCupDays);
  return useQuery({
    queryKey: [STOCK, access?.userId, "cups", store],
    queryFn: () => fetch({ data: { store } }),
    enabled: !!access && !!store && store !== "all",
    retry: false,
  });
}
/** "Cốc M thiếu 7, Cốc L dư 2" */
const offBy = (x: CupDay) =>
  x.lines
    .map((l) => `${l.item} ${l.diff < 0 ? "thiếu" : "dư"} ${num(Math.abs(l.diff))}`)
    .join(", ");

/** Every morning the loose cups did not match, by how much, and what the manager did (Owner 2026-12-31). */
export function CupDays({ store, onDate }: { store: string; onDate: (d: string) => void }) {
  const q = useCupDays(store);
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  const list = q.data;
  if (!list) return null;
  const open = list.filter((x) => !x.handled).length;
  return (
    <HistoryCard title="Những ngày cốc lệch" count={list.length} unit="ngày">
      {!list.length ? (
        <p className="text-muted-foreground">Ngày nào đếm cũng khớp.</p>
      ) : (
        <>
          <p className="pb-2 text-muted-foreground">
            {open ? `${open} ngày quản lý chưa ghi xử lý.` : "Ngày nào quản lý cũng đã ghi xử lý."}
          </p>
          <ul className="divide-y border-t">
            {list.map((x) => (
              <li key={x.date}>
                <button
                  type="button"
                  className="flex min-h-12 w-full items-center gap-3 py-2 text-left"
                  onClick={() => onDate(x.date)}
                >
                  <b className="w-12 shrink-0 self-start text-base">{dm(x.date)}</b>
                  <span className="min-w-0 flex-1">
                    <span className="block font-medium">{offBy(x)}</span>
                    <span className="block text-muted-foreground">
                      Tối trước: {x.evening_by}, sáng: {x.morning_by}
                    </span>
                    {x.handled ? (
                      <span className="block text-green-700">
                        Đã xử lý: {x.handled.note} ({x.handled.by})
                      </span>
                    ) : (
                      <span className="block text-red-700">Chưa ghi xử lý</span>
                    )}
                  </span>
                  <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
                </button>
              </li>
            ))}
          </ul>
        </>
      )}
    </HistoryCard>
  );
}

/** The point of counting is to find drinks sold without a bill (Owner 2026-12-31). */
const QUICK = [
  "Đếm nhầm",
  "Cốc hỏng, quên ghi",
  "Bán sau khi kiểm hàng, có bill",
  "Bán không nhập bill",
];

/** Under the comparison of one day: what was done about it. Nothing on a day that matched. */
export function CupHandling({ store, date }: { store: string; date: string }) {
  const day = useCupDays(store).data?.find((x) => x.date === date);
  const [edit, setEdit] = useState(false);
  const [note, setNote] = useState("");
  const fn = useServerFn(handleCups);
  const save = useSave(
    () => fn({ data: { store, date, note } }),
    [STOCK, "v1-inbox"],
    () => setEdit(false),
  );
  if (!day) return null;
  if (day.handled && !edit)
    return (
      <div className="mt-3 flex items-center justify-between gap-3 rounded-lg border border-green-300 bg-green-50 p-3 text-sm">
        <span className="min-w-0">
          <b>Đã xử lý:</b> {day.handled.note}
          <span className="block text-muted-foreground">
            {day.handled.by}, {dmhm(day.handled.at)}
          </span>
        </span>
        <Button
          variant="ghost"
          className="min-h-11 shrink-0 px-2 text-primary"
          onClick={() => {
            setNote(day.handled!.note);
            setEdit(true);
          }}
        >
          Sửa
        </Button>
      </div>
    );
  return (
    <form
      className="mt-3 space-y-3 rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm"
      onSubmit={(e) => {
        e.preventDefault();
        save.run(undefined);
      }}
    >
      <label className="block space-y-1">
        <b>Bạn đã xử lý thế nào?</b>
        <Input
          className="h-11 bg-card"
          maxLength={300}
          value={note}
          onChange={(e) => setNote(e.target.value)}
        />
      </label>
      <div className="flex flex-wrap gap-2">
        {QUICK.map((x) => (
          <Button
            key={x}
            type="button"
            variant="outline"
            className="min-h-11"
            onClick={() => setNote(x)}
          >
            {x}
          </Button>
        ))}
      </div>
      {save.error && (
        <p role="alert" className="text-red-700">
          {save.error}
        </p>
      )}
      <Button className="min-h-11 w-full" disabled={save.pending || !note.trim()}>
        Lưu cách xử lý
      </Button>
    </form>
  );
}
