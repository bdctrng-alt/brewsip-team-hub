import { createPublicKey, verify } from "node:crypto";
import { describe, expect, it } from "vitest";
import { b64url, encrypt, makeServerKeys, unb64url, vapid } from "../../edge/push-send/webpush";

describe("web push", () => {
  it("encrypts exactly like the example in RFC 8291", async () => {
    const pub = unb64url(
      "BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8",
    );
    const curve = { name: "ECDH", namedCurve: "P-256" };
    const x = b64url(pub.slice(1, 33));
    const y = b64url(pub.slice(33));
    const d = "yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw";
    const keys = {
      publicKey: await crypto.subtle.importKey("raw", pub, curve, true, []),
      privateKey: await crypto.subtle.importKey(
        "jwk",
        { kty: "EC", crv: "P-256", x, y, d },
        curve,
        true,
        ["deriveBits"],
      ),
    };
    const out = await encrypt(
      {
        endpoint: "",
        p256dh:
          "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4",
        auth: "BTBZMqHH6r4Tts7J_aSIgg",
      },
      "When I grow up, I want to be a watermelon",
      { keys, salt: unb64url("DGv6ra1nlYgDCS1FRnbzlw") },
    );
    expect(b64url(out)).toBe(
      "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN",
    );
  });

  it("signs for the push service of that phone", async () => {
    const keys = await makeServerKeys();
    const head = await vapid("https://web.push.apple.com/abc", keys, "https://x.example", 0);
    const [, jwt, k] = /^vapid t=(.+), k=(.+)$/.exec(head)!;
    expect(k).toBe(keys.publicKey);
    const [h, c, s] = jwt!.split(".") as [string, string, string];
    expect(JSON.parse(Buffer.from(c, "base64url").toString())).toEqual({
      aud: "https://web.push.apple.com",
      exp: 43200,
      sub: "https://x.example",
    });
    const { d: _, key_ops: __, ...jwk } = keys.privateKey;
    const key = createPublicKey({ key: jwk as never, format: "jwk" });
    expect(
      verify(
        "sha256",
        Buffer.from(`${h}.${c}`),
        { key, dsaEncoding: "ieee-p1363" },
        Buffer.from(s, "base64url"),
      ),
    ).toBe(true);
  });
});
