// Recibe los eventos del webhook de BuilderBot.
// 1) Guarda cada evento tal cual en wa_eventos.
// 2) Si es un mensaje (entrante o saliente), lo pasa a wa_conversaciones / wa_mensajes.
// 3) Si trae foto o archivo, lo descarga en ese momento (las URL vencen) y lo sube al bucket privado wa-media.
// Solo acepta llamadas con el encabezado x-webhook-token igual a bot_config.webhook_token.
// Desplegada con verify_jwt = false (la autenticación es el token).
// Body {"reprocesar": true} (con el mismo token) pasa a mensajes los eventos que aún no lo estén.
// 16-dic-2026: lo que WhatsApp Cloud no soporta (álbum de fotos, encuestas…: error 131051) llega de BuilderBot con el texto
// de relleno «Mmm, entiendo. Continúa.»; se guarda como nota del sistema (autor 'sistema') y no como mensaje del cliente.
// El nombre de WhatsApp solo se toma de mensajes del cliente (los del celular de la empresa llegan como «Unknown»).
// 19-dic-2026: Pagos por postear. En los bots de cobro, BuilderBot lee con su IA cada foto o PDF del cliente y manda aquí
// {"accion":"comprobante", telefono, banco, fecha, monto, depositante, referencia, cuenta...}; queda en Cobro → Pagos por postear
// (wa_comprobante_registrar). En el número de créditos no se configura (ahí el "comprobante" es el de planilla).
// 26-dic-2026: después de guardarlo, VerifyCredit vuelve a leer de la foto la cuenta y el banco que recibieron (revisarCuentaFoto).
// 29-dic-2026: las ubicaciones que manda el cliente se guardan (antes se descartaban por no traer texto). Ver textoUbicacion.
import { createClient } from "jsr:@supabase/supabase-js@2";

const sb = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

const MEDIA = new Set(["image", "document", "audio", "video", "sticker"]);
const EXT: Record<string, string> = {
  "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "application/pdf": "pdf",
  "audio/ogg": "ogg", "audio/mpeg": "mp3", "video/mp4": "mp4",
};

// Compara secretos sin filtrar por el tiempo de respuesta cuántos caracteres coinciden
const iguales = (a: string, b: string) => {
  const x = new TextEncoder().encode(a), y = new TextEncoder().encode(b);
  let d = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) d |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return d === 0;
};

// Solo se descargan archivos cuya URL (la que llega dentro del evento) sea de BuilderBot o de los servidores de WhatsApp/Meta.
// Si ese servidor redirige (p. ej. a su almacenamiento), se sigue solo hacia servidores públicos por https: nunca a una IP,
// a un puerto distinto ni a nombres internos. Las redirecciones se siguen a mano para poder revisar cada salto.
const HOSTS_MEDIA = [/^([a-z0-9-]+\.)*builderbot\.cloud$/, /^([a-z0-9-]+\.)*fbsbx\.com$/, /^([a-z0-9-]+\.)*whatsapp\.net$/, /^([a-z0-9-]+\.)*fbcdn\.net$/];
const MAX_MEDIA = 25 * 1024 * 1024;   // 25 MB
const urlPermitida = (u: string) => { try { const x = new URL(u); return x.protocol === "https:" && !x.port && HOSTS_MEDIA.some((r) => r.test(x.hostname)); } catch { return false; } };
const saltoPermitido = (u: string) => {
  try {
    const x = new URL(u), h = x.hostname;
    return x.protocol === "https:" && !x.port && h.includes(".") && !/^[\d.]+$/.test(h) && !h.includes(":") &&
      !/(^|\.)(localhost|local|internal|supabase\.co|supabase\.in)$/.test(h);
  } catch { return false; }
};
async function descargar(u: string): Promise<Response | null> {
  for (let i = 0; i < 4; i++) {
    const ok = i === 0 ? urlPermitida(u) : saltoPermitido(u);
    if (!ok) { console.error("media: servidor no permitido", new URL(u).hostname); return null; }
    const r = await fetch(u, { redirect: "manual" });
    if (r.status >= 300 && r.status < 400 && r.headers.get("location")) { u = new URL(r.headers.get("location")!, u).toString(); continue; }
    return r;
  }
  return null;
}

