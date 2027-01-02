/**
 * Photato Cloud Scheduler — Cloudflare Worker + KV + Cron + Backblaze B2 + Meta Graph API
 *
 * Zero external runtime dependencies.
 * Secrets (configured via `wrangler secret put`):
 *   - PHOTATO_API_KEY
 *   - IG_ACCESS_TOKEN   (`EAA...` -> graph.facebook.com/v25.0, `IGA...` -> graph.instagram.com/v25.0)
 *   - IG_USER_ID
 *   - B2_KEY_ID
 *   - B2_APP_KEY
 *   - B2_BUCKET_NAME    (optional if application key is scoped to one bucket)
 */

const SCHEDULE_PREFIX = "schedule:";
const PUBLISHED_TTL_SECONDS = 60 * 60 * 24 * 30; // Keep completed records 30 days for multi-device sync
const PUBLISHING_STALE_MS = 10 * 60 * 1000;

export default {
  async fetch(request, env, ctx) {
    return handleFetch(request, env, ctx, globalThis.fetch);
  },

  async scheduled(event, env, ctx) {
    const run = processDueSchedules(env, { fetchImpl: globalThis.fetch });
    if (ctx && typeof ctx.waitUntil === "function") {
      ctx.waitUntil(run);
    } else {
      await run;
    }
  },
};

export async function handleFetch(request, env, _ctx, fetchImpl = globalThis.fetch) {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, "") || "/";

  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204 });
  }

  if (!isAuthorized(request, env.PHOTATO_API_KEY)) {
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  try {
    if (request.method === "GET" && path === "/health") {
      const token = (env.IG_ACCESS_TOKEN || "").trim();
      const apiBackend = detectGraphBackend(token);
      return jsonResponse({
        ok: true,
        instagramConfigured: Boolean(token && (env.IG_USER_ID || "").trim()),
        b2Configured: Boolean((env.B2_KEY_ID || "").trim() && (env.B2_APP_KEY || "").trim()),
        apiBackend,
      });
    }

    if (request.method === "GET" && path === "/schedules") {
      const schedules = await listAllSchedules(env.SCHEDULES_KV);
      return jsonResponse({ schedules });
    }

    if (request.method === "POST" && path === "/schedules") {
      const body = await readJSON(request);
      const record = validateCreatePayload(body);
      await env.SCHEDULES_KV.put(kvKey(record.id), JSON.stringify(record));
      return jsonResponse({ schedule: record }, 201);
    }

    const publishNowMatch = path.match(/^\/schedules\/([A-Za-z0-9_-]+)\/publish-now$/);
    if (request.method === "POST" && publishNowMatch) {
      const id = publishNowMatch[1];
      const existing = await getSchedule(env.SCHEDULES_KV, id);
      if (!existing) {
        return jsonResponse({ error: "Scheduled post not found." }, 404);
      }
      if (existing.status === "published") {
        return jsonResponse({ schedule: existing });
      }
      const updated = await executeSchedule(existing, env, { fetchImpl });
      return jsonResponse({ schedule: updated }, updated.status === "published" ? 200 : 502);
    }

    const itemMatch = path.match(/^\/schedules\/([A-Za-z0-9_-]+)$/);
    if (itemMatch) {
      const id = itemMatch[1];

      if (request.method === "PATCH") {
        const existing = await getSchedule(env.SCHEDULES_KV, id);
        if (!existing) {
          return jsonResponse({ error: "Scheduled post not found." }, 404);
        }
        if (existing.status === "published" || existing.status === "publishing") {
          return jsonResponse({ error: "Cannot edit a post that is already publishing or published." }, 409);
        }

        const body = await readJSON(request);
        const nowISO = new Date().toISOString();

        if (body.scheduledAt !== undefined) {
          const parsed = new Date(body.scheduledAt);
          if (Number.isNaN(parsed.getTime())) {
            return jsonResponse({ error: "Invalid scheduledAt ISO-8601 date." }, 400);
          }
          existing.scheduledAt = parsed.toISOString();
        }
        if (typeof body.caption === "string") {
          existing.caption = body.caption;
        }
        if (existing.status === "failed") {
          existing.status = "scheduled";
          existing.lastError = null;
        }
        existing.updatedAt = nowISO;

        await env.SCHEDULES_KV.put(kvKey(id), JSON.stringify(existing));
        return jsonResponse({ schedule: existing });
      }

      if (request.method === "DELETE") {
        const existing = await getSchedule(env.SCHEDULES_KV, id);
        if (!existing) {
          return jsonResponse({ ok: true, deleted: id });
        }
        if (Array.isArray(existing.stagedFiles) && existing.stagedFiles.length > 0) {
          await cleanupB2FilesSafe(existing.stagedFiles, env, fetchImpl);
        }
        await env.SCHEDULES_KV.delete(kvKey(id));
        return jsonResponse({ ok: true, deleted: id });
      }
    }

    return jsonResponse({ error: "Not found" }, 404);
  } catch (err) {
    const status = err && typeof err.status === "number" ? err.status : 500;
    return jsonResponse({ error: err?.message || "Internal server error" }, status);
  }
}

