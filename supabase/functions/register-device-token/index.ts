import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });

  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  try {
    const authorization = req.headers.get("Authorization");
    if (!authorization?.startsWith("Bearer ")) {
      return json({ error: "Nedostaje prijavna sesija." }, 401);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

    const token = authorization.slice(7);
    const authClient = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: { user }, error: authError } = await authClient.auth.getUser(token);

    if (authError || !user) return json({ error: "Sesija nije važeća." }, 401);

    const body = await req.json();
    const fcmToken = typeof body.token === "string" ? body.token.trim() : "";
    if (fcmToken.length < 20 || fcmToken.length > 4096) {
      return json({ error: "Firebase token nije ispravan." }, 400);
    }

    const adminClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { error: upsertError } = await adminClient
      .from("device_tokens")
      .upsert({
        token: fcmToken,
        user_id: user.id,
        platform: "android",
        updated_at: new Date().toISOString(),
      }, { onConflict: "token" });

    if (upsertError) {
      console.error("device_tokens upsert failed:", upsertError);
      return json({ error: "Upis tokena nije uspio." }, 500);
    }

    return json({ success: true, user_id: user.id });
  } catch (error) {
    console.error("register-device-token error:", error);
    return json({ error: "Interna greška pri registraciji uređaja." }, 500);
  }
});