let tokenCache: { valor: string; hasta: number } | null = null;

async function tokenValido(): Promise<string | null> {
  if (tokenCache && tokenCache.hasta > Date.now()) return tokenCache.valor;
  const { data } = await sb.from("bot_config").select("valor").eq("clave", "webhook_token").maybeSingle();
  if (!data?.valor) return null;
  tokenCache = { valor: data.valor, hasta: Date.now() + 5 * 60 * 1000 };
  return data.valor;
}

const digitos = (s: unknown) => String(s ?? "").replace(/\D/g, "");

function fecha(ts: unknown): string {
  const n = Number(ts);
  if (!Number.isFinite(n) || n <= 0) return new Date().toISOString();
  return new Date(n < 1e12 ? n * 1000 : n).toISOString();
}

// deno-lint-ignore no-explicit-any
async function guardarMedia(id: number, tel: string, d: any) {
  const raw = d.raw ?? {};
  const info = d.fileData ?? raw[d.type] ?? {};
  const mime: string = info.mime_type ?? "";
  const urls = [d.urlTempFile, ...(Array.isArray(d.urlsTempsFiles) ? d.urlsTempsFiles : []), d.url, info.url]
    .filter((u) => typeof u === "string" && u.startsWith("https://"))
    .filter((u) => urlPermitida(u) || (console.error("media: servidor no permitido", u.split("/")[2]), false));
  for (const u of [...new Set(urls)]) {
    try {
      const r = await descargar(u);
      if (!r) continue;
      if (!r.ok) { console.error("media", r.status, u.split("?")[0]); continue; }
      if (Number(r.headers.get("content-length") || 0) > MAX_MEDIA) { console.error("media: archivo muy grande", u.split("?")[0]); continue; }
      const tipo = mime || r.headers.get("content-type") || "application/octet-stream";
      const ext = EXT[tipo.split(";")[0]] ?? (String(d.attachment?.[0] ?? "").split(".").pop() || "bin");
      const ruta = `${tel}/${id}.${ext}`;
      const bytes = new Uint8Array(await r.arrayBuffer());
      if (bytes.length > MAX_MEDIA) { console.error("media: archivo muy grande", u.split("?")[0]); continue; }
      const { error } = await sb.storage.from("wa-media").upload(ruta, bytes, { contentType: tipo, upsert: true });
      if (error) { console.error("upload", error.message); continue; }
      await sb.from("wa_mensajes").update({ media_path: ruta, media_mime: tipo, media_estado: "guardada" }).eq("id", id);
      return;
    } catch (e) {
      console.error("media", (e as Error).message);
    }
  }
  await sb.from("wa_mensajes").update({ media_estado: "error" }).eq("id", id);
}

