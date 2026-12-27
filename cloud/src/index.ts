import { forgetUpload, handleApi, removeUpload } from "./api";
import { ID_PATTERN } from "./ids";
import { serveRaw } from "./raw";
import { baseUrl, instanceName, type Env, type UploadRow } from "./types";
import { homePage, notFoundPage, viewPage } from "./view";

const PENDING_LIFETIME_MS = 24 * 60 * 60 * 1000;
// Each row costs about three storage and database calls; a run stays under the 50 subrequests
// the free plan allows. Anything left over is taken the next day.
const CLEANUP_BATCH = 15;

async function completeUpload(env: Env, id: string): Promise<UploadRow | null> {
  const row = await env.DB.prepare("SELECT * FROM uploads WHERE id = ? AND status = 'complete'")
    .bind(id)
    .first<UploadRow>();
  return row ?? null;
}

/**
 * A finished upload whose stored file is gone (removed in the R2 dashboard, say) answers like an
 * unknown id, and its records go, so neither later requests nor the clean-up find it again.
 */
async function gone(env: Env, id: string): Promise<Response> {
  await forgetUpload(env, id);
  return notFoundPage();
}

async function handlePublic(request: Request, env: Env, pathname: string): Promise<Response> {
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
  if (match[2]) {
    const download = new URL(request.url).searchParams.get("download") === "1";
    return (await serveRaw(request, env, row, download)) ?? gone(env, row.id);
  }
  // The page holds none of the file's bytes, so asking storage whether it is there is enough.
  if (!(await env.BUCKET.head(row.id))) return gone(env, row.id);
  return viewPage(row, instanceName(env), baseUrl(env, request));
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

  /** Daily: remove uploads that were started but never finished, and retry failed deletions. */
  async scheduled(_controller: ScheduledController, env: Env): Promise<void> {
    const cutoff = Date.now() - PENDING_LIFETIME_MS;
    const { results } = await env.DB.prepare(
      `SELECT * FROM uploads WHERE status = 'deleting' OR (status = 'pending' AND created_at < ?)
       ORDER BY created_at LIMIT ?`,
    )
      .bind(cutoff, CLEANUP_BATCH)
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