export async function processDueSchedules(
  env,
  { fetchImpl = globalThis.fetch, nowMs = Date.now(), pollDelayMs = 1500, maxPollAttempts = 20 } = {}
) {
  const all = await listAllSchedules(env.SCHEDULES_KV);
  const due = all.filter((item) => {
    const scheduledTime = new Date(item.scheduledAt).getTime();
    if (Number.isNaN(scheduledTime) || scheduledTime > nowMs) {
      return false;
    }
    if (item.status === "scheduled") {
      return true;
    }
    if (item.status === "publishing") {
      const started = item.publishingStartedAt ? new Date(item.publishingStartedAt).getTime() : 0;
      return nowMs - started > PUBLISHING_STALE_MS;
    }
    return false;
  });

  const results = [];
  for (const item of due) {
    const updated = await executeSchedule(item, env, { fetchImpl, pollDelayMs, maxPollAttempts });
    results.push(updated);
  }
  return results;
}

export async function executeSchedule(
  record,
  env,
  { fetchImpl = globalThis.fetch, pollDelayMs = 1500, maxPollAttempts = 20 } = {}
) {
  const nowISO = new Date().toISOString();
  const working = {
    ...record,
    status: "publishing",
    publishingStartedAt: nowISO,
    updatedAt: nowISO,
    lastError: null,
  };
  await env.SCHEDULES_KV.put(kvKey(working.id), JSON.stringify(working));

  try {
    const token = (env.IG_ACCESS_TOKEN || "").trim();
    const userID = (env.IG_USER_ID || "").trim();
    if (!token || !userID) {
      throw new Error("Worker is missing IG_ACCESS_TOKEN or IG_USER_ID secrets.");
    }
    if (!Array.isArray(working.stagedFiles) || working.stagedFiles.length === 0) {
      throw new Error("Scheduled post has no staged photos.");
    }

    const b2Session = await b2Authorize(env, fetchImpl);
    const signedURLs = [];
    for (const file of working.stagedFiles) {
      const signed = await b2BuildSignedDownloadURL(file.fileName, b2Session, fetchImpl);
      signedURLs.push(signed);
    }

    const apiBase = graphBaseURL(token);
    const caption = (working.caption || "").trim();
    let containerID;

    if (signedURLs.length === 1) {
      const params = { image_url: signedURLs[0] };
      if (caption) params.caption = caption;
      containerID = await igCreateContainer(apiBase, userID, token, params, fetchImpl);
    } else {
      const childIDs = [];
      for (const imageURL of signedURLs) {
        const childID = await igCreateContainer(
          apiBase,
          userID,
          token,
          { image_url: imageURL, is_carousel_item: true },
          fetchImpl
        );
        await igWaitContainerReady(apiBase, childID, token, fetchImpl, pollDelayMs, maxPollAttempts);
        childIDs.push(childID);
      }

      const parentParams = {
        media_type: "CAROUSEL",
        children: childIDs.join(","),
      };
      if (caption) parentParams.caption = caption;
      containerID = await igCreateContainer(apiBase, userID, token, parentParams, fetchImpl);
    }

    await igWaitContainerReady(apiBase, containerID, token, fetchImpl, pollDelayMs, maxPollAttempts);
    const publishedMediaID = await igPublishContainer(apiBase, userID, containerID, token, fetchImpl);

    let details = null;
    try {
      details = await igFetchMediaDetails(apiBase, publishedMediaID, token, fetchImpl);
    } catch {
      // Best-effort permalink/thumbnail lookup
    }

    await cleanupB2FilesWithSession(working.stagedFiles, b2Session, fetchImpl);

    const finishedAt = new Date().toISOString();
    const publishedRecord = {
      ...working,
      status: "published",
      publishedMediaID,
      permalink: details?.permalink || null,
      remoteImageURL: details?.thumbnail_url || details?.media_url || null,
      mediaType: details?.media_type || (working.stagedFiles.length > 1 ? "CAROUSEL_ALBUM" : "IMAGE"),
      publishedAt: finishedAt,
      updatedAt: finishedAt,
      stagedFiles: [],
      lastError: null,
    };

    await env.SCHEDULES_KV.put(kvKey(working.id), JSON.stringify(publishedRecord), {
      expirationTtl: PUBLISHED_TTL_SECONDS,
    });
    return publishedRecord;
  } catch (err) {
    const failedRecord = {
      ...working,
      status: "failed",
      lastError: err?.message || "Publishing failed.",
      updatedAt: new Date().toISOString(),
    };
    await env.SCHEDULES_KV.put(kvKey(working.id), JSON.stringify(failedRecord));
    return failedRecord;
  }
}

