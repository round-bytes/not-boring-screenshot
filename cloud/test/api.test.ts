import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import {
  PART_SIZE,
  ORIGIN,
  api,
  bucketWith,
  bytes,
  call,
  createUpload,
  databaseFailing,
  postJson,
  putPart,
} from "./helpers";

const ID = /^[0-9A-Za-z]{10}$/;

describe("authentication", () => {
  it("refuses every api call without the token, and with a wrong one", async () => {
    const calls: [string, string][] = [
      ["GET", "/api/v1/me"],
      ["POST", "/api/v1/uploads"],
      ["PUT", "/api/v1/uploads/abcdefghij/parts/1"],
      ["GET", "/api/v1/uploads/abcdefghij"],
      ["POST", "/api/v1/uploads/abcdefghij/complete"],
      ["DELETE", "/api/v1/uploads/abcdefghij"],
      ["GET", "/api/v1/nothing-here"],
    ];
    const headersToTry: (Record<string, string> | undefined)[] = [
      undefined,
      { Authorization: "Bearer wrong" },
      { Authorization: "Bearer test-token-and-more" },
      { Authorization: "Bearer " },
      { Authorization: "test-token" },
      { Authorization: "Basic test-token" },
    ];
    for (const [method, path] of calls) {
      for (const headers of headersToTry) {
        const res = await call(path, { method, headers });
        expect(res.status, `${method} ${path} ${JSON.stringify(headers)}`).toBe(401);
        expect(await res.json()).toEqual({ error: "unauthorized" });
      }
    }
    expect((await call("/api/v1/me", { headers: { Authorization: "Bearer test-token" } })).status).toBe(200);
  });

  it("refuses everything when no token is configured", async () => {
    for (const token of [undefined, ""]) {
      for (const sent of ["Bearer ", "Bearer undefined", "Bearer test-token"]) {
        const res = await call(
          "/api/v1/me",
          { headers: { Authorization: sent } },
          { NBS_TOKEN: token },
        );
        expect(res.status).toBe(401);
      }
    }
  });
});

describe("me", () => {
  it("answers /me with the instance's name and limits", async () => {
    const res = await api("/api/v1/me");
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({
      name: "Not Boring Cloud",
      max_size: 5368709120,
      part_size: PART_SIZE,
    });
    const custom = await api("/api/v1/me", {}, { INSTANCE_NAME: "Studio", MAX_SIZE: "1000" });
    expect(await custom.json()).toEqual({ name: "Studio", max_size: 1000, part_size: PART_SIZE });
  });

  it("never offers more than 10,000 parts hold, whatever the limit is set to", async () => {
    const most = PART_SIZE * 10_000;
    const settings = { MAX_SIZE: String(most * 2) };
    const res = await api("/api/v1/me", {}, settings);
    expect(await res.json()).toMatchObject({ max_size: most, part_size: PART_SIZE });

    const over = await postJson(
      "/api/v1/uploads",
      { name: "huge.mp4", mime_type: "video/mp4", size: most + 1 },
      settings,
    );
    expect(over.status).toBe(413);
    expect(await over.json()).toEqual({ error: "too_large" });
    const at = await postJson(
      "/api/v1/uploads",
      { name: "huge.mp4", mime_type: "video/mp4", size: most },
      settings,
    );
    expect(at.status).toBe(201);

    const huge = await api("/api/v1/me", {}, { MAX_SIZE: "99999999999999999999" });
    expect(await huge.json()).toMatchObject({ max_size: most });
  });
});

