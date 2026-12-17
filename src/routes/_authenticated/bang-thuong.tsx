import { createFileRoute } from "@tanstack/react-router";
import { z } from "zod";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { PageHeader } from "@/components/AppShell";
import { useStore } from "@/components/StoreContext";
import { useAuth } from "@/components/AuthProvider";
import { Input } from "@/components/ui/input";
import { BonusSettingsCard, BonusSheetView, useBonusPeople } from "@/components/BonusSheet";
import { getBonusMonth, getBonusSettings } from "@/lib/bonus-sheet.functions";
import { kindLabel } from "@/lib/bonus-sheet";
import { localDate } from "@/lib/performance";

export const Route = createFileRoute("/_authenticated/bang-thuong")({
  validateSearch: z.object({
    month: z.string().default("").catch(""),
    employee: z.string().default("").catch(""),
    kind: z.string().default("").catch(""),
  }),
  head: () => ({
    meta: [
      { title: "Bảng KPI & thưởng tháng — Brewsip Staff" },
      { name: "description", content: "Bảng KPI & thưởng tháng · Brewsip Coffee" },
    ],
  }),
  component: BonusPage,
});

const select = "h-9 rounded-md border bg-background px-3 text-sm";

function BonusPage() {
  const { store } = useStore();
  const { access } = useAuth();
  const s = Route.useSearch();
  const navigate = Route.useNavigate();
  const month = /^\d{4}-(0[1-9]|1[0-2])$/.test(s.month) ? s.month : localDate().slice(0, 7);
  const fetch = useServerFn(getBonusMonth);
  // Same query key as the sheet view, so this is one request.
  const q = useQuery({
    queryKey: ["v1-bonus", access?.userId, store, month],
    queryFn: () => fetch({ data: { month, ...(store !== "all" ? { store } : {}) } }),
    enabled: !!access && !!store,
    retry: false,
  });
  const people = useBonusPeople(q.data);
  const full = q.data?.some((x) => x.view === "full");
  const fetchSettings = useServerFn(getBonusSettings);
  const cfg = useQuery({
    queryKey: ["v1-bonus", "settings", access?.userId],
    queryFn: () => fetchSettings(),
    enabled: !!access?.owner,
    retry: false,
  });
  const settings = cfg.data;
  return (
    <>
      <PageHeader
        title="Bảng KPI & thưởng tháng"
        desc="Tự tổng hợp giờ làm, checklist, vi phạm; tự tính điểm KPI, hệ số và tiền thưởng từng người"
      />
      <div className="mb-5 grid gap-3 sm:grid-cols-3">
        <Input
          aria-label="Tháng"
          type="month"
          value={month}
          onChange={(e) =>
            navigate({ search: (p) => ({ ...p, month: e.target.value, employee: "" }) })
          }
        />
        {full && (
          <>
            <select
              aria-label="Nhân viên"
              className={select}
              value={s.employee}
              onChange={(e) => navigate({ search: (p) => ({ ...p, employee: e.target.value }) })}
            >
              <option value="">Tất cả nhân viên</option>
              {people.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.name}
                </option>
              ))}
            </select>
            <select
              aria-label="Loại nhân viên"
              className={select}
              value={s.kind}
              onChange={(e) => navigate({ search: (p) => ({ ...p, kind: e.target.value }) })}
            >
              <option value="">Mọi loại nhân viên</option>
              {Object.entries(kindLabel).map(([k, l]) => (
                <option key={k} value={k}>
                  {l}
                </option>
              ))}
            </select>
          </>
        )}
      </div>
      {access?.owner && settings && (
        <BonusSettingsCard key={JSON.stringify(settings)} settings={settings} />
      )}
      <BonusSheetView
        month={month}
        store={store}
        filters={{ employee: s.employee, kind: s.kind }}
      />
    </>
  );
}