// MARK: - Auth & Validation

function isAuthorized(request, expectedKey) {
  const secret = (expectedKey || "").trim();
  if (!secret) return false;
  const header = request.headers.get("Authorization") || "";
  if (!header.startsWith("Bearer ")) return false;
  const supplied = header.slice("Bearer ".length).trim();
  return timingSafeEqual(supplied, secret);
}

function timingSafeEqual(a, b) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function validateCreatePayload(body) {
  if (!body || typeof body !== "object") {
    throw httpError(400, "JSON body required.");
  }

  const id = typeof body.id === "string" && /^[A-Za-z0-9_-]{4,80}$/.test(body.id)
    ? body.id
    : crypto.randomUUID();

  const parsedDate = new Date(body.scheduledAt);
  if (!body.scheduledAt || Number.isNaN(parsedDate.getTime())) {
    throw httpError(400, "Valid ISO-8601 scheduledAt timestamp is required.");
  }

  if (!Array.isArray(body.stagedFiles) || body.stagedFiles.length === 0 || body.stagedFiles.length > 20) {
    throw httpError(400, "stagedFiles must contain between 1 and 20 items.");
  }

  const stagedFiles = body.stagedFiles.map((f) => {
    if (!f || typeof f.fileId !== "string" || typeof f.fileName !== "string" || !f.fileId || !f.fileName) {
      throw httpError(400, "Each stagedFile must include fileId and fileName.");
    }
    return { fileId: f.fileId, fileName: f.fileName };
  });

  const nowISO = new Date().toISOString();
  return {
    id,
    scheduledAt: parsedDate.toISOString(),
    caption: typeof body.caption === "string" ? body.caption : "",
    username: typeof body.username === "string" ? body.username : "instagram",
    mediaType: stagedFiles.length > 1 ? "CAROUSEL_ALBUM" : "IMAGE",
    sourcePostID: typeof body.sourcePostID === "string" ? body.sourcePostID : null,
    sourcePhotoIDs: Array.isArray(body.sourcePhotoIDs)
      ? body.sourcePhotoIDs.filter((v) => typeof v === "string")
      : [],
    stagedFiles,
    status: "scheduled",
    createdAt: nowISO,
    updatedAt: nowISO,
    publishedMediaID: null,
    permalink: null,
    remoteImageURL: null,
    publishedAt: null,
    lastError: null,
  };
}

