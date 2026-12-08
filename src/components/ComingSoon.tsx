import { Construction } from "lucide-react";
import { PageHeader } from "./AppShell";
import { NAV_ITEMS } from "@/lib/nav";
import { useStore } from "./StoreContext";

export function ComingSoon({ url }: { url: string }) {
  const item = NAV_ITEMS.find((n) => n.url === url);
  const { store } = useStore();
  if (!item) return null;
  return (
    <>
      <PageHeader title={item.title} desc={item.desc} />
      <div className="flex flex-col items-center justify-center rounded-xl border border-dashed bg-card px-6 py-20 text-center">
        <div className="mb-4 flex size-12 items-center justify-center rounded-full bg-accent text-accent-foreground">
          <item.icon className="size-6" />
        </div>
        <h2 className="text-lg font-semibold">Chưa có dữ liệu</h2>
        <p className="mt-1 max-w-md text-sm text-muted-foreground">
          Chức năng "{item.title}" đang được xây dựng. Dữ liệu sẽ hiển thị theo cửa hàng
          {store === "all" ? " (tất cả cửa hàng)" : ""} khi được kết nối.
        </p>
        <span className="mt-4 inline-flex items-center gap-1 text-xs text-muted-foreground">
          <Construction className="size-3.5" /> Sắp ra mắt
        </span>
      </div>
    </>
  );
}
