// CRM WhatsApp, fase 3: acciones del asesor desde VerifyCredit.
//   { accion: "enviar", telefono, texto }  → manda el texto al cliente por el bot y toma la conversación
//   { accion: "tomar",  telefono }          → el bot deja de contestarle a ese número (lista negra de BuilderBot)
//   { accion: "soltar", telefono }          → el bot vuelve a atender ese número
//   { accion: "al_bot", telefono }          → el bot le manda al cliente su saludo con las preguntas del filtro y sigue la
//        conversación cuando el cliente conteste, solo en ese chat y por 24 h aunque el bot esté apagado (pedido de Somar 19-dic-2026)
//   { accion: "empleado_alta" | "empleado_baja", telefono } → solo admin: el bot deja de contestarle (o vuelve a contestarle)
//        a un número de empleado de la tabla wa_empleados (15-dic-2026)
//   { accion: "recordatorio", telefono, clave, plantilla, vars } → manda la plantilla de cobro aprobada por Meta y
//        registra la gestión "Recordatorio enviado" (botón Recordatorio del cobrador, 13-dic-2026)
//   { accion: "enviar", telefono, texto, proyecto } → bandeja de cobro: contesta desde ese número de cobro a quien ya le escribió (23-dic-2026)
//   (27-dic-2026) recordatorio: no sale a teléfonos en cobro_rec_excluidos (pidieron que no les escriban)
//   { accion: "recordatorio_prueba", telefono, plantilla, vars, numero_id? } → solo admin: prueba de la plantilla a cualquier número
//   { accion: "enviar_archivo", telefono, texto, mime, nombre, archivo (base64) } → (1-ene-2027) manda una imagen o un PDF hecho en
//        VerifyCredit (el plan de pagos) al chat de créditos: se guarda en wa-media, sale por el bot con su enlace y queda en el chat
// Usuarios con perfiles.ver_whatsapp (toda la bandeja) o gestores de cobro con el cliente (clave) en su cartera
// y ese teléfono entre los del cliente (función cobro_wa_permiso). Desplegada con verify_jwt = true.
// Cobro (con clave): sale del número de cobro asignado al usuario (wa_numeros uso cobro); el admin sin número sale desde el
// número del gestor de la cartera del cliente (rpc cobro_wa_proyecto_envio). Nunca desde el número de crédito (25-dic-2026).
// Sin número de cobro no se puede mandar desde cobro. La bandeja de créditos usa su número de siempre.
// Secreto necesario: BUILDERBOT_API_KEY (Supabase → Edge Functions → Secrets).
import { createClient } from "jsr:@supabase/supabase-js@2";

const PROYECTO = "177187f4-8b19-457d-8675-1eed9b3f09ff";   // número de pruebas 9243-1739 (créditos)
// Plantillas de cobro aprobadas por Meta: nombre → variables {{1}}..{{n}} en orden y texto para guardar en el chat
const PLANTILLAS: Record<string, { vars: string[]; texto: string; nombre: string }> = {
  // (25-dic-2026, Somar) tres momentos: el día que vence, los 3 días de gracia y en mora. Fecha y montos van en negrita en WhatsApp.
  recordatorio_vence_hoy: { vars: ["nombre", "gestor", "fecha_cuota", "saldo"], nombre: "vence hoy",
    texto: "Hola {{1}}, le saluda {{2}} de Más Pisto. Le recordamos que hoy {{3}} vence su cuota por L {{4}}. Si ya realizó su pago, puede enviarnos el comprobante por este medio. ¡Muchas gracias!" },
  recordatorio_dias_gracia: { vars: ["nombre", "gestor", "fecha_cuota", "saldo", "fecha_limite"], nombre: "días de gracia",
    texto: "Hola {{1}}, le saluda {{2}} de Más Pisto. Su cuota del {{3}} por L {{4}} aún está pendiente. Todavía está dentro de sus días de gracia: le recomendamos pagar a más tardar el {{5}} para evitar cargos moratorios. Si ya pagó, envíenos el comprobante por aquí." },
  recordatorio_en_mora: { vars: ["nombre", "gestor", "atraso", "saldo"], nombre: "en mora",
    texto: "Buen día {{1}}, le saluda {{2}} de Más Pisto. Le informamos que su préstamo se encuentra en mora, con {{3}} días de atraso y un saldo pendiente de L {{4}}. Queremos ayudarle a ponerse al día: ¿podemos acordar una fecha de pago?" },
};
const BB = "https://app.builderbot.cloud";
// Primer mensaje del bot para un chat que llegó con el bot apagado (igual al filtro de las instrucciones del bot)
const SALUDO_BOT = "¡Hola! 👋 Gracias por escribirnos. Soy el asistente virtual de Más Pisto.\n\n" +
  "Para ayudarle con su préstamo, por favor respóndanos estas preguntas:\n" +
  "1. ¿Cuál es su nombre completo?\n2. ¿En qué empresa trabaja y en qué puesto?\n3. ¿En qué colonia y ciudad vive?\n" +
  "4. ¿Cuánto recibe y cada cuánto le pagan (semanal, quincenal o mensual)?\n5. ¿Recibe su pago por transferencia o en efectivo?";
