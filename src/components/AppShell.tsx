import { Link, useRouter, useRouterState } from "@tanstack/react-router";
import { Fragment, useEffect, useState, type ReactNode } from "react";
import { ChevronDown, Ellipsis, Store } from "lucide-react";
import {
  Sidebar,
  SidebarContent,
  SidebarFooter,
  SidebarGroup,
  SidebarGroupContent,
  SidebarHeader,
  SidebarMenu,
  SidebarMenuButton,
  SidebarMenuItem,
  SidebarProvider,
  SidebarTrigger,
  useSidebar,
} from "@/components/ui/sidebar";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import { Button } from "@/components/ui/button";
import { NAV_ITEMS, canOpenPage, navFor } from "@/lib/nav";
import { StoreProvider, useStore } from "./StoreContext";
import { useAuth } from "./AuthProvider";
import { AccountMenu } from "./AccountMenu";
import { PushLanding } from "./PushNotices";
import { InboxButton } from "./ApprovalInbox";
import { usePageRun } from "@/lib/reopen";

/** Fetch the code of the menu's pages while the phone is idle, so tapping one does not wait for it. */
function usePagesReady() {
  const router = useRouter();
  const { access } = useAuth();
  useEffect(() => {
    let alive = true;
    const { main, more } = navFor(access);
    const timer = setTimeout(async () => {
      for (const { url } of [...main, ...more]) {
        if (!alive) return;
        // Offline or a new version just went live: the tap itself loads the page as before.
        await router.loadRouteChunk(router.routesByPath[url])?.catch(() => {});
      }
    }, 1500);
    return () => {
      alive = false;
      clearTimeout(timer);
    };
  }, [router, access]);
}

function AppSidebar() {
  usePagesReady();
  const { state, setOpenMobile } = useSidebar();
  const collapsed = state === "collapsed";
  const path = useRouterState({ select: (r) => r.location.pathname });
  const { access } = useAuth();
  const { main, more } = navFor(access);
  // "Thêm" opens by itself on a page inside it; a tap on it counts until the next page.
  const [moreOpen, setMoreOpen] = useState<{ path: string; open: boolean } | null>(null);
  const showMore = moreOpen?.path === path ? moreOpen.open : more.some((i) => i.url === path);
  const link = (item: (typeof NAV_ITEMS)[number]) => (
    <SidebarMenuItem
      key={item.url}
      className={!collapsed && more.includes(item) ? "pl-4" : undefined}
    >
      <SidebarMenuButton asChild isActive={path === item.url} tooltip={item.title}>
        <Link to={item.url} onClick={() => setOpenMobile(false)}>
          <item.icon />
          <span>{item.title}</span>
        </Link>
      </SidebarMenuButton>
    </SidebarMenuItem>
  );
  return (
    <Sidebar collapsible="icon">
      <SidebarHeader className="border-b border-sidebar-border">
        <div className="flex items-center gap-2 px-1 py-1.5">
          <img src="/icons/icon-192.png" alt="" className="size-8 shrink-0 rounded-lg" />
          {!collapsed && (
            <div className="min-w-0 leading-tight">
              <div className="truncate text-sm font-bold tracking-wide text-primary">BREWSIP</div>
              <div className="truncate text-[11px] text-muted-foreground">Staff Management</div>
            </div>
          )}
        </div>
      </SidebarHeader>
      <SidebarContent>
        <SidebarGroup>
          <SidebarGroupContent>
            <SidebarMenu>
              {main.map(link)}
              {more.length > 0 && !collapsed && (
                <SidebarMenuItem>
                  <SidebarMenuButton
                    aria-expanded={showMore}
                    onClick={() => setMoreOpen({ path, open: !showMore })}
                  >
                    <Ellipsis />
                    <span>Thêm</span>
                    <ChevronDown
                      className={`ml-auto transition-transform ${showMore ? "rotate-180" : ""}`}
                    />
                  </SidebarMenuButton>
                </SidebarMenuItem>
              )}
              {(showMore || collapsed) && more.map(link)}
            </SidebarMenu>
          </SidebarGroupContent>
        </SidebarGroup>
      </SidebarContent>
      <SidebarFooter>
        {!collapsed && (
          <p className="px-2 text-[11px] text-muted-foreground">Brewsip Coffee · Hà Nội</p>
        )}
      </SidebarFooter>
    </Sidebar>
  );
}

function StoreSwitcher() {
  const { store, stores, setStore } = useStore();
  const { access } = useAuth();
  return (
    <Select value={store} onValueChange={setStore}>
      <SelectTrigger className="h-9 w-[170px] sm:w-[190px]" aria-label="Chọn cửa hàng">
        <Store className="size-4 text-muted-foreground" />
        <SelectValue />
      </SelectTrigger>
      <SelectContent>
        {access?.owner && <SelectItem value="all">Tất cả cửa hàng</SelectItem>}
        {stores.map((s) => (
          <SelectItem key={s.id} value={s.id}>
            {s.store_name}
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  );
}

/** L6: a page typed into the address bar that the role may not open shows a notice instead. */
function PageGate({ children }: { children: ReactNode }) {
  const { access } = useAuth();
  const path = useRouterState({ select: (r) => r.location.pathname });
  const run = usePageRun();
  const page = NAV_ITEMS.find((i) => i.url === path);
  if (page && !canOpenPage(access, page.url))
    return (
      <section className="mx-auto max-w-xl rounded-xl border bg-card p-6 text-center">
        <h1 className="text-xl font-semibold">Bạn không có quyền vào trang này</h1>
        <p className="mt-2 text-sm text-muted-foreground">
          Trang “{page.title}” không dành cho vai trò của bạn.
        </p>
        <Link to="/" className="mt-4 inline-block text-primary underline">
          Về trang Tổng quan
        </Link>
      </section>
    );
  return <Fragment key={run}>{children}</Fragment>;
}

export function AppShell({ children }: { children: ReactNode }) {
  return (
    <StoreProvider>
      <PushLanding />
      <SidebarProvider>
        <div className="flex min-h-screen w-full">
          <AppSidebar />
          <div className="flex min-w-0 flex-1 flex-col">
            <header className="sticky top-0 z-10 flex h-14 items-center gap-2 border-b bg-card px-3 sm:px-5 md:bg-card/90 md:backdrop-blur">
              <SidebarTrigger />
              <div className="ml-auto flex items-center gap-2">
                <StoreSwitcher />
                <InboxButton />
                <AccountMenu />
              </div>
            </header>
            <main className="flex-1 p-4 sm:p-6 lg:p-8">
              <PageGate>{children}</PageGate>
            </main>
          </div>
        </div>
      </SidebarProvider>
    </StoreProvider>
  );
}

export function PageHeader({
  title,
  desc,
  action,
}: {
  title: string;
  desc: string;
  action?: ReactNode;
}) {
  return (
    <div className="mb-6 grid grid-cols-[minmax(0,1fr)_auto] items-end gap-3">
      <div className="min-w-0">
        <h1 className="truncate text-2xl font-bold tracking-tight">{title}</h1>
        <p className="mt-1 text-sm text-muted-foreground">{desc}</p>
      </div>
      {action}
    </div>
  );
}