// ----- Comprobantes de pago en los números de cobro (19-dic-2026) -----
// BuilderBot lee la foto o el PDF (flujos EVENTS.MEDIA con "interpretar imagen" y EVENTS.DOCUMENT con "analizar documento",
// paso de datos estructurados) y manda aquí, con el mismo token, un POST con accion "comprobante" y lo que leyó.
// No se responde nada al cliente. Si no es comprobante, no se guarda.
const txt = (v: unknown, n: number) => { const t = String(v ?? "").trim(); return !t || /^\{.*\}$/.test(t) ? "" : t.slice(0, n); };   // {var} sin llenar = vacío
const siEs = (v: unknown) => v === true || /^(true|s[ií]|1|yes)$/i.test(String(v ?? "").trim());
function fechaComp(v: unknown): string | null {
  const t = String(v ?? "").trim();
  if (/^\d{4}-\d{2}-\d{2}/.test(t)) return t.slice(0, 10);
  const sa = t.match(/^(\d{1,2})-(\d{1,2})$/);   // (26-dic-2026) MM-DD: comprobante sin año → el año más reciente que no quede a futuro
  if (sa) {
    const hoy = new Date(Date.now() - 6 * 3600_000).toISOString().slice(0, 10);   // hoy en Honduras
    const md = `${sa[1].padStart(2, "0")}-${sa[2].padStart(2, "0")}`;
    let y = Number(hoy.slice(0, 4));
    if (`${y}-${md}` > hoy) y--;
    return `${y}-${md}`;
  }
  const m = t.match(/^(\d{1,2})[\/.-](\d{1,2})[\/.-](\d{2,4})/);   // dd/mm/aaaa (así vienen en Honduras)
  if (!m) return null;
  const y = m[3].length === 2 ? "20" + m[3] : m[3];
  return `${y}-${m[2].padStart(2, "0")}-${m[1].padStart(2, "0")}`;
}
const montoComp = (v: unknown) => { const n = Number(String(v ?? "").replace(/[^\d.]/g, "")); return n > 0 && n < 10_000_000 ? n : null; };
// deno-lint-ignore no-explicit-any
async function comprobanteBuilderbot(p: any) {
  if (!siEs(p.es_comprobante ?? true)) return { ok: true, guardado: false, motivo: "no es comprobante" };
  const tel = digitos(p.telefono ?? p.from);
  if (tel.length < 8) return { ok: false, error: "falta el teléfono" };
  // El mensaje con la foto suele llegar primero por el webhook normal; se espera un poco para enlazarlo
  await new Promise((r) => setTimeout(r, 5000));
  const usd = /usd|d[óo]lar|\$/i.test(String(p.moneda ?? ""));
  const concepto = txt(p.concepto, 120);   // (26-dic-2026) Descripción/Comentario/Motivo que escribió quien pagó
  const notas = [usd ? "El monto parece estar en dólares." : "", concepto ? `Concepto: ${concepto}.` : "", txt(p.notas, 250)].filter(Boolean).join(" ");
  const { data, error } = await sb.rpc("wa_comprobante_registrar", {
    p_telefono: tel, p_proyecto: txt(p.projectId ?? p.proyecto, 80) || null,
    p_banco: txt(p.banco, 60), p_fecha: fechaComp(p.fecha), p_monto: montoComp(p.monto),
    p_depositante: txt(p.depositante, 120), p_referencia: txt(p.referencia, 60), p_notas: notas.slice(0, 300),
    p_cuenta: txt(p.cuenta, 40) || null,   // (25-dic-2026) cuenta que recibió: con ella la base sabe el banco de la empresa
  });
  if (error) { console.error("wa_comprobante_registrar", error.message); return { ok: false, error: "no se pudo guardar" }; }
  // (26-dic-2026) El banco y la cuenta se vuelven a leer de la foto misma, en segundo plano (ver revisarCuentaFoto)
  if (data) enSegundoPlano(revisarCuentaFoto(data as number));
  return { ok: true, guardado: !!data, id: data };
}

// deno-lint-ignore no-explicit-any
const enSegundoPlano = (p: Promise<unknown>) => { const rt = (globalThis as any).EdgeRuntime; const t = p.catch((e) => console.error("segundo plano", (e as Error).message)); if (rt?.waitUntil) rt.waitUntil(t); };

