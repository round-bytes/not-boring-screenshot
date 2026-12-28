import type { UploadRow } from "./types";

// Workers on the free plan have little CPU time for a request, which bounds how slow the hash
// can be made. Rate limiting in front of the Worker is what stops guessing at scale.
const ITERATIONS = 10_000;
const encoder = new TextEncoder();

function hex(bytes: ArrayBuffer | Uint8Array): string {
  return Array.from(new Uint8Array(bytes), (b) => b.toString(16).padStart(2, "0")).join("");
}

export async function hashPassword(password: string, salt: string): Promise<string> {
  const key = await crypto.subtle.importKey("raw", encoder.encode(password), "PBKDF2", false, [
    "deriveBits",
  ]);
  const bits = await crypto.subtle.deriveBits(
    { name: "PBKDF2", hash: "SHA-256", salt: encoder.encode(salt), iterations: ITERATIONS },
    key,
    256,
  );
  return hex(bits);
}

export function newSalt(): string {
  return hex(crypto.getRandomValues(new Uint8Array(16)));
}

function sameText(a: string, b: string): boolean {
  const x = encoder.encode(a);
  const y = encoder.encode(b);
  return x.byteLength === y.byteLength && crypto.subtle.timingSafeEqual(x, y);
}

export async function passwordMatches(row: UploadRow, password: string): Promise<boolean> {
  if (!row.password_hash || !row.password_salt) return false;
  return sameText(await hashPassword(password, row.password_salt), row.password_hash);
}

/** What a browser that has given the password holds, for this link alone. */
async function passToken(row: UploadRow): Promise<string> {
  const data = encoder.encode(`${row.id}:${row.password_salt}:${row.password_hash}`);
  return hex(await crypto.subtle.digest("SHA-256", data));
}

const COOKIE = "nbs_pass";

export async function passCookie(row: UploadRow): Promise<string> {
  return `${COOKIE}=${await passToken(row)}; Path=/${row.id}; HttpOnly; Secure; SameSite=Lax; Max-Age=86400`;
}

export async function hasPass(request: Request, row: UploadRow): Promise<boolean> {
  const cookies = request.headers.get("Cookie") ?? "";
  const expected = await passToken(row);
  return cookies.split(";").some((part) => {
    const [name, value] = part.trim().split("=");
    return name === COOKIE && value !== undefined && sameText(value, expected);
  });
}

export function isExpired(row: UploadRow, now: number): boolean {
  return row.expires_at !== null && row.expires_at <= now;
}