describe("creating uploads", () => {
  it("creates an upload and returns a 10-character id and its link", async () => {
    const res = await postJson("/api/v1/uploads", {
      name: "shot.png",
      mime_type: "image/png",
      size: 1234,
    });
    expect(res.status).toBe(201);
    const body = (await res.json()) as { id: string; link: string; part_size: number };
    expect(body.id).toMatch(ID);
    expect(body.link).toBe(`${ORIGIN}/${body.id}`);
    expect(body.part_size).toBe(PART_SIZE);

    const other = await createUpload("shot.png", "image/png", 1);
    expect(other.id).not.toBe(body.id);

    const based = await postJson(
      "/api/v1/uploads",
      { name: "shot.png", mime_type: "image/png", size: 1 },
      { PUBLIC_BASE_URL: "https://shots.example.com/" },
    );
    const basedBody = (await based.json()) as { id: string; link: string };
    expect(basedBody.link).toBe(`https://shots.example.com/${basedBody.id}`);
  });

  it("accepts exactly the seven listed types", async () => {
    for (const type of [
      "image/png",
      "image/jpeg",
      "image/heic",
      "image/webp",
      "image/gif",
      "video/mp4",
      "video/quicktime",
    ]) {
      const res = await postJson("/api/v1/uploads", { name: "f", mime_type: type, size: 5 });
      expect(res.status, type).toBe(201);
    }
  });

  it("refuses a type that is not accepted", async () => {
    for (const type of [
      "text/html",
      "image/svg+xml",
      "application/pdf",
      "IMAGE/PNG ",
      "image/png; charset=utf-8",
      "",
    ]) {
      const res = await postJson("/api/v1/uploads", { name: "f", mime_type: type, size: 5 });
      expect(res.status, type).toBe(415);
      expect(await res.json()).toEqual({ error: "unsupported_type" });
    }
  });

  it("refuses a file over the limit", async () => {
    const over = await postJson("/api/v1/uploads", {
      name: "big.mp4",
      mime_type: "video/mp4",
      size: 5368709121,
    });
    expect(over.status).toBe(413);
    expect(await over.json()).toEqual({ error: "too_large" });

    const at = await postJson("/api/v1/uploads", {
      name: "big.mp4",
      mime_type: "video/mp4",
      size: 5368709120,
    });
    expect(at.status).toBe(201);

    const small = await postJson(
      "/api/v1/uploads",
      { name: "a.png", mime_type: "image/png", size: 1001 },
      { MAX_SIZE: "1000" },
    );
    expect(small.status).toBe(413);
  });

  it("refuses a bad body", async () => {
    const bodies: unknown[] = [
      { name: "", mime_type: "image/png", size: 5 },
      { name: "x".repeat(256), mime_type: "image/png", size: 5 },
      { name: "a.png", mime_type: "image/png", size: 0 },
      { name: "a.png", mime_type: "image/png", size: -3 },
      { name: "a.png", mime_type: "image/png", size: 1.5 },
      { name: "a.png", mime_type: "image/png", size: "5" },
      { name: "a.png", mime_type: "image/png" },
      { name: 7, mime_type: "image/png", size: 5 },
      { name: "a.png", mime_type: 7, size: 5 },
      [],
      null,
      "not json {",
      "",
    ];
    for (const body of bodies) {
      const res = await postJson(
        "/api/v1/uploads",
        typeof body === "string" ? body : JSON.stringify(body),
      );
      expect(res.status, JSON.stringify(body)).toBe(400);
      expect(await res.json()).toEqual({ error: "bad_request" });
    }
    const longest = await postJson("/api/v1/uploads", {
      name: "x".repeat(255),
      mime_type: "image/png",
      size: 5,
    });
    expect(longest.status).toBe(201);
  });

  it("stores a name with a lone surrogate as well-formed text", async () => {
    const { id } = await createUpload("shot\ud800\udc00\udfff.png", "image/png", 10);
    const row = await env.DB.prepare("SELECT name FROM uploads WHERE id = ?")
      .bind(id)
      .first<{ name: string }>();
    expect(row?.name).toBe("shot\ud800\udc00\ufffd.png");
  });

  it("gives up the storage upload when its record cannot be written, and still fails", async () => {
    const started: { key: string; uploadId: string }[] = [];
    const recording = bucketWith({
      createMultipartUpload: async (key: string, options?: R2MultipartOptions) => {
        const upload = await env.BUCKET.createMultipartUpload(key, options);
        started.push({ key, uploadId: upload.uploadId });
        return upload;
      },
    });
    const res = await postJson(
      "/api/v1/uploads",
      { name: "a.png", mime_type: "image/png", size: 10 },
      { BUCKET: recording, DB: databaseFailing(/INSERT INTO uploads/) },
    );
    expect(res.status).toBe(500);
    expect(await res.json()).toEqual({ error: "server_error" });
    expect(started).toHaveLength(1);
    const { key, uploadId } = started[0];
    await expect(
      env.BUCKET.resumeMultipartUpload(key, uploadId).uploadPart(1, bytes(10)),
    ).rejects.toThrow();
  });
});

