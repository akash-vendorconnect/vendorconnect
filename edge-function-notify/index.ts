// @ts-nocheck — Deno runtime; pure-logic section kept annotation-free for tests.
// ============================================================
// VendorConnect Edge Function: "notify" (v2.2 push alerts)
//
// Triggered by Supabase Database Webhooks on INSERT into:
//   * access_requests  -> push to Super Admin + Admins who may
//                         approve users (approve_users permission)
//   * delete_requests  -> push to Super Admin only
// Delivery: FCM HTTP v1 to tokens in public.device_tokens
// (registered by the Android app after Admin/Super Admin login).
//
// Secrets (Edge Functions -> Secrets):
//   FCM_SERVICE_ACCOUNT  full Firebase service-account JSON (one line)
//   WEBHOOK_SECRET       shared secret; webhook sends it as the
//                        x-webhook-secret header. Deploy with
//                        "Verify JWT" OFF and rely on this secret.
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are injected by Supabase.
// ============================================================

// === PURE LOGIC START (unit-tested by harness; keep annotation-free) ===
export function recipientRoles(table) {
  if (table === "access_requests") return ["super_admin", "admin"];
  if (table === "delete_requests") return ["super_admin"];
  return [];
}
export function adminMayApprove(permRow) {
  // No row = Access Studio default (Admin approve_users = on).
  return !permRow || permRow.allowed !== false;
}
export function pickRecipients(table, profiles, adminPermRow) {
  const roles = recipientRoles(table);
  return (profiles || []).filter((p) =>
    p.is_active && roles.includes(p.role) &&
    (p.role !== "admin" || adminMayApprove(adminPermRow))
  );
}
export function buildNotification(table, record, requesterName) {
  if (table === "access_requests") {
    const who = record.full_name || "Someone";
    const org = record.company ? " (" + record.company + ")" : "";
    return {
      title: "New Access Request",
      body: who + org + " requested access to VendorConnect. Tap to review.",
      target: "access_requests",
    };
  }
  if (table === "delete_requests") {
    const who = requesterName || "An Admin";
    return {
      title: "Delete Request Waiting",
      body: who + " requested to delete: " + (record.entity_label || "an item") +
        ". Tap to confirm or reject.",
      target: "delete_requests",
    };
  }
  return null;
}
export function isDeadToken(status, errorBody) {
  const text = JSON.stringify(errorBody || {});
  return status === 404 || /UNREGISTERED|registration-token-not-registered/i.test(text);
}
// === PURE LOGIC END ===

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const WEBHOOK_SECRET = Deno.env.get("WEBHOOK_SECRET") || "";

async function sb(path: string, init: RequestInit = {}) {
  const res = await fetch(SUPABASE_URL + "/rest/v1/" + path, {
    ...init,
    headers: {
      apikey: SERVICE_KEY,
      Authorization: "Bearer " + SERVICE_KEY,
      "Content-Type": "application/json",
      ...(init.headers || {}),
    },
  });
  if (!res.ok) throw new Error("Supabase " + res.status + ": " + (await res.text()));
  const text = await res.text();
  return text ? JSON.parse(text) : null;
}

/* ---- FCM OAuth2 (service-account JWT -> access token, cached) ---- */
let cachedToken: { value: string; expiresAt: number } | null = null;

function b64url(data: Uint8Array | string): string {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : data;
  let bin = "";
  bytes.forEach((b) => (bin += String.fromCharCode(b)));
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function fcmAccessToken(sa: any): Promise<string> {
  if (cachedToken && cachedToken.expiresAt > Date.now() + 60000) return cachedToken.value;
  const now = Math.floor(Date.now() / 1000);
  const header = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = b64url(JSON.stringify({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const unsigned = header + "." + claims;
  const pem = String(sa.private_key).replace(/\\n/g, "\n");
  const der = Uint8Array.from(
    atob(pem.replace(/-----[^-]+-----/g, "").replace(/\s/g, "")),
    (c) => c.charCodeAt(0),
  );
  const key = await crypto.subtle.importKey(
    "pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"],
  );
  const sig = new Uint8Array(
    await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned)),
  );
  const jwt = unsigned + "." + b64url(sig);
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt,
    }),
  });
  if (!res.ok) throw new Error("FCM auth " + res.status + ": " + (await res.text()));
  const data = await res.json();
  cachedToken = { value: data.access_token, expiresAt: Date.now() + (data.expires_in || 3600) * 1000 };
  return cachedToken.value;
}

