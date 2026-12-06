import { createClient } from "npm:@supabase/supabase-js@2";
import { FirebaseRequestAuthError, verifyFirebaseRequest } from "../_shared/firebase_auth.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const FIREBASE_SERVICE_ACCOUNT_JSON = Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON") ?? "";
const DATASET_ID = Deno.env.get("FIREBASE_CRASHLYTICS_DATASET") ?? "firebase_crashlytics";
const TABLE_ID = Deno.env.get("FIREBASE_CRASHLYTICS_TABLE") ?? "com_prosn_app_ANDROID";
const APP_PACKAGE = "com.prosn.app";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status,
  headers: { ...CORS, "Content-Type": "application/json", "Cache-Control": "no-store" },
});
const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});

function base64Url(value: string | Uint8Array): string {
  const bytes = typeof value === "string" ? new TextEncoder().encode(value) : value;
  let binary = "";
  for (let index = 0; index < bytes.length; index += 1) binary += String.fromCharCode(bytes[index]);
  return btoa(binary).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const normalized = pem.replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s/g, "");
  const binary = atob(normalized);
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
  return bytes.buffer;
}

async function getBigQueryAccessToken(serviceAccount: Record<string, unknown>): Promise<string> {
  const clientEmail = String(serviceAccount.client_email ?? "");
  const privateKey = String(serviceAccount.private_key ?? "");
  if (!clientEmail || !privateKey) throw new Error("Firebase service account is missing client_email/private_key.");

  const now = Math.floor(Date.now() / 1000);
  const header = base64Url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claim = base64Url(JSON.stringify({
    iss: clientEmail,
    scope: "https://www.googleapis.com/auth/bigquery",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const unsigned = header + "." + claim;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(privateKey),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = new Uint8Array(await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(unsigned),
  ));
  const assertion = unsigned + "." + base64Url(signature);
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok || typeof payload.access_token !== "string") {
    throw new Error("Google OAuth failed: " + (payload.error_description ?? payload.error ?? response.status));
  }
  return payload.access_token;
}

function unwrapBigQueryRows(payload: Record<string, any>): Record<string, unknown>[] {
  const fields = payload.schema?.fields ?? [];
  const rows = payload.rows ?? [];
  return rows.map((row: any) => {
    const result: Record<string, unknown> = {};
    for (let index = 0; index < fields.length; index += 1) {
      result[fields[index].name] = row.f?.[index]?.v ?? null;
    }
    return result;
  });
}

async function fetchCrashlyticsRows(): Promise<Record<string, unknown>[]> {
  if (!FIREBASE_SERVICE_ACCOUNT_JSON) {
    throw new Error("FIREBASE_SERVICE_ACCOUNT_JSON is not configured in Supabase Edge Function secrets.");
  }
  if (!/^[A-Za-z0-9_]+$/.test(DATASET_ID) || !/^[A-Za-z0-9_]+$/.test(TABLE_ID)) {
    throw new Error("Crashlytics BigQuery dataset/table configuration is invalid.");
  }

  const serviceAccount = JSON.parse(FIREBASE_SERVICE_ACCOUNT_JSON);
  const projectId = String(serviceAccount.project_id ?? "");
  if (projectId !== "proearn-6acdd") {
    throw new Error("Configured Firebase service account does not belong to ProSN's Firebase project.");
  }

  const token = await getBigQueryAccessToken(serviceAccount);
  const table = projectId + "." + DATASET_ID + "." + TABLE_ID;
  const tick = String.fromCharCode(96);
  const query = [
    "SELECT",
    "  event_id,",
    "  IFNULL(issue_id, '') AS issue_id,",
    "  IFNULL(error_type, 'OTHER') AS event_type,",
    "  COALESCE((SELECT exception.type FROM UNNEST(exceptions) AS exception WHERE exception.type IS NOT NULL LIMIT 1), IFNULL(error_type, 'Crashlytics event')) AS title,",
    "  COALESCE((SELECT exception.exception_message FROM UNNEST(exceptions) AS exception WHERE exception.exception_message IS NOT NULL LIMIT 1), (SELECT exception.type FROM UNNEST(exceptions) AS exception WHERE exception.type IS NOT NULL LIMIT 1), IFNULL(error_type, '')) AS message,",
    "  FORMAT_TIMESTAMP('%Y-%m-%dT%H:%M:%E3SZ', event_timestamp, 'UTC') AS event_timestamp,",
    "  IFNULL(application.display_version, '') AS app_version,",
    "  IFNULL(application.build_version, '') AS build_version,",
    "  IFNULL(platform, 'ANDROID') AS platform,",
    "  IFNULL(device.manufacturer, '') AS device_manufacturer,",
    "  IFNULL(device.model, '') AS device_model,",
    "  IFNULL(operating_system.display_version, '') AS os_version,",
    "  IFNULL(process_state, '') AS process_state,",
    "  IFNULL(installation_uuid, '') AS installation_uuid,",
    "  IFNULL(user.id, '') AS user_id,",
    "  TO_JSON_STRING(STRUCT(exceptions AS exceptions, threads AS threads, logs AS logs, blame_frame AS blame_frame, custom_keys AS custom_keys)) AS stack_trace",
    "FROM " + tick + table + tick,
    "WHERE event_timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 365 DAY)",
    "  AND bundle_identifier = '" + APP_PACKAGE + "'",
    "ORDER BY event_timestamp DESC",
    "LIMIT 2000",
  ].join("\n");

  const response = await fetch(
    "https://bigquery.googleapis.com/bigquery/v2/projects/" + projectId + "/queries",
    {
      method: "POST",
      headers: {
        Authorization: "Bearer " + token,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ query, useLegacySql: false, maxResults: 2000, timeoutMs: 25000 }),
    },
  );
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    const reason = payload.error?.message ?? "BigQuery returned HTTP " + response.status;
    if (String(reason).toLowerCase().includes("not found")) {
      throw new Error("Crashlytics BigQuery table not found (" + DATASET_ID + "." + TABLE_ID + "). Link Crashlytics to BigQuery in Firebase Settings > Integrations first.");
    }
    if (String(reason).toLowerCase().includes("permission")) {
      throw new Error("The Firebase service account needs BigQuery Job User and BigQuery Data Viewer access, and Crashlytics export must be linked.");
    }
    throw new Error(reason);
  }
  if (payload.jobComplete === false) {
    throw new Error("Crashlytics sync query is still running. Please retry shortly.");
  }
  return unwrapBigQueryRows(payload);
}