describe("parts and completion", () => {
  it("takes parts, lists them, and completes", async () => {
    const size = PART_SIZE + 1024;
    const data = bytes(size);
    const { id, link } = await createUpload("big.mp4", "video/mp4", size);

    expect(await (await api(`/api/v1/uploads/${id}`)).json()).toEqual({
      id,
      status: "pending",
      parts: [],
    });

    const first = await putPart(id, 1, data.subarray(0, PART_SIZE));
    expect(first.status).toBe(200);
    const firstBody = (await first.json()) as { n: number; etag: string };
    expect(firstBody.n).toBe(1);
    expect(firstBody.etag).toBeTruthy();
    const second = await putPart(id, 2, data.subarray(PART_SIZE));
    expect(second.status).toBe(200);

    expect(await (await api(`/api/v1/uploads/${id}`)).json()).toEqual({
      id,
      status: "pending",
      parts: [1, 2],
    });

    const done = await api(`/api/v1/uploads/${id}/complete`, { method: "POST" });
    expect(done.status).toBe(200);
    expect(await done.json()).toEqual({ id, link });

    expect(await (await api(`/api/v1/uploads/${id}`)).json()).toEqual({
      id,
      status: "complete",
      parts: [1, 2],
    });

    const object = await env.BUCKET.get(id);
    expect(object?.size).toBe(size);
    const stored = new Uint8Array(await object!.arrayBuffer());
    expect(stored[0]).toBe(data[0]);
    expect(stored[size - 1]).toBe(data[size - 1]);
    expect(stored[PART_SIZE]).toBe(data[PART_SIZE]);
  });

  it("takes a file that fits in one part", async () => {
    const { id } = await createUpload("a.png", "image/png", 10);
    expect((await putPart(id, 1, bytes(10))).status).toBe(200);
    expect((await api(`/api/v1/uploads/${id}/complete`, { method: "POST" })).status).toBe(200);
    expect((await env.BUCKET.get(id))?.size).toBe(10);
  });

  it("replaces a part that is sent again", async () => {
    const { id } = await createUpload("a.png", "image/png", 10);
    await putPart(id, 1, bytes(10, 1));
    const again = await putPart(id, 1, bytes(10, 2));
    expect(again.status).toBe(200);
    expect(await (await api(`/api/v1/uploads/${id}`)).json()).toEqual({
      id,
      status: "pending",
      parts: [1],
    });
    await api(`/api/v1/uploads/${id}/complete`, { method: "POST" });
    const stored = new Uint8Array(await (await env.BUCKET.get(id))!.arrayBuffer());
    expect(stored).toEqual(bytes(10, 2));
  });

  it("refuses a middle part of the wrong size", async () => {
    const size = PART_SIZE * 2 + 5;
    const { id } = await createUpload("big.mp4", "video/mp4", size);
    for (const [n, length] of [
      [1, PART_SIZE - 1],
      [1, PART_SIZE + 1],
      [2, 1024],
      [3, 6],
      [3, 4],
    ] as const) {
      const res = await putPart(id, n, bytes(length));
      expect(res.status, `part ${n} of ${length}`).toBe(400);
      expect(await res.json()).toEqual({ error: "bad_request" });
    }
    expect((await putPart(id, 1, bytes(PART_SIZE))).status).toBe(200);
  });

  it("refuses a part body without a length, or with a wrong one, before reading it", async () => {
    const { id } = await createUpload("a.png", "image/png", 10);
    const stream = new ReadableStream({
      start(controller) {
        controller.enqueue(bytes(10));
        controller.close();
      },
    });
    const chunked = await api(`/api/v1/uploads/${id}/parts/1`, {
      method: "PUT",
      body: stream,
      duplex: "half",
    } as RequestInit);
    expect(chunked.status).toBe(400);
    for (const length of ["9", "11", "abc", ""]) {
      const res = await api(`/api/v1/uploads/${id}/parts/1`, {
        method: "PUT",
        body: bytes(10),
        headers: { "Content-Length": length },
      });
      expect(res.status, length).toBe(400);
    }
    expect((await putPart(id, 1, bytes(10))).status).toBe(200);
  });

  it("answers 404 when storage has lost the upload, and 500 for any other storage failure", async () => {
    const lost = await createUpload("a.png", "image/png", 10);
    const row = await env.DB.prepare("SELECT r2_upload_id FROM uploads WHERE id = ?")
      .bind(lost.id)
      .first<{ r2_upload_id: string }>();
    await env.BUCKET.resumeMultipartUpload(lost.id, row!.r2_upload_id).abort();
    const gone = await putPart(lost.id, 1, bytes(10));
    expect(gone.status).toBe(404);

    const flaky = await createUpload("b.png", "image/png", 10);
    const failing = bucketWith({
      resumeMultipartUpload: () => ({
        uploadPart: async () => {
          throw new Error("storage is having a bad moment");
        },
      }),
    });
    const res = await api(
      `/api/v1/uploads/${flaky.id}/parts/1`,
      { method: "PUT", body: bytes(10), headers: { "Content-Length": "10" } },
      { BUCKET: failing },
    );
    expect(res.status).toBe(500);
    expect(await res.json()).toEqual({ error: "server_error" });
  });

  it("refuses part numbers out of range or not numbers", async () => {
    const { id } = await createUpload("a.png", "image/png", 10);
    for (const n of ["0", "2", "-1", "1.5", "abc", "99999999999999999999"]) {
      const res = await api(`/api/v1/uploads/${id}/parts/${n}`, {
        method: "PUT",
        body: bytes(10),
        headers: { "Content-Length": "10" },
      });
      expect(res.status, n).toBe(400);
    }
  });

  it("answers 404 for parts of an unknown upload", async () => {
    const res = await putPart("zzzzzzzzzz", 1, bytes(10));
    expect(res.status).toBe(404);
    expect(await res.json()).toEqual({ error: "not_found" });
    expect((await api("/api/v1/uploads/zzzzzzzzzz")).status).toBe(404);
    expect((await api("/api/v1/uploads/zzzzzzzzzz/complete", { method: "POST" })).status).toBe(404);
    expect((await api("/api/v1/uploads/not-an-id/complete", { method: "POST" })).status).toBe(404);
  });

  it("refuses to complete with a gap or a short total", async () => {
    const size = PART_SIZE * 2 + 5;
    const { id } = await createUpload("big.mp4", "video/mp4", size);
    const none = await api(`/api/v1/uploads/${id}/complete`, { method: "POST" });
    expect(none.status).toBe(400);
    expect(await none.json()).toEqual({ error: "incomplete" });

    await putPart(id, 1, bytes(PART_SIZE));
    await putPart(id, 3, bytes(5));
    const gap = await api(`/api/v1/uploads/${id}/complete`, { method: "POST" });
    expect(gap.status).toBe(400);
    expect(await gap.json()).toEqual({ error: "incomplete" });

    await putPart(id, 2, bytes(PART_SIZE));
    expect((await api(`/api/v1/uploads/${id}/complete`, { method: "POST" })).status).toBe(200);
  });

  it("answers complete twice the same way", async () => {
    const { id, link } = await createUpload("a.png", "image/png", 10);
    await putPart(id, 1, bytes(10));
    const first = await api(`/api/v1/uploads/${id}/complete`, { method: "POST" });
    const second = await api(`/api/v1/uploads/${id}/complete`, { method: "POST" });
    expect(first.status).toBe(200);
    expect(second.status).toBe(200);
    expect(await first.json()).toEqual({ id, link });
    expect(await second.json()).toEqual({ id, link });
  });

  it("completes when storage already finished it but the record still says pending", async () => {
    const { id, link } = await createUpload("a.png", "image/png", 10);
    await putPart(id, 1, bytes(10));
    const row = await env.DB.prepare("SELECT r2_upload_id FROM uploads WHERE id = ?")
      .bind(id)
      .first<{ r2_upload_id: string }>();
    const part = await env.DB.prepare("SELECT etag FROM parts WHERE upload_id = ?")
      .bind(id)
      .first<{ etag: string }>();
    await env.BUCKET.resumeMultipartUpload(id, row!.r2_upload_id).complete([
      { partNumber: 1, etag: part!.etag },
    ]);
    const res = await api(`/api/v1/uploads/${id}/complete`, { method: "POST" });
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ id, link });
    expect(await (await api(`/api/v1/uploads/${id}`)).json()).toMatchObject({ status: "complete" });
  });

  it("refuses parts for a complete upload", async () => {
    const { id } = await createUpload("a.png", "image/png", 10);
    await putPart(id, 1, bytes(10));
    await api(`/api/v1/uploads/${id}/complete`, { method: "POST" });
    const res = await putPart(id, 1, bytes(10, 9));
    expect(res.status).toBe(409);
    expect(await res.json()).toEqual({ error: "already_complete" });
    const stored = new Uint8Array(await (await env.BUCKET.get(id))!.arrayBuffer());
    expect(stored).toEqual(bytes(10, 1));
  });
});

