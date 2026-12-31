import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { formatDay } from "@/lib/employee-labels";
import { getHolidays, removeHoliday, saveHoliday } from "@/lib/payroll.functions";
import { parseMultiplier, type Holiday } from "@/lib/payroll";
import { vnd } from "@/lib/revenue";
import { useAuth } from "./AuthProvider";
import { ConfirmButton } from "./ConfirmButton";
import { LoadError } from "./LoadError";
import { useStore } from "./StoreContext";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import { useSave } from "./useSave";

const times = (n: number) => String(n).replace(".", ",");
const EXAMPLE = 25_000;

/** Lương ngày lễ (SQL 106): the Owner picks the day, the stores and how many times the hourly pay counts. */
export function Holidays() {
  const { access } = useAuth();
  const { store } = useStore();
  const fetch = useServerFn(getHolidays);
  const q = useQuery({
    queryKey: ["v1-payroll", "holidays", access?.userId],
    queryFn: () => fetch(),
    enabled: !!access,
    retry: false,
  });
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  if (!q.data || !access) return null;
  // The store picked at the top of the page is ticked to begin with.
  const open = access.stores.filter((s) => s.is_active);
  return <Form key={store} list={q.data} stores={open} picked={store} />;
}

function Form({
  list,
  stores,
  picked,
}: {
  list: Holiday[];
  stores: { id: string; store_name: string }[];
  picked: string;
}) {
  const [day, setDay] = useState("");
  const [mult, setMult] = useState("");
  const [on, setOn] = useState<string[]>(stores.some((s) => s.id === picked) ? [picked] : []);
  const save = useSave(useServerFn(saveHoliday), ["v1-payroll"], () => {
    setDay("");
    setMult("");
  });
  const remove = useSave(useServerFn(removeHoliday), ["v1-payroll"]);
  const n = parseMultiplier(mult);
  const ok = n > 1 && n <= 10;
  return (
    <section className="mb-6 rounded-xl border bg-card p-4">
      <h2 className="font-semibold">Lương ngày lễ (chỉ Owner sửa)</h2>
      <p className="mb-3 text-sm text-muted-foreground">
        Giờ làm và tăng ca trong ngày này được nhân lên. Lương cứng, phụ cấp ăn và thưởng giữ
        nguyên.
      </p>
      <form
        className="grid gap-3 sm:grid-cols-3"
        onSubmit={(e) => {
          e.preventDefault();
          save.mutate({ data: { stores: on, day, multiplier: n } });
        }}
      >
        <div>
          <Label htmlFor="hol-day">Ngày</Label>
          <Input id="hol-day" type="date" value={day} onChange={(e) => setDay(e.target.value)} />
        </div>
        <div>
          <Label htmlFor="hol-mult">Lương giờ nhân mấy</Label>
          <Input
            id="hol-mult"
            inputMode="decimal"
            placeholder="Ví dụ 3 hoặc 1,5"
            value={mult}
            onChange={(e) => setMult(e.target.value)}
          />
        </div>
        <fieldset className="text-sm">
          <legend className="mb-1 font-medium">Cửa hàng</legend>
          <div className="flex flex-wrap gap-x-4 gap-y-2">
            {stores.map((s) => (
              <label key={s.id} className="flex items-center gap-2">
                <input
                  type="checkbox"
                  checked={on.includes(s.id)}
                  onChange={(e) =>
                    setOn((v) => (e.target.checked ? [...v, s.id] : v.filter((x) => x !== s.id)))
                  }
                />
                {s.store_name}
              </label>
            ))}
          </div>
        </fieldset>
        <div className="sm:col-span-3">
          {mult.trim() && (
            <p className={`mb-2 text-sm ${ok ? "text-muted-foreground" : "text-red-700"}`}>
              {ok
                ? `Ví dụ: ${vnd(EXAMPLE)}/giờ thành ${vnd(EXAMPLE * n)}/giờ.`
                : "Mức nhân phải lớn hơn 1 và không quá 10, ví dụ 3 hoặc 1,5."}
            </p>
          )}
          <Button variant="outline" disabled={save.isPending || !day || !ok || !on.length}>
            Lưu ngày lễ
          </Button>
        </div>
      </form>
      {(save.error || remove.error) && (
        <p role="alert" className="mt-2 text-sm text-red-700">
          {save.error || remove.error}
        </p>
      )}
      {list.length > 0 && (
        <ul className="mt-3 text-sm">
          {list.map((h) => (
            <li key={h.id} className="flex items-center gap-2 border-t py-1">
              <span className="mr-auto">
                {formatDay(h.day)} · {h.store_name} · <b>nhân {times(h.multiplier)}</b>
              </span>
              <span className="flex shrink-0">
                <Button
                  type="button"
                  size="sm"
                  variant="ghost"
                  aria-label={`Sửa ngày lễ ${formatDay(h.day)} ${h.store_name}`}
                  onClick={() => {
                    setDay(h.day);
                    setMult(times(h.multiplier));
                    setOn([h.store_id]);
                  }}
                >
                  Sửa
                </Button>
                <ConfirmButton
                  label="Bỏ"
                  size="sm"
                  variant="ghost"
                  title={`Bỏ ngày lễ ${formatDay(h.day)} ở ${h.store_name}?`}
                  disabled={remove.isPending}
                  onConfirm={() => remove.mutate({ data: { id: h.id } })}
                >
                  <p>Ngày này sẽ tính lương như ngày thường.</p>
                </ConfirmButton>
              </span>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
