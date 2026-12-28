import type { UploadRow } from "./types";

export const PAGE_POLICY =
  "default-src 'none'; img-src 'self'; media-src 'self'; style-src 'unsafe-inline'";

export function escapeHtml(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

export function formatSize(bytes: number): string {
  const units = ["B", "KB", "MB", "GB"];
  let value = bytes;
  let unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit += 1;
  }
  const text = unit === 0 || value >= 100 ? String(Math.round(value)) : value.toFixed(1);
  return `${text} ${units[unit]}`;
}

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

export function formatDate(ms: number): string {
  const date = new Date(ms);
  return `${date.getUTCDate()} ${MONTHS[date.getUTCMonth()]} ${date.getUTCFullYear()}`;
}

const STYLE = `
:root { color-scheme: light dark; --bg: #f6f6f7; --fg: #1c1c1e; --muted: #6b6b70; --line: #dcdce0; --accent: #1c1c1e; --accent-fg: #ffffff; }
@media (prefers-color-scheme: dark) {
  :root { --bg: #131315; --fg: #f2f2f4; --muted: #9a9aa2; --line: #2c2c30; --accent: #f2f2f4; --accent-fg: #131315; }
}
* { box-sizing: border-box; }
html, body { height: 100%; margin: 0; }
body { background: var(--bg); color: var(--fg); font: 15px/1.45 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif; display: flex; flex-direction: column; }
header { padding: 14px 20px; display: flex; align-items: baseline; justify-content: space-between; gap: 16px; border-bottom: 1px solid var(--line); }
h1 { font-size: 15px; font-weight: 600; margin: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.meta { color: var(--muted); font-size: 13px; white-space: nowrap; }
main { flex: 1; min-height: 0; display: flex; align-items: center; justify-content: center; padding: 20px; }
main img, main video { display: block; max-width: 100%; max-height: calc(100vh - 150px); border-radius: 10px; box-shadow: 0 1px 2px rgba(0,0,0,.12), 0 8px 28px rgba(0,0,0,.14); }
footer { padding: 14px 20px 20px; display: flex; justify-content: center; }
a.button { color: var(--accent-fg); background: var(--accent); text-decoration: none; font-weight: 600; font-size: 14px; padding: 8px 16px; border-radius: 8px; }
a.button:focus-visible { outline: 2px solid var(--fg); outline-offset: 2px; }
.center { margin: auto; text-align: center; padding: 20px; }
.center p { color: var(--muted); margin: 6px 0 0; }
form { display: flex; gap: 8px; margin-top: 16px; flex-wrap: wrap; justify-content: center; align-items: center; }
input { font: inherit; padding: 7px 10px; border-radius: 8px; border: 1px solid var(--line); background: var(--bg); color: var(--fg); }
button.button { color: var(--accent-fg); background: var(--accent); border: 0; font: inherit; font-weight: 600; padding: 8px 16px; border-radius: 8px; }
`;

const PAGE_HEADERS = {
  "Content-Type": "text/html; charset=utf-8",
  "Content-Security-Policy": PAGE_POLICY,
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "no-referrer",
};

function document(title: string, head: string, body: string): string {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>${title}</title>
${head}<style>${STYLE}</style>
</head>
<body>
${body}</body>
</html>
`;
}

export function viewPage(row: UploadRow, instance: string, base: string): Response {
  const name = escapeHtml(row.name);
  const site = escapeHtml(instance);
  const rawPath = `/${row.id}/raw`;
  const absolute = escapeHtml(`${base}${rawPath}`);
  const isVideo = row.mime_type.startsWith("video/");
  const media = isVideo
    ? `<video controls playsinline preload="metadata" src="${rawPath}"></video>`
    : `<img src="${rawPath}" alt="${name}">`;
  const social = isVideo
    ? `<meta property="og:video" content="${absolute}">
<meta property="og:video:type" content="${escapeHtml(row.mime_type)}">
<meta name="twitter:card" content="summary">
`
    : `<meta property="og:image" content="${absolute}">
<meta name="twitter:card" content="summary_large_image">
`;
  const head = `<meta property="og:title" content="${name}">
<meta property="og:site_name" content="${site}">
<meta property="og:type" content="website">
<meta name="twitter:title" content="${name}">
${social}`;
  const when = formatDate(row.completed_at ?? row.created_at);
  const body = `<header>
<h1>${name}</h1>
<span class="meta">${escapeHtml(when)} · ${escapeHtml(formatSize(row.size))}</span>
</header>
<main>
${media}
</main>
<footer>
<a class="button" href="${rawPath}?download=1" download>Download</a>
</footer>
`;
  return new Response(document(name, head, body), {
    headers: { ...PAGE_HEADERS, "Cache-Control": row.password_hash === null ? "no-cache" : "private, no-store" },
  });
}

/** Asks for a link's password. It says nothing about the file. */
export function passwordPage(row: UploadRow, instance: string, wrong: boolean): Response {
  const note = wrong ? `<p role="alert">That password is not right.</p>\n` : "";
  const body = `<div class="center">
<h1>${escapeHtml(instance)}</h1>
<p>This link is protected.</p>
${note}<form method="post" action="/${row.id}">
<label for="password">Password</label>
<input id="password" name="password" type="password" required autofocus>
<button class="button" type="submit">Open</button>
</form>
</div>
`;
  return new Response(document("Protected link", "", body), {
    status: wrong ? 403 : 200,
    headers: { ...PAGE_HEADERS, "Cache-Control": "private, no-store" },
  });
}

export function notFoundPage(): Response {
  const body = `<div class="center">
<h1>Not found</h1>
<p>This link does not exist, or it has been removed.</p>
</div>
`;
  return new Response(document("Not found", "", body), { status: 404, headers: PAGE_HEADERS });
}

export function homePage(instance: string): Response {
  const body = `<div class="center">
<h1>${escapeHtml(instance)}</h1>
<p>Private share links for screenshots and recordings.</p>
</div>
`;
  return new Response(document(escapeHtml(instance), "", body), {
    headers: { ...PAGE_HEADERS, "Cache-Control": "public, max-age=300" },
  });
}