describe("deleting", () => {
  it("removes the finished object even when the record still says pending", async () => {
    const { id } = await createUpload("a.png", "image/png", 10);
    await putPart(id, 1, bytes(10));
    const row = await env.DB.prepare("SELECT r2_upload_id FROM uploads WHERE id = ?")
      .bind(id)
      .first<{ r2_upload_id: string }>();
    const part = await env.DB.prepare("SELECT etag FROM parts WHERE upload_id = ?")
      .bind(id)
      .first<{ etag: string }>();
    await env.BUCKET.resumeMultipartUpload(id, row!.r2_upload_id).complete([
      { partNumber: 1, etag: part!.etag },
    ]);
    expect(await env.BUCKET.head(id)).not.toBeNull();
    expect((await api(`/api/v1/uploads/${id}`, { method: "DELETE" })).status).toBe(204);
    expect(await env.BUCKET.head(id)).toBeNull();
  });

  it("keeps a record it could not fully delete, never serves it, and says so", async () => {
    const { id } = await createUpload("a.png", "image/png", 10);
    await putPart(id, 1, bytes(10));
    await api(`/api/v1/uploads/${id}/complete`, { method: "POST" });
    const failing = bucketWith({
      delete: async () => {
        throw new Error("storage is having a bad moment");
      },
    });
    const res = await api(`/api/v1/uploads/${id}`, { method: "DELETE" }, { BUCKET: failing });
    expect(res.status).toBe(500);
    expect(await res.json()).toEqual({ error: "server_error" });
    const row = await env.DB.prepare("SELECT status FROM uploads WHERE id = ?")
      .bind(id)
      .first<{ status: string }>();
    expect(row?.status).toBe("deleting");
    expect((await call(`/${id}`)).status).toBe(404);
    expect((await call(`/${id}/raw`)).status).toBe(404);
    expect((await api(`/api/v1/uploads/${id}`)).status).toBe(404);
    expect((await putPart(id, 1, bytes(10))).status).toBe(404);
    // A second delete, with storage back, finishes the job.
    expect((await api(`/api/v1/uploads/${id}`, { method: "DELETE" })).status).toBe(204);
    expect(await env.BUCKET.head(id)).toBeNull();
  });

  it("deletes a pending upload and a complete one, and an unknown id quietly", async () => {
    const pending = await createUpload("a.png", "image/png", 10);
    await putPart(pending.id, 1, bytes(10));
    expect((await api(`/api/v1/uploads/${pending.id}`, { method: "DELETE" })).status).toBe(204);
    expect((await api(`/api/v1/uploads/${pending.id}`)).status).toBe(404);
    expect((await call(`/${pending.id}`)).status).toBe(404);

    const done = await createUpload("b.png", "image/png", 10);
    await putPart(done.id, 1, bytes(10));
    await api(`/api/v1/uploads/${done.id}/complete`, { method: "POST" });
    expect(await env.BUCKET.head(done.id)).not.toBeNull();
    expect((await api(`/api/v1/uploads/${done.id}`, { method: "DELETE" })).status).toBe(204);
    expect((await call(`/${done.id}`)).status).toBe(404);
    expect((await call(`/${done.id}/raw`)).status).toBe(404);
    expect(await env.BUCKET.head(done.id)).toBeNull();
    const rows = await env.DB.prepare("SELECT n FROM parts WHERE upload_id = ?").bind(done.id).all();
    expect(rows.results).toHaveLength(0);

    expect((await api("/api/v1/uploads/zzzzzzzzzz", { method: "DELETE" })).status).toBe(204);
    expect((await api("/api/v1/uploads/not-an-id", { method: "DELETE" })).status).toBe(204);
  });
});
