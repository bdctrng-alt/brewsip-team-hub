// Edge function "push-send" (SQL 95). pg_cron pokes it when messages wait in private.push_queue.
// It takes no input: what is sent, and to whom, comes from the database only. verify_jwt is off
// because the database calls it with its own secret, checked by brewsip_push_claim.
import { makeServerKeys, send, type ServerKeys } from "./webpush.ts";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
// Shown to Apple / Google as the sender, no personal address.
const CONTACT = "https://crew.brewsip.workers.dev";

async function rpc(name: string, args: object) {
  const res = await fetch(`${URL_}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey: KEY, Authorization: `Bearer ${KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify(args),
  });
  if (!res.ok) throw new Error(`${name} ${res.status}`);
  return res.status === 204 ? null : await res.json();
}

type Item = {
  id: number;
  payload: unknown;
  ttl: number;
  endpoint: string;
  p256dh: string;
  auth: string;
};

Deno.serve(async (req) => {
  const secret = req.headers.get("x-push-secret") ?? "";
  if (req.method !== "POST" || !/^[0-9a-f]{64}$/.test(secret))
    return new Response("no", { status: 403 });
  try {
    let sent = 0;
    for (let round = 0; round < 5; round++) {
      const job = await rpc("brewsip_push_claim", { _secret: secret });
      let keys: ServerKeys = { publicKey: job.public_key, privateKey: job.private_key };
      if (!job.public_key) {
        const made = await makeServerKeys();
        const kept = await rpc("brewsip_push_keys", {
          _secret: secret,
          _public: made.publicKey,
          _private: made.privateKey,
        });
        keys = { publicKey: kept.public_key, privateKey: kept.private_key };
      }
      const items = job.items as Item[];
      if (!items.length) break;
      const results = await Promise.all(
        items.map(async (i) => ({ id: i.id, ...(await send(i, i.payload, i.ttl, keys, CONTACT)) })),
      );
      await rpc("brewsip_push_done", { _secret: secret, _results: results });
      sent += results.filter((r) => r.ok).length;
      if (items.length < 100) break;
    }
    return Response.json({ sent });
  } catch (e) {
    console.error(String(e));
    return new Response("error", { status: 500 });
  }
});
