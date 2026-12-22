// Función "avisos": manda al otro móvil de la casa lo que acaba de pasar (Web Push, sin librerías).
// Desplegar con "Verify JWT" desactivado: la sesión se comprueba aquí dentro.
const URL_ = Deno.env.get("SUPABASE_URL")!;
const SECRETA = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}").default ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, apikey, content-type" };
const APP = "https://pmartinezbengoa-ship-it.github.io/Casa/";

const te = new TextEncoder();
const b64 = (b: Uint8Array) => btoa(String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const de64 = (s: string) => Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
const une = (...p: Uint8Array[]) => { const r = new Uint8Array(p.reduce((n, x) => n + x.length, 0)); let i = 0; for (const x of p) { r.set(x, i); i += x.length; } return r; };
const responde = (x: unknown, status = 200) => new Response(JSON.stringify(x), { status, headers: { ...CORS, "Content-Type": "application/json" } });

async function bd(fn: string, args: unknown) {
  const h: Record<string, string> = { apikey: SECRETA, "Content-Type": "application/json" };
  if (SECRETA.startsWith("ey")) h.Authorization = "Bearer " + SECRETA;
  const r = await fetch(`${URL_}/rest/v1/rpc/${fn}`, { method: "POST", headers: h, body: JSON.stringify(args) });
  const t = await r.text();
  if (!r.ok) throw new Error(`${fn}: ${t}`);
  return t ? JSON.parse(t) : null;
}

async function claves() {
  const c = await bd("avisos_clave", { pub: null, priv: null });
  if (c) return c;
  const k = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign"]) as CryptoKeyPair;
  const pub = b64(new Uint8Array(await crypto.subtle.exportKey("raw", k.publicKey)));
  return await bd("avisos_clave", { pub, priv: await crypto.subtle.exportKey("jwk", k.privateKey) });
}

// La firma se reutiliza unas horas: Apple pide no renovarla más de una vez por hora.
async function firma(c: any, aud: string) {
  const ahora = Math.floor(Date.now() / 1000);
  if (c.firmas[aud]?.exp > ahora + 3600) return c.firmas[aud].t;
  const exp = ahora + 12 * 3600;
  const cuerpo = b64(te.encode('{"typ":"JWT","alg":"ES256"}')) + "." + b64(te.encode(JSON.stringify({ aud, exp, sub: APP })));
  const { kty, crv, x, y, d } = c.privada;
  const k = await crypto.subtle.importKey("jwk", { kty, crv, x, y, d }, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const t = cuerpo + "." + b64(new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, k, te.encode(cuerpo))));
  c.firmas[aud] = { t, exp };
  await bd("avisos_firma", { aud, firma: { t, exp } });
  return t;
}

// Cifrado aes128gcm (RFC 8291)
async function cifra(texto: string, p256dh: string, auth: string) {
  const suya = de64(p256dh), sal = crypto.getRandomValues(new Uint8Array(16));
  const k = await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, ["deriveBits"]) as CryptoKeyPair;
  const mia = new Uint8Array(await crypto.subtle.exportKey("raw", k.publicKey));
  const otra = await crypto.subtle.importKey("raw", suya, { name: "ECDH", namedCurve: "P-256" }, false, []);
  const comun = new Uint8Array(await crypto.subtle.deriveBits({ name: "ECDH", public: otra }, k.privateKey, 256));
  const hkdf = async (ikm: Uint8Array, salt: Uint8Array, info: Uint8Array, n: number) =>
    new Uint8Array(await crypto.subtle.deriveBits({ name: "HKDF", hash: "SHA-256", salt, info } as any, await crypto.subtle.importKey("raw", ikm as any, "HKDF", false, ["deriveBits"]), n * 8));
  const ikm = await hkdf(comun, de64(auth), une(te.encode("WebPush: info\0"), suya, mia), 32);
  const cek = await hkdf(ikm, sal, te.encode("Content-Encoding: aes128gcm\0"), 16);
  const nonce = await hkdf(ikm, sal, te.encode("Content-Encoding: nonce\0"), 12);
  const aes = await crypto.subtle.importKey("raw", cek, "AES-GCM", false, ["encrypt"]);
  const datos = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv: nonce }, aes, une(te.encode(texto), new Uint8Array([2]))));
  return une(sal, new Uint8Array([0, 0, 16, 0, mia.length]), mia, datos);
}

async function envia(c: any, s: any, texto: string, ttl: number, fallos: string[]) {
  const r = await fetch(s.endpoint, {
    method: "POST",
    redirect: "manual",
    headers: { TTL: String(ttl), Urgency: "high", "Content-Encoding": "aes128gcm", "Content-Type": "application/octet-stream", Authorization: `vapid t=${await firma(c, new URL(s.endpoint).origin)}, k=${c.publica}` },
    body: await cifra(JSON.stringify({ texto }), s.p256dh, s.auth),
  });
  if (r.ok) return 1;
  const m = `${r.status} ${(await r.text()).slice(0, 200)}`;
  console.error("aviso no entregado", m);
  fallos.push(m);
  if (r.status === 404 || r.status === 410) await bd("avisos_caducado", { e: s.endpoint });
  return 0;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  try {
    const j = await req.json();
    const fallos: string[] = [];
    let enviados = 0;
    // La llama el reloj de la base de datos. No necesita sesión: solo manda lo que toca ahora, y una vez.
    if (j.accion === "recordar") {
      const p = await bd("recordatorios_pendientes", {});
      if (p.length) {
        const c = await claves();
        for (const s of p) try { enviados += await envia(c, s, s.texto, 7200, fallos); } catch (e) { console.error(e); }
      }
      return responde({ enviados });
    }
    const u = await fetch(`${URL_}/auth/v1/user`, { headers: { apikey: req.headers.get("apikey") ?? "", Authorization: req.headers.get("Authorization") ?? "" } });
    if (!u.ok) return responde({ error: "sin sesión" }, 401);
    const yo = (await u.json()).id;
    const c = await claves();
    if (j.accion === "clave") return responde({ clave: c.publica });

    const textos = (Array.isArray(j.textos) ? j.textos : []).slice(0, 5).map((t: unknown) => String(t).slice(0, 200));
    if (!textos.length) return responde({ error: "vacío" }, 400);
    const a = await bd("avisos_para", { u: yo, casa: j.casa, de: j.de });
    if (!a) return responde({ error: "no es tu casa" }, 403);
    for (const s of a) enviados += await envia(c, s, textos.join("\n"), 86400, fallos);
    return responde({ enviados, fallos });
  } catch (e) {
    console.error(e);
    return responde({ error: "fallo interno" }, 500);
  }
});
