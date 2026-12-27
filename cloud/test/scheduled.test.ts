import { createExecutionContext, createScheduledController, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import worker from "../src/index";
import { bytes, createUpload, putPart, api } from "./helpers";

const DAY = 24 * 60 * 60 * 1000;

async function backdate(id: string, ageMs: number): Promise<void> {
  await env.DB.prepare("UPDATE uploads SET created_at = ? WHERE id = ?")
    .bind(Date.now() - ageMs, id)
    .run();
}

async function exists(id: string): Promise<boolean> {
  const row = await env.DB.prepare("SELECT id FROM uploads WHERE id = ?").bind(id).first();
  return row !== null;
}

describe("the daily clean-up", () => {
  it("removes uploads still pending after a day and keeps newer ones and complete ones", async () => {
    const old = await createUpload("old.png", "image/png", 10);
    await putPart(old.id, 1, bytes(10));
    await backdate(old.id, DAY + 60_000);

    const fresh = await createUpload("new.png", "image/png", 10);
    await putPart(fresh.id, 1, bytes(10));
    await backdate(fresh.id, DAY - 60_000);

    const done = await createUpload("done.png", "image/png", 10);
    await putPart(done.id, 1, bytes(10));
    await api(`/api/v1/uploads/${done.id}/complete`, { method: "POST" });
    await backdate(done.id, 10 * DAY);

    const ctx = createExecutionContext();
    await worker.scheduled(createScheduledController({ cron: "0 4 * * *" }), env, ctx);
    await waitOnExecutionContext(ctx);

    expect(await exists(old.id)).toBe(false);
    const oldParts = await env.DB.prepare("SELECT n FROM parts WHERE upload_id = ?").bind(old.id).all();
    expect(oldParts.results).toHaveLength(0);
    expect(await exists(fresh.id)).toBe(true);
    expect(await exists(done.id)).toBe(true);
    expect(await env.BUCKET.head(done.id)).not.toBeNull();
  });
});
