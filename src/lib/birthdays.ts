/** SQL 81: somebody whose birthday is today. Never a date or year of birth. */
export type Birthday = { id: string; full_name: string; store_name: string; is_me: boolean };

/** "An (Thái Phiên), Bình (Cát Linh) và Chi (Cát Linh)" */
export function birthdayNames(people: Birthday[]) {
  const names = people.map((p) => `${p.full_name} (${p.store_name})`);
  const last = names.pop() ?? "";
  return names.length ? `${names.join(", ")} và ${last}` : last;
}
