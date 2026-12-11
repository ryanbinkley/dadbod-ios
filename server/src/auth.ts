// Sign in with Apple, and DadBod's own sign-in tokens.

import type { Env } from "./env";

const APPLE_ISSUER = "https://appleid.apple.com";
const APPLE_KEYS_URL = "https://appleid.apple.com/auth/keys";

interface AppleKey { kid: string; kty: string; alg: string; n: string; e: string; use: string }

let keyCache: { keys: AppleKey[]; fetched: number } | null = null;

async function appleKeys(force = false): Promise<AppleKey[]> {
  if (!force && keyCache && Date.now() - keyCache.fetched < 6 * 3600_000) return keyCache.keys;
  const res = await fetch(APPLE_KEYS_URL);
  if (!res.ok) throw new Error(`Apple's keys answered ${res.status}`);
  const body = (await res.json()) as { keys: AppleKey[] };
  keyCache = { keys: body.keys, fetched: Date.now() };
  return body.keys;
}

function b64urlDecode(s: string): Uint8Array {
  const pad = s.length % 4 === 0 ? "" : "=".repeat(4 - (s.length % 4));
  const bin = atob(s.replace(/-/g, "+").replace(/_/g, "/") + pad);
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

export interface AppleIdentity { sub: string; email?: string }

/**
 * Checks an identity token from Sign in with Apple: Apple's signature, issuer, audience (the app's
 * bundle ID) and expiry. Throws if anything is off.
 */
export async function verifyAppleToken(token: string, env: Env): Promise<AppleIdentity> {
  const parts = token.split(".");
  if (parts.length !== 3) throw new Error("Not a token");
  const header = JSON.parse(new TextDecoder().decode(b64urlDecode(parts[0]))) as { kid: string; alg: string };
  const payload = JSON.parse(new TextDecoder().decode(b64urlDecode(parts[1]))) as {
    iss: string; aud: string; exp: number; sub: string; email?: string;
  };
  if (header.alg !== "RS256") throw new Error("Unexpected algorithm");

  let jwk = (await appleKeys()).find((k) => k.kid === header.kid);
  if (!jwk) jwk = (await appleKeys(true)).find((k) => k.kid === header.kid);
  if (!jwk) throw new Error("Unknown Apple key");

  const key = await crypto.subtle.importKey(
    "jwk", { kty: jwk.kty, n: jwk.n, e: jwk.e, alg: "RS256", ext: true },
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"],
  );
  const ok = await crypto.subtle.verify(
    "RSASSA-PKCS1-v1_5", key, b64urlDecode(parts[2]), new TextEncoder().encode(`${parts[0]}.${parts[1]}`),
  );
  if (!ok) throw new Error("Bad signature");
  if (payload.iss !== APPLE_ISSUER) throw new Error("Wrong issuer");
  const audiences = env.APPLE_BUNDLE_IDS.split(",").map((s) => s.trim().toLowerCase());
  if (!audiences.includes(String(payload.aud).toLowerCase())) throw new Error("Token is for another app");
  if (payload.exp * 1000 < Date.now()) throw new Error("Token expired");
  return { sub: payload.sub, email: payload.email };
}

export async function sha256(s: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export function randomToken(): string {
  const b = crypto.getRandomValues(new Uint8Array(32));
  return [...b].map((x) => x.toString(16).padStart(2, "0")).join("");
}

/** Short codes people can read out loud: no 0/O, 1/I/L. */
export function inviteCode(): string {
  const alphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
  const b = crypto.getRandomValues(new Uint8Array(6));
  return [...b].map((x) => alphabet[x % alphabet.length]).join("");
}

/** Makes a sign-in token for a user; returns the token (only its hash is stored). */
export async function issueToken(env: Env, userId: string): Promise<string> {
  const token = randomToken();
  await env.DB.prepare("INSERT INTO auth_tokens (token_hash, user_id, created_at) VALUES (?, ?, ?)")
    .bind(await sha256(token), userId, new Date().toISOString())
    .run();
  return token;
}

/** The signed-in user's ID for a request, or null. */
export async function authenticate(req: Request, env: Env): Promise<string | null> {
  const h = req.headers.get("Authorization") ?? "";
  const m = h.match(/^Bearer ([0-9a-f]{64})$/);
  if (!m) return null;
  const hash = await sha256(m[1]);
  const row = await env.DB.prepare("SELECT user_id FROM auth_tokens WHERE token_hash = ?").bind(hash).first<{ user_id: string }>();
  if (!row) return null;
  await env.DB.prepare("UPDATE auth_tokens SET last_used_at = ? WHERE token_hash = ?").bind(new Date().toISOString(), hash).run();
  return row.user_id;
}
