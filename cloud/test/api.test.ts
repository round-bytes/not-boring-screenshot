import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import {
  PART_SIZE,
  ORIGIN,
  api,
  bytes,
  call,
  createUpload,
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

  it("accepts exactly the six listed types", async () => {
    for (const type of [
      "image/png",
      "image/jpeg",
      "image/heic",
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

  it("refuses part numbers out of range or not numbers", async () => {
    const { id } = await createUpload("a.png", "image/png", 10);
    for (const n of ["0", "2", "-1", "1.5", "abc", "99999999999999999999"]) {
      const res = await api(`/api/v1/uploads/${id}/parts/${n}`, {
        method: "PUT",
        body: bytes(10),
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
