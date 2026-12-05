// VerifyCredit · notificaciones push.
// - POST desde el trigger de la base (cabecera x-vc-secreto): decide a quién avisar y envía el push.
// - POST { clave:true }: devuelve la clave pública VAPID (la crea la primera vez).
// - POST { prueba:true } con la sesión del usuario: envía un aviso de prueba a sus dispositivos.
import webpush from 'npm:web-push@3.6.7';
import { createClient } from 'npm:@supabase/supabase-js@2.45.4';

const sb = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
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
// Compara secretos sin filtrar por el tiempo de respuesta cuántos caracteres coinciden
const iguales = (a: string, b: string) => {
  const x = new TextEncoder().encode(a), y = new TextEncoder().encode(b);
  let d = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) d |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return d === 0;
};

const TIPO: Record<string, string> = { nuevo: 'Nuevo', reingreso: 'Reingreso', refinanciamiento: 'Refinanciamiento', reestructuracion: 'Reestructuración', cambio_modalidad: 'Cambio de modalidad' };
const EST: Record<string, string> = { borrador: 'Borrador', en_analisis: 'En análisis', aprobada: 'Aprobada', denegada: 'Denegada',
  por_verificar: 'Por verificar', desembolso_pendiente: 'Desembolso pendiente', desembolsada: 'Desembolsada', rechazada_verificacion: 'Rechazada en verificación', desistida: 'Desistida' };

let cfg: Record<string, string> | null = null;
async function config() {
  if (cfg) return cfg;
  const { data, error } = await sb.rpc('push_config_get'); if (error) throw error;
  let c = (data || {}) as Record<string, string>;
  if (!c.publica || !c.privada) {
    const k = webpush.generateVAPIDKeys();
    const r = await sb.rpc('push_config_init', { p_publica: k.publicKey, p_privada: k.privateKey }); if (r.error) throw r.error;
    c = r.data as Record<string, string>;
  }
  webpush.setVapidDetails('https://edmvfqelxsxevpmxgbav.supabase.co', c.publica, c.privada);
  return (cfg = c);
}

type Meta = { origen?: string; actor?: string | null };
// Envía el aviso a los dispositivos de cada persona y lo guarda en el historial (una fila por persona, con fecha y hora)
async function enviar(ids: string[], msg: { title: string; body: string; id?: number; k?: string; voz?: string }, meta: Meta = {}) {
  ids = [...new Set(ids.filter(Boolean))];
  if (!ids.length) return 0;
  await config();
  const { data: subs, error } = await sb.from('push_subs').select('*').in('user_id', ids);
  if (error) throw error;
  const payload = JSON.stringify({ ...msg, tag: msg.k || (msg.id ? 'vc-' + msg.id : 'vc') });
  let ok = 0;
  const porUsuario: Record<string, { d: number; ok: number }> = {};
  ids.forEach((id) => (porUsuario[id] = { d: 0, ok: 0 }));
  await Promise.all((subs || []).map(async (s) => {
    const u = porUsuario[s.user_id]; if (u) u.d++;
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload, { TTL: 86400, urgency: 'high' });
      ok++; if (u) u.ok++;
    } catch (e) {
      const st = (e as { statusCode?: number }).statusCode;
      if (st === 404 || st === 410) await sb.from('push_subs').delete().eq('endpoint', s.endpoint);   // dispositivo dado de baja
      else console.error('push', st, (e as Error).message);
    }
  }));
  try {   // un fallo al guardar el historial nunca debe impedir el aviso
    const lote = crypto.randomUUID();
    const { error: eh } = await sb.from('push_historial').insert(ids.map((id) => ({
      lote, user_id: id, titulo: String(msg.title || '').slice(0, 120), cuerpo: String(msg.body || '').slice(0, 500),
      solicitud_id: Number(msg.id) > 0 ? Number(msg.id) : null, origen: meta.origen || 'solicitud', actor: meta.actor || null,
      dispositivos: porUsuario[id].d, entregados: porUsuario[id].ok })));
    if (eh) console.error('historial', eh.message);
  } catch (e) { console.error('historial', (e as Error).message); }
  return ok;
}

