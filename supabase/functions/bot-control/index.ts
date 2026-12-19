// VerifyCredit · encender, apagar o programar el horario del bot de WhatsApp (créditos) — pedido de Somar 13-dic-2026.
//   Admin (sesión de VerifyCredit):  { accion: "guardar", modo: "encendido" | "apagado" | "horario", horario?, fuera? }
//                                    fuera = true: el horario es el laboral y el bot contesta solo FUERA de esas horas
//                                    { accion: "aplicar" }  → vuelve a mandar el estado a BuilderBot ahora
//   Reloj de la base (cron, cada minuto, cabecera x-control-secreto = bot_config.control_secreto): { accion: "aplicar" }
// Desde el 19-dic-2026 el bot NO se apaga con el silencio global de BuilderBot: en cada mensaje el bot consulta la función
// bot-cliente (regla SQL bot_decision, que usa bot_debe_responder) y calla si está apagado, salvo en los chats mandados «Al bot».
// Aquí solo se asegura que el silencio global quede quitado. Los mensajes siguen llegando a la bandeja de WhatsApp de VerifyCredit.
// Desplegada con verify_jwt = false (la autenticación se hace aquí). Secreto necesario: BUILDERBOT_API_KEY.
import { createClient } from "jsr:@supabase/supabase-js@2";

const PROYECTO = "177187f4-8b19-457d-8675-1eed9b3f09ff";   // número 9243-1739 (créditos)
const BB = "https://app.builderbot.cloud";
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
const iguales = (a: string, b: string) => {
  const x = new TextEncoder().encode(a), y = new TextEncoder().encode(b);
  let d = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) d |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return d === 0;
};
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

