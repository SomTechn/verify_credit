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
// 19-dic-2026: en los números de cobro (canal 'cobro'), cada foto o PDF que manda el cliente se lee con IA. Si es un comprobante
// de pago, queda en Cobro → Pagos por postear con banco, fecha, monto, depositante y referencia (wa_comprobante_registrar).
// En el número de créditos no se lee nada (ahí el "comprobante de pago" es el de planilla del cliente nuevo).
// Secreto: ANTHROPIC_API_KEY (el mismo de wa-calidad-ia). Modelo: WA_COMPROBANTE_MODELO o claude-opus-5-5.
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
      return { bytes, tipo: tipo.split(";")[0].trim().toLowerCase() };
    } catch (e) {
      console.error("media", (e as Error).message);
    }
  }
  await sb.from("wa_mensajes").update({ media_estado: "error" }).eq("id", id);
  return null;
}

// ----- Comprobantes de pago en los números de cobro (19-dic-2026) -----
const MODELO_COMP = Deno.env.get("WA_COMPROBANTE_MODELO") || "claude-opus-5-5";
const IMAGENES = new Set(["image/jpeg", "image/png", "image/webp", "image/gif"]);
const BANCOS = ["BAC", "Ficohsa", "Atlántida", "Banpaís", "Banrural", "Occidente", "Davivienda", "Lafise", "Banhprovi", "Cuscatlán", "Promerica", "Azteca", "Tigo Money"];
const SISTEMA_COMP = `Usted revisa fotos y archivos que los clientes de una financiera de Honduras (Más Pisto) mandan por WhatsApp a su gestor de cobro.
Diga si es un comprobante de un pago o depósito hecho por el cliente: voucher o recibo de depósito en ventanilla o agente, captura de una transferencia
de banca en línea o app, o comprobante de Tigo Money. No lo es: una identidad, un recibo de planilla o de salario, un estado de cuenta, una foto de otra cosa.
Si lo es, copie los datos tal como se ven: banco (el que recibió el dinero; si no se ve, el que hizo la transferencia), fecha del pago, monto en lempiras,
nombre de quien depositó o transfirió, y número de referencia, autorización o transacción. Lo que no se vea, déjelo vacío (monto 0). No invente datos.
Bancos comunes: ${BANCOS.join(", ")}. Escriba el banco con uno de esos nombres si coincide.`;
const ESQUEMA_COMP = {
  type: "object",
  properties: {
    es_comprobante: { type: "boolean", description: "true si es un comprobante de pago o depósito" },
    banco: { type: "string", description: "Banco o billetera; vacío si no se ve" },
    fecha: { type: "string", description: "Fecha del pago en formato AAAA-MM-DD; vacío si no se ve" },
    monto: { type: "number", description: "Monto en lempiras; 0 si no se ve" },
    moneda: { type: "string", description: "HNL, USD u otra; vacío si no se ve" },
    depositante: { type: "string", description: "Nombre de quien depositó o transfirió; vacío si no se ve" },
    referencia: { type: "string", description: "Número de referencia, autorización o transacción; vacío si no se ve" },
    notas: { type: "string", description: "Algo que el gestor deba revisar (borroso, monto en dólares, fecha futura); vacío si nada" },
  },
  required: ["es_comprobante", "banco", "fecha", "monto", "moneda", "depositante", "referencia", "notas"],
  additionalProperties: false,
};
const b64 = (bytes: Uint8Array) => {
  let s = "";
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(s);
};
async function leerComprobante(id: number, bytes: Uint8Array, tipo: string) {
  try {
    const key = Deno.env.get("ANTHROPIC_API_KEY");
    if (!key) { console.error("comprobante: falta ANTHROPIC_API_KEY"); return; }
    const pdf = tipo === "application/pdf";
    if (!pdf && !IMAGENES.has(tipo)) return;
    if (bytes.length > (pdf ? 20 : 5) * 1024 * 1024) { console.error("comprobante: archivo muy grande para leer", id); return; }
    const { data: ya } = await sb.from("cobro_comprobantes").select("id").eq("mensaje_id", id).limit(1);
    if (ya?.length) return;
    const archivo = pdf
      ? { type: "document", source: { type: "base64", media_type: "application/pdf", data: b64(bytes) } }
      : { type: "image", source: { type: "base64", media_type: tipo, data: b64(bytes) } };
    const r = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: { "x-api-key": key, "anthropic-version": "2023-06-01", "content-type": "application/json" },
      body: JSON.stringify({
        model: MODELO_COMP, max_tokens: 4000, system: SISTEMA_COMP,
        output_config: { effort: "low", format: { type: "json_schema", schema: ESQUEMA_COMP } },
        messages: [{ role: "user", content: [archivo, { type: "text", text: "¿Es un comprobante de pago? Si lo es, copie sus datos." }] }],
      }),
    });
    if (!r.ok) { console.error("comprobante: IA", r.status, (await r.text()).slice(0, 300)); return; }
    const j = await r.json();
    if (j.stop_reason === "refusal" || j.stop_reason === "max_tokens") { console.error("comprobante: IA sin respuesta", j.stop_reason, id); return; }
    // deno-lint-ignore no-explicit-any
    const txt = (j.content ?? []).filter((c: any) => c.type === "text").map((c: any) => c.text).join("");
    const d = JSON.parse(txt);
    if (!d?.es_comprobante) return;
    const f = /^\d{4}-\d{2}-\d{2}$/.test(String(d.fecha ?? "")) ? d.fecha : null;
    const usd = /usd|dólar|dolar|\$/i.test(String(d.moneda ?? ""));
    const notas = [usd ? "El monto parece estar en dólares." : "", String(d.notas ?? "")].filter(Boolean).join(" ");
    const { error } = await sb.rpc("wa_comprobante_registrar", {
      p_mensaje: id, p_banco: String(d.banco ?? "").slice(0, 60), p_fecha: f,
      p_monto: Number(d.monto) > 0 && Number(d.monto) < 10_000_000 ? Number(d.monto) : null,
      p_depositante: String(d.depositante ?? "").slice(0, 120), p_referencia: String(d.referencia ?? "").slice(0, 60),
      p_notas: notas.slice(0, 300),
    });
    if (error) console.error("wa_comprobante_registrar", error.message);
  } catch (e) {
    console.error("comprobante", (e as Error).message);
  }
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
  if (esMedia && id) {
    const g = await guardarMedia(id as number, tel, d);
    // Número de cobro: si el cliente mandó una foto o un PDF reciente, se lee como posible comprobante (sin hacer esperar a BuilderBot)
    if (g && autor === "cliente" && (tipo === "image" || tipo === "document") && Date.now() - new Date(args.p_enviado_en).getTime() < 2 * 86400e3) {
      const { data: m } = await sb.from("wa_mensajes").select("canal").eq("id", id).maybeSingle();
      if (m?.canal === "cobro") {
        const tarea = leerComprobante(id as number, g.bytes, g.tipo);
        // deno-lint-ignore no-explicit-any
        const rt = (globalThis as any).EdgeRuntime;
        if (rt?.waitUntil) rt.waitUntil(tarea); else await tarea;
      }
    }
  }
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
