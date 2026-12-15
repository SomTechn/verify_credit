// Guarda o actualiza el contacto de un cliente de WhatsApp en los contactos de Google de la cuenta de la empresa
// (pedido de Somar 14-dic-2026: prestamosexpress2020@gmail.com, la cuenta del celular de WhatsApp Business).
// VerifyCredit → esta función → script de Google Apps Script publicado en esa cuenta (herramientas/contactos-google.gs).
//   POST { telefono, nombre } → { ok, configurado, accion: "creado" | "actualizado" }
// Solo usuarios activos con perfiles.ver_whatsapp. Desplegada con verify_jwt = true.
// La dirección del script y su clave se guardan en bot_config: gcontactos_url y gcontactos_token.
import { createClient } from "jsr:@supabase/supabase-js@2";

const ORIGENES = new Set(["https://verifycredit.vercel.app", "https://verifycredit-beta.vercel.app", "https://verifycredit-82pt.vercel.app"]);
const ORIGEN_PREVIA = /^https:\/\/verif[iy]credit-[a-z0-9-]+-somtecs-projects\.vercel\.app$/;
const corsDe = (req: Request) => {
  const o = req.headers.get("Origin") ?? "";
  return {
    "Access-Control-Allow-Origin": ORIGENES.has(o) || ORIGEN_PREVIA.test(o) ? o : "https://verifycredit.vercel.app",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
};
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

Deno.serve(async (req) => {
  const cors = corsDe(req);
  const res = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
    const { data: u } = await admin.auth.getUser(jwt);
    if (!u?.user) return res({ ok: false, error: "Sesión vencida: vuelva a entrar" }, 401);
    const { data: perfil } = await admin.from("perfiles").select("activo, ver_whatsapp").eq("id", u.user.id).maybeSingle();
    if (!perfil?.activo || !perfil.ver_whatsapp) return res({ ok: false, error: "Sin acceso a WhatsApp" }, 403);

    const b = await req.json().catch(() => ({}));
    const tel = String(b.telefono ?? "").replace(/\D/g, "");
    const nombre = String(b.nombre ?? "").replace(/\s+/g, " ").trim().slice(0, 80);
    if (tel.length < 8) return res({ ok: false, error: "Número no válido" }, 400);
    if (!nombre) return res({ ok: false, error: "Póngale nombre al cliente primero" }, 400);

    const { data: cfg } = await admin.from("bot_config").select("clave, valor").in("clave", ["gcontactos_url", "gcontactos_token"]);
    const url = cfg?.find((x) => x.clave === "gcontactos_url")?.valor, token = cfg?.find((x) => x.clave === "gcontactos_token")?.valor;
    if (!url || !token) return res({ ok: true, configurado: false });

    const r = await fetch(url, {
      method: "POST", redirect: "follow",
      headers: { "Content-Type": "text/plain;charset=utf-8" },
      body: JSON.stringify({ token, telefono: tel, nombre, nota: "Cliente de WhatsApp (VerifyCredit)" }),
    });
    const txt = await r.text();
    let j: { ok?: boolean; accion?: string; error?: string } = {};
    try { j = JSON.parse(txt); } catch { return res({ ok: false, configurado: true, error: "La cuenta de Google no respondió bien. Revise que el script esté publicado." }, 502); }
    if (!j.ok) return res({ ok: false, configurado: true, error: j.error || "Google no guardó el contacto" }, 502);
    return res({ ok: true, configurado: true, accion: j.accion });
  } catch (e) {
    return res({ ok: false, error: String((e as Error)?.message ?? e) }, 500);
  }
});
