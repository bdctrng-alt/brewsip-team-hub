import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { Link } from "@tanstack/react-router";
import { getStoreLinks, saveStoreLink } from "@/lib/multistore.functions";
import type { StoreLink } from "@/lib/multistore";
import { POSITIONS } from "@/lib/access";
import { formatVnd } from "@/lib/raise";
import { dots } from "@/lib/revenue";
import { useAuth } from "./AuthProvider";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";

const payText = (l: StoreLink) =>
  [
    l.base_salary ? `${formatVnd(l.base_salary)}/tháng` : "",
    l.hourly_rate ? `${formatVnd(l.hourly_rate)}/giờ` : "",
  ]
    .filter(Boolean)
    .join(" · ") || "Chưa nhập lương";

/**
 * "Làm thêm ở cửa hàng khác": extra stores with their own position and pay (SQL 23). Each store's
 * schedule, QR check-in, hours, bonus and payroll then count only what happens at that store.
 */
export function StoreLinksSection({
  employeeId,
  homeStoreId,
}: {
  employeeId: string;
  homeStoreId: string;
}) {
  const { access } = useAuth();
  const load = useServerFn(getStoreLinks);
  const q = useQuery({
    queryKey: ["v1-store-links", access?.userId, employeeId],
    queryFn: () => load({ data: { employee_id: employeeId } }),
    enabled: !!access,
    retry: false,
  });
  const [editing, setEditing] = useState<StoreLink | "new" | null>(null);
  // Before SQL 23 is applied the section simply does not show.
  if (q.isPending || q.error || !q.data) return null;
  const { links, can_add } = q.data;
  if (!links.length && !can_add) return null;
  const used = new Set([homeStoreId, ...links.map((l) => l.store_id)]);
  const free = (access?.stores ?? []).filter((s) => !used.has(s.id));
  return (
    <section aria-label="Làm thêm ở cửa hàng khác" className="space-y-2">
      <h2 className="font-semibold">Làm thêm ở cửa hàng khác</h2>
      {links.length === 0 && (
        <p className="text-sm text-muted-foreground">Chỉ làm ở cửa hàng chính.</p>
      )}
      <ul className="space-y-2 text-sm">
        {links.map((l) => (
          <li key={l.store_id} className="rounded-lg bg-muted p-3">
            <p className="font-medium">
              {l.store_name} · {l.position}
              {!l.is_active && <span className="text-muted-foreground"> (đã ngừng)</span>}
            </p>
            {l.pay_visible && <p>Lương ở cửa hàng này: {payText(l)}</p>}
            {l.note && <p className="text-muted-foreground">{l.note}</p>}
            {l.can_edit && editing === null && (
              <Button variant="outline" size="sm" className="mt-2" onClick={() => setEditing(l)}>
                Sửa
              </Button>
            )}
          </li>
        ))}
      </ul>
      {editing !== null ? (
        <LinkForm
          employeeId={employeeId}
          link={editing === "new" ? null : editing}
          stores={editing === "new" ? free : []}
          onDone={() => setEditing(null)}
        />
      ) : (
        can_add &&
        free.length > 0 && (
          <Button variant="outline" size="sm" onClick={() => setEditing("new")}>
            Thêm cửa hàng làm thêm
          </Button>
        )
      )}
    </section>
  );
}

