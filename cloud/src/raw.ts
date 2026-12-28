import type { Env, UploadRow } from "./types";

export function contentDisposition(name: string, attachment: boolean): string {
  const clean = name.replace(/[\u0000-\u001f\u007f]/g, " ");
  const fallback = clean.replace(/[^\x20-\x7e]|["\\%]/g, "_");
  // RFC 5987: percent-encode everything but the attr-char set.
  const encoded = encodeURIComponent(clean).replace(
    /['()*]/g,
    (c) => "%" + c.charCodeAt(0).toString(16).toUpperCase(),
  );
  return `${attachment ? "attachment" : "inline"}; filename="${fallback}"; filename*=UTF-8''${encoded}`;
}

function matchesEtag(header: string | null, etag: string): boolean {
  if (!header) return false;
  if (header.trim() === "*") return true;
  const strip = (tag: string) => tag.trim().replace(/^W\//, "");
  return header.split(",").some((tag) => strip(tag) === strip(etag));
}

type ByteRange = { start: number; end: number } | "unsatisfiable" | null;

/** A single `bytes=` range. Anything else (several ranges, other units, nonsense) is ignored. */
export function parseRange(header: string | null, size: number): ByteRange {
  if (!header) return null;
  const match = /^bytes=(\d*)-(\d*)$/.exec(header.trim());
  if (!match) return null;
  const [, from, to] = match;
  if (from === "" && to === "") return null;
  if (from === "") {
    const length = Number(to);
    if (length === 0) return "unsatisfiable";
    return { start: Math.max(0, size - length), end: size - 1 };
  }
  const start = Number(from);
  if (start >= size) return "unsatisfiable";
  const end = to === "" ? size - 1 : Math.min(Number(to), size - 1);
  if (end < start) return null;
  return { start, end };
}

/** The stored file, or a part of it. `null` when storage no longer has it. */
export async function serveRaw(
  request: Request,
  env: Env,
  row: UploadRow,
  forceDownload: boolean,
): Promise<Response | null> {
  const range = parseRange(request.headers.get("Range"), row.size);
  if (range === "unsatisfiable") {
    // Only a file that is there has a size to refuse a range of.
    if (!(await env.BUCKET.head(row.id))) return null;
    return new Response(null, {
      status: 416,
      headers: { "Content-Range": `bytes */${row.size}` },
    });
  }
  const object = await env.BUCKET.get(
    row.id,
    range ? { range: { offset: range.start, length: range.end - range.start + 1 } } : undefined,
  );
  if (!object) return null;

  if (matchesEtag(request.headers.get("If-None-Match"), object.httpEtag)) {
    await object.body.cancel();
    return new Response(null, {
      status: 304,
      headers: {
        ETag: object.httpEtag,
        "Cache-Control": "no-cache",
        "X-Content-Type-Options": "nosniff",
        "Content-Security-Policy": "default-src 'none'",
      },
    });
  }

  const headers = new Headers({
    "Content-Type": row.mime_type,
    "X-Content-Type-Options": "nosniff",
    "Content-Security-Policy": "default-src 'none'",
    "Cache-Control": row.password_hash === null ? "no-cache" : "private, no-store",
    "Accept-Ranges": "bytes",
    ETag: object.httpEtag,
    "Content-Disposition": contentDisposition(row.name, forceDownload),
  });
  if (range) {
    headers.set("Content-Range", `bytes ${range.start}-${range.end}/${row.size}`);
    headers.set("Content-Length", String(range.end - range.start + 1));
    return new Response(object.body, { status: 206, headers });
  }
  headers.set("Content-Length", String(row.size));
  return new Response(object.body, { status: 200, headers });
}