// MARK: - KV Helpers

function kvKey(id) {
  return `${SCHEDULE_PREFIX}${id}`;
}

async function getSchedule(kv, id) {
  const raw = await kv.get(kvKey(id));
  if (!raw) return null;
  try {
    return JSON.parse(raw);
  } catch {
    return null;
  }
}

async function listAllSchedules(kv) {
  const listed = await kv.list({ prefix: SCHEDULE_PREFIX });
  const records = [];
  for (const key of listed.keys || []) {
    const raw = await kv.get(key.name);
    if (!raw) continue;
    try {
      records.push(JSON.parse(raw));
    } catch {
      // Skip malformed entry
    }
  }
  records.sort((a, b) => new Date(a.scheduledAt).getTime() - new Date(b.scheduledAt).getTime());
  return records;
}

// MARK: - Backblaze B2 Native API

async function b2Authorize(env, fetchImpl) {
  const keyID = (env.B2_KEY_ID || "").trim();
  const appKey = (env.B2_APP_KEY || "").trim();
  if (!keyID || !appKey) {
    throw new Error("Worker is missing B2_KEY_ID or B2_APP_KEY secrets.");
  }

  const basic = btoa(`${keyID}:${appKey}`);
  const resp = await fetchImpl("https://api.backblazeb2.com/b2api/v2/b2_authorize_account", {
    method: "GET",
    headers: { Authorization: `Basic ${basic}` },
  });
  const data = await safeJSON(resp);
  if (!resp.ok) {
    throw new Error(`Backblaze B2 auth failed: ${data?.message || `HTTP ${resp.status}`}`);
  }

  const apiUrl = data.apiInfo?.storageApi?.apiUrl || data.apiUrl;
  const downloadUrl = data.apiInfo?.storageApi?.downloadUrl || data.downloadUrl;
  let bucketId = data.apiInfo?.storageApi?.bucketId || data.allowed?.bucketId || "";
  let bucketName = data.apiInfo?.storageApi?.bucketName || data.allowed?.bucketName || "";

  if (!bucketId || !bucketName) {
    const override = (env.B2_BUCKET_NAME || "").trim();
    if (!override) {
      throw new Error("Worker is missing B2_BUCKET_NAME for an account-wide B2 key.");
    }
    const listResp = await fetchImpl(`${apiUrl}/b2api/v2/b2_list_buckets`, {
      method: "POST",
      headers: {
        Authorization: data.authorizationToken,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ accountId: data.accountId, bucketName: override }),
    });
    const listData = await safeJSON(listResp);
    if (!listResp.ok) {
      throw new Error(`Backblaze B2 bucket lookup failed: ${listData?.message || `HTTP ${listResp.status}`}`);
    }
    const found = (listData.buckets || []).find((b) => b.bucketName === override);
    if (!found) {
      throw new Error(`Backblaze B2 bucket "${override}" not found.`);
    }
    bucketId = found.bucketId;
    bucketName = found.bucketName;
  }

  return {
    authorizationToken: data.authorizationToken,
    apiUrl: apiUrl.replace(/\/+$/, ""),
    downloadUrl: downloadUrl.replace(/\/+$/, ""),
    bucketId,
    bucketName,
  };
}

async function b2BuildSignedDownloadURL(fileName, session, fetchImpl) {
  const encodedBucket = encodeURIComponent(session.bucketName);
  const encodedPath = fileName.split("/").map(encodeURIComponent).join("/");
  const baseFileURL = `${session.downloadUrl}/file/${encodedBucket}/${encodedPath}`;

  const authResp = await fetchImpl(`${session.apiUrl}/b2api/v2/b2_get_download_authorization`, {
    method: "POST",
    headers: {
      Authorization: session.authorizationToken,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      bucketId: session.bucketId,
      fileNamePrefix: fileName,
      validDurationInSeconds: 900,
    }),
  });
  const authData = await safeJSON(authResp);
  if (authResp.ok && authData?.authorizationToken) {
    return `${baseFileURL}?Authorization=${encodeURIComponent(authData.authorizationToken)}`;
  }
  return baseFileURL;
}

