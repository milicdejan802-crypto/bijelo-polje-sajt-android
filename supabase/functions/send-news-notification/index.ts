import { createClient } from "npm:@supabase/supabase-js@2";

// Deploy trigger: explicit Bearer token validation.

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function jsonResponse(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function base64Url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function decodeBase64(value: string): Uint8Array {
  // Firebase secrets are accepted as a raw PEM, a JSON string, a complete
  // service-account JSON document, or a "private_key": "... " field.
  // Secret material is never included in diagnostics.
  let source = String(value ?? "").replace(/^\uFEFF/, "").trim();

  // Unwrap JSON-encoded string values (including escaped JSON documents).
  for (let i = 0; i < 2 && source.startsWith('"') && source.endsWith('"'); i++) {
    try {
      const decoded = JSON.parse(source);
      if (typeof decoded !== "string") break;
      source = decoded.trim();
    } catch {
      break;
    }
  }

  // If a full service-account document was supplied, extract private_key.
  if (source.startsWith("{")) {
    try {
      const parsed = JSON.parse(source);
      if (typeof parsed.private_key === "string") {
        source = parsed.private_key.trim();
      }
    } catch {
      // Continue with the field/PEM extraction below. This also handles
      // a copied single JSON property rather than a complete JSON document.
    }
  }

  // Handle a pasted JSON property such as "private_key": "-----BEGIN...".
  if (!source.includes("-----BEGIN PRIVATE KEY-----") && source.includes("private_key")) {
    const field = source.match(/["']?private_key["']?\s*:\s*"((?:\\.|[^"\\])*)"/s);
    if (field) {
      try {
        source = JSON.parse('"' + field[1] + '"').trim();
      } catch {
        // The PEM extraction below may still recover a complete key.
      }
    }
  }

  // Extract only the PEM block even if the dashboard value contains
  // surrounding labels, quotes, or other copied text.
  const beginMarker = "-----BEGIN PRIVATE KEY-----";
  const endMarker = "-----END PRIVATE KEY-----";
  const begin = source.indexOf(beginMarker);
  const finish = source.indexOf(endMarker);
  if (begin >= 0 && finish > begin) {
    source = source.slice(begin, finish + endMarker.length);
  }

  const normalized = source
    .replace(/\\r\\n/g, "\n")
    .replace(/\\n/g, "\n")
    .replace(/\\r/g, "\n")
    // Accept PEM labels even if copy/paste removed their leading dashes.
    .replace(/-*\s*BEGIN\s+(?:RSA\s+)?PRIVATE\s+KEY\s*-*/gi, "")
    .replace(/-*\s*END\s+(?:RSA\s+)?PRIVATE\s+KEY\s*-*/gi, "")
    .replace(/-----BEGIN [^-]+-----/g, "")
    .replace(/-----END [^-]+-----/g, "")
    .replace(/\s/g, "");

  const diagnostics = {
    length: value.length,
    trimmedLength: source.length,
    startsWithPem: value.includes("-----BEGIN"),
    containsJsonField: value.includes("private_key"),
    containsLiteralNewlineEscape: value.includes("\\n"),
    containsRealNewline: value.includes("\n"),
    firstCharacterCode: value.trim().charCodeAt(0) || null,
    normalizedLength: normalized.length,
    invalidCharacterPresent: normalized.length > 0 && !/^[A-Za-z0-9+/]*={0,2}$/.test(normalized),
  };

  if (!normalized || !/^[A-Za-z0-9+/]*={0,2}$/.test(normalized)) {
    console.error("FIREBASE_PRIVATE_KEY format diagnostic (secret hidden):", diagnostics);
    throw new Error("FIREBASE_PRIVATE_KEY nije prepoznat. Sigurna dijagnostika: " + JSON.stringify(diagnostics));
  }

  const padded = normalized + "=".repeat((4 - (normalized.length % 4)) % 4);
  try {
    const binary = atob(padded);
    return Uint8Array.from(binary, (char) => char.charCodeAt(0));
  } catch {
    throw new Error("FIREBASE_PRIVATE_KEY Base64 dekodiranje nije uspjelo (dužina sadržaja: " + normalized.length + ").");
  }
}

function readServiceAccount(raw: string) {
  let source = String(raw ?? "").replace(/^\\uFEFF/, "").trim();

  // Supabase secrets are sometimes pasted as a JSON document or as a
  // JSON-escaped string. Unwrap only the outer string; never log its contents.
  for (let i = 0; i < 2 && source.startsWith('"') && source.endsWith('"'); i++) {
    try {
      const decoded = JSON.parse(source);
      if (typeof decoded !== "string") break;
      source = decoded.trim();
    } catch {
      break;
    }
  }

  if (source.startsWith("{")) {
    try {
      const account = JSON.parse(source);
      if (account && typeof account === "object") {
        return {
          projectId: typeof account.project_id === "string" ? account.project_id.trim() : "",
          clientEmail: typeof account.client_email === "string" ? account.client_email.trim() : "",
          privateKey: typeof account.private_key === "string" ? account.private_key : "",
          isServiceAccount: account.type === "service_account",
        };
      }
    } catch {
      // A raw PEM or a copied private_key field is handled by decodeBase64.
    }
  }
  return { projectId: "", clientEmail: "", privateKey: source, isServiceAccount: false };
}

async function getGoogleAccessToken(clientEmail: string, privateKeyPem: string) {
  const now = Math.floor(Date.now() / 1000);
  const header = base64Url(new TextEncoder().encode(JSON.stringify({ alg: "RS256", typ: "JWT" })));
  const claims = base64Url(new TextEncoder().encode(JSON.stringify({
    iss: clientEmail,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  })));
  const unsigned = `${header}.${claims}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    decodeBase64(privateKeyPem),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = new Uint8Array(await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(unsigned),
  ));
  const assertion = `${unsigned}.${base64Url(signature)}`;
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  const result = await response.json();
  if (!response.ok || !result.access_token) {
    throw new Error("Google OAuth token request failed: " + JSON.stringify(result));
  }
  return result.access_token as string;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return jsonResponse({ error: "Method not allowed" }, 405);

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const authHeader = req.headers.get("Authorization");
    if (!authHeader?.startsWith("Bearer ")) {
      return jsonResponse({ error: "Prijava je obavezna: nedostaje Bearer token." }, 401);
    }

    // Validate the exact access token sent by the Flutter Supabase client.
    // This matches the working register-device-token function.
    const accessToken = authHeader.slice(7).trim();
    if (!accessToken) {
      return jsonResponse({ error: "Prijavna sesija je prazna." }, 401);
    }
    const callerClient = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: userData, error: userError } = await callerClient.auth.getUser(accessToken);
    if (userError || !userData.user) {
      console.error("send-news-notification auth failed:", userError?.message ?? "no user");
      return jsonResponse({ error: "Nevažeća ili istekla prijavna sesija." }, 401);
    }

    // Use service role for the profile lookup after the caller's JWT has
    // been validated. The anon client above does not carry the caller JWT
    // on PostgREST requests, so an RLS-protected profiles read can fail.
    const adminClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: profile, error: profileError } = await adminClient
      .from("profiles")
      .select("role, is_approved")
      .eq("id", userData.user.id)
      .maybeSingle();
    if (profileError) {
      console.error("send-news-notification profile lookup failed:", profileError.message);
      return jsonResponse({ error: "Nije moguće provjeriti korisnički profil." }, 500);
    }
    if (!profile || !["admin", "journalist"].includes(profile.role ?? "") || profile.is_approved !== true) {
      console.error("send-news-notification permission denied:", {
        user_id: userData.user.id,
        role: profile?.role ?? null,
        is_approved: profile?.is_approved ?? null,
      });
      return jsonResponse({ error: "Samo odobreni administrator ili novinar može slati obavještenja." }, 403);
    }

    const payload = await req.json();
    const newsId = String(payload.news_id ?? "").trim();
    const title = String(payload.title ?? "").trim();
    const body = String(payload.body ?? "").trim();
    if (!newsId || !title) return jsonResponse({ error: "Nedostaje ID ili naslov vijesti." }, 400);

    const configuredProjectId = Deno.env.get("FIREBASE_PROJECT_ID")?.trim() ?? "";
    const configuredClientEmail = (Deno.env.get("FIREBASE_CLIENT_EMAIL") ?? "")
      .replace(/^\\uFEFF/, "")
      .replace(/[\\s\\u200B-\\u200D\\u2060]/g, "")
      .replace(/^["']+|["']+$/g, "");
    const privateKeySecret = Deno.env.get("FIREBASE_PRIVATE_KEY") ?? "";
    if (!privateKeySecret.trim()) {
      return jsonResponse({ error: "Nedostaje FIREBASE_PRIVATE_KEY u Supabase Secrets." }, 500);
    }

    // If FIREBASE_PRIVATE_KEY contains the complete Firebase service-account
    // JSON, use project_id, client_email and private_key from that same file.
    // This prevents a stale/mismatched email secret from producing
    // Google's "invalid_grant: account not found" response.
    const account = readServiceAccount(privateKeySecret);
    const projectId = account.projectId || configuredProjectId;
    const normalizeEmail = (value: string) => value
      .replace(/^\\uFEFF/, "")
      .replace(/[\\s\\u200B-\\u200D\\u2060]/g, "")
      .replace(/^["']+|["']+$/g, "");
    const jsonEmail = normalizeEmail(account.clientEmail || "");
    const configuredEmail = normalizeEmail(configuredClientEmail);
    // This project has one known Firebase Admin service account. If the
    // dashboard/JSON value is unexpectedly truncated, use the verified
    // project identity rather than failing before the OAuth request.
    const expectedProjectEmail = "firebase-adminsdk-fbsvc@bijelo-polje-sajt-682f7.iam.gserviceaccount.com";
    const isGoogleServiceAccountEmail = (value: string) =>
      value.includes("@") && value.toLowerCase().endsWith(".iam.gserviceaccount.com");
    const clientEmail = isGoogleServiceAccountEmail(jsonEmail)
      ? jsonEmail
      : isGoogleServiceAccountEmail(configuredEmail)
        ? configuredEmail
        : projectId === "bijelo-polje-sajt-682f7"
          ? expectedProjectEmail
          : "";
    const clientEmailSource = isGoogleServiceAccountEmail(jsonEmail)
      ? "FIREBASE_PRIVATE_KEY_JSON"
      : isGoogleServiceAccountEmail(configuredEmail)
        ? "FIREBASE_CLIENT_EMAIL_SECRET"
        : "KNOWN_PROJECT_SERVICE_ACCOUNT";
    const privateKey = account.privateKey || privateKeySecret;

    if (!projectId || !clientEmail || !privateKey) {
      return jsonResponse({
        error: "Firebase konfiguracija nije potpuna. Potrebni su project_id, client_email i private_key iz istog service-account JSON dokumenta.",
        hasProjectId: Boolean(projectId),
        hasClientEmail: Boolean(clientEmail),
        hasPrivateKey: Boolean(privateKey),
        fullServiceAccountJsonDetected: account.isServiceAccount,
      }, 500);
    }
    if (!clientEmail.toLowerCase().endsWith(".iam.gserviceaccount.com") || !clientEmail.includes("@")) {
      // Safe diagnostics only: never return or log the secret value itself.
      return jsonResponse({
        error: "FIREBASE_CLIENT_EMAIL nije prepoznat kao Google service-account email.",
        diagnostic: {
          source: clientEmailSource,
          jsonEmailLength: jsonEmail.length,
          configuredEmailLength: configuredEmail.length,
          length: clientEmail.length,
          hasAtSign: clientEmail.includes("@"),
          hasGoogleServiceAccountDomain: clientEmail.toLowerCase().endsWith(".iam.gserviceaccount.com"),
          hasWhitespace: /\\s/.test(clientEmail),
          firstCharacterCode: clientEmail.charCodeAt(0) || null,
          lastCharacterCode: clientEmail.charCodeAt(clientEmail.length - 1) || null,
          fullServiceAccountJsonDetected: account.isServiceAccount,
        },
      }, 500);
    }

    const { data: devices, error: devicesError } = await adminClient
      .from("device_tokens").select("token");
    if (devicesError) throw devicesError;
    if (!devices?.length) return jsonResponse({ sent: 0, message: "Još nema registrovanih uređaja." });

    const googleAccessToken = await getGoogleAccessToken(clientEmail, privateKey);
    const results = await Promise.all(devices.map(async ({ token }: { token: string }) => {
      const response = await fetch(
        `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`,
        {
          method: "POST",
          headers: {
            Authorization: `Bearer ${googleAccessToken}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            message: {
              token,
              notification: { title, body: body || "Pročitajte novu vijest na portalu Bijelo Polje sajt." },
              data: { news_id: newsId },
              android: { priority: "HIGH" },
            },
          }),
        },
      );
      const result = await response.json().catch(() => ({}));
      if (!response.ok) {
        const errorText = JSON.stringify(result);
        if (errorText.includes("UNREGISTERED") || errorText.includes("NOT_FOUND")) {
          await adminClient.from("device_tokens").delete().eq("token", token);
        }
        // Return only safe FCM diagnostics. Never expose device registration tokens.
        return {
          ok: false,
          errorCode: result?.error?.status ?? null,
          errorMessage: result?.error?.message ?? errorText,
        };
      }
      // FCM acceptance is not proof of device display/delivery.
      return { ok: true, messageName: result?.name ?? null };
    }));

    const sent = results.filter((item) => item.ok).length;
    const failed = results.length - sent;
    console.log("send-news-notification FCM summary:", {
      sent,
      failed,
      total: results.length,
      results,
    });
    return jsonResponse({
      sent,
      failed,
      total: results.length,
      results,
      note: "sent znači da je FCM prihvatio poruku, ne potvrdu da ju je Android prikazao.",
    });
  } catch (error) {
    console.error("send-news-notification failed", error);
    return jsonResponse({ error: String(error) }, 500);
  }
});