// ----- Banco y cuenta leídos de la foto (26-dic-2026, Somar: "ese pago es de ficohsa y lo detecto como bac") -----
// BuilderBot no le pasa la foto a su paso de datos: le pasa una descripción en texto que escribe otra IA. Si esa descripción no
// trae la cuenta destino (un comprobante de la app de Ficohsa no tiene logo ni nombre del banco), el paso de datos rellena con
// BAC y su cuenta. Aquí la IA de VerifyCredit (la misma clave de Anthropic de la calidad de atención) mira la foto guardada en
// wa-media y lee solo la cuenta que recibió y el banco destino. La cuenta de la foto, si es de Inversiones Chirinos, manda.
// Solo toca comprobantes pendientes; lo que cambia queda dicho en las notas.
const IA_COMPROBANTE = Deno.env.get("WA_IA_COMPROBANTE") || "claude-haiku-5-5";
const HERR_CUENTA = {
  name: "cuenta_destino",
  description: "Cuenta y banco que RECIBIERON el dinero en el comprobante",
  input_schema: {
    type: "object",
    properties: {
      es_comprobante: { type: "boolean", description: "true si la imagen es un comprobante de pago, depósito o transferencia" },
      cuenta_destino: { type: "string", description: "Dígitos de la cuenta que recibió el dinero (la de INVERSIONES CHIRINOS, 'Cuenta destino', 'Cuenta crédito', 'Se envió a', 'No. Cuenta' del depósito), tal como se ven, aunque parte esté oculta (solo los dígitos visibles). Nunca la cuenta de origen o débito. Vacío si no se ve." },
      banco_destino: { type: "string", description: "Banco de la cuenta que recibió, solo si el comprobante lo dice o lo muestra con su logo (por ejemplo 'Banco destino: BAC'). Vacío si no se ve: no lo adivines." },
      cuenta_origen: { type: "string", description: "Dígitos de la cuenta de origen o débito, solo para no confundirlas. Vacío si no se ve." },
    },
    required: ["es_comprobante", "cuenta_destino", "banco_destino"],
  },
};
const SIS_CUENTA = "Lees comprobantes de pago de Honduras enviados por WhatsApp. Tu única tarea es copiar la cuenta que RECIBIÓ el dinero y su banco. " +
  "Copia los dígitos exactamente como están impresos en la imagen; no completes ni inventes dígitos y no uses números de ningún otro lugar. " +
  "Si el banco destino no aparece escrito ni con logo, déjalo vacío.";

const soloDig = (s: unknown) => String(s ?? "").replace(/\D/g, "");
type Cta = { nombre: string; numero: string };
// Banco de la empresa al que pertenece una cuenta: completa, una dentro de la otra, o por los últimos 4 dígitos si es una sola
function bancoDeCuenta(c: string, ctas: Cta[]): Cta | null {
  if (c.length < 4) return null;
  const exacta = ctas.find((x) => x.numero === c || x.numero.endsWith(c) || c.endsWith(x.numero));
  if (exacta) return exacta;
  const por4 = ctas.filter((x) => x.numero.slice(-4) === c.slice(-4));
  return por4.length === 1 ? por4[0] : null;
}
const nombreBanco = (b: string) => { const t = b.toLowerCase(); return /ficohsa/.test(t) ? "Ficohsa" : /\bbac\b|credomatic/.test(t) ? "BAC" : /atl[aá]ntida/.test(t) ? "Atlántida" : /banpa[ií]s/.test(t) ? "Banpaís" : /banrural/.test(t) ? "Banrural" : b.trim().slice(0, 40); };

async function leerFotoIA(bytes: Uint8Array, mime: string) {
  const key = Deno.env.get("ANTHROPIC_API_KEY");
  if (!key) throw new Error("Falta ANTHROPIC_API_KEY");
  let b64 = ""; for (let i = 0; i < bytes.length; i += 0x8000) b64 += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  b64 = btoa(b64);
  const pdf = mime.startsWith("application/pdf");
  const bloque = pdf ? { type: "document", source: { type: "base64", media_type: "application/pdf", data: b64 } }
                     : { type: "image", source: { type: "base64", media_type: mime, data: b64 } };
  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": key, "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({ model: IA_COMPROBANTE, max_tokens: 400, system: SIS_CUENTA, tools: [HERR_CUENTA], tool_choice: { type: "tool", name: "cuenta_destino" },
      messages: [{ role: "user", content: [bloque, { type: "text", text: "Copia la cuenta que recibió el dinero y su banco." }] }] }),
  });
  const d = await r.json();
  if (!r.ok) throw new Error("IA: " + (d?.error?.message || r.status));
  const b = (d.content || []).find((c: { type: string }) => c.type === "tool_use");
  if (!b) throw new Error("La IA no devolvió la cuenta");
  return b.input as { es_comprobante?: boolean; cuenta_destino?: string; banco_destino?: string; cuenta_origen?: string };
}

