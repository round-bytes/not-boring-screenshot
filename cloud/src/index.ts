import { handleApi, removeUpload } from "./api";
import { ID_PATTERN } from "./ids";
import { hasPass, isExpired, passCookie, passwordMatches } from "./protect";
import { serveRaw } from "./raw";
import { baseUrl, instanceName, type Env, type UploadRow } from "./types";
import { homePage, notFoundPage, passwordPage, viewPage } from "./view";

const PENDING_LIFETIME_MS = 24 * 60 * 60 * 1000;
// Each row costs about three storage and database calls; a run stays under the 50 subrequests
// the free plan allows. Anything left over is taken the next day.
const CLEANUP_BATCH = 15;

async function completeUpload(env: Env, id: string): Promise<UploadRow | null> {
  const row = await env.DB.prepare("SELECT * FROM uploads WHERE id = ? AND status = 'complete'")
    .bind(id)
    .first<UploadRow>();
  return row && !isExpired(row, Date.now()) ? row : null;
}

async function handlePublic(request: Request, env: Env, pathname: string): Promise<Response> {
  const link = /^\/([0-9A-Za-z]{10})$/.exec(pathname);
  if (request.method === "POST" && link) return unlock(request, env, link[1]);
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response("Method not allowed", { status: 405, headers: { Allow: "GET, HEAD" } });
  }
  if (pathname === "/") return homePage(instanceName(env));
  if (pathname === "/robots.txt") {
    return new Response("User-agent: *\nDisallow: /\n", {
      headers: { "Content-Type": "text/plain; charset=utf-8" },
    });
  }
  const match = /^\/([0-9A-Za-z]{10})(\/raw)?$/.exec(pathname);
  if (!match || !ID_PATTERN.test(match[1])) return notFoundPage();
  const row = await completeUpload(env, match[1]);
  if (!row) return notFoundPage();
  // A finished upload whose stored file is gone (removed in the R2 dashboard, say) answers like
  // an unknown id. Its record stays: a public read never writes, so a wrong or empty bucket
  // removes nothing, and the link works again if the file comes back.
  const locked = row.password_hash !== null && !(await hasPass(request, row));
  if (locked) return match[2] ? notFoundPage() : passwordPage(row, instanceName(env), false);
  if (match[2]) {
    const download = new URL(request.url).searchParams.get("download") === "1";
    return (await serveRaw(request, env, row, download)) ?? notFoundPage();
  }
  // The page holds none of the file's bytes, so asking storage whether it is there is enough.
  if (!(await env.BUCKET.head(row.id))) return notFoundPage();
  return viewPage(row, instanceName(env), baseUrl(env, request));
}

/** The password form of a protected link. */
async function unlock(request: Request, env: Env, id: string): Promise<Response> {
  const row = await completeUpload(env, id);
  if (!row || row.password_hash === null) return notFoundPage();
  const length = Number(request.headers.get("Content-Length") ?? "0");
  if (length > 4096) return notFoundPage();
  const form = new URLSearchParams((await request.text()).slice(0, 4096));
  if (!(await passwordMatches(row, form.get("password") ?? ""))) {
    return passwordPage(row, instanceName(env), true);
  }
  return new Response(null, {
    status: 303,
    headers: { Location: `/${row.id}`, "Set-Cookie": await passCookie(row), "Cache-Control": "no-store" },
  });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    try {
      const { pathname } = new URL(request.url);
      if (pathname === "/api/v1" || pathname.startsWith("/api/v1/")) {
        return await handleApi(request, env, pathname);
      }
      return await handlePublic(request, env, pathname);
    } catch (error) {
      console.error("request failed", error instanceof Error ? error.message : "unknown error");
      return Response.json({ error: "server_error" }, { status: 500 });
    }
  },

  /** Daily: remove uploads never finished and links that have expired, and retry failed deletions. */
  async scheduled(_controller: ScheduledController, env: Env): Promise<void> {
    const cutoff = Date.now() - PENDING_LIFETIME_MS;
    const { results } = await env.DB.prepare(
      `SELECT * FROM uploads WHERE status = 'deleting' OR (status = 'pending' AND created_at < ?)
       OR expires_at <= ? ORDER BY created_at LIMIT ?`,
    )
      .bind(cutoff, Date.now(), CLEANUP_BATCH)
      .all<UploadRow>();
    for (const row of results) {
      try {
        await removeUpload(env, row);
      } catch (error) {
        console.error("clean-up failed", error instanceof Error ? error.message : "unknown error");
      }
    }
  },
} satisfies ExportedHandler<Env>;