async function cleanupB2FilesSafe(files, env, fetchImpl) {
  try {
    const session = await b2Authorize(env, fetchImpl);
    await cleanupB2FilesWithSession(files, session, fetchImpl);
  } catch {
    // Never block cancellation if B2 cleanup fails
  }
}

async function cleanupB2FilesWithSession(files, session, fetchImpl) {
  for (const file of files) {
    try {
      await fetchImpl(`${session.apiUrl}/b2api/v2/b2_delete_file_version`, {
        method: "POST",
        headers: {
          Authorization: session.authorizationToken,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ fileId: file.fileId, fileName: file.fileName }),
      });
    } catch {
      // Best-effort cleanup
    }
  }
}

// MARK: - Instagram Graph API

function detectGraphBackend(token) {
  return token.startsWith("EAA") ? "facebookGraph" : "instagramGraph";
}

function graphBaseURL(token) {
  return detectGraphBackend(token) === "facebookGraph"
    ? "https://graph.facebook.com/v25.0"
    : "https://graph.instagram.com/v25.0";
}

async function igCreateContainer(apiBase, userID, accessToken, params, fetchImpl) {
  const resp = await fetchImpl(`${apiBase}/${userID}/media`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ ...params, access_token: accessToken }),
  });
  const data = await safeJSON(resp);
  if (!resp.ok || !data?.id) {
    throw new Error(`Instagram: ${data?.error?.message || `HTTP ${resp.status}`}`);
  }
  return data.id;
}

async function igWaitContainerReady(apiBase, containerID, accessToken, fetchImpl, pollDelayMs, maxAttempts) {
  for (let attempt = 0; attempt < maxAttempts; attempt += 1) {
    const url = `${apiBase}/${containerID}?fields=status_code,status&access_token=${encodeURIComponent(accessToken)}`;
    const resp = await fetchImpl(url, { method: "GET" });
    const data = await safeJSON(resp);
    if (!resp.ok) {
      throw new Error(`Instagram: ${data?.error?.message || `HTTP ${resp.status}`}`);
    }
    const code = data?.status_code;
    if (!code || code === "FINISHED" || code === "PUBLISHED") {
      return;
    }
    if (code === "ERROR" || code === "EXPIRED") {
      throw new Error(`Instagram container failed: ${data?.status || code}`);
    }
    if (attempt + 1 < maxAttempts && pollDelayMs > 0) {
      await new Promise((resolve) => setTimeout(resolve, pollDelayMs));
    }
  }
  throw new Error("Instagram took too long to process the scheduled upload.");
}

async function igPublishContainer(apiBase, userID, containerID, accessToken, fetchImpl) {
  const resp = await fetchImpl(`${apiBase}/${userID}/media_publish`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ creation_id: containerID, access_token: accessToken }),
  });
  const data = await safeJSON(resp);
  if (!resp.ok || !data?.id) {
    throw new Error(`Instagram: ${data?.error?.message || `HTTP ${resp.status}`}`);
  }
  return data.id;
}

async function igFetchMediaDetails(apiBase, mediaID, accessToken, fetchImpl) {
  const fields = "id,permalink,media_url,thumbnail_url,media_type,timestamp";
  const url = `${apiBase}/${mediaID}?fields=${fields}&access_token=${encodeURIComponent(accessToken)}`;
  const resp = await fetchImpl(url, { method: "GET" });
  const data = await safeJSON(resp);
  if (!resp.ok) return null;
  return data;
}

// MARK: - HTTP Utilities

async function readJSON(request) {
  try {
    return await request.json();
  } catch {
    throw httpError(400, "Invalid JSON payload.");
  }
}

async function safeJSON(response) {
  try {
    return await response.json();
  } catch {
    return null;
  }
}

function httpError(status, message) {
  const err = new Error(message);
  err.status = status;
  return err;
}

function jsonResponse(payload, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8" },
  });
}
