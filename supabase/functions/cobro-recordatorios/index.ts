// Recordatorios de cobro por grupo y automáticos (27-dic-2026, pedido de Somar).
// La llama solo el reloj de la base (cron cada minuto, cabecera x-control-secreto = bot_config.control_secreto): { accion: "tick" }
// 1) Envío automático (si el admin lo encendió en Cobro): a la hora de cada grupo arma la cola de cada gestor con número
//    de cobro, con los mismos datos y reglas que el botón de la app (pagan hoy o con promesa hoy, en días de gracia, en mora).
// 2) Manda lo que hay en la cola (cobro_rec_cola), poco a poco: por_min mensajes por minuto y número, con pausas al azar de
//    2 a 5 segundos entre uno y otro, dentro del horario y sin pasar el tope del día (reglas en cobro_rec_tomar).
// Cada mensaje es la plantilla aprobada por Meta (UTILITY) desde el número de cobro del gestor; queda en el chat y como
// gestión «Recordatorio enviado». Desplegar con verify_jwt = false (la protege el secreto).
// Secreto necesario: BUILDERBOT_API_KEY.
import { createClient } from "jsr:@supabase/supabase-js@2";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const BB = "https://app.builderbot.cloud";
// Mismos textos que wa-enviar (para guardar en el chat lo que recibió el cliente)
const PLANTILLAS: Record<string, { vars: string[]; texto: string }> = {
  recordatorio_vence_hoy: { vars: ["nombre", "gestor", "fecha_cuota", "saldo"],
    texto: "Hola {{1}}, le saluda {{2}} de Más Pisto. Le recordamos que hoy {{3}} vence su cuota por L {{4}}. Si ya realizó su pago, puede enviarnos el comprobante por este medio. ¡Muchas gracias!" },
  recordatorio_dias_gracia: { vars: ["nombre", "gestor", "fecha_cuota", "saldo", "fecha_limite"],
    texto: "Hola {{1}}, le saluda {{2}} de Más Pisto. Su cuota del {{3}} por L {{4}} aún está pendiente. Todavía está dentro de sus días de gracia: le recomendamos pagar a más tardar el {{5}} para evitar cargos moratorios. Si ya pagó, envíenos el comprobante por aquí." },
  recordatorio_en_mora: { vars: ["nombre", "gestor", "atraso", "saldo"],
    texto: "Buen día {{1}}, le saluda {{2}} de Más Pisto. Le informamos que su préstamo se encuentra en mora, con {{3}} días de atraso y un saldo pendiente de L {{4}}. Queremos ayudarle a ponerse al día: ¿podemos acordar una fecha de pago?" },
};
const iguales = (a: string, b: string) => {
  if (a.length !== b.length) return false;
  let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
};
const espera = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function bb(ruta: string, cuerpo: unknown) {
  const clave = Deno.env.get("BUILDERBOT_API_KEY");
  if (!clave) throw new Error("Falta BUILDERBOT_API_KEY");
  const r = await fetch(BB + ruta, { method: "POST", headers: { "x-api-builderbot": clave, "Content-Type": "application/json" }, body: JSON.stringify(cuerpo) });
  const txt = await r.text();
  if (!r.ok) throw new Error(`BuilderBot ${r.status}: ${txt.slice(0, 160)}`);
  return txt;
}