// CORS: solo las páginas de VerifyCredit en Vercel (producción, beta, el segundo proyecto y las vistas previas del equipo)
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

async function bb(metodo: string, ruta: string, cuerpo: unknown) {
  const clave = Deno.env.get("BUILDERBOT_API_KEY");
  if (!clave) throw new Error("Falta configurar la clave de API de BuilderBot (secreto BUILDERBOT_API_KEY)");
  const r = await fetch(BB + ruta, {
    method: metodo,
    headers: { "x-api-builderbot": clave, "Content-Type": "application/json" },
    body: JSON.stringify(cuerpo),
  });
  const txt = await r.text();
  if (!r.ok) throw new Error(`BuilderBot respondió ${r.status}: ${txt.slice(0, 200)}`);
  return txt;
}

// Proyecto de BuilderBot (número) de la bandeja de créditos: el de créditos o el de pruebas.
// Lo de cobro sale de la base (rpc cobro_wa_proyecto_envio), nunca de aquí.
type Num = { proyecto: string; gestor_id: string | null; uso: string };
function proyectoCreditos(ls: Num[]): string {
  return ls.find((x) => x.uso === "creditos" && !x.gestor_id)?.proyecto ?? PROYECTO;
}

async function tomar(tel: string, usuario: string, proyecto = PROYECTO) {
  await bb("POST", `/api/v1/manager/project/${proyecto}/blacklist`, { phones: [tel] });
  await admin.from("wa_conversaciones").update({ atendido_por: usuario, atendido_en: new Date().toISOString() }).eq("telefono", tel);
}