function LinkForm({
  employeeId,
  link,
  stores,
  onDone,
}: {
  employeeId: string;
  link: StoreLink | null;
  stores: { id: string; store_name: string }[];
  onDone: () => void;
}) {
  const { access } = useAuth();
  const save = useServerFn(saveStoreLink);
  const client = useQueryClient();
  const [store, setStore] = useState(link?.store_id ?? stores[0]?.id ?? "");
  const [position, setPosition] = useState(link?.position ?? "");
  const [base, setBase] = useState(link?.base_salary ? dots(String(link.base_salary)) : "");
  const [hourly, setHourly] = useState(link?.hourly_rate ? dots(String(link.hourly_rate)) : "");
  const [active, setActive] = useState(link?.is_active ?? true);
  const [date, setDate] = useState("");
  const [note, setNote] = useState(link?.note ?? "");
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);
  const num = (v: string) => Number(v.replace(/\D/g, "") || "0");
  const m = useMutation({
    mutationFn: async () => {
      try {
        await save({
          data: {
            employee_id: employeeId,
            store_id: store,
            position,
            base_salary: num(base),
            hourly_rate: num(hourly),
            is_active: active,
            note,
            effective_date: date,
          },
        });
        return "";
      } catch (e) {
        return e instanceof Error ? e.message : "Không lưu được.";
      }
    },
    onSuccess: async (err) => {
      setError(err);
      if (err) return;
      await client.invalidateQueries({ queryKey: ["v1-store-links"] });
      if (link) onDone();
      else setSaved(true);
    },
  });
  if (saved)
    return (
      <div role="status" className="space-y-2 rounded-lg border p-3 text-sm">
        <p>Đã thêm cửa hàng làm thêm.</p>
        {access?.owner && (
          <p>
            Để người này mở được lịch, chấm công và có quyền ở cửa hàng đó, cấp quyền cho tài khoản
            ở{" "}
            <Link
              to="/cai-dat"
              search={{ tab: "accounts" }}
              className="font-medium text-primary underline"
            >
              Cài đặt → Tài khoản
            </Link>
            .
          </p>
        )}
        <Button size="sm" variant="outline" onClick={onDone}>
          Xong
        </Button>
      </div>
    );
  const id = (k: string) => `link-${k}-${employeeId}`;
  return (
    <form
      className="space-y-3 rounded-lg border p-3"
      onSubmit={(e) => {
        e.preventDefault();
        m.mutate();
      }}
    >
      <div className="grid gap-3 sm:grid-cols-2">
        <div>
          <Label htmlFor={id("store")}>Cửa hàng</Label>
          {link ? (
            <Input id={id("store")} value={link.store_name} readOnly disabled />
          ) : (
            <select
              id={id("store")}
              className="mt-1 h-10 w-full rounded-md border bg-background px-3"
              value={store}
              onChange={(e) => setStore(e.target.value)}
            >
              {stores.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.store_name}
                </option>
              ))}
            </select>
          )}
        </div>
        <div>
          <Label htmlFor={id("pos")}>Vị trí ở cửa hàng này</Label>
          <select
            id={id("pos")}
            className="mt-1 h-10 w-full rounded-md border bg-background px-3"
            value={position}
            onChange={(e) => setPosition(e.target.value)}
          >
            <option value="">Chọn vị trí</option>
            {POSITIONS.map((p) => (
              <option key={p} value={p}>
                {p}
              </option>
            ))}
            {position && !POSITIONS.includes(position) && (
              <option value={position}>{position}</option>
            )}
          </select>
        </div>
        <div>
          <Label htmlFor={id("base")}>Lương tháng ở đây (đ)</Label>
          <Input
            id={id("base")}
            inputMode="numeric"
            placeholder="0"
            value={base}
            onChange={(e) => setBase(dots(e.target.value))}
          />
        </div>
        <div>
          <Label htmlFor={id("hourly")}>Lương theo giờ ở đây (đ)</Label>
          <Input
            id={id("hourly")}
            inputMode="numeric"
            placeholder="0"
            value={hourly}
            onChange={(e) => setHourly(dots(e.target.value))}
          />
        </div>
        <div>
          <Label htmlFor={id("date")}>Lương áp dụng từ ngày (trống = hôm nay)</Label>
          <Input
            id={id("date")}
            type="date"
            value={date}
            onChange={(e) => setDate(e.target.value)}
          />
        </div>
        <div>
          <Label htmlFor={id("note")}>Ghi chú</Label>
          <Input
            id={id("note")}
            maxLength={500}
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
        </div>
      </div>
      <p className="text-xs text-muted-foreground">
        Lương này do bảng lương của cửa hàng đó trả, không cộng vào lương ở cửa hàng chính. Mức
        lương mới chỉ tính từ ngày áp dụng, các ngày trước giữ mức cũ.
      </p>
      {link && (
        <label className="flex items-center gap-2 text-sm">
          <input type="checkbox" checked={active} onChange={(e) => setActive(e.target.checked)} />
          Vẫn đang làm ở cửa hàng này
        </label>
      )}
      {error && (
        <p role="alert" className="text-sm text-destructive">
          {error}
        </p>
      )}
      <div className="flex gap-2">
        <Button type="submit" disabled={m.isPending || !store || !position}>
          {m.isPending ? "Đang lưu…" : "Lưu"}
        </Button>
        <Button type="button" variant="ghost" onClick={onDone}>
          Hủy
        </Button>
      </div>
    </form>
  );
}