// simular = true: solo dice lo que cambiaría
async function revisarCuentaFoto(id: number, simular = false) {
  let c = null;
  for (let i = 0; i < 5; i++) {   // la foto puede tardar unos segundos en quedar guardada en wa-media
    const { data } = await sb.from("cobro_comprobantes").select("id, banco, cuenta, notas, estado, mensaje_id, wa_mensajes(media_path, media_mime)").eq("id", id).maybeSingle();
    c = data;
    // deno-lint-ignore no-explicit-any
    if (!c || (c as any).wa_mensajes?.media_path || !c.mensaje_id) break;
    await new Promise((r) => setTimeout(r, 4000));
  }
  // deno-lint-ignore no-explicit-any
  const m = (c as any)?.wa_mensajes;
  if (!c || c.estado !== "pendiente" || !m?.media_path) return { id, revisado: false, motivo: !c ? "no existe" : c.estado !== "pendiente" ? "ya no está pendiente" : "sin foto guardada" };
  const mime = String(m.media_mime || "").split(";")[0];
  if (!/^image\/(jpeg|png|webp|gif)$/.test(mime) && mime !== "application/pdf") return { id, revisado: false, motivo: "tipo de archivo " + mime };
  const { data: f, error: e1 } = await sb.storage.from("wa-media").download(m.media_path);
  if (e1 || !f) return { id, revisado: false, motivo: "no se pudo abrir la foto" };
  const bytes = new Uint8Array(await f.arrayBuffer());
  if (bytes.length > 4_500_000) return { id, revisado: false, motivo: "foto muy grande" };
  const ia = await leerFotoIA(bytes, mime);
  const { data: cs } = await sb.from("cj_cuentas").select("nombre, numero_cuenta").eq("activa", true);
  const ctas: Cta[] = (cs || []).map((x) => ({ nombre: x.nombre, numero: soloDig(x.numero_cuenta) })).filter((x) => x.numero.length >= 4);
  const ctaFoto = soloDig(ia.cuenta_destino);
  const bancoFoto = nombreBanco(String(ia.banco_destino || ""));
  const deFoto = bancoDeCuenta(ctaFoto, ctas);
  const antes = { banco: c.banco as string | null, cuenta: c.cuenta as string | null };
  let banco = antes.banco, cuenta = antes.cuenta, nota = "";
  if (deFoto) {
    // La cuenta de la foto es de la empresa: esa manda
    if (deFoto.nombre !== antes.banco || (antes.cuenta && bancoDeCuenta(soloDig(antes.cuenta), ctas)?.nombre !== deFoto.nombre)) {
      banco = deFoto.nombre; cuenta = ctaFoto;
      nota = `Banco revisado con la foto: la cuenta que recibió termina en ${ctaFoto.slice(-4)} (${deFoto.nombre}); el bot había leído ${antes.banco || "sin banco"}${antes.cuenta ? " …" + soloDig(antes.cuenta).slice(-4) : ""}.`;
    }
  } else if (ctaFoto.length >= 4) {
    if (!antes.cuenta || soloDig(antes.cuenta).slice(-4) !== ctaFoto.slice(-4))
      nota = `En la foto la cuenta que recibió termina en ${ctaFoto.slice(-4)} y no es de Inversiones Chirinos. Revísela.`;
  } else if (bancoFoto && antes.banco && bancoFoto !== antes.banco) {
    banco = bancoFoto; cuenta = null;
    nota = `Banco revisado con la foto: dice ${bancoFoto}; el bot había leído ${antes.banco}. La foto no muestra la cuenta que recibió.`;
  } else if (!bancoFoto && antes.cuenta) {
    nota = "La foto no muestra la cuenta ni el banco que recibió: revise el banco con la foto.";
  }
  const cambia = banco !== antes.banco || cuenta !== antes.cuenta || (!!nota && !String(c.notas || "").includes(nota));
  if (cambia && !simular) {
    const notas = [String(c.notas || "").replace(/ ?La cuenta se leyó terminada en \d{4}; parece la de [^.]+ de Inversiones Chirinos\. Revísela con la foto\.| ?La cuenta que recibió \(terminada en \d{4}\) no es de Inversiones Chirinos\./g, "").trim(), nota].filter(Boolean).join(" ");
    await sb.from("cobro_comprobantes").update({ banco, cuenta, notas: notas.slice(0, 300) }).eq("id", id).eq("estado", "pendiente");
  }
  return { id, revisado: true, cambia, antes, despues: { banco, cuenta }, nota, foto: { cuenta: ctaFoto, banco: bancoFoto } };
}