async function sendPush(sa: any, accessToken: string, token: string, note: any) {
  const res = await fetch(
    "https://fcm.googleapis.com/v1/projects/" + sa.project_id + "/messages:send",
    {
      method: "POST",
      headers: {
        Authorization: "Bearer " + accessToken,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        message: {
          token,
          notification: { title: note.title, body: note.body },
          data: { target: note.target, title: note.title, body: note.body },
          android: {
            priority: "HIGH",
            notification: { channel_id: "vendorconnect_alerts" },
          },
        },
      }),
    },
  );
  const body = await res.json().catch(() => ({}));
  return { ok: res.ok, status: res.status, body };
}

Deno.serve(async (req: Request) => {
  const json = (obj: unknown, status = 200) =>
    new Response(JSON.stringify(obj), {
      status,
      headers: { "Content-Type": "application/json" },
    });
  try {
    if (WEBHOOK_SECRET && req.headers.get("x-webhook-secret") !== WEBHOOK_SECRET) {
      return json({ error: "unauthorized" }, 401);
    }
    const payload = await req.json().catch(() => null);
    const table = payload?.table;
    const record = payload?.record;
    if (payload?.type !== "INSERT" || !record || !recipientRoles(table).length) {
      return json({ skipped: true, reason: "not a notifiable insert" });
    }
    if (record.status && record.status !== "pending") {
      return json({ skipped: true, reason: "not pending" });
    }

    const profiles = await sb(
      "profiles?role=in.(super_admin,admin)&is_active=eq.true&select=id,role,is_active,full_name,email",
    );
    let adminPermRow = null;
    if (table === "access_requests") {
      const rows = await sb(
        "role_permissions?role=eq.admin&permission=eq.approve_users&select=allowed",
      ).catch(() => []);
      adminPermRow = rows && rows[0] ? rows[0] : null;
    }
    const recipients = pickRecipients(table, profiles, adminPermRow);
    if (!recipients.length) return json({ sent: 0, reason: "no recipients" });

    let requesterName = null;
    if (table === "delete_requests" && record.requested_by) {
      const rows = await sb(
        "profiles?id=eq." + record.requested_by + "&select=full_name,email",
      ).catch(() => []);
      if (rows && rows[0]) requesterName = rows[0].full_name || rows[0].email;
    }
    const note = buildNotification(table, record, requesterName);

    const ids = recipients.map((r: any) => r.id).join(",");
    const tokens = await sb(
      "device_tokens?user_id=in.(" + ids + ")&select=token,user_id",
    );
    if (!tokens || !tokens.length) {
      return json({ sent: 0, reason: "no registered devices", recipients: recipients.length });
    }

    const sa = JSON.parse(Deno.env.get("FCM_SERVICE_ACCOUNT") || "{}");
    if (!sa.project_id || !sa.client_email || !sa.private_key) {
      return json({ error: "FCM_SERVICE_ACCOUNT secret missing/invalid" }, 500);
    }
    const accessToken = await fcmAccessToken(sa);

    let sent = 0, pruned = 0;
    const failures: string[] = [];
    for (const row of tokens) {
      const r = await sendPush(sa, accessToken, row.token, note);
      if (r.ok) sent++;
      else if (isDeadToken(r.status, r.body)) {
        await sb("device_tokens?token=eq." + encodeURIComponent(row.token), {
          method: "DELETE",
          headers: { Prefer: "return=minimal" },
        }).catch(() => {});
        pruned++;
      } else failures.push(r.status + " " + JSON.stringify(r.body).slice(0, 200));
    }
    return json({ sent, pruned, failures, target: note.target });
  } catch (e) {
    return json({ error: String(e && (e as Error).message || e) }, 500);
  }
});
