/** Approving several requests in one go. Each one is still decided on its own, with the same checks as its button. */
export const BULK_MAX = 30;
export type BulkResult = { ok: boolean; done: string[]; failed: { id: string; error: string }[] };

/** One after another: a refused item never stops or undoes the others. */
export async function runBulk<T extends { id: string }>(
  items: T[],
  one: (item: T) => Promise<unknown>,
): Promise<BulkResult> {
  const done: string[] = [];
  const failed: BulkResult["failed"] = [];
  for (const item of items) {
    try {
      await one(item);
      done.push(item.id);
    } catch (e) {
      failed.push({ id: item.id, error: e instanceof Error ? e.message : "Không duyệt được." });
    }
  }
  return { ok: failed.length === 0, done, failed };
}
