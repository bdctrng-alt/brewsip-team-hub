import type { ReactNode } from "react";
export function AuthCard({
  title,
  description,
  children,
}: {
  title: string;
  description: string;
  children: ReactNode;
}) {
  return (
    <main className="flex min-h-screen items-center justify-center bg-muted px-4 py-10">
      <section className="w-full max-w-md rounded-2xl border bg-card p-6 shadow-sm sm:p-9">
        <img src="/icons/logo.png" alt="Brewsip Coffee" className="mx-auto mb-8 h-16 w-auto" />
        <h1 className="text-center text-2xl font-bold">{title}</h1>
        <p className="mb-6 mt-2 text-center text-sm text-muted-foreground">{description}</p>
        {children}
        <p className="mt-8 text-center text-xs text-muted-foreground">Brewsip Coffee · Hà Nội</p>
      </section>
    </main>
  );
}