const DIAS = ["", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"];
const HORA = /^([01]\d|2[0-3]):[0-5]\d$/;
// deno-lint-ignore no-explicit-any
function limpiarHorario(h: any): Record<string, string[][]> {
  const out: Record<string, string[][]> = {};
  for (let d = 1; d <= 7; d++) {
    const ls = Array.isArray(h?.[String(d)]) ? h[String(d)] : [];
    const tr: string[][] = [];
    for (const t of ls.slice(0, 4)) {
      const a = String(t?.[0] ?? ""), b = String(t?.[1] ?? "");
      if (!HORA.test(a) || !HORA.test(b)) throw new Error(`Hora no válida el ${DIAS[d]}`);
      if (a >= b) throw new Error(`El ${DIAS[d]} la hora de inicio debe ser antes de la de fin. Para que el bot conteste de noche, ponga el horario de oficina y elija "Solo fuera de estas horas"`);
      tr.push([a, b]);
    }
    tr.sort((x, y) => x[0].localeCompare(y[0]));
    for (let i = 1; i < tr.length; i++) if (tr[i][0] < tr[i - 1][1]) throw new Error(`El ${DIAS[d]} hay horarios que se cruzan`);
    out[String(d)] = tr;
  }
  return out;
}
const resumen = (h: Record<string, string[][]>) =>
  [1, 2, 3, 4, 5, 6, 7].map((d) => `${DIAS[d]} ${h[String(d)].length ? h[String(d)].map((t) => t.join("-")).join(", ") : "—"}`).join("; ");

// Manda a BuilderBot el estado que corresponde ahora y lo anota
async function aplicar(por: string | null) {
  const { data: debe, error: e1 } = await admin.rpc("bot_debe_responder");
  if (e1) throw new Error(e1.message);
  const { data: c } = await admin.from("bot_control").select("aplicado, modo").eq("id", 1).single();
  const clave = Deno.env.get("BUILDERBOT_API_KEY");
  let error: string | null = null;
  try {
    if (!clave) throw new Error("Falta la clave de BuilderBot (BUILDERBOT_API_KEY)");
    const r = await fetch(`${BB}/api/v2/${PROYECTO}/mute`, {
      method: "POST", headers: { "x-api-builderbot": clave, "Content-Type": "application/json" },
      // 19-dic-2026: el silencio global de BuilderBot ya no se usa (se perdía con cada cambio al bot y no deja atender
      // un chat suelto). Siempre se quita; si el bot contesta o no lo decide en cada mensaje la función bot-cliente.
      body: JSON.stringify({ flag: false }),
    });
    if (!r.ok) throw new Error(`BuilderBot respondió ${r.status}: ${(await r.text()).slice(0, 160)}`);
  } catch (e) {
    error = (e as Error).message;
    console.error("bot-control", error);
  }
  await admin.from("bot_control").update({ aplicado: error ? c?.aplicado ?? null : debe, aplicado_en: new Date().toISOString(), error }).eq("id", 1);
  // Los cambios automáticos del horario quedan en el historial (los del admin ya se anotaron al guardar)
  if (!error && !por && c?.aplicado != null && c.aplicado !== debe) {
    await admin.from("bot_control_historial").insert({ accion: debe ? "Bot encendido" : "Bot apagado", detalle: "Por el horario programado" });
  }
  return { responde: debe, error };
}

Deno.serve(async (req) => {
  const CORS = corsDe(req);
  const resp = (b: unknown, status = 200) => Response.json(b, { status, headers: CORS });
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return resp({ ok: false, error: "Método no permitido" }, 405);
  try {
    const body = await req.json().catch(() => ({}));
    const sec = req.headers.get("x-control-secreto");
    if (sec) {
      const { data } = await admin.from("bot_config").select("valor").eq("clave", "control_secreto").maybeSingle();
      if (!data?.valor || !iguales(sec, data.valor)) return resp({ ok: false, error: "no autorizado" }, 401);
      return resp({ ok: true, ...(await aplicar(null)) });
    }
    const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
    const { data: u } = await admin.auth.getUser(jwt);
    if (!u?.user) return resp({ ok: false, error: "Sesión no válida" }, 401);
    const { data: perfil } = await admin.from("perfiles").select("id, rol, activo").eq("id", u.user.id).maybeSingle();
    if (!perfil || perfil.activo === false || perfil.rol !== "admin") return resp({ ok: false, error: "Solo el administrador puede encender o apagar el bot" }, 403);

    if (body.accion === "guardar") {
      const modo = String(body.modo ?? "");
      if (!["encendido", "apagado", "horario"].includes(modo)) return resp({ ok: false, error: "Elija cómo debe estar el bot" }, 400);
      const { data: ant } = await admin.from("bot_control").select("modo, horario, fuera").eq("id", 1).single();
      const fuera = body.fuera == null ? !!ant?.fuera : body.fuera === true;
      let horario = ant?.horario ?? {};
      if (body.horario != null) {
        try { horario = limpiarHorario(body.horario); } catch (e) { return resp({ ok: false, error: (e as Error).message }, 400); }
      }
      if (modo === "horario" && !fuera && !Object.values(horario as Record<string, string[][]>).some((x) => x.length)) return resp({ ok: false, error: "Ponga al menos un día con horario" }, 400);
      await admin.from("bot_control").update({ modo, horario, fuera, actualizado_por: perfil.id, actualizado_en: new Date().toISOString() }).eq("id", 1);
      const cambioH = JSON.stringify(ant?.horario) !== JSON.stringify(horario);
      if (ant?.modo !== modo || (modo === "horario" && (cambioH || !!ant?.fuera !== fuera))) {
        await admin.from("bot_control_historial").insert({ por: perfil.id,
          accion: modo === "encendido" ? "Siempre encendido" : modo === "apagado" ? "Apagado" : fuera ? "Por horario: solo fuera del horario laboral" : "Por horario",
          detalle: modo === "horario" ? (fuera ? "Horario laboral (sin bot): " : "Con bot: ") + resumen(horario as Record<string, string[][]>) : null });
      }
      return resp({ ok: true, ...(await aplicar(perfil.id)) });
    }
    if (body.accion === "aplicar") return resp({ ok: true, ...(await aplicar(perfil.id)) });
    return resp({ ok: false, error: "Acción no válida" }, 400);
  } catch (e) {
    console.error("bot-control", (e as Error).message);
    return resp({ ok: false, error: "No se pudo cambiar el bot. Intente de nuevo." }, 502);
  }
});