async function listEvents() {
  const { data, error, count } = await admin.from("crashlytics_events")
    .select(
      "event_id,issue_id,event_type,title,message,stack_trace,app_version,build_version,platform,device_manufacturer,device_model,os_version,process_state,installation_uuid,user_id,event_timestamp,synced_at",
      { count: "exact" },
    )
    .eq("is_deleted", false)
    .order("event_timestamp", { ascending: false })
    .limit(2000);
  if (error) throw error;

  const events = data ?? [];
  const counts = { fatal: 0, anr: 0, nonFatal: 0, other: 0 };
  for (const item of events) {
    const type = String(item.event_type ?? "").toUpperCase();
    if (type === "FATAL") counts.fatal += 1;
    else if (type === "ANR") counts.anr += 1;
    else if (type === "NON_FATAL") counts.nonFatal += 1;
    else counts.other += 1;
  }
  return {
    events,
    total: count ?? events.length,
    counts,
    lastSyncedAt: events[0]?.synced_at ?? null,
  };
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);
  if (!SUPABASE_URL || !SERVICE_ROLE_KEY) {
    return json({ error: "Crashlytics dashboard backend is not configured." }, 503);
  }

  let caller;
  try {
    caller = await verifyFirebaseRequest(request, { requireEmailVerified: true });
  } catch (error) {
    if (error instanceof FirebaseRequestAuthError) return json({ error: error.message }, 401);
    console.error("admin-crashlytics Firebase verifier failed", error);
    return json({ error: "Authentication service is unavailable." }, 503);
  }

  if (!caller.email) return json({ error: "Admin email is required." }, 401);
  const { data: adminRow, error: adminError } = await admin.from("admins")
    .select("email")
    .ilike("email", caller.email.trim().toLowerCase())
    .maybeSingle();
  if (adminError || !adminRow) return json({ error: "Admin access required." }, 403);

  const body = await request.json().catch(() => ({}));
  const action = String(body.action ?? "list");

  try {
    if (action === "list") {
      return json({ success: true, ...(await listEvents()) });
    }

    if (action === "sync") {
      const sourceRows = await fetchCrashlyticsRows();
      const { data: deleted, error: deletedError } = await admin
        .from("crashlytics_event_deletions").select("event_id");
      if (deletedError) throw deletedError;
      const deletedIds = new Set((deleted ?? []).map((row: any) => String(row.event_id)));

      const rows = sourceRows
        .filter((row) => typeof row.event_id === "string" && !deletedIds.has(String(row.event_id)))
        .map((row) => ({
          event_id: String(row.event_id),
          issue_id: String(row.issue_id ?? ""),
          event_type: String(row.event_type ?? "OTHER").toUpperCase(),
          title: String(row.title ?? "Crashlytics event"),
          message: String(row.message ?? ""),
          stack_trace: String(row.stack_trace ?? ""),
          app_version: String(row.app_version ?? ""),
          build_version: String(row.build_version ?? ""),
          platform: String(row.platform ?? "ANDROID"),
          device_manufacturer: String(row.device_manufacturer ?? ""),
          device_model: String(row.device_model ?? ""),
          os_version: String(row.os_version ?? ""),
          process_state: String(row.process_state ?? ""),
          installation_uuid: String(row.installation_uuid ?? ""),
          user_id: String(row.user_id ?? ""),
          event_timestamp: row.event_timestamp,
          synced_at: new Date().toISOString(),
          raw_event: row,
        }));

      if (rows.length) {
        const { error: upsertError } = await admin.from("crashlytics_events")
          .upsert(rows, { onConflict: "event_id", ignoreDuplicates: true });
        if (upsertError) throw upsertError;
      }
      return json({ success: true, synced: rows.length, ...(await listEvents()) });
    }

    if (action === "delete") {
      const ids = Array.isArray(body.eventIds)
        ? [...new Set(body.eventIds.filter((value: unknown) =>
            typeof value === "string" && value.length > 0 && value.length <= 200))]
        : [];
      if (!ids.length || ids.length > 200) {
        return json({ error: "Select between 1 and 200 events to delete." }, 400);
      }
      const tombstones = ids.map((event_id) => ({
        event_id,
        deleted_by: caller.uid,
        deleted_at: new Date().toISOString(),
      }));
      const { error: tombstoneError } = await admin.from("crashlytics_event_deletions")
        .upsert(tombstones, { onConflict: "event_id" });
      if (tombstoneError) throw tombstoneError;
      const { error: updateError } = await admin.from("crashlytics_events")
        .update({
          is_deleted: true,
          deleted_at: new Date().toISOString(),
          deleted_by: caller.uid,
        })
        .in("event_id", ids);
      if (updateError) throw updateError;
      return json({ success: true, deleted: ids.length, ...(await listEvents()) });
    }

    return json({ error: "Unknown action." }, 400);
  } catch (error) {
    console.error("admin-crashlytics action failed", error);
    const message = error instanceof Error ? error.message : "Crashlytics operation failed.";
    return json({ error: message }, 502);
  }
});
