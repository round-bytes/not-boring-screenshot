import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import { ORIGIN, api, bytes, call, createUpload, uploadFile } from "./helpers";

describe("the public pages", () => {
  it("shows a picture on its page and escapes its name", async () => {
    const name = `"><script>alert(1)</script>.png`;
    const id = await uploadFile(name, "image/png", bytes(100));
    const res = await call(`/${id}`);
    expect(res.status).toBe(200);
    expect(res.headers.get("Content-Type")).toContain("text/html");
    expect(res.headers.get("Content-Security-Policy")).toBe(
      "default-src 'none'; img-src 'self'; media-src 'self'; style-src 'unsafe-inline'",
    );
    const html = await res.text();
    expect(html).not.toContain("<script");
    expect(html).toContain("&lt;script&gt;alert(1)&lt;/script&gt;.png");
    expect(html).toContain(`<img src="/${id}/raw"`);
    expect(res.headers.get("Cache-Control")).toBe("no-cache");
    expect(html).toContain('<meta name="robots" content="noindex">');
    expect(html).toContain('property="og:title"');
    expect(html).toContain(`property="og:image" content="${ORIGIN}/${id}/raw"`);
    expect(html).toContain('name="twitter:card"');
    expect(html).toContain(`href="/${id}/raw?download=1"`);
    expect(html).toContain("prefers-color-scheme: dark");
    expect(html).not.toMatch(/https?:\/\/(?!cloud\.test)/);
  });

  it("uses the public address in the social tags when it is set", async () => {
    const id = await uploadFile("a.png", "image/png", bytes(10));
    const html = await (
      await call(`/${id}`, {}, { PUBLIC_BASE_URL: "https://shots.example.com" })
    ).text();
    expect(html).toContain('content="https://shots.example.com/' + id + '/raw"');
  });

  it("shows a video with controls", async () => {
    const id = await uploadFile("clip.mp4", "video/mp4", bytes(100));
    const html = await (await call(`/${id}`)).text();
    expect(html).toContain(`<video controls playsinline preload="metadata"`);
    expect(html).toContain(`src="/${id}/raw"`);
    expect(html).toContain(`property="og:video" content="${ORIGIN}/${id}/raw"`);
    expect(html).toContain('property="og:video:type" content="video/mp4"');
    expect(html).not.toContain("<img");
  });

  it("answers a page that does not exist with html and 404", async () => {
    for (const path of ["/zzzzzzzzzz", "/short", "/zzzzzzzzzz/raw", "/zzzzzzzzzz/other", "/a/b/c"]) {
      const res = await call(path);
      expect(res.status, path).toBe(404);
      expect(res.headers.get("Content-Type")).toContain("text/html");
    }
  });

  it("does not serve a pending upload", async () => {
    const { id } = await createUpload("a.png", "image/png", 10);
    expect((await call(`/${id}`)).status).toBe(404);
    expect((await call(`/${id}/raw`)).status).toBe(404);
  });

  it("serves the raw file with its type, nosniff and a closed content policy", async () => {
    const data = bytes(300, 7);
    const id = await uploadFile("shot.png", "image/png", data);
    const res = await call(`/${id}/raw`);
    expect(res.status).toBe(200);
    expect(res.headers.get("Content-Type")).toBe("image/png");
    expect(res.headers.get("X-Content-Type-Options")).toBe("nosniff");
    expect(res.headers.get("Content-Security-Policy")).toBe("default-src 'none'");
    expect(res.headers.get("Cache-Control")).toBe("no-cache");
    expect(res.headers.get("Accept-Ranges")).toBe("bytes");
    expect(res.headers.get("ETag")).toBeTruthy();
    expect(res.headers.get("Content-Disposition")).toBe(
      `inline; filename="shot.png"; filename*=UTF-8''shot.png`,
    );
    expect(new Uint8Array(await res.arrayBuffer())).toEqual(data);
  });

  it("answers 304 for a matching If-None-Match, and 404 once the upload is deleted", async () => {
    const id = await uploadFile("a.png", "image/png", bytes(50));
    const first = await call(`/${id}/raw`);
    const etag = first.headers.get("ETag")!;
    await first.arrayBuffer();

    const same = await call(`/${id}/raw`, { headers: { "If-None-Match": etag } });
    expect(same.status).toBe(304);
    expect(same.headers.get("ETag")).toBe(etag);
    expect(same.headers.get("Cache-Control")).toBe("no-cache");
    expect(await same.text()).toBe("");

    const other = await call(`/${id}/raw`, { headers: { "If-None-Match": '"nope"' } });
    expect(other.status).toBe(200);
    await other.arrayBuffer();

    await api(`/api/v1/uploads/${id}`, { method: "DELETE" });
    const gone = await call(`/${id}/raw`, { headers: { "If-None-Match": etag } });
    expect(gone.status).toBe(404);
  });

  it("serves a byte range", async () => {
    const data = bytes(100, 3);
    const id = await uploadFile("clip.mp4", "video/mp4", data);

    const res = await call(`/${id}/raw`, { headers: { Range: "bytes=10-19" } });
    expect(res.status).toBe(206);
    expect(res.headers.get("Content-Range")).toBe("bytes 10-19/100");
    expect(res.headers.get("Content-Length")).toBe("10");
    expect(new Uint8Array(await res.arrayBuffer())).toEqual(data.subarray(10, 20));

    const open = await call(`/${id}/raw`, { headers: { Range: "bytes=90-" } });
    expect(open.status).toBe(206);
    expect(open.headers.get("Content-Range")).toBe("bytes 90-99/100");

    const suffix = await call(`/${id}/raw`, { headers: { Range: "bytes=-5" } });
    expect(suffix.status).toBe(206);
    expect(suffix.headers.get("Content-Range")).toBe("bytes 95-99/100");
    expect(new Uint8Array(await suffix.arrayBuffer())).toEqual(data.subarray(95));

    const clamped = await call(`/${id}/raw`, { headers: { Range: "bytes=90-500" } });
    expect(clamped.headers.get("Content-Range")).toBe("bytes 90-99/100");

    const beyond = await call(`/${id}/raw`, { headers: { Range: "bytes=100-120" } });
    expect(beyond.status).toBe(416);
    expect(beyond.headers.get("Content-Range")).toBe("bytes */100");

    const many = await call(`/${id}/raw`, { headers: { Range: "bytes=0-1,5-6" } });
    expect(many.status).toBe(200);
  });

  it("offers the file as an attachment with download=1", async () => {
    const id = await uploadFile("Café Ünï 100%.png", "image/png", bytes(10));
    const res = await call(`/${id}/raw?download=1`);
    expect(res.status).toBe(200);
    const disposition = res.headers.get("Content-Disposition")!;
    expect(disposition.startsWith("attachment;")).toBe(true);
    expect(disposition).toContain(`filename*=UTF-8''Caf%C3%A9%20%C3%9Cn%C3%AF%20100%25.png`);
    expect(disposition).toMatch(/filename="[\x20-\x7e]*"/);
    const inline = await call(`/${id}/raw`);
    expect(inline.headers.get("Content-Disposition")!.startsWith("inline;")).toBe(true);
  });

  it("disallows robots", async () => {
    const res = await call("/robots.txt");
    expect(res.status).toBe(200);
    expect(await res.text()).toBe("User-agent: *\nDisallow: /\n");
  });

  it("answers the home page with the instance's name, escaped", async () => {
    const res = await call("/");
    expect(res.status).toBe(200);
    expect(await res.text()).toContain("Not Boring Cloud");
    const odd = await call("/", {}, { INSTANCE_NAME: "<b>x</b>" });
    const html = await odd.text();
    expect(html).toContain("&lt;b&gt;x&lt;/b&gt;");
    expect(html).not.toContain("<b>x");
  });

  it("keeps the stored object out of reach until complete", async () => {
    const { id } = await createUpload("a.png", "image/png", 10);
    expect(await env.BUCKET.head(id)).toBeNull();
  });
});
