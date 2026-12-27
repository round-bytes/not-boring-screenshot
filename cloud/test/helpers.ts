import { env } from "cloudflare:workers";
import worker from "../src/index";

export const TOKEN = "test-token";
export const PART_SIZE = 8 * 1024 * 1024;
export const ORIGIN = "https://cloud.test";

export async function call(
  path: string,
  init: RequestInit = {},
  overrides: Record<string, unknown> = {},
): Promise<Response> {
  return worker.fetch(new Request(ORIGIN + path, init), { ...env, ...overrides } as typeof env);
}

export function api(path: string, init: RequestInit = {}, overrides = {}): Promise<Response> {
  const headers = new Headers(init.headers);
  if (!headers.has("Authorization")) headers.set("Authorization", `Bearer ${TOKEN}`);
  return call(path, { ...init, headers }, overrides);
}

export function postJson(path: string, body: unknown, overrides = {}): Promise<Response> {
  return api(
    path,
    { method: "POST", body: typeof body === "string" ? body : JSON.stringify(body) },
    overrides,
  );
}

export function bytes(length: number, seed = 1): Uint8Array {
  const out = new Uint8Array(length);
  for (let i = 0; i < length; i++) out[i] = (i * 31 + seed) & 0xff;
  return out;
}

export async function createUpload(
  name: string,
  mimeType: string,
  size: number,
): Promise<{ id: string; link: string }> {
  const response = await postJson("/api/v1/uploads", { name, mime_type: mimeType, size });
  if (response.status !== 201) throw new Error(`create failed: ${response.status}`);
  return response.json();
}

export function putPart(id: string, n: number, data: Uint8Array): Promise<Response> {
  // A request built in a test carries no length of its own; a real client always sends one.
  return api(`/api/v1/uploads/${id}/parts/${n}`, {
    method: "PUT",
    body: data,
    headers: { "Content-Length": String(data.byteLength) },
  });
}

/** Creates a complete upload holding `data` and returns its id. */
export async function uploadFile(
  name: string,
  mimeType: string,
  data: Uint8Array,
): Promise<string> {
  const { id } = await createUpload(name, mimeType, data.byteLength);
  for (let n = 1, offset = 0; offset < data.byteLength; n++, offset += PART_SIZE) {
    const res = await putPart(id, n, data.subarray(offset, offset + PART_SIZE));
    if (res.status !== 200) throw new Error(`part failed: ${res.status}`);
  }
  const done = await api(`/api/v1/uploads/${id}/complete`, { method: "POST" });
  if (done.status !== 200) throw new Error(`complete failed: ${done.status}`);
  return id;
}

/** The real bucket, except for the methods given: for making storage fail on purpose. */
export function bucketWith(overrides: Record<string, unknown>): R2Bucket {
  return new Proxy(env.BUCKET, {
    get(target, property) {
      if (typeof property === "string" && property in overrides) return overrides[property];
      const value = Reflect.get(target, property, target);
      return typeof value === "function" ? value.bind(target) : value;
    },
  });
}

/** The real database, except that a statement whose text matches `failing` throws when run. */
export function databaseFailing(failing: RegExp): D1Database {
  return new Proxy(env.DB, {
    get(target, property) {
      if (property === "prepare") {
        return (query: string) => {
          if (!failing.test(query)) return target.prepare(query);
          const fail = async () => {
            throw new Error("the database is having a bad moment");
          };
          const statement = { bind: () => statement, run: fail, first: fail, all: fail, raw: fail };
          return statement;
        };
      }
      const value = Reflect.get(target, property, target);
      return typeof value === "function" ? value.bind(target) : value;
    },
  });
}

/** How many rows, in both tables, still belong to the upload `id`. */
export async function rowsOf(id: string): Promise<number> {
  const uploads = await env.DB.prepare("SELECT id FROM uploads WHERE id = ?").bind(id).all();
  const parts = await env.DB.prepare("SELECT n FROM parts WHERE upload_id = ?").bind(id).all();
  return uploads.results.length + parts.results.length;
}
