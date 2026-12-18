// VerifyCredit · calidad de la atención por WhatsApp con IA (pedido de Somar 13-dic-2026).
// Califica cada caso de wa_casos leyendo la conversación: bot, asistente de crédito y asesor, por separado.
//   Reloj de la base (cron, cabecera x-control-secreto = bot_config.control_secreto): { accion: "lote" } → hasta 5 casos pendientes
//   Admin o gerencia (sesión de VerifyCredit):                                         { accion: "caso", id } → califica ese caso ahora
// A la IA no se le mandan teléfonos, identidades ni nombres del personal: solo roles (Bot, Asistente, Asesor) y el texto, con los números largos tapados.
// Desplegada con verify_jwt = false (la autenticación se hace aquí). Secreto necesario: ANTHROPIC_API_KEY (ya lo usa Asígname).
import { createClient } from "jsr:@supabase/supabase-js@2";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const MODELO = Deno.env.get("WA_IA_MODELO") || "claude-haiku-5-5";
const TZ = "America/Tegucigalpa";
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
const hora = (s: string) => new Date(s).toLocaleString("es-HN", { timeZone: TZ, weekday: "short", day: "2-digit", month: "short", hour: "numeric", minute: "2-digit" });
// Tapa teléfonos, identidades, cuentas y correos
const tapar = (t: string) => t.replace(/[\w.+-]+@[\w-]+\.[\w.]+/g, "[correo]").replace(/\d[\d\s-]{5,}\d/g, "[número]");
const corto = (t: string, n: number) => (t.length > n ? t.slice(0, n) + "…" : t);

const CRITERIOS: [string, string][] = [
  ["saludo", "Saludo y presentación"],
  ["rapidez", "Rapidez y seguimiento (no dejar al cliente esperando)"],
  ["tono", "Cortesía y tono"],
  ["claridad", "Claridad y ortografía"],
  ["requisitos", "Pidió bien los requisitos"],
  ["dudas", "Respondió las dudas del cliente"],
  ["siguiente", "Dejó claro el siguiente paso"],
  ["cuidado", "No prometió lo que no debe (montos, aprobación)"],
];

const SISTEMA = `Usted evalúa la calidad de la atención por WhatsApp de una financiera de préstamos personales en Honduras (Más Pisto).
Proceso: un cliente nuevo escribe. En horario laboral (lunes a viernes 8:30 a. m. a 4:30 p. m., sábado 8:30 a. m. a 12:00 m.) lo atiende la Asistente de crédito; fuera de ese horario lo atiende el Bot. Ambos piden los requisitos y filtran: foto de la identidad por los dos lados; 1 comprobante de pago reciente (hasta 4) o los estados de cuenta de los últimos 2 meses; ciudad y sector o colonia donde vive; empresa donde trabaja. Al abrir la oficina la Asistente revisa lo que juntó el Bot. Cuando el cliente cumple, la Asistente lo pasa al Asesor, que confirma el monto y crea la solicitud. Ni el Bot ni la Asistente deben prometer montos ni aprobación. Se trata de "usted" al cliente.
Califique con justicia y con base solo en la conversación. No castigue a alguien por lo que no le tocaba hacer. Las demoras fuera del horario laboral no son culpa de las personas.
Escriba en español de Honduras, frases cortas, sin emojis.`;

const HERRAMIENTA = {
  name: "calificacion",
  description: "Calificación de la atención en esta conversación.",
  input_schema: {
    type: "object",
    properties: {
      puntaje: { type: "integer", description: "Calificación general de 0 a 100." },
      resumen: { type: "string", description: "2 a 3 líneas: cómo fue la atención y lo más importante a mejorar." },
      partes: {
        type: "object", description: "Solo para quienes participaron en la conversación.",
        properties: Object.fromEntries(["bot", "asistente", "asesor"].map((k) => [k, {
          type: "object", properties: { puntaje: { type: "integer", description: "0 a 100" }, comentario: { type: "string", description: "1 a 2 líneas" } }, required: ["puntaje", "comentario"],
        }])),
      },
      criterios: {
        type: "array", description: "Una nota por criterio (1 = muy mal, 5 = excelente). Omita los que no aplican.",
        items: { type: "object", properties: { k: { type: "string", enum: CRITERIOS.map((c) => c[0]) }, nota: { type: "integer", minimum: 1, maximum: 5 }, comentario: { type: "string" } }, required: ["k", "nota"] },
      },
      alertas: { type: "array", description: "Fallas graves que el gerente debe ver (por ejemplo: prometió un monto, trató mal al cliente, cliente sin respuesta).", items: { type: "string" } },
    },
    required: ["puntaje", "resumen", "criterios"],
  },
};