async function evento(ev: Record<string, any>) {
  const { data: perf } = await sb.from('perfiles').select('id, rol, avisos').eq('activo', true);
  const por = (...r: string[]) => (perf || []).filter((p) => r.includes(p.rol)).map((p) => p.id as string);
  const admins = por('admin'), analistas = por('analista', 'admin');
  const sin = (ids: string[]) => ids.filter((id) => id && id !== ev.actor);   // quien hizo el cambio no recibe su propio aviso
  // Personas configuradas para recibir SOLO las transferencias por confirmar (gerente): no reciben los demás avisos de solicitudes
  const soloTransf = new Set((perf || []).filter((p) => p.avisos === 'transferencias').map((p) => p.id as string));
  const gerentes = [...soloTransf];
  const normales = (ids: string[]) => ids.filter((id) => !soloTransf.has(id));
  let sol = ev;
  // Nombre de quien hizo el cambio (va en el aviso)
  const actorNom = async () => { if (!ev.actor) return ''; const { data } = await sb.from('perfiles').select('nombre').eq('id', ev.actor).maybeSingle(); return (data?.nombre || '').trim(); };
  if (ev.tabla === 'meta') {   // meta diaria alcanzada: se avisa a todo el equipo
    const L = (n: number) => 'L ' + Math.round(n).toLocaleString('es-HN');
    return enviar((perf || []).map((p) => p.id as string), { title: '¡Meta del día alcanzada!', body: `Colocado ${L(ev.monto)} de ${L(ev.meta)}. ¡Excelente trabajo, equipo!` }, { origen: 'meta', actor: ev.actor });
  }
  if (ev.tabla === 'directo') {   // aviso armado por la base (seguimientos, alertas): va solo a las personas indicadas
    const activos = new Set((perf || []).map((p) => p.id as string));
    const ids = (Array.isArray(ev.ids) ? ev.ids : []).filter((id: string) => activos.has(id));
    return enviar(ids, { title: String(ev.titulo || 'VerifyCredit').slice(0, 80), body: String(ev.cuerpo || '').slice(0, 300), id: ev.id || undefined, k: ev.k || undefined }, { origen: 'directo', actor: ev.actor });
  }
  if (ev.tabla === 'comentarios') {
    const { data } = await sb.from('solicitudes').select('id, codigo, nombre_cliente, asesor_id, analista_id, verificador_id').eq('id', ev.solicitud).maybeSingle();
    if (!data) return 0;
    const { data: au } = await sb.from('perfiles').select('nombre').eq('id', ev.autor).maybeSingle();
    return enviar(normales(sin([data.asesor_id, data.analista_id, data.verificador_id, ...admins].filter((id) => id !== ev.autor))),
      { title: `${au?.nombre || 'Comentario'} comentó en ${data.nombre_cliente}`, body: ev.texto || '', id: data.id }, { origen: 'comentario', actor: ev.autor });
  }
  const cli = `${sol.cliente} · ${TIPO[sol.tipo] || sol.tipo}${sol.codigo ? ' · ' + sol.codigo : ''}`;
  if (ev.tabla === 'asignacion') {   // se asignó (o cambió) el verificador de una solicitud por verificar
    const avisos = (ev.nuevos || []) as { id: string; lugar: string }[];
    let n = 0; const quien = await actorNom();
    for (const a of avisos) {
      if (!a.id || a.id === ev.actor) continue;   // quien toma la visita no recibe su propio aviso
      n += await enviar([a.id], { title: quien ? `${quien} le asignó una verificación` : 'Verificación asignada a usted', body: `${a.lugar ? a.lugar + ' · ' : ''}${cli}`, id: sol.id }, { origen: 'asignacion', actor: ev.actor });
    }
    return n;
  }
  let t = '', ids: string[] = [], verbo = 'Por';
  switch (sol.estado) {
    case 'en_analisis': t = sol.antes === 'borrador' || !sol.antes ? 'Nueva solicitud en análisis' : 'Solicitud en análisis'; verbo = 'Enviada por'; ids = analistas; break;
    case 'aprobada': t = 'Solicitud aprobada'; verbo = 'Aprobada por'; ids = [sol.asesor]; break;
    case 'denegada': t = 'Solicitud denegada'; verbo = 'Denegada por'; ids = [sol.asesor]; break;
    case 'borrador': t = 'Solicitud devuelta para corregir'; verbo = 'Devuelta por'; ids = [sol.asesor]; break;
    // Solo al verificador asignado (domicilio y, si es otro, trabajo). Sin asignar: no se avisa a los verificadores;
    // les llega el aviso cuando se les asigna en Por verificar (evento 'asignacion').
    case 'por_verificar': t = 'Nueva verificación asignada'; verbo = 'Enviada por'; ids = [sol.verificador, sol.verificador_trabajo].filter(Boolean); break;
    // Transferencia por confirmar: al gerente (quien tenga avisos = 'transferencias'); si nadie está configurado, a los analistas
    case 'desembolso_pendiente': t = 'Transferencia por confirmar'; verbo = 'Enviada por'; ids = gerentes.length ? gerentes : analistas; break;
    case 'desembolsada': t = 'Solicitud desembolsada'; verbo = 'Desembolsada por'; ids = [sol.asesor]; break;
    case 'rechazada_verificacion': t = 'Rechazada en verificación'; verbo = 'Rechazada por'; ids = [sol.asesor, ...analistas]; break;
    case 'desistida': t = 'Cliente desistió'; verbo = 'Marcada por'; ids = [sol.asesor, ...analistas]; break;
    default: t = `Solicitud: ${EST[sol.estado] || sol.estado}`;
  }
  // El administrador se entera de todos los cambios
  const dest = sin([...ids, ...admins]);
  const quien = await actorNom();
  return enviar(sol.estado === 'desembolso_pendiente' ? dest : normales(dest), { title: t, body: (quien ? `${verbo} ${quien} · ` : '') + cli, id: sol.id }, { origen: 'solicitud', actor: ev.actor });
}