// ----- Grupos (copia de la lógica de Cobro en la app: cbPrep y crgGrupo en modulos/cobro-recordatorios.js) -----
const GRACIA = 3;
const dias = (a: string, b: string) => Math.round((Date.parse(b + "T12:00:00Z") - Date.parse(a + "T12:00:00Z")) / 864e5);
const mas = (f: string, n: number) => new Date(Date.parse(f + "T12:00:00Z") + n * 864e5).toISOString().slice(0, 10);
const dmy = (f: string) => f ? `${f.slice(8, 10)}/${f.slice(5, 7)}/${f.slice(0, 4)}` : "";
const num2 = (n: number) => Number(n || 0).toLocaleString("es-HN", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const mod = (t: unknown) => String(t || "").trim().toUpperCase();
function primerNombre(n: string) {
  const part = new Set(["de", "del", "la", "las", "los", "y", "da", "dos"]);
  const p = String(n || "").trim().split(/\s+/).find((x) => !part.has(x.toLowerCase())) || "";
  return p ? p[0].toUpperCase() + p.slice(1).toLowerCase() : "";
}
type Q = { f: string; m: string; bt: number; cuenta: boolean; rp?: boolean };
// deno-lint-ignore no-explicit-any
function grupos(d: any) {
  const hoy: string = d.hoy, resCap = +(d.params?.res_cap ?? 5), prH: Record<string, { estado: string }> = {};
  for (const p of d.prom_hoy || []) prH[p.k] = p;
  const out: Record<string, unknown[]> = { hoy: [], gracia: [], mora: [] };
  for (const c of d.clientes || []) {
    const q: Q[] = (c.q || []).map((x: unknown[]) => ({ f: String(x[0]), m: String(x[1] || ""), bt: +(x[4] as number), cuenta: !!x[7] }));
    // deno-lint-ignore no-explicit-any
    const ps = (c.p || []).map((x: any[]) => ({ t: String(x[0] || ""), f: x[1], bal: +x[3], tot: +x[4] }));
    q.sort((a, b) => a.f < b.f ? -1 : a.f > b.f ? 1 : 0);
    // Préstamo viejo con saldo de capital pequeño cuando hay otro préstamo: no cuenta en el atraso (cbPrestResiduales)
    if (ps.length > 1 && ps.some((p: { bal: number }) => p.bal >= resCap)) {
      for (const p of ps) {
        if (!(p.bal < resCap) || !(p.tot > 0.004)) continue;
        let rest = p.tot; const sel: Q[] = [];
        for (const x of q) {
          if (x.rp || mod(x.m) !== mod(p.t) || (p.f && x.f < p.f) || x.bt > rest + 0.05) continue;
          sel.push(x); rest -= x.bt; if (rest <= 0.05) break;
        }
        if (sel.length && Math.abs(rest) <= 0.05) for (const x of sel) { x.rp = true; x.cuenta = false; }
      }
    }
    const qc = q.filter((x) => x.cuenta);
    if (!c.tel) continue;
    const vieja = qc.length ? qc.reduce((m, x) => x.f < m ? x.f : m, qc[0].f) : null;
    const dd = vieja ? Math.max(0, dias(vieja, hoy)) : null;
    const bt = qc.reduce((s, x) => s + (x.bt || 0), 0), res = q.filter((x) => !x.cuenta).reduce((s, x) => s + (x.bt || 0), 0);
    const hq = c.hq ? { ...c.hq } : null;
    if (hq?.est && d.fecha_cuotas === hoy) hq.pag = !qc.some((x) => x.f === hoy);
    const prHoy = prH[c.k];
    const deHoy = !!(hq && !hq.pag) || !!(prHoy && prHoy.estado !== "cumplida");
    const prFut = !!(c.pr && c.pr.fecha > hoy);
    const g = deHoy ? "hoy" : !qc.length || prFut ? null : dd! >= 1 && dd! <= GRACIA ? "gracia" : dd! > GRACIA ? "mora" : null;
    if (!g || !vieja || vieja > hoy) continue;   // sin cuota vencida no hay plantilla
    const plantilla = dd === 0 ? "recordatorio_vence_hoy" : dd! <= GRACIA ? "recordatorio_dias_gracia" : "recordatorio_en_mora";
    out[g].push({ k: c.k, nombre: c.nombre, cartera_id: c.cartera_id, tel: c.tel, plantilla,
      vars: { nombre: primerNombre(c.nombre), fecha_cuota: dmy(vieja), saldo: num2(bt || res), atraso: String(dd), fecha_limite: dmy(mas(vieja, GRACIA)) } });
  }
  return out;
}

async function armarAuto(): Promise<unknown> {
  const { data: pend } = await admin.rpc("cobro_rec_auto_pendientes");
  const gs: string[] = pend || [];
  if (!gs.length) return null;
  const { data: nums } = await admin.from("wa_numeros").select("proyecto, gestor_id").eq("activo", true).eq("uso", "cobro").not("gestor_id", "is", null);
  const resumen: Record<string, Record<string, unknown>> = {};
  for (const g of gs) {
    // Se marca la corrida antes de armar: si el reloj vuelve a llamar mientras tanto, no se arma dos veces
    const { data: nueva } = await admin.rpc("cobro_rec_corrida", { p_grupo: g, p_resumen: null });
    if (nueva !== true) continue;
    resumen[g] = {};
    for (const n of nums || []) {
      try {
        const { data: d, error } = await admin.rpc("cobro_rec_auto_datos", { p_gestor: n.gestor_id });
        if (error) throw error;
        const lista = grupos(d)[g];
        const { data: r, error: e2 } = await admin.rpc("cobro_rec_auto_encolar", { p_gestor: n.gestor_id, p_grupo: g, p_items: lista });
        if (e2) throw e2;
        resumen[g][n.gestor_id] = { encolados: r?.encolados ?? 0, omitidos: (r?.omitidos || []).length };
      } catch (e) {
        console.error("armar", g, n.gestor_id, (e as Error).message);
        resumen[g][n.gestor_id] = { error: (e as Error).message.slice(0, 160) };
      }
    }
    await admin.from("cobro_rec_corridas").update({ resumen: resumen[g] }).eq("fecha", (d0()).slice(0, 10)).eq("grupo", g);
  }
  return resumen;
}
const d0 = () => new Date().toLocaleDateString("en-CA", { timeZone: "America/Tegucigalpa" });

async function enviarNumero(proyecto: string) {
  const { data: items, error } = await admin.rpc("cobro_rec_tomar", { p_proyecto: proyecto });
  if (error) { console.error("tomar", error.message); return { enviados: 0, errores: 0 }; }
  let ok = 0, mal = 0;
  for (const [i, it] of (items || []).entries()) {
    if (i) await espera(2000 + Math.floor(Math.random() * 3000));
    const pl = PLANTILLAS[it.plantilla];
    const vals = pl.vars.map((k) => String(it.vars?.[k] ?? "").replace(/\s+/g, " ").trim().slice(0, 60));
    try {
      if (vals.some((x) => !x)) throw new Error("Faltan datos del cliente para la plantilla");
      await bb(`/api/v2/${proyecto}/whatsapp-template`, { to: it.tel, templateName: it.plantilla, languageCode: "es",
        components: [{ type: "body", parameters: vals.map((text) => ({ type: "text", text })) }] });
      const texto = vals.reduce((t, x, j) => t.replace(`{{${j + 1}}}`, x), pl.texto);
      const { error: eg } = await admin.rpc("wa_guardar_envio", { p_tel: it.tel, p_texto: texto, p_usuario: it.pedido_por ?? it.gestor_id, p_proyecto: proyecto });
      if (eg) console.error("wa_guardar_envio", eg.message);
      await admin.rpc("cobro_rec_marcar", { p_id: it.id, p_ok: true });
      ok++;
    } catch (e) {
      console.error("enviar", it.id, (e as Error).message);
      await admin.rpc("cobro_rec_marcar", { p_id: it.id, p_ok: false, p_error: /BuilderBot/.test((e as Error).message) ? "WhatsApp no aceptó el mensaje" : (e as Error).message });
      mal++;
    }
  }
  return { enviados: ok, errores: mal };
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return Response.json({ ok: false }, { status: 405 });
  const sec = req.headers.get("x-control-secreto") ?? "";
  const { data } = await admin.from("bot_config").select("valor").eq("clave", "control_secreto").maybeSingle();
  if (!sec || !data?.valor || !iguales(sec, data.valor)) return Response.json({ ok: false, error: "no autorizado" }, { status: 401 });
  try {
    const auto = await armarAuto();
    const { data: ps } = await admin.from("cobro_rec_cola").select("proyecto").eq("fecha", d0()).eq("estado", "pendiente");
    const proys = [...new Set((ps || []).map((x) => x.proyecto))];
    const envio = await Promise.all(proys.map(async (p) => [p, await enviarNumero(p)]));
    return Response.json({ ok: true, auto, envio: Object.fromEntries(envio) });
  } catch (e) {
    console.error("tick", (e as Error).message);
    return Response.json({ ok: false, error: (e as Error).message }, { status: 500 });
  }
});
