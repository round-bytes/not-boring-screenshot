export interface Env {
  BUCKET: R2Bucket;
  DB: D1Database;
  /** Secret. The token the app sends. When it is unset or empty, the API refuses everything. */
  NBS_TOKEN?: string;
  INSTANCE_NAME?: string;
  /** Optional. The address links start with. Without it, the request's own origin is used. */
  PUBLIC_BASE_URL?: string;
  /** Optional. The largest file accepted, in bytes. */
  MAX_SIZE?: string;
}

export interface UploadRow {
  id: string;
  name: string;
  mime_type: string;
  size: number;
  status: "pending" | "complete" | "deleting";
  r2_upload_id: string | null;
  created_at: number;
  completed_at: number | null;
  expires_at: number | null;
  password_hash: string | null;
  password_salt: string | null;
}

/** The longest a link may be asked to live, and the longest password taken. */
export const MAX_EXPIRES_IN = 365 * 24 * 60 * 60;
export const MAX_PASSWORD = 200;

export const PART_SIZE = 8 * 1024 * 1024;
/** The most parts R2 takes for one object. */
export const MAX_PARTS = 10_000;
export const DEFAULT_MAX_SIZE = 5 * 1024 * 1024 * 1024;
export const DEFAULT_NAME = "Not Boring Cloud";
export const ACCEPTED_TYPES: ReadonlySet<string> = new Set([
  "image/png",
  "image/jpeg",
  "image/heic",
  "image/webp",
  "image/gif",
  "video/mp4",
  "video/quicktime",
]);

export function instanceName(env: Env): string {
  return env.INSTANCE_NAME?.trim() || DEFAULT_NAME;
}

/** The configured limit, but never more than `MAX_PARTS` parts of `PART_SIZE` hold. */
export function maxSize(env: Env): number {
  const parsed = Number(env.MAX_SIZE);
  const configured = Number.isInteger(parsed) && parsed > 0 ? parsed : DEFAULT_MAX_SIZE;
  return Math.min(configured, MAX_PARTS * PART_SIZE);
}

export function baseUrl(env: Env, request: Request): string {
  const configured = env.PUBLIC_BASE_URL?.trim();
  return (configured ? configured : new URL(request.url).origin).replace(/\/+$/, "");
}