Deno.serve(async (req) => {
  const CORS = corsDe(req);
  const resp = (b: unknown, status = 200) => Response.json(b, { status, headers: CORS });
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return resp({ ok: false, error: "Método no permitido" }, 405);
  try {
    // Para que el envío sea rápido, las consultas que no dependen entre sí van al mismo tiempo (15-dic-2026)
    const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
    const [{ data: u }, body] = await Promise.all([admin.auth.getUser(jwt), req.json().catch(() => ({}))]);
    if (!u?.user) return resp({ ok: false, error: "Sesión no válida" }, 401);
    const accion = String(body.accion ?? "");
    let tel = String(body.telefono ?? "").replace(/\D/g, "");
    if (tel.length < 8) return resp({ ok: false, error: "Teléfono no válido" }, 400);
    if (tel.length === 8) tel = "504" + tel;
    const [{ data: perfil }, { data: numsAct }, { data: conv }] = await Promise.all([
      admin.from("perfiles").select("id, rol, ver_whatsapp, activo").eq("id", u.user.id).maybeSingle(),
      admin.from("wa_numeros").select("proyecto, gestor_id, uso").eq("activo", true),
      admin.from("wa_conversaciones").select("atendido_por, etapa").eq("telefono", tel).maybeSingle(),
    ]);
    if (!perfil || perfil.activo === false) return resp({ ok: false, error: "No tiene permiso para los chats de WhatsApp" }, 403);
    const clave = String(body.clave ?? "");
    // Prueba de las plantillas de cobro (solo admin, 14-dic-2026): manda la plantilla a cualquier número con datos de ejemplo.
    // No registra gestión ni toma la conversación. Sale del número de cobro elegido (numero_id) o del primero de cobro.
    if (accion === "recordatorio_prueba") {
      if (perfil.rol !== "admin") return resp({ ok: false, error: "Solo un administrador puede enviar pruebas" }, 403);
      const pl = PLANTILLAS[String(body.plantilla ?? "")];
      if (!pl) return resp({ ok: false, error: "Plantilla no válida" }, 400);
      const v = (body.vars ?? {}) as Record<string, unknown>;
      const vals = pl.vars.map((k) => String(v[k] ?? "").replace(/\s+/g, " ").trim().slice(0, 60));
      if (vals.some((x) => !x)) return resp({ ok: false, error: "Llene todos los datos de la plantilla" }, 400);
      const { data: nums } = await admin.from("wa_numeros").select("id, proyecto, numero, gestor_id, uso").eq("activo", true);
      // Solo números de cobro (25-dic-2026): las plantillas de cobro no existen en el número de crédito
      const n = (nums ?? []).filter((x) => x.uso === "cobro").find((x) => body.numero_id ? String(x.id) === String(body.numero_id) : true);
      if (!n) return resp({ ok: false, error: "No hay un número de WhatsApp de cobro activo para enviar la prueba" }, 400);
      try {
        await bb("POST", `/api/v2/${n.proyecto}/whatsapp-template`, {
          to: tel, templateName: String(body.plantilla), languageCode: "es",
          components: [{ type: "body", parameters: vals.map((text) => ({ type: "text", text })) }],
        });
      } catch (e) {
        console.error("plantilla prueba", (e as Error).message);
        return resp({ ok: false, error: `No se pudo enviar la prueba desde el ${n.numero}. Revise que Meta ya aprobó la plantilla para ese número.` }, 502);
      }
      return resp({ ok: true, numero: n.numero, texto: vals.reduce((t, x, i) => t.replace(`{{${i + 1}}}`, x), pl.texto) });
    }
    // Bandeja de cobro (23-dic-2026): contestar desde su número de cobro a quien ya le escribió, sea o no cliente de su lista
    const bandeja = accion === "enviar" && !clave && typeof body.proyecto === "string" && body.proyecto ? String(body.proyecto) : "";
    if (bandeja) {
      const usr = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: `Bearer ${jwt}` } } });
      const { data: ok } = await usr.rpc("cobro_wa_bandeja_ok", { p_tel: tel, p_proyecto: bandeja });
      if (ok !== true) return resp({ ok: false, error: "Este chat no es de su número de cobro" }, 403);
      const texto = String(body.texto ?? "").trim();
      if (!texto) return resp({ ok: false, error: "Escriba un mensaje" }, 400);
      if (texto.length > 4000) return resp({ ok: false, error: "El mensaje es demasiado largo" }, 400);
      await bb("POST", `/api/v2/${bandeja}/messages`, { messages: { content: texto }, number: tel, checkIfExists: false });
      const { data: id, error } = await admin.rpc("wa_guardar_envio", { p_tel: tel, p_texto: texto, p_usuario: perfil.id, p_proyecto: bandeja });
      if (error) console.error("wa_guardar_envio", error.message);
      return resp({ ok: true, id });
    }
    // Gestor de cobro: solo clientes de su cartera y teléfonos de ese cliente (se revisa con la sesión del usuario)
    if (!perfil.ver_whatsapp || accion === "recordatorio") {
      if (!clave) return resp({ ok: false, error: "No tiene permiso para los chats de WhatsApp" }, 403);
      const usr = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: `Bearer ${jwt}` } } });
      const { data: ok } = await usr.rpc("cobro_wa_permiso", { p_clave: clave, p_tel: tel });
      if (ok !== true) return resp({ ok: false, error: "Este cliente o teléfono no es de su cartera" }, 403);
    }
    const creditos = proyectoCreditos((numsAct ?? []) as Num[]);
    let proyecto: string = creditos;
    if (clave) {
      // Cobro (25-dic-2026): solo números de cobro. El número de crédito nunca manda ni toma chats desde la gestión de cobro.
      const usr = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: `Bearer ${jwt}` } } });
      const { data: pc } = await usr.rpc("cobro_wa_proyecto_envio", { p_clave: clave });
      const cobros = ((numsAct ?? []) as Num[]).filter((x) => x.uso === "cobro").map((x) => x.proyecto);
      if (!pc || pc === creditos || !cobros.includes(String(pc))) {
        return resp({ ok: false, error: perfil.rol === "admin"
          ? "El gestor de este cliente aún no tiene número de WhatsApp de cobro" : "Aún no tiene un número de WhatsApp de cobro asignado" }, 403);
      }
      proyecto = String(pc);
    }
    // Número propio de cobro: no tiene bot que conteste ni toma la conversación de créditos; el mensaje queda con canal 'cobro'.
    const propio = !!clave;

    if (accion === "recordatorio") {
      const pl = PLANTILLAS[String(body.plantilla ?? "")];
      if (!pl) return resp({ ok: false, error: "Plantilla no válida" }, 400);
      const v = (body.vars ?? {}) as Record<string, unknown>;
      const vals = pl.vars.map((k) => String(v[k] ?? "").replace(/\s+/g, " ").trim().slice(0, 60));
      if (vals.some((x) => !x)) return resp({ ok: false, error: "Faltan datos del cliente para la plantilla" }, 400);
      // (27-dic-2026) Quien pidió que no le escriban no recibe recordatorios hasta que lo vuelvan a incluir
      const { data: ex } = await admin.from("cobro_rec_excluidos").select("tel").eq("tel", tel.slice(-8)).maybeSingle();
      if (ex) return resp({ ok: false, error: "El cliente pidió que no le escriban. Se puede volver a incluir desde Recordatorios en Cobro." }, 409);
      try {
        await bb("POST", `/api/v2/${proyecto}/whatsapp-template`, {
          to: tel, templateName: String(body.plantilla), languageCode: "es",
          components: [{ type: "body", parameters: vals.map((text) => ({ type: "text", text })) }],
        });
      } catch (e) {
        console.error("plantilla", (e as Error).message);
        return resp({ ok: false, error: "No se pudo enviar el recordatorio. Revise que Meta ya aprobó la plantilla para este número." }, 502);
      }
      const texto = vals.reduce((t, x, i) => t.replace(`{{${i + 1}}}`, x), pl.texto);
      // El chat queda a nombre del gestor: si el cliente contesta, el bot no responde encima
      const { data: id, error } = await admin.rpc("wa_guardar_envio", { p_tel: tel, p_texto: texto, p_usuario: perfil.id, p_proyecto: proyecto });
      if (error) console.error("wa_guardar_envio", error.message);
      if (!propio && !conv?.atendido_por) await tomar(tel, perfil.id, proyecto).catch((e) => console.error("tomar", (e as Error).message));
      const usr = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: `Bearer ${jwt}` } } });
      const { data: g, error: eg } = await usr.rpc("cobro_gestion_guardar", { p_clave: clave, p_canal: "whatsapp", p_resultado: "recordatorio",
        p_comentario: `Recordatorio por WhatsApp (${pl.nombre})` });
      if (eg) console.error("cobro_gestion_guardar", eg.message);
      return resp({ ok: true, id, texto, gestion: g?.id ?? null });
    }

    // Números de empleados: el bot no les contesta (lista negra de BuilderBot del número de créditos)
    if (accion === "empleado_alta" || accion === "empleado_baja") {
      if (perfil.rol !== "admin") return resp({ ok: false, error: "Solo un administrador puede registrar números de empleados" }, 403);
      if (accion === "empleado_alta") await bb("POST", `/api/v1/manager/project/${proyecto}/blacklist`, { phones: [tel] });
      // Al quitarlo, el bot solo vuelve a contestarle si nadie tiene tomado el chat
      else if (!conv?.atendido_por) await bb("DELETE", `/api/v1/manager/project/${proyecto}/blacklist`, { phones: [tel] });
      return resp({ ok: true });
    }
    if (accion === "tomar") {
      await tomar(tel, perfil.id, proyecto);
      return resp({ ok: true });
    }
    if (accion === "soltar") {
      await bb("DELETE", `/api/v1/manager/project/${proyecto}/blacklist`, { phones: [tel] });
      await admin.from("wa_conversaciones").update({ atendido_por: null, atendido_en: null }).eq("telefono", tel);
      return resp({ ok: true });
    }
    if (accion === "al_bot") {
      if (clave) return resp({ ok: false, error: "Acción no válida" }, 400);
      if (conv?.atendido_por) return resp({ ok: false, error: "Este chat ya lo atiende un asesor. Devuélvalo al bot primero." }, 400);
      if (conv?.etapa === "no_aplica" || conv?.etapa === "cerrado") return resp({ ok: false, error: "Este chat está cerrado o marcado como No aplica" }, 400);
      // Por si el número quedó en la lista negra del bot (no falla si no estaba)
      await bb("DELETE", `/api/v1/manager/project/${proyecto}/blacklist`, { phones: [tel] }).catch((e) => console.error("al_bot lista", (e as Error).message));
      // El mensaje sale como del bot: la copia que devuelve BuilderBot por el webhook lo guarda en el chat con autor "bot"
      await bb("POST", `/api/v2/${proyecto}/messages`, { messages: { content: SALUDO_BOT }, number: tel, checkIfExists: false });
      // El bot atiende este chat 24 h aunque esté apagado para los demás (lo decide bot_decision en bot-cliente)
      const { error: ef } = await admin.rpc("bot_forzar_chat", { p_tel: tel });
      if (ef) console.error("bot_forzar_chat", ef.message);
      return resp({ ok: true, texto: SALUDO_BOT });
    }
    if (accion === "enviar_archivo") {
      if (clave) return resp({ ok: false, error: "Acción no válida" }, 400);
      const mime = String(body.mime ?? "");
      const ext = ({ "image/jpeg": "jpg", "image/png": "png", "application/pdf": "pdf" } as Record<string, string>)[mime];
      if (!ext) return resp({ ok: false, error: "Tipo de archivo no permitido" }, 400);
      const b64 = String(body.archivo ?? "");
      if (!b64) return resp({ ok: false, error: "Falta el archivo" }, 400);
      if (b64.length > 7_000_000) return resp({ ok: false, error: "El archivo es demasiado grande" }, 400);
      const bytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
      const texto = String(body.texto ?? "").trim().slice(0, 1000);
      const ruta = `${tel}/vc-${Date.now()}.${ext}`;
      const { error: eu } = await admin.storage.from("wa-media").upload(ruta, bytes, { contentType: mime, upsert: false });
      if (eu) throw new Error("subir archivo: " + eu.message);
      const { data: firm, error: ef } = await admin.storage.from("wa-media").createSignedUrl(ruta, 24 * 3600);
      if (ef || !firm?.signedUrl) throw new Error("enlace del archivo: " + (ef?.message ?? "sin enlace"));
      await Promise.all([
        conv?.atendido_por ? null : tomar(tel, perfil.id, proyecto).catch((e) => console.error("tomar", (e as Error).message)),
        bb("POST", `/api/v2/${proyecto}/messages`, { messages: { content: texto || " ", mediaUrl: firm.signedUrl }, number: tel, checkIfExists: false }),
      ]);
      // Queda en el chat como mensaje del asesor con su archivo, igual que wa_guardar_envio pero con tipo y archivo en una sola
      // escritura (el chat en tiempo real lo dibuja de una vez). La copia que devuelve el webhook no se duplica: mismo texto.
      const ahora = new Date().toISOString(), tipoM = ext === "pdf" ? "document" : "image";
      const { error: ec } = await admin.from("wa_conversaciones").upsert(
        { telefono: tel, ultimo_texto: texto || (tipoM === "image" ? "Imagen" : "Documento"), ultimo_autor: "asesor", ultimo_en: ahora, no_leidos: 0 }, { onConflict: "telefono" });
      if (ec) console.error("wa_conversaciones", ec.message);
      const { data: fila, error } = await admin.from("wa_mensajes").insert({ telefono: tel, autor: "asesor", tipo: tipoM, texto, enviado_en: ahora,
        enviado_por: perfil.id, canal: "creditos", proyecto, media_path: ruta, media_mime: mime, media_estado: "guardada" }).select("id").maybeSingle();
      if (error) console.error("wa_mensajes", error.message);
      return resp({ ok: true, id: fila?.id ?? null, media_path: ruta });
    }
    if (accion === "enviar") {
      const texto = String(body.texto ?? "").trim();
      if (!texto) return resp({ ok: false, error: "Escriba un mensaje" }, 400);
      if (texto.length > 4000) return resp({ ok: false, error: "El mensaje es demasiado largo" }, 400);
      // Quien contesta toma la conversación, para que el bot no responda encima (al mismo tiempo que se envía)
      await Promise.all([
        propio || conv?.atendido_por ? null : tomar(tel, perfil.id, proyecto).catch((e) => console.error("tomar", (e as Error).message)),
        bb("POST", `/api/v2/${proyecto}/messages`, { messages: { content: texto }, number: tel, checkIfExists: false }),
      ]);
      const { data: id, error } = await admin.rpc("wa_guardar_envio", { p_tel: tel, p_texto: texto, p_usuario: perfil.id, p_proyecto: proyecto });
      if (error) console.error("wa_guardar_envio", error.message);
      return resp({ ok: true, id });
    }
    return resp({ ok: false, error: "Acción no válida" }, 400);
  } catch (e) {
    console.error("wa-enviar", (e as Error).message);   // el detalle (p. ej. la respuesta de BuilderBot) queda en el log
    return resp({ ok: false, error: "No se pudo completar la acción en WhatsApp. Intente de nuevo." }, 502);
  }
});
