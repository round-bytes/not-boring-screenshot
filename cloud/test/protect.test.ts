import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import worker from "../src/index";
import { api, bytes, call, postJson, putPart, statusOf, uploadFile } from "./helpers";

async function upload(options: Record<string, unknown>): Promise<{ id: string; created: Record<string, unknown> }> {
  const data = bytes(40);
  const response = await postJson("/api/v1/uploads", { name: "a.png", mime_type: "image/png", size: data.byteLength, ...options });
  expect(response.status).toBe(201);
  const created = await response.json<Record<string, unknown>>();
  const id = created.id as string;
  expect((await putPart(id, 1, data)).status).toBe(200);
  expect((await api(`/api/v1/uploads/${id}/complete`, { method: "POST" })).status).toBe(200);
  return { id, created };
}

function give(id: string, password: string): Promise<Response> {
  const body = `password=${encodeURIComponent(password)}`;
  return call(`/${id}`, {
    method: "POST",
    body,
    headers: { "Content-Type": "application/x-www-form-urlencoded", "Content-Length": String(body.length) },
    redirect: "manual",
  });
}

describe("a link with a password", () => {
  it("shows nothing of the file until the password is given", async () => {
    const { id, created } = await upload({ password: "open sesame" });
    expect(created.protected).toBe(true);
    const page = await call(`/${id}`);
    const html = await page.text();
    expect(html).toContain('type="password"');
    expect(html).not.toContain("a.png");
    expect(html).not.toContain("og:image");
    expect((await call(`/${id}/raw`)).status).toBe(404);

    expect((await give(id, "wrong")).status).toBe(403);

    const right = await give(id, "open sesame");
    expect(right.status).toBe(303);
    const cookie = (right.headers.get("Set-Cookie") ?? "").split(";")[0];
    const file = await call(`/${id}/raw`, { headers: { Cookie: cookie } });
    expect(file.status).toBe(200);
    expect(file.headers.get("Cache-Control")).toBe("private, no-store");
    expect(await (await call(`/${id}`, { headers: { Cookie: cookie } })).text()).toContain("a.png");
  });

  it("keeps a hash and never the password", async () => {
    const { id } = await upload({ password: "open sesame" });
    const row = await env.DB.prepare("SELECT * FROM uploads WHERE id = ?").bind(id).first<Record<string, string>>();
    expect(JSON.stringify(row)).not.toContain("open sesame");
  });

  it("does not let one link's cookie open another", async () => {
    const first = await upload({ password: "same" });
    const second = await upload({ password: "same" });
    const cookie = ((await give(first.id, "same")).headers.get("Set-Cookie") ?? "").split(";")[0];
    expect((await call(`/${second.id}/raw`, { headers: { Cookie: cookie } })).status).toBe(404);
  });
});

describe("a link with an expiry", () => {
  it("works until then, and is gone and cleaned up after", async () => {
    const { id, created } = await upload({ expires_in: 3600 });
    expect(created.expires_at).toBeGreaterThan(Date.now());
    expect((await call(`/${id}`)).status).toBe(200);
    await env.DB.prepare("UPDATE uploads SET expires_at = ? WHERE id = ?").bind(Date.now() - 1, id).run();
    expect((await call(`/${id}`)).status).toBe(404);
    expect((await call(`/${id}/raw`)).status).toBe(404);
    await worker.scheduled({} as ScheduledController, env);
    expect(await statusOf(id)).toBeUndefined();
  });

  it("leaves a link without one alone", async () => {
    const id = await uploadFile("b.png", "image/png", bytes(10));
    await worker.scheduled({} as ScheduledController, env);
    expect(await statusOf(id)).toBe("complete");
  });

  it("refuses values that mean nothing", async () => {
    for (const options of [{ expires_in: 0 }, { expires_in: 1.5 }, { expires_in: "1" }, { password: "" }, { password: 5 }]) {
      const response = await postJson("/api/v1/uploads", { name: "a.png", mime_type: "image/png", size: 1, ...options });
      expect(response.status, JSON.stringify(options)).toBe(400);
    }
  });
});
