import { isAuthorized } from "./auth";
import { ID_PATTERN, newId } from "./ids";
import {
  ACCEPTED_TYPES,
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

async function findUpload(env: Env, id: string): Promise<UploadRow | null> {
  if (!ID_PATTERN.test(id)) return null;
  return env.DB.prepare("SELECT * FROM uploads WHERE id = ?").bind(id).first<UploadRow>();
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

  for (let attempt = 0; attempt < 5; attempt++) {
    const id = newId();
    const multipart = await env.BUCKET.createMultipartUpload(id);
    const inserted = await env.DB.prepare(
      `INSERT INTO uploads (id, name, mime_type, size, status, r2_upload_id, created_at)
       VALUES (?, ?, ?, ?, 'pending', ?, ?) ON CONFLICT(id) DO NOTHING`,
    )
      .bind(id, name, mimeType, size, multipart.uploadId, Date.now())
      .run();
    if (inserted.meta.changes === 1) {
      return json(
        { id, link: `${baseUrl(env, request)}/${id}`, part_size: PART_SIZE },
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

  const declared = request.headers.get("Content-Length");
  if (declared !== null && Number(declared) !== expected) return badRequest();
  const data = await request.arrayBuffer();
  if (data.byteLength !== expected) return badRequest();

  let etag: string;
  try {
    const part = await env.BUCKET.resumeMultipartUpload(id, row.r2_upload_id ?? "").uploadPart(
      n,
      data,
    );
    etag = part.etag;
  } catch {
    // The storage no longer knows this upload (it was aborted or has expired).
    return notFound();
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
    // A parallel call may have finished it already.
    const again = await findUpload(env, id);
    if (again?.status === "complete") return json({ id, link });
    return json({ error: "server_error" }, 500);
  }
  await env.DB.prepare(
    "UPDATE uploads SET status = 'complete', completed_at = ? WHERE id = ? AND status = 'pending'",
  )
    .bind(Date.now(), id)
    .run();
  return json({ id, link });
}

/** Removes an upload's stored data and its records. Used by the delete call and the clean-up. */
export async function removeUpload(env: Env, row: UploadRow): Promise<void> {
  try {
    if (row.status === "complete") {
      await env.BUCKET.delete(row.id);
    } else if (row.r2_upload_id) {
      await env.BUCKET.resumeMultipartUpload(row.id, row.r2_upload_id).abort();
    }
  } catch {
    // Nothing left to remove in storage; the records still go.
  }
  await env.DB.batch([
    env.DB.prepare("DELETE FROM parts WHERE upload_id = ?").bind(row.id),
    env.DB.prepare("DELETE FROM uploads WHERE id = ?").bind(row.id),
  ]);
}

async function remove(env: Env, id: string): Promise<Response> {
  const row = await findUpload(env, id);
  if (row) await removeUpload(env, row);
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