async function claude(usuario: string) {
  const key = Deno.env.get("ANTHROPIC_API_KEY");
  if (!key) throw new Error("Falta la clave de la API de Anthropic (ANTHROPIC_API_KEY)");
  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": key, "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({ model: MODELO, max_tokens: 2000, system: SISTEMA, messages: [{ role: "user", content: usuario }], tools: [HERRAMIENTA], tool_choice: { type: "tool", name: "calificacion" } }),
  });
  const d = await r.json();
  if (!r.ok) throw new Error("IA: " + (d?.error?.message || r.status));
  const b = (d.content || []).find((c: { type: string }) => c.type === "tool_use");
  if (!b) throw new Error("La IA no devolvió una calificación");
  return b.input as Record<string, unknown>;
}

const num = (v: unknown, a: number, b: number) => { const n = Math.round(Number(v)); return Number.isFinite(n) ? Math.min(b, Math.max(a, n)) : null; };

async function calificar(id: number) {
  // Sin la clave no se gasta un intento: el caso queda pendiente hasta que la pongan
  if (!Deno.env.get("ANTHROPIC_API_KEY")) throw new Error("Falta la clave de la API de Anthropic (ANTHROPIC_API_KEY)");
  const { data: k } = await sb.from("wa_casos").select("*").eq("id", id).single();
  if (!k) throw new Error("Caso no encontrado");
  await sb.from("wa_casos").update({ ia_intentos: (k.ia_intentos || 0) + 1 }).eq("id", id);
  // La conversación del caso: desde que escribió hasta el cierre (o hasta ahora), máximo 150 mensajes
  const hasta = k.cerrado_en ? new Date(new Date(k.cerrado_en).getTime() + 30 * 60e3).toISOString() : new Date().toISOString();
  const { data: ms } = await sb.from("wa_mensajes").select("autor, tipo, texto, enviado_en, enviado_por")
    .eq("telefono", k.telefono).eq("canal", "creditos").gte("enviado_en", k.inicio).lte("enviado_en", hasta).order("enviado_en").limit(150);
  const lista = ms || [];
  if (!lista.some((m) => m.autor !== "cliente")) throw new Error("Todavía nadie le ha respondido al cliente");
  const ids = [...new Set(lista.map((m) => m.enviado_por).filter(Boolean))] as string[];
  const { data: per } = ids.length ? await sb.from("perfiles").select("id, rol").in("id", ids) : { data: [] };
  const rolDe = (u: string | null) => {
    if (!u) return "Personal";
    if (u === k.asesor_id && k.revisado_en) return "Asesor";
    const r = (per || []).find((p) => p.id === u)?.rol;
    return r === "asistente" || u === k.revisado_por || u === k.humano_primera_por ? "Asistente" : r === "asesor" ? "Asesor" : "Personal";
  };
  const quien = new Set<string>();
  const lineas = lista.map((m) => {
    const q = m.autor === "cliente" ? "Cliente" : m.autor === "bot" ? "Bot" : rolDe(m.enviado_por);
    if (q === "Bot") quien.add("bot"); if (q === "Asistente") quien.add("asistente"); if (q === "Asesor") quien.add("asesor");
    const tx = m.texto ? corto(tapar(String(m.texto)).replace(/\s+/g, " ").trim(), 700) : `[${m.tipo === "image" ? "foto" : m.tipo === "document" ? "documento" : m.tipo === "audio" ? "audio" : m.tipo}]`;
    return `${hora(m.enviado_en)} | ${q}: ${tx}`;
  });
  const estado = k.cierre === "solicitud" ? "Se creó la solicitud de crédito" : k.resultado === "no_aplica" ? `Se marcó como No aplica (${k.motivo || "sin motivo"})`
    : k.resultado === "asesora" ? "Se pasó al asesor" : "Todavía no se pasa al asesor";
  const usuario = `Participaron: ${[...quien].map((x) => x === "bot" ? "Bot" : x === "asistente" ? "Asistente" : "Asesor").join(", ") || "—"}.
El cliente escribió ${k.fuera_horario ? "FUERA" : "DENTRO"} del horario laboral. Resultado: ${estado}.
Califique solo a quienes participaron (en "partes").

CONVERSACIÓN:
${lineas.join("\n")}`;
  const d = await claude(usuario);
  const partes: Record<string, { puntaje: number | null; comentario: string }> = {};
  const pIn = (d.partes || {}) as Record<string, { puntaje?: unknown; comentario?: unknown }>;
  for (const x of ["bot", "asistente", "asesor"]) if (quien.has(x) && pIn[x]) partes[x] = { puntaje: num(pIn[x].puntaje, 0, 100), comentario: corto(String(pIn[x].comentario ?? ""), 400) };
  const criterios = (Array.isArray(d.criterios) ? d.criterios : []).map((c: Record<string, unknown>) => ({ k: String(c.k), nota: num(c.nota, 1, 5), comentario: corto(String(c.comentario ?? ""), 300) }))
    .filter((c) => CRITERIOS.some((x) => x[0] === c.k) && c.nota != null);
  const alertas = (Array.isArray(d.alertas) ? d.alertas : []).map((a) => corto(String(a), 300)).slice(0, 5);
  const detalle = { partes, criterios, alertas, modelo: MODELO, mensajes: lista.length };
  await sb.from("wa_casos").update({ ia_puntaje: num(d.puntaje, 0, 100), ia_resumen: corto(String(d.resumen ?? ""), 800), ia_detalle: detalle, ia_en: new Date().toISOString(), ia_error: null }).eq("id", id);
  return { puntaje: num(d.puntaje, 0, 100) };
}

