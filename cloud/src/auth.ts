import type { Env } from "./types";

async function digest(value: string): Promise<ArrayBuffer> {
  return crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
}

/**
 * True when the request carries `Authorization: Bearer <NBS_TOKEN>`. Both sides are hashed first,
 * so the comparison takes the same time whatever the length of what was sent. An unset or empty
 * token never matches anything.
 */
export async function isAuthorized(request: Request, env: Env): Promise<boolean> {
  const expected = env.NBS_TOKEN;
  if (typeof expected !== "string" || expected.length === 0) return false;
  const header = request.headers.get("Authorization") ?? "";
  const match = /^Bearer (.+)$/i.exec(header);
  if (!match) return false;
  const [a, b] = await Promise.all([digest(match[1]), digest(expected)]);
  return crypto.subtle.timingSafeEqual(a, b);
}
