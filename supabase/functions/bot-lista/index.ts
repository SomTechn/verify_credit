// VerifyCredit · lista de bloqueo del bot de créditos según la marca «No aplica» (pedido de Somar 31-dic-2026:
// "al marcar un chat como «No aplica», el número pasa a la lista de bloqueo del bot, y sale de ahí si le quitan la marca").
// La base anota cada cambio de etapa hacia o desde no_aplica en public.wa_bot_lista_cola (disparador wa_bot_lista) y llama
// aquí; el reloj (cron wa_bot_lista) reintenta lo que quedó pendiente. Para cada número de la cola se mira cómo está el chat AHORA:
//   - etapa no_aplica                               → se agrega a la lista negra de BuilderBot (si no está)
//   - otra etapa, sin nadie que lo atienda y no es
//     número de empleado                            → se quita de la lista negra (si está)
//   - otra etapa pero tomado por alguien o empleado → no se toca (sigue bloqueado como al tomarlo)
// Los números bloqueados siguen mandando sus mensajes a la bandeja de VerifyCredit; solo el bot deja de contestarles.
// Desplegada con verify_jwt = false: la autenticación es la cabecera x-control-secreto = bot_config.control_secreto.
// Secreto necesario: BUILDERBOT_API_KEY.
//   { accion: "procesar" }   → atiende la cola
//   { accion: "comparar" }   → cuántos chats «No aplica» faltan en la lista negra (no cambia nada)
import { createClient } from "jsr:@supabase/supabase-js@2";

const PROYECTO = "177187f4-8b19-457d-8675-1eed9b3f09ff";   // BuilderBot «Bot MP 2026» (créditos, 9665-8360)
const BB = "https://app.builderbot.cloud";
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const iguales = (a: string, b: string) => {
  const x = new TextEncoder().encode(a), y = new TextEncoder().encode(b);
  let d = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) d |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return d === 0;
};
const tel8 = (t: string) => t.replace(/\D/g, "").slice(-8);

async function bb(metodo: string, cuerpo?: unknown) {
  const clave = Deno.env.get("BUILDERBOT_API_KEY");
  if (!clave) throw new Error("Falta la clave de BuilderBot (BUILDERBOT_API_KEY)");
  const r = await fetch(`${BB}/api/v1/manager/project/${await proyecto()}/blacklist`, {
    method: metodo,
    headers: { "x-api-builderbot": clave, "Content-Type": "application/json" },
    body: cuerpo === undefined ? undefined : JSON.stringify(cuerpo),
  });
  const txt = await r.text();
  if (!r.ok) throw new Error(`BuilderBot respondió ${r.status}: ${txt.slice(0, 200)}`);
  return txt;
}
let _proy: string | null = null;
async function proyecto() {
  if (_proy) return _proy;
  const { data } = await admin.from("wa_numeros").select("proyecto").eq("activo", true).eq("uso", "creditos").is("gestor_id", null).limit(1);
  _proy = data?.[0]?.proyecto ?? PROYECTO;
  return _proy;
}
async function listaActual(): Promise<Set<string>> {
  const txt = await bb("GET");
  // deno-lint-ignore no-explicit-any
  let j: any = [];
  try { j = JSON.parse(txt); } catch { /* vacío */ }
  const ls = Array.isArray(j) ? j : Array.isArray(j?.blacklist?.phones) ? j.blacklist.phones : Array.isArray(j?.phones) ? j.phones : Array.isArray(j?.data) ? j.data : Array.isArray(j?.data?.phones) ? j.data.phones : null;
  if (!ls) throw new Error("No se pudo leer la lista negra de BuilderBot");
  // deno-lint-ignore no-explicit-any
  return new Set(ls.map((x: any) => String(typeof x === "string" ? x : x?.phone ?? x?.number ?? "")).filter(Boolean));
}

async function procesar() {
  const { data: cola, error } = await admin.from("wa_bot_lista_cola")
    .select("id, telefono").is("hecho_en", null).order("id").limit(1000);
  if (error) throw new Error(error.message);
  if (!cola?.length) return { agregados: 0, quitados: 0, pendientes: 0 };
  const tels = [...new Set(cola.map((c) => String(c.telefono)))];
  const convs: { telefono: string; etapa: string | null; atendido_por: string | null }[] = [];
  for (let i = 0; i < tels.length; i += 200) {
    const { data, error: ec } = await admin.from("wa_conversaciones").select("telefono, etapa, atendido_por").in("telefono", tels.slice(i, i + 200));
    if (ec) throw new Error(ec.message);
    convs.push(...(data ?? []));
  }
  const { data: emps } = await admin.from("wa_empleados").select("tel8");
  const empSet = new Set((emps ?? []).map((e) => String(e.tel8)));
  const conv = new Map(convs.map((c) => [String(c.telefono), c]));
  const lista = await listaActual();
  const agregar: string[] = [], quitar: string[] = [];
  for (const t of tels) {
    const c = conv.get(t);
    if (!c) continue;
    if (c.etapa === "no_aplica") { if (!lista.has(t)) agregar.push(t); }
    else if (!c.atendido_por && !empSet.has(tel8(t)) && lista.has(t)) quitar.push(t);
  }
  let err: string | null = null;
  try {
    for (let i = 0; i < agregar.length; i += 200) await bb("POST", { phones: agregar.slice(i, i + 200) });
    for (let i = 0; i < quitar.length; i += 200) await bb("DELETE", { phones: quitar.slice(i, i + 200) });
  } catch (e) { err = (e as Error).message; }
  const ids = cola.map((c) => c.id);
  for (let i = 0; i < ids.length; i += 200) {
    await admin.from("wa_bot_lista_cola")
      .update(err ? { intentos_error: err } : { hecho_en: new Date().toISOString(), intentos_error: null }).in("id", ids.slice(i, i + 200));
  }
  if (err) throw new Error(err);
  return { agregados: agregar.length, quitados: quitar.length, revisados: tels.length };
}

async function comparar() {
  const lista = await listaActual();
  const na: { telefono: string; atendido_por: string | null }[] = [];
  for (let desde = 0; ; desde += 1000) {
    const { data, error } = await admin.from("wa_conversaciones").select("telefono, atendido_por").eq("etapa", "no_aplica").range(desde, desde + 999);
    if (error) throw new Error(error.message);
    na.push(...(data ?? []));
    if (!data || data.length < 1000) break;
  }
  const faltan = na.filter((c) => !lista.has(String(c.telefono)));
  return { en_lista: lista.size, no_aplica: na.length, faltan: faltan.length, faltan_sin_tomar: faltan.filter((c) => !c.atendido_por).length };
}

Deno.serve(async (req) => {
  const resp = (b: unknown, status = 200) => Response.json(b, { status });
  if (req.method !== "POST") return resp({ ok: false, error: "Método no permitido" }, 405);
  try {
    const sec = req.headers.get("x-control-secreto") ?? "";
    const { data: cfg } = await admin.from("bot_config").select("valor").eq("clave", "control_secreto").maybeSingle();
    if (!cfg?.valor || !sec || !iguales(sec, String(cfg.valor))) return resp({ ok: false, error: "No autorizado" }, 401);
    const body = await req.json().catch(() => ({}));
    if (body.accion === "procesar") return resp({ ok: true, ...(await procesar()) });
    if (body.accion === "comparar") return resp({ ok: true, ...(await comparar()) });
    return resp({ ok: false, error: "Acción no válida" }, 400);
  } catch (e) {
    console.error("bot-lista", (e as Error).message);
    return resp({ ok: false, error: (e as Error).message }, 500);
  }
});
