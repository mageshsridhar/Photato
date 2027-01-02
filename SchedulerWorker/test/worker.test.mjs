import assert from "node:assert/strict";
import test from "node:test";
import { handleFetch, processDueSchedules } from "../src/index.js";

function makeMemoryKV() {
  const store = new Map();
  return {
    async get(key) {
      return store.has(key) ? store.get(key) : null;
    },
    async put(key, value) {
      store.set(key, value);
    },
    async delete(key) {
      store.delete(key);
    },
    async list({ prefix = "" } = {}) {
      const keys = [...store.keys()]
        .filter((k) => k.startsWith(prefix))
        .map((name) => ({ name }));
      return { keys };
    },
    _store: store,
  };
}

function makeEnv(kv) {
  return {
    SCHEDULES_KV: kv,
    PHOTATO_API_KEY: "super-secret-api-key",
    IG_ACCESS_TOKEN: "EAA_TEST_TOKEN",
    IG_USER_ID: "17841400000000000",
    B2_KEY_ID: "key-123",
    B2_APP_KEY: "app-secret",
    B2_BUCKET_NAME: "photato-stage",
  };
}

function authedRequest(path, { method = "GET", body, token = "super-secret-api-key" } = {}) {
  const headers = { Authorization: `Bearer ${token}` };
  if (body !== undefined) {
    headers["Content-Type"] = "application/json";
  }
  return new Request(`https://photato-scheduler.example.workers.dev${path}`, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
}

function makeMockFetch(calls = []) {
  return async (url, init = {}) => {
    const u = String(url);
    const bodyText = typeof init.body === "string" ? init.body : null;
    calls.push({ url: u, method: init.method || "GET", body: bodyText ? JSON.parse(bodyText) : null });

    if (u.includes("b2_authorize_account")) {
      return Response.json({
        accountId: "acc1",
        authorizationToken: "b2-auth-token",
        apiInfo: {
          storageApi: {
            apiUrl: "https://api005.backblazeb2.com",
            downloadUrl: "https://f005.backblazeb2.com",
            bucketId: "bucket-1",
            bucketName: "photato-stage",
          },
        },
      });
    }
    if (u.includes("b2_get_download_authorization")) {
      return Response.json({ authorizationToken: "signed-dl-tok" });
    }
    if (u.includes("b2_delete_file_version")) {
      return Response.json({ fileId: "deleted", fileName: "ok" });
    }
    if (u.includes("/17841400000000000/media_publish")) {
      return Response.json({ id: "ig-published-999" });
    }
    if (u.includes("/17841400000000000/media")) {
      return Response.json({ id: `container-${calls.length}` });
    }
    if (u.includes("fields=status_code")) {
      return Response.json({ status_code: "FINISHED" });
    }
    if (u.includes("/ig-published-999")) {
      return Response.json({
        id: "ig-published-999",
        permalink: "https://www.instagram.com/p/SCHED123/",
        media_url: "https://cdn.instagram.test/published.jpg",
        media_type: "CAROUSEL_ALBUM",
      });
    }
    return new Response("Not Found", { status: 404 });
  };
}

test("rejects unauthenticated requests with 401 and returns health when authorized", async () => {
  const env = makeEnv(makeMemoryKV());
  const bad = await handleFetch(authedRequest("/health", { token: "wrong" }), env);
  assert.equal(bad.status, 401);

  const ok = await handleFetch(authedRequest("/health"), env);
  assert.equal(ok.status, 200);
  const json = await ok.json();
  assert.equal(json.ok, true);
  assert.equal(json.instagramConfigured, true);
  assert.equal(json.b2Configured, true);
  assert.equal(json.apiBackend, "facebookGraph");
});

test("creates, edits, lists, and deletes a scheduled post while cleaning up B2", async () => {
  const kv = makeMemoryKV();
  const env = makeEnv(kv);
  const calls = [];
  const fetchImpl = makeMockFetch(calls);

  const createResp = await handleFetch(
    authedRequest("/schedules", {
      method: "POST",
      body: {
        id: "sched-001",
        scheduledAt: "2027-01-05T15:00:00Z",
        caption: "Morning mist",
        username: "friendwithframes",
        stagedFiles: [{ fileId: "f1", fileName: "photato-scheduled/sched-001-01.jpg" }],
      },
    }),
    env,
    null,
    fetchImpl
  );
  assert.equal(createResp.status, 201);

  const patchResp = await handleFetch(
    authedRequest("/schedules/sched-001", {
      method: "PATCH",
      body: {
        scheduledAt: "2027-01-06T16:30:00Z",
        caption: "Morning mist (updated)",
      },
    }),
    env,
    null,
    fetchImpl
  );
  assert.equal(patchResp.status, 200);
  const patched = await patchResp.json();
  assert.equal(patched.schedule.caption, "Morning mist (updated)");
  assert.equal(patched.schedule.scheduledAt, "2027-01-06T16:30:00.000Z");

  const listResp = await handleFetch(authedRequest("/schedules"), env, null, fetchImpl);
  const listed = await listResp.json();
  assert.equal(listed.schedules.length, 1);

  const delResp = await handleFetch(
    authedRequest("/schedules/sched-001", { method: "DELETE" }),
    env,
    null,
    fetchImpl
  );
  assert.equal(delResp.status, 200);
  assert.ok(calls.some((c) => c.url.includes("b2_delete_file_version") && c.body?.fileId === "f1"));

  const listAfter = await (await handleFetch(authedRequest("/schedules"), env, null, fetchImpl)).json();
  assert.equal(listAfter.schedules.length, 0);
});

test("cron publishes due carousel with signed private B2 URLs and cleans up B2 afterward", async () => {
  const kv = makeMemoryKV();
  const env = makeEnv(kv);
  const calls = [];
  const fetchImpl = makeMockFetch(calls);

  await handleFetch(
    authedRequest("/schedules", {
      method: "POST",
      body: {
        id: "sched-due",
        scheduledAt: "2027-01-01T10:00:00Z",
        caption: "Golden hour carousel",
        username: "friendwithframes",
        stagedFiles: [
          { fileId: "f1", fileName: "photato-scheduled/sched-due-01.jpg" },
          { fileId: "f2", fileName: "photato-scheduled/sched-due-02.jpg" },
        ],
      },
    }),
    env,
    null,
    fetchImpl
  );

  // Also add a future post that should NOT publish yet
  await handleFetch(
    authedRequest("/schedules", {
      method: "POST",
      body: {
        id: "sched-future",
        scheduledAt: "2027-01-10T10:00:00Z",
        caption: "Next week",
        username: "friendwithframes",
        stagedFiles: [{ fileId: "f3", fileName: "photato-scheduled/sched-future-01.jpg" }],
      },
    }),
    env,
    null,
    fetchImpl
  );

  const results = await processDueSchedules(env, {
    fetchImpl,
    nowMs: new Date("2027-01-01T10:01:00Z").getTime(),
    pollDelayMs: 0,
  });

  assert.equal(results.length, 1);
  assert.equal(results[0].id, "sched-due");
  assert.equal(results[0].status, "published");
  assert.equal(results[0].publishedMediaID, "ig-published-999");
  assert.equal(results[0].permalink, "https://www.instagram.com/p/SCHED123/");
  assert.equal(results[0].stagedFiles.length, 0);

  // Verify signed B2 URL was passed to graph.facebook.com and both B2 files were deleted
  const mediaCreates = calls.filter((c) => c.url.includes("graph.facebook.com/v25.0/17841400000000000/media") && !c.url.includes("media_publish"));
  assert.equal(mediaCreates.length, 3); // 2 children + 1 CAROUSEL parent
  assert.ok(mediaCreates[0].body.image_url.includes("?Authorization=signed-dl-tok"));
  assert.equal(mediaCreates[2].body.media_type, "CAROUSEL");

  const deletes = calls.filter((c) => c.url.includes("b2_delete_file_version"));
  assert.equal(deletes.length, 2);

  // Verify future post remained untouched
  const all = await (await handleFetch(authedRequest("/schedules"), env, null, fetchImpl)).json();
  const future = all.schedules.find((s) => s.id === "sched-future");
  assert.equal(future.status, "scheduled");
});
