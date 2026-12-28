import { isAuthorized } from "./auth";
import { ID_PATTERN, newId } from "./ids";
import { hashPassword, newSalt } from "./protect";
import {
  ACCEPTED_TYPES,
  MAX_EXPIRES_IN,
  MAX_PASSWORD,
  PART_SIZE,
  baseUrl,
  instanceName,
  maxSize,
  type Env,
  type UploadRow,
} from "./types";

const MAX_BODY_CHARS = 4096;

function json(body: unknown, status = 200): Response {
  return Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
}

const unauthorized = () => json({ error: "unauthorized" }, 401);
const badRequest = () => json({ error: "bad_request" }, 400);
const notFound = () => json({ error: "not_found" }, 404);
const methodNotAllowed = () => json({ error: "method_not_allowed" }, 405);

function partCount(size: number): number {
  return Math.ceil(size / PART_SIZE);
}

/** Every part is `PART_SIZE` except the last, which holds what is left. */
function expectedPartSize(size: number, n: number): number {
  return Math.min(PART_SIZE, size - (n - 1) * PART_SIZE);
}

async function findAnyUpload(env: Env, id: string): Promise<UploadRow | null> {
  if (!ID_PATTERN.test(id)) return null;
  return env.DB.prepare("SELECT * FROM uploads WHERE id = ?").bind(id).first<UploadRow>();
}

/** An upload that can still be used: rows being deleted count as gone. */
async function findUpload(env: Env, id: string): Promise<UploadRow | null> {
  const row = await findAnyUpload(env, id);
  return row && row.status !== "deleting" ? row : null;
}

/** True when storage reports that the multipart upload (or its object) no longer exists. */
function isNoSuchUpload(error: unknown): boolean {
  const message = error instanceof Error ? error.message : String(error);
  return /does not exist|no such upload|NoSuchUpload|10024/i.test(message);
}

async function readJsonObject(request: Request): Promise<Record<string, unknown> | null> {
  const text = await request.text();
  if (text.length === 0 || text.length > MAX_BODY_CHARS) return null;
  try {
    const value: unknown = JSON.parse(text);
    return typeof value === "object" && value !== null && !Array.isArray(value)
      ? (value as Record<string, unknown>)
      : null;
  } catch {
    return null;
  }
}

async function me(env: Env): Promise<Response> {
  return json({ name: instanceName(env), max_size: maxSize(env), part_size: PART_SIZE });
}

async function createUpload(request: Request, env: Env): Promise<Response> {
  const body = await readJsonObject(request);
  if (!body) return badRequest();
  const { name, mime_type: mimeType, size } = body;
  if (typeof name !== "string" || name.length < 1 || name.length > 255) return badRequest();
  if (typeof mimeType !== "string") return badRequest();
  if (typeof size !== "number" || !Number.isSafeInteger(size) || size <= 0) return badRequest();
  if (!ACCEPTED_TYPES.has(mimeType)) return json({ error: "unsupported_type" }, 415);
  if (size > maxSize(env)) return json({ error: "too_large" }, 413);
  const { expires_in: expiresIn, password } = body;
  if (
    expiresIn !== undefined &&
    (typeof expiresIn !== "number" || !Number.isSafeInteger(expiresIn) || expiresIn <= 0 || expiresIn > MAX_EXPIRES_IN)
  ) {
    return badRequest();
  }
  if (
    password !== undefined &&
    (typeof password !== "string" || password.length < 1 || password.length > MAX_PASSWORD)
  ) {
    return badRequest();
  }
  const salt = password === undefined ? null : newSalt();
  const hash = password === undefined || salt === null ? null : await hashPassword(password, salt);
  const expiresAt = expiresIn === undefined ? null : Date.now() + expiresIn * 1000;
  // A lone surrogate becomes U+FFFD (the length stays the same), so every stored name can be
  // encoded into a header or a page later.
  const storedName = name.toWellFormed();

  for (let attempt = 0; attempt < 5; attempt++) {
    const id = newId();
    const multipart = await env.BUCKET.createMultipartUpload(id);
    const inserted = await env.DB.prepare(
      `INSERT INTO uploads (id, name, mime_type, size, status, r2_upload_id, created_at, expires_at, password_hash, password_salt)
       VALUES (?, ?, ?, ?, 'pending', ?, ?, ?, ?, ?) ON CONFLICT(id) DO NOTHING`,
    )
      .bind(id, storedName, mimeType, size, multipart.uploadId, Date.now(), expiresAt, hash, salt)
      .run()
      .catch(async (error: unknown) => {
        // Without a record, nothing would ever finish or remove the storage upload.
        await multipart.abort().catch(() => {});
        throw error;
      });
    if (inserted.meta.changes === 1) {
      return json(
        // The last two are how the app knows that what it asked for was done.
        { id, link: `${baseUrl(env, request)}/${id}`, part_size: PART_SIZE, expires_at: expiresAt, protected: hash !== null },
        201,
      );
    }
    await multipart.abort().catch(() => {});
  }
  return json({ error: "server_error" }, 500);
}