Deno.serve(async (req) => {
  const CORS = corsDe(req);
  const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  const eco = new URL(req.url).searchParams.get('eco');   // prueba interna de envío (responde como un servicio push)
  if (eco) return new Response(null, { status: eco === 'baja' ? 410 : 201 });
  try {
    const body = await req.json().catch(() => ({}));
    const sec = req.headers.get('x-vc-secreto');
    if (sec) {
      const c = await config();
      if (!c.secreto || !iguales(sec, c.secreto)) return json({ error: 'secreto inválido' }, 401);
      return json({ enviados: await evento(body) });
    }
    if (body.clave) return json({ publica: (await config()).publica });
    if (body.aviso) {   // aviso personalizado escrito por el administrador
      const jwt = (req.headers.get('Authorization') || '').replace(/^Bearer\s+/i, '');
      const { data: u, error } = await sb.auth.getUser(jwt);
      if (error || !u?.user) return json({ error: 'Sesión no válida' }, 401);
      const { data: yo } = await sb.from('perfiles').select('rol, activo').eq('id', u.user.id).maybeSingle();
      if (!yo?.activo || yo.rol !== 'admin') return json({ error: 'Solo el administrador puede enviar avisos' }, 403);
      const a = body.aviso, msg = String(a.mensaje || '').trim().slice(0, 400), tit = String(a.titulo || 'Aviso del administrador').trim().slice(0, 60);
      if (!msg) return json({ error: 'Mensaje vacío' }, 400);
      const { data: act } = await sb.from('perfiles').select('id').eq('activo', true);
      const validos = new Set((act || []).map((p) => p.id as string));
      const ids = (Array.isArray(a.ids) ? a.ids : []).filter((id: string) => validos.has(id));
      const n = await enviar(ids, { title: tit, body: msg, k: String(a.k || 'm' + Date.now()).slice(0, 40), voz: typeof a.voz === 'string' ? a.voz.slice(0, 500) : undefined }, { origen: 'aviso', actor: u.user.id });
      return json({ enviados: n, personas: ids.length });
    }
    if (body.prueba) {
      const jwt = (req.headers.get('Authorization') || '').replace(/^Bearer\s+/i, '');
      const { data: u, error } = await sb.auth.getUser(jwt);
      if (error || !u?.user) return json({ error: 'Sesión no válida' }, 401);
      const n = await enviar([u.user.id], { title: 'Notificaciones activadas', body: 'Así le llegarán los avisos de VerifyCredit.' }, { origen: 'prueba', actor: u.user.id });
      return json({ enviados: n });
    }
    return json({ error: 'Solicitud no reconocida' }, 400);
  } catch (e) {
    console.error(e);   // el detalle queda en el log; al navegador, un mensaje genérico
    return json({ error: 'No se pudo enviar el aviso. Intente de nuevo.' }, 500);
  }
});