// deno-lint-ignore no-explicit-any
function textoUbicacion(d: any): string {
  const loc = d?.raw?.location ?? {};
  const lat = Number(loc.latitude ?? d?.latitude), lng = Number(loc.longitude ?? d?.longitude);
  if (!Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 85 || Math.abs(lng) > 180 || (lat === 0 && lng === 0)) return "";
  const extra = [loc.name, loc.address].map((v) => String(v ?? "").replace(/\s+/g, " ").trim().slice(0, 150)).filter(Boolean);
  return [`Ubicación: ${lat.toFixed(6)}, ${lng.toFixed(6)}`, ...extra].join(" · ");
}

// deno-lint-ignore no-explicit-any
async function procesar(eventoId: number, payload: any, recibido?: string) {
  const ev = payload?.eventName;
  const d = payload?.data;
  if (!d || (ev !== "message.incoming" && ev !== "message.outgoing")) return;
  const tel = digitos(d.from);
  if (tel.length < 8) return;

  const saliente = ev === "message.outgoing";
  const raw = d.raw ?? {};
  const errs = Array.isArray(raw.errors) ? raw.errors : [];
  // deno-lint-ignore no-explicit-any
  const noSoportado = !saliente && d.fromMe !== true && (!!raw.unsupported || errs.some((e: any) => Number(e?.code) === 131051));
  const autor = saliente ? "bot" : noSoportado ? "sistema" : (d.fromMe === true ? "asesor" : "cliente");
  const tipo = saliente ? "text" : noSoportado ? "aviso" : String(d.type ?? d.contentType ?? "text");
  let texto: string = typeof d.body === "string" ? d.body : "";
  if (texto.startsWith("_event_")) texto = "";
  if (noSoportado) texto = raw.unsupported?.type === "album"
    ? "El cliente envió varias fotos juntas. Las fotos llegan aparte, justo abajo."
    : "El cliente envió un tipo de mensaje que WhatsApp no deja ver aquí (por ejemplo, una encuesta, un contacto o una ubicación en vivo). Revíselo en el celular.";
  if (!texto && raw[tipo]?.caption) texto = String(raw[tipo].caption);
  // (29-dic-2026) Ubicación que manda el cliente: no trae texto ni archivo y se descartaba. Se guarda como texto legible
  // "Ubicación: lat, lng · nombre · dirección"; VerifyCredit la dibuja como mapa (modulos/comun/wa-ubicacion.js).
  if (!noSoportado && tipo === "location") texto = textoUbicacion(d) || texto;
  const esMedia = MEDIA.has(tipo);
  if (!texto && !esMedia) return;

  // Un mensaje que mandó un asesor desde VerifyCredit (wa-enviar) vuelve como "saliente": no duplicarlo como del bot
  if (saliente && texto) {
    const desde = new Date(Date.now() - 5 * 60 * 1000).toISOString();
    const { data: ya } = await sb.from("wa_mensajes").select("id").eq("telefono", tel).eq("autor", "asesor")
      .eq("texto", texto).gte("enviado_en", desde).limit(1);
    if (ya?.length) return;
  }

  // 18-dic-2026: si la base está lenta y la llamada falla, se reintenta (antes el mensaje se perdía del panel).
  // Es seguro repetir: wa_guardar_mensaje no duplica un mensaje con el mismo wamid.
  const args = {
    p_tel: tel,
    p_nombre: autor === "cliente" ? String(d.pushName ?? d.name ?? "") : "",
    p_wamid: saliente ? "" : String(d.messageId ?? d.message_id ?? raw.id ?? ""),
    p_autor: autor,
    p_tipo: tipo,
    p_texto: texto,
    p_media_estado: esMedia ? "pendiente" : null,
    p_enviado_en: saliente ? (recibido ?? new Date().toISOString()) : fecha(d.timestamp ?? raw.timestamp),
    p_evento_id: eventoId,
    // De qué proyecto de BuilderBot (número) llegó: el de cobro no entra a la bandeja de créditos (18-dic-2026)
    p_proyecto: String(payload?.projectId ?? d.projectId ?? "") || null,
  };
  let id: unknown = null, error: { message: string } | null = null;
  for (const espera of [0, 2000, 6000]) {
    if (espera) await new Promise((r) => setTimeout(r, espera));
    ({ data: id, error } = await sb.rpc("wa_guardar_mensaje", args));
    if (!error) break;
  }
  if (error) { console.error("wa_guardar_mensaje", error.message); return; }
  if (esMedia && id) await guardarMedia(id as number, tel, d);
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("ok", { status: 200 });
  const esperado = await tokenValido();
  const recibido = req.headers.get("x-webhook-token") ?? "";
  if (!esperado || !iguales(recibido, esperado)) {
    return Response.json({ ok: false, error: "no autorizado" }, { status: 401 });
  }
  const texto = await req.text();
  // deno-lint-ignore no-explicit-any
  let payload: any;
  try {
    payload = JSON.parse(texto);
  } catch {
    payload = { raw: texto };
  }

  if (payload?.accion === "comprobante") return Response.json(await comprobanteBuilderbot(payload));
  // (26-dic-2026) Volver a leer de la foto el banco y la cuenta de comprobantes pendientes: {"accion":"releer_cuentas", ids?, simular?}
  if (payload?.accion === "releer_cuentas") {
    const pedidos = Array.isArray(payload.ids) ? payload.ids.map(Number).filter((n: number) => n > 0).slice(0, 50) : null;
    let q = sb.from("cobro_comprobantes").select("id").eq("estado", "pendiente").order("id").limit(50);
    if (pedidos) q = q.in("id", pedidos);
    const { data: ps } = await q;
    const res = [];
    for (const p of ps || []) {
      try { res.push(await revisarCuentaFoto(p.id, payload.simular === true)); }
      catch (e) { res.push({ id: p.id, revisado: false, motivo: (e as Error).message }); }
    }
    return Response.json({ ok: true, resultados: res });
  }

  if (payload?.reprocesar === true) {
    const { data: hechos } = await sb.from("wa_mensajes").select("evento_id").not("evento_id", "is", null);
    const ya = new Set((hechos ?? []).map((r) => r.evento_id));
    const { data: evs } = await sb.from("wa_eventos").select("id, payload, recibido_en").order("id");
    let n = 0;
    for (const e of evs ?? []) {
      if (ya.has(e.id)) continue;
      await procesar(e.id, e.payload, e.recibido_en);
      n++;
    }
    return Response.json({ ok: true, reprocesados: n });
  }

  const { data: fila, error } = await sb.from("wa_eventos").insert({ payload }).select("id").single();
  if (error) {
    console.error("insert wa_eventos", error.message);
    return Response.json({ ok: false }, { status: 500 });
  }
  // Responder rápido a BuilderBot; el resto sigue en segundo plano.
  // deno-lint-ignore no-explicit-any
  const rt = (globalThis as any).EdgeRuntime;
  const tarea = procesar(fila.id, payload).catch((e) => console.error("procesar", (e as Error).message));
  if (rt?.waitUntil) rt.waitUntil(tarea); else await tarea;
  return Response.json({ ok: true });
});