Deno.serve(async (req) => {
  const CORS = corsDe(req);
  const resp = (b: unknown, status = 200) => Response.json(b, { status, headers: CORS });
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return resp({ ok: false, error: "Método no permitido" }, 405);
  const body = await req.json().catch(() => ({}));
  const sec = req.headers.get("x-control-secreto");
  if (sec) {
    const { data } = await sb.from("bot_config").select("valor").eq("clave", "control_secreto").maybeSingle();
    if (!data?.valor || !iguales(sec, data.valor)) return resp({ ok: false, error: "no autorizado" }, 401);
    // Casos listos: cerrados, o pasados al asesor hace más de 12 h, o con más de 2 días; con alguna respuesta y sin calificar
    const hace12 = new Date(Date.now() - 12 * 3600e3).toISOString(), hace2d = new Date(Date.now() - 2 * 864e5).toISOString();
    if (!Deno.env.get("ANTHROPIC_API_KEY")) return resp({ ok: false, error: "Falta la clave de la API de Anthropic (ANTHROPIC_API_KEY)" });
    const { data: ks } = await sb.from("wa_casos").select("id").is("ia_en", null).lt("ia_intentos", 3).not("primera_resp_en", "is", null)
      .or(`cerrado_en.not.is.null,revisado_en.lt.${hace12},inicio.lt.${hace2d}`).order("inicio").limit(5);
    let n = 0;
    for (const x of ks || []) {
      try { await calificar(x.id); n++; } catch (e) {
        console.error("wa-calidad-ia", x.id, (e as Error).message);
        await sb.from("wa_casos").update({ ia_error: corto((e as Error).message, 300) }).eq("id", x.id);
      }
    }
    return resp({ ok: true, calificados: n });
  }
  const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: u } = await sb.auth.getUser(jwt);
  if (!u?.user) return resp({ ok: false, error: "Sesión no válida" }, 401);
  const { data: p } = await sb.from("perfiles").select("rol, activo, roles_extra").eq("id", u.user.id).maybeSingle();
  if (!p?.activo || !(p.rol === "admin" || (p.roles_extra || []).includes("gerente"))) return resp({ ok: false, error: "Solo el administrador o la gerencia" }, 403);
  if (body.accion !== "caso" || !body.id) return resp({ ok: false, error: "Acción no válida" }, 400);
  try {
    const r = await calificar(Number(body.id));
    return resp({ ok: true, ...r });
  } catch (e) {
    const m = (e as Error).message;
    console.error("wa-calidad-ia", m);
    await sb.from("wa_casos").update({ ia_error: corto(m, 300) }).eq("id", Number(body.id));
    return resp({ ok: false, error: /nadie le ha respondido|no encontrado|ANTHROPIC/.test(m) ? m : "No se pudo calificar ahora. Intente de nuevo más tarde." }, 400);
  }
});
