import { createScheduledController } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import worker from "../src/index";
import { bucketWith, bytes, createUpload, putPart, api } from "./helpers";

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

    const oldRow = await env.DB.prepare("SELECT r2_upload_id FROM uploads WHERE id = ?")
      .bind(old.id)
      .first<{ r2_upload_id: string }>();

    await worker.scheduled(createScheduledController({ cron: "0 4 * * *" }), env);

    // Its multipart upload is gone in storage too.
    await expect(
      env.BUCKET.resumeMultipartUpload(old.id, oldRow!.r2_upload_id).uploadPart(1, bytes(10)),
    ).rejects.toThrow();
    expect((await putPart(old.id, 1, bytes(10))).status).toBe(404);
    expect(await exists(old.id)).toBe(false);
    const oldParts = await env.DB.prepare("SELECT n FROM parts WHERE upload_id = ?").bind(old.id).all();
    expect(oldParts.results).toHaveLength(0);
    expect(await exists(fresh.id)).toBe(true);
    expect(await exists(done.id)).toBe(true);
    expect(await env.BUCKET.head(done.id)).not.toBeNull();
  });

  it("retries a record whose deletion failed earlier, and carries on past a failing row", async () => {
    const stuck = await createUpload("a.png", "image/png", 10);
    await putPart(stuck.id, 1, bytes(10));
    await api(`/api/v1/uploads/${stuck.id}/complete`, { method: "POST" });
    await env.DB.prepare("UPDATE uploads SET status = 'deleting' WHERE id = ?").bind(stuck.id).run();

    const broken = await createUpload("b.png", "image/png", 10);
    await backdate(broken.id, 2 * DAY);
    await env.DB.prepare("UPDATE uploads SET created_at = 1 WHERE id = ?").bind(broken.id).run();
    const failing = bucketWith({
      resumeMultipartUpload: (key: string, uploadId: string) => {
        if (key === broken.id) throw new Error("storage is having a bad moment");
        return env.BUCKET.resumeMultipartUpload(key, uploadId);
      },
    });
    await worker.scheduled(createScheduledController(), { ...env, BUCKET: failing } as typeof env);

    expect(await exists(stuck.id)).toBe(false);
    expect(await env.BUCKET.head(stuck.id)).toBeNull();
    const row = await env.DB.prepare("SELECT status FROM uploads WHERE id = ?")
      .bind(broken.id)
      .first<{ status: string }>();
    expect(row?.status).toBe("deleting");
  });
});
