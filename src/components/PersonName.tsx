import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getPeopleNames } from "@/lib/admin.functions";

/** Shows a person's name instead of a raw ID; falls back to a neutral label, never the UUID. */
export function PersonName({ id }: { id: string | null | undefined }) {
  const fetchNames = useServerFn(getPeopleNames);
  const names = useQuery({
    queryKey: ["v1-person-name", id],
    queryFn: () => fetchNames({ data: { ids: id ? [id] : [] } }),
    enabled: !!id,
    staleTime: 5 * 60_000,
    retry: false,
  });
  if (!id) return <>Hệ thống</>;
  return (
    <>
      {names.data?.[id] ?? (names.isPending ? "Đang tải tên..." : "Người dùng không hiển thị tên")}
    </>
  );
}