async function putPart(request: Request, env: Env, id: string, nText: string): Promise<Response> {
  const row = await findUpload(env, id);
  if (!row) return notFound();
  if (row.status === "complete") return json({ error: "already_complete" }, 409);

  if (!/^[0-9]{1,6}$/.test(nText)) return badRequest();
  const n = Number(nText);
  if (n < 1 || n > partCount(row.size)) return badRequest();
  const expected = expectedPartSize(row.size, n);

  // The length must be announced and right before a single byte is read, so a body without a
  // length (chunked) or with a wrong one is never buffered.
  const declared = request.headers.get("Content-Length");
  if (declared === null || !/^[0-9]+$/.test(declared) || Number(declared) !== expected) {
    return badRequest();
  }
  const data = await request.arrayBuffer();
  if (data.byteLength !== expected) return badRequest();

  let etag: string;
  try {
    const part = await env.BUCKET.resumeMultipartUpload(id, row.r2_upload_id ?? "").uploadPart(
      n,
      data,
    );
    etag = part.etag;
  } catch (error) {
    // 404 only when storage no longer knows this upload; anything else may pass on a retry.
    return isNoSuchUpload(error) ? notFound() : json({ error: "server_error" }, 500);
  }
  await env.DB.prepare(
    `INSERT INTO parts (upload_id, n, etag, size) VALUES (?, ?, ?, ?)
     ON CONFLICT(upload_id, n) DO UPDATE SET etag = excluded.etag, size = excluded.size`,
  )
    .bind(id, n, etag, expected)
    .run();
  return json({ n, etag });
}

async function listedParts(env: Env, id: string): Promise<{ n: number; etag: string; size: number }[]> {
  const { results } = await env.DB.prepare(
    "SELECT n, etag, size FROM parts WHERE upload_id = ? ORDER BY n",
  )
    .bind(id)
    .all<{ n: number; etag: string; size: number }>();
  return results;
}

async function status(env: Env, id: string): Promise<Response> {
  const row = await findUpload(env, id);
  if (!row) return notFound();
  const parts = await listedParts(env, id);
  return json({ id, status: row.status, parts: parts.map((p) => p.n) });
}

async function complete(request: Request, env: Env, id: string): Promise<Response> {
  const row = await findUpload(env, id);
  if (!row) return notFound();
  const link = `${baseUrl(env, request)}/${id}`;
  if (row.status === "complete") return json({ id, link });

  const parts = await listedParts(env, id);
  const whole =
    parts.length === partCount(row.size) &&
    parts.every((p, i) => p.n === i + 1) &&
    parts.reduce((sum, p) => sum + p.size, 0) === row.size;
  if (!whole) return json({ error: "incomplete" }, 400);

  try {
    await env.BUCKET.resumeMultipartUpload(id, row.r2_upload_id ?? "").complete(
      parts.map((p) => ({ partNumber: p.n, etag: p.etag })),
    );
  } catch {
    // A retry or a parallel call may have finished it in storage already (and the record may
    // not have caught up). If the finished object is there, carry on; otherwise it failed.
    const object = await env.BUCKET.head(id).catch(() => null);
    if (!object || object.size !== row.size) return json({ error: "server_error" }, 500);
  }
  await env.DB.prepare(
    "UPDATE uploads SET status = 'complete', completed_at = ? WHERE id = ? AND status = 'pending'",
  )
    .bind(Date.now(), id)
    .run();
  return json({ id, link });
}

/**
 * Removes an upload's stored data and then its records. Whatever state the record is in, the
 * object is deleted too, since a finished object may exist behind a record that still reads
 * pending. If storage fails, the record is kept as `deleting` (never served) so the daily
 * clean-up can try again. Returns whether everything is gone.
 */
export async function removeUpload(env: Env, row: UploadRow): Promise<boolean> {
  try {
    if (row.status !== "complete" && row.r2_upload_id) {
      try {
        await env.BUCKET.resumeMultipartUpload(row.id, row.r2_upload_id).abort();
      } catch (error) {
        if (!isNoSuchUpload(error)) throw error;
      }
    }
    await env.BUCKET.delete(row.id);
  } catch {
    await env.DB.prepare("UPDATE uploads SET status = 'deleting' WHERE id = ?").bind(row.id).run();
    return false;
  }
  await env.DB.batch([
    env.DB.prepare("DELETE FROM parts WHERE upload_id = ?").bind(row.id),
    env.DB.prepare("DELETE FROM uploads WHERE id = ?").bind(row.id),
  ]);
  return true;
}

async function remove(env: Env, id: string): Promise<Response> {
  const row = await findAnyUpload(env, id);
  if (row && !(await removeUpload(env, row))) return json({ error: "server_error" }, 500);
  return new Response(null, { status: 204 });
}

export async function handleApi(request: Request, env: Env, path: string): Promise<Response> {
  if (!(await isAuthorized(request, env))) return unauthorized();
  const segments = path.split("/").filter((s) => s.length > 0).slice(2); // drop "api", "v1"
  const method = request.method;

  if (segments.length === 1 && segments[0] === "me") {
    return method === "GET" ? me(env) : methodNotAllowed();
  }
  if (segments[0] !== "uploads") return notFound();

  if (segments.length === 1) {
    return method === "POST" ? createUpload(request, env) : methodNotAllowed();
  }
  const id = segments[1];
  if (segments.length === 2) {
    if (method === "GET") return status(env, id);
    if (method === "DELETE") return remove(env, id);
    return methodNotAllowed();
  }
  if (segments.length === 3 && segments[2] === "complete") {
    return method === "POST" ? complete(request, env, id) : methodNotAllowed();
  }
  if (segments.length === 4 && segments[2] === "parts") {
    return method === "PUT" ? putPart(request, env, id, segments[3]) : methodNotAllowed();
  }
  return notFound();
}
