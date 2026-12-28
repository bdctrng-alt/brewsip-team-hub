/**
 * Web push without a library: message encryption (RFC 8291, aes128gcm) and the VAPID signature
 * (RFC 8292). WebCrypto only, so the same file runs in the edge function and in the tests.
 */
type Bytes = Uint8Array<ArrayBuffer>;
const utf8 = (s: string) => new TextEncoder().encode(s) as Bytes;
const join = (...parts: Uint8Array[]): Bytes => {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.length;
  }
  return out;
};
export function b64url(bytes: Uint8Array) {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
export function unb64url(text: string): Bytes {
  const s = atob(text.replace(/-/g, "+").replace(/_/g, "/"));
  return Uint8Array.from(s, (c) => c.charCodeAt(0));
}

async function hkdf(salt: Bytes, ikm: Bytes, info: Bytes, length: number): Promise<Bytes> {
  const key = await crypto.subtle.importKey("raw", ikm, "HKDF", false, ["deriveBits"]);
  return new Uint8Array(
    await crypto.subtle.deriveBits({ name: "HKDF", hash: "SHA-256", salt, info }, key, length * 8),
  );
}

export type Phone = { endpoint: string; p256dh: string; auth: string };

/** `fixed` is only for the test vector of the RFC; every real message gets its own key and salt. */
export async function encrypt(
  phone: Phone,
  text: string,
  fixed?: { keys: CryptoKeyPair; salt: Bytes },
) {
  const curve = { name: "ECDH", namedCurve: "P-256" };
  const keys =
    fixed?.keys ??
    ((await crypto.subtle.generateKey(curve, true, ["deriveBits"])) as CryptoKeyPair);
  const salt = fixed?.salt ?? crypto.getRandomValues(new Uint8Array(16));
  const theirs = unb64url(phone.p256dh);
  const ours = new Uint8Array(await crypto.subtle.exportKey("raw", keys.publicKey));
  const shared = new Uint8Array(
    await crypto.subtle.deriveBits(
      { name: "ECDH", public: await crypto.subtle.importKey("raw", theirs, curve, false, []) },
      keys.privateKey,
      256,
    ),
  );
  const ikm = await hkdf(
    unb64url(phone.auth),
    shared,
    join(utf8("WebPush: info\0"), theirs, ours),
    32,
  );
  const key = await hkdf(salt, ikm, utf8("Content-Encoding: aes128gcm\0"), 16);
  const nonce = await hkdf(salt, ikm, utf8("Content-Encoding: nonce\0"), 12);
  const sealed = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv: nonce },
    await crypto.subtle.importKey("raw", key, "AES-GCM", false, ["encrypt"]),
    join(utf8(text), Uint8Array.of(2)),
  );
  // salt, record size 4096, length of our key, our key, then the one record
  return join(salt, Uint8Array.of(0, 0, 16, 0, ours.length), ours, new Uint8Array(sealed));
}

export type ServerKeys = { publicKey: string; privateKey: JsonWebKey };
export async function makeServerKeys(): Promise<ServerKeys> {
  const pair = (await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, [
    "sign",
    "verify",
  ])) as CryptoKeyPair;
  return {
    publicKey: b64url(new Uint8Array(await crypto.subtle.exportKey("raw", pair.publicKey))),
    privateKey: await crypto.subtle.exportKey("jwk", pair.privateKey),
  };
}

export async function vapid(
  endpoint: string,
  keys: ServerKeys,
  contact: string,
  now = Date.now(),
): Promise<string> {
  const part = (o: object) => b64url(utf8(JSON.stringify(o)));
  const claims = {
    aud: new URL(endpoint).origin,
    exp: Math.floor(now / 1000) + 12 * 3600,
    sub: contact,
  };
  const body = `${part({ typ: "JWT", alg: "ES256" })}.${part(claims)}`;
  const key = await crypto.subtle.importKey(
    "jwk",
    keys.privateKey,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, utf8(body));
  return `vapid t=${body}.${b64url(new Uint8Array(sig))}, k=${keys.publicKey}`;
}

export type Sent = { ok: boolean; gone: boolean; error?: string };
export async function send(
  phone: Phone,
  payload: unknown,
  ttl: number,
  keys: ServerKeys,
  contact: string,
): Promise<Sent> {
  try {
    const res = await fetch(phone.endpoint, {
      method: "POST",
      headers: {
        Authorization: await vapid(phone.endpoint, keys, contact),
        "Content-Encoding": "aes128gcm",
        "Content-Type": "application/octet-stream",
        TTL: String(ttl),
        Urgency: "high",
      },
      body: await encrypt(phone, JSON.stringify(payload)),
      redirect: "error",
      signal: AbortSignal.timeout(10_000),
    });
    if (res.ok) return { ok: true, gone: false };
    const text = (await res.text()).slice(0, 200);
    return {
      ok: false,
      gone: res.status === 404 || res.status === 410,
      error: `${res.status} ${text}`,
    };
  } catch (e) {
    return { ok: false, gone: false, error: String(e).slice(0, 200) };
  }
}
