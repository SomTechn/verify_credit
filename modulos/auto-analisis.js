// ================== Análisis automático de disponible ==================
// Pedido de Somar (25 y 26-dic-2026): que el sistema diga solo si el cliente tiene disponible y cuánto, sin que el analista
// pegue pagos ni llene el análisis. Se muestra en la ficha del cliente y al poner la identidad en "Nueva solicitud".
//  · Mismas reglas del análisis del analista (calcRefi y la regla del 100%), con los datos que ya hay en VerifyCredit.
//  · NO usa los análisis ya hechos en Refinanciar (refi_clientes.analisis), por pedido de Somar.
//  · Pago tardío = después de los días de gracia (pago_tardio_dias). Domicilio y comprobantes de ingreso valen un año.
//  · Si falta un dato (pagos, comprobante, domicilio) lo dice en vez de inventarlo y el caso pasa al asesor de crédito.
// Resultado: 'si' (todo en regla: podría ir directo a desembolso), 'revisar' (hay disponible pero falta algo: asesor)
// o 'no' (no tiene disponible o no aplica). (27-dic-2026, Somar) Publicado en la versión principal.
// (29-dic-2026, Somar: "Los cuatro arreglos") Con aa_datos:
//  · Saldo: los préstamos de VerifyCredit que YIT todavía no muestra (YIT desembolsa 7 a 10 días después) cuentan con su saldo
//    de VerifyCredit; si es un refinanciamiento, el préstamo viejo de YIT ya quedó pagado y no cuenta.
//  · Mora: el disponible resta también la mora pendiente.
//  · Fecha real del pago: Cobro detecta los pagos el día en que se sube el reporte de cuotas; con la lista de pagos de YIT
//    cada pago toma su fecha real para contar los tardíos.

const aaOn = () => true;
const AA_VIGENCIA_DIAS = 365, AA_MIN_PAGO = 50;
const aaDiaHN = x => { if (!x) return null; const s = String(x); if (/^\d{4}-\d{2}-\d{2}$/.test(s)) return s;
  const d = new Date(s); return isNaN(d) ? null : d.toLocaleDateString('en-CA', { timeZone:'America/Tegucigalpa' }); };
const aaMas = (iso, dias) => { const d = new Date(iso + 'T12:00'); d.setDate(d.getDate() + dias); return d.toLocaleDateString('en-CA'); };
const aaNorm = s => String(s || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
const aaMax = arr => arr.filter(Boolean).sort().pop() || null;

// ---------- Carga de datos (lo que ya usa la ficha, más el historial de préstamos y todos los pagos de Cobro) ----------
// x = { id, dni, nombre, f (cliente_ficha), ex (cliente_ficha_extra), ph (perfil), ev (eventos de domicilio) }
async function aaCargar(x){
  const D = { ...x };
  const c = (x.f && x.f.cliente) || {}, nombre = c.nombre || x.nombre || '', dni = String(c.dni || x.dni || '').replace(/\D/g, '');
  const clave = String(c.cod_yit || '').trim() || (nombre ? rfKey(nombre) : '');
  const fmt = dni.length === 13 ? `${dni.slice(0, 4)}-${dni.slice(4, 8)}-${dni.slice(8)}` : null;
  const [cobro, hist, sols, extra] = await Promise.all([
    clave ? rpc('refi_revision_cobro', { p_clave:clave, p_desde:'2020-01-01' }).catch(() => null) : null,
    (dni || nombre) ? rpc('hist_buscar', { p_dni:dni, p_nombre:nombre, p_tels:[] }).catch(() => null) : null,
    fmt ? sb.from('solicitudes').select('id,codigo,tipo,estado,creado_en,tipo_pago,rubro_especial,verificado_en,actualizar_domicilio,desembolsado_en,lim_aprob:analisis_resultado->>limAprob').in('dni', [fmt, dni]).order('creado_en', { ascending:false }).then(r => r.data || []).catch(() => []) : [],
    clave ? rpc('aa_datos', { p_clave:clave, p_desde:'2020-01-01' }).catch(() => null) : null
  ]);
  D.cobro = cobro; D.sols = sols || []; D.ex2 = extra || null;
  const hs = (hist && hist.clientes || []).filter(h => h.fuente === 'actual' && (h.por_dni || h.por_nombre));
  D.hist = hs.find(h => h.por_dni) || hs[0] || null;
  const ids = D.sols.map(s => s.id);
  D.ingresos = ids.length ? await sb.from('ingresos').select('solicitud_id,fecha,monto,categoria').in('solicitud_id', ids).then(r => r.data || []).catch(() => []) : [];
  return D;
}
// Nueva solicitud: busca al cliente por identidad. La ficha completa solo la puede leer administración; si no se puede,
// el análisis sigue con lo que hay (Cobro, préstamos de YIT y solicitudes) y dice lo que no pudo revisar.
async function aaPorDni(dni, nombre){
  const d = String(dni || '').replace(/\D/g, ''); let id = null;
  try { const r = await rpc('clientes_lista', { p_q:d, p_ciudades:[], p_sectores:[], p_colonias:[], p_montos:[] });
    const ls = Array.isArray(r) ? r : (r && (r.clientes || r.lista || r.rows)) || [];
    id = (ls.find(c => String(c.dni || '').replace(/\D/g, '') === d) || {}).id || null; } catch(e){}
  if (!id) return aaCargar({ dni:d, nombre, parcial:true });
  const [f, ex, ev, ph] = await Promise.all([rpc('cliente_ficha', { p_id:id }).catch(() => null), rpc('cliente_ficha_extra', { p_id:id }).catch(() => null),
    rpc('cliente_domicilio_eventos', { p_cliente_id:id }).catch(() => []), rpc('cliente_perfil_historial', { p_cliente_id:id }).catch(() => [])]);
  return aaCargar({ id, dni:d, nombre, f, ex, ev, ph, parcial:!f });
}

// ---------- Pagos con su fecha de cuota ----------
// Préstamo de YIT copiado con plan completo: el dinero de cada pago se reparte a las cuotas en orden (como lo hace YIT)
// y el pago cuenta para la cuota que recibió la mayor parte (si empata, la más vieja). Una cuota queda cubierta
// cuando le faltan menos de la tolerancia (refi_tolerancia, L 150).
function aaPagosPlan(pr, tol){
  const qs = (pr.cuotas || []).filter(q => q.fecha && +q.cuota > 0).sort((a, b) => a.fecha.localeCompare(b.fecha) || a.numero - b.numero);
  const ps = (pr.yit_pagos || []).filter(p => !p.es_desembolso && p.fecha && +p.valor > 0).sort((a, b) => a.fecha.localeCompare(b.fecha) || (a.yit_id || 0) - (b.yit_id || 0));
  const out = []; let i = 0, rem = qs.length ? +qs[0].cuota : 0;
  for (const p of ps){
    if (i >= qs.length) break;
    let amt = +p.valor, mejor = null, mx = 0;
    while (amt > 0.005 && i < qs.length){
      const t = Math.min(amt, rem); rem -= t; amt -= t;
      if (t > mx + 0.005){ mx = t; mejor = qs[i].fecha; }
      if (rem <= tol){ i++; rem = i < qs.length ? +qs[i].cuota : 0; }
    }
    if (mejor) out.push({ fecha:p.fecha, valor:+p.valor, cuota:mejor, doc:p.documento || '', accion:'YIT' });
  }
  return out;
}
// Fecha real de los pagos que detectó Cobro (29-dic-2026). Cobro fecha cada pago el día de la carga en que lo vio. Cada pago de
// la lista de YIT se junta con la primera carga en que Cobro detectó un pago del cliente después de que se registró en YIT
// (hasta 6 días después). El día de pago toma la fecha del pago más grande que le tocó.
function aaFechasReales(A){
  const out = {}; if (!A) return out;
  const ls = (A.lista_pagos || []).filter(l => l.registrado && l.fecha).map(l => ({ ...l, usado:false }));
  (A.dias_cobro || []).forEach(d => {
    if (!d.hasta) return;
    const min = aaMas(d.fecha, -6), cs = ls.filter(l => !l.usado && l.registrado <= d.hasta && l.registrado.slice(0, 10) >= min && l.fecha <= d.fecha);
    if (!cs.length) return;
    cs.forEach(l => l.usado = true);
    out[d.fecha] = cs.slice().sort((a, b) => b.valor - a.valor || a.fecha.localeCompare(b.fecha))[0].fecha;
  });
  return out;
}
function aaPagos(D){
  const tol = +(S.params?.refi_tolerancia) || 150, desde = D.cobro?.pagos_desde || '2026-11-30', xs = [];
  const add = (p, de) => { if (!p.fecha || !p.cuota) return;
    if (xs.some(x => x.cuota === p.cuota && Math.abs(diasEntre(x.fecha, p.fecha)) <= 3)) return;   // el mismo pago en dos fuentes (las fechas pueden variar unos días)
    xs.push({ ...p, de }); };
  // 1) Reporte diario de YIT (Cobro): un pago por día; cuenta para la cuota que recibió la mayor parte (si empata, la más vieja).
  //    Los ajustes de centavos (menos de L 50 en el día) no son pagos.
  const porDia = {}, real = aaFechasReales(D.ex2);
  (D.cobro?.pagos || []).forEach(g => { const k = g.fecha_pago; if (!k || !g.fecha_cuota) return; const o = porDia[k] || (porDia[k] = { fecha:k, valor:0, q:{} });
    o.valor += +g.monto || 0; o.q[g.fecha_cuota] = (o.q[g.fecha_cuota] || 0) + (+g.monto || 0); });
  const cobroDias = [];
  Object.values(porDia).filter(o => o.valor >= AA_MIN_PAGO).forEach(o => {
    const cuota = Object.entries(o.q).sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))[0][0];
    const f = real[o.fecha] || o.fecha;
    cobroDias.push(f); add({ fecha:f, valor:Math.round(o.valor * 100) / 100, cuota, doc:'', accion:'Cobro', real:!!real[o.fecha], carga:o.fecha }, 'Cobro'); });
  // 2) Préstamos de YIT copiados con plan completo: los pagos de antes del reporte diario (y los que el reporte no trae)
  const prs = (D.f?.prestamos || []);
  prs.filter(p => p.origen === 'importado_yit' && p.yit_plan_completo).forEach(p => aaPagosPlan(p, tol)
    .filter(x => x.valor >= AA_MIN_PAGO && (x.fecha < desde || !cobroDias.some(f => Math.abs(diasEntre(f, x.fecha)) <= 3))).forEach(x => add(x, 'Plan de YIT')));
  // 3) Préstamos de VerifyCredit: abonos con la cuota que pagaron
  prs.filter(p => p.origen !== 'importado_yit' && p.estado !== 'anulado').forEach(p => (p.abonos || []).filter(a => !a.anulado && (a.cuotas || []).length).forEach(a => {
    const q = (p.cuotas || []).find(q => q.numero === Math.min(...a.cuotas)); if (q) add({ fecha:a.fecha, valor:+a.monto, cuota:q.fecha, doc:'', accion:'VerifyCredit' }, 'VerifyCredit'); }));
  return pgOrdenar(xs);
}

// ---------- Límite, último aumento, ingreso y domicilio ----------
function aaPrestamosHist(D){
  const h = (D.hist?.prestamos || []).filter(p => p.fecha && +p.monto > 0 && !p.arreglo && !/arreglo/i.test(p.modalidad || '')).map(p => ({ fecha:p.fecha, monto:+p.monto, modalidad:p.modalidad || '', cancelado:!!p.cancelado }));
  (D.f?.prestamos || []).filter(p => p.origen !== 'importado_yit' && p.estado !== 'anulado' && p.fecha_desembolso).forEach(p => { if (!h.some(x => x.fecha === p.fecha_desembolso && Math.abs(x.monto - +p.monto) < 1)) h.push({ fecha:p.fecha_desembolso, monto:+p.monto, modalidad:`${p.modalidad || ''} ${p.frecuencia || ''}` }); });
  (D.ex2?.vc_pendientes || []).forEach(p => { if (!h.some(x => x.fecha === p.fecha && Math.abs(x.monto - +p.monto) < 1)) h.push({ fecha:p.fecha, monto:+p.monto, modalidad:'' }); });
  return h.sort((a, b) => a.fecha.localeCompare(b.fecha));
}
// Solicitudes desembolsadas con su límite aprobado (análisis del analista), de la más vieja a la más nueva
function aaAprobadas(D){
  return (D.sols || []).filter(x => x.estado === 'desembolsada' && +x.lim_aprob > 0 && x.desembolsado_en)
    .map(x => ({ v:+x.lim_aprob, f:aaDiaHN(x.desembolsado_en), codigo:x.codigo || ('S-' + x.id) })).sort((a, b) => a.f.localeCompare(b.f));
}
const aaUltAprob = D => aaAprobadas(D).pop() || null;
function aaLimite(D){
  const c = D.f?.cliente || {}, per = (D.ph || []).filter(h => h.tipo === 'perfil' && h.datos && +h.datos.limite > 0).sort((a, b) => String(a.en).localeCompare(String(b.en)));
  const prs = aaPrestamosHist(D), ult = prs[prs.length - 1];
  const base = +c.limite_credito > 0 ? { v:+c.limite_credito, de:'perfil de VerifyCredit' } : per.length ? { v:+per[per.length - 1].datos.limite, de:'perfil copiado de YIT' }
    : +D.hist?.limite > 0 ? { v:+D.hist.limite, de:'YIT' } : null;
  // (31-dic-2026, Somar) límite aprobado en la última solicitud desembolsada: cuenta aunque se haya desembolsado menos.
  // Se usa el mayor entre ese y el del perfil, salvo que el límite del perfil se haya cambiado después del desembolso.
  const ap = aaUltAprob(D);
  const apVale = ap && !(D.f?.limite_historial || []).some(h => (aaDiaHN(h.en) || '') > aaMas(ap.f, 1));
  const lim = apVale && (!base || ap.v > base.v) ? { v:ap.v, de:`límite aprobado en ${ap.codigo}` } : base
    || (ult ? { v:ult.monto, de:`último préstamo (${fechaDMY(ult.fecha)})` } : { v:0, de:'' });
  // último aumento: el cambio de límite más reciente hacia arriba (perfil de YIT, cambios en VerifyCredit) o el préstamo que superó a los anteriores
  const ups = [];
  per.forEach((h, i) => { if (i && +h.datos.limite > +per[i - 1].datos.limite) ups.push({ f:aaDiaHN(h.en), de:'perfil de YIT' }); });
  (D.f?.limite_historial || []).forEach(h => { if (+h.limite_nuevo > +h.limite_anterior) ups.push({ f:aaDiaHN(h.en), de:'cambio de límite en VerifyCredit' }); });
  let mx = 0; prs.forEach(p => { if (mx > 0 && p.monto > mx + 1) ups.push({ f:p.fecha, de:'préstamo más alto que los anteriores' }); mx = Math.max(mx, p.monto); });
  aaAprobadas(D).forEach((a, i, xs) => { if (i && a.v > xs[i - 1].v + 1) ups.push({ f:a.f, de:`límite aprobado en ${a.codigo}` }); });
  const ingreso = aaDiaHN(c.yit_primer_prestamo || (typeof clPrimerPrestamo === 'function' && D.st ? clPrimerPrestamo(D.st) : null) || (prs[0] && prs[0].fecha) || null);
  // sin aumentos: el límite actual es el que se le dio en su primer préstamo (los 90 días cuentan desde ahí)
  const aum = ups.filter(u => u.f).sort((a, b) => a.f.localeCompare(b.f)).pop() || (ingreso ? { f:ingreso, de:'primer préstamo, sin aumentos', primero:true } : null);
  return { lim, aum, ingreso, prs };
}
// Ingreso que cuenta: el comprobante más reciente que siga vigente (un año). Fuentes: comprobantes del perfil, ingresos
// comprobados del perfil copiado de YIT y los ingresos anotados en la última solicitud del cliente.
function aaIngreso(D){
  const hoy = hoyHN(), cands = [];
  ((D.f?.archivos) || []).filter(a => a.tipo === 'comprobante' && +a.monto > 0).forEach(a => {
    const f = aaDiaHN(a.subido_en); cands.push({ prom:+a.monto, f, vence:a.vence_en || (f ? aaMas(f, AA_VIGENCIA_DIAS) : null), de:'comprobante del perfil' }); });
  const per = (D.ph || []).filter(h => h.tipo === 'perfil' && h.datos && h.datos.ingresos != null && h.datos.ingresos !== '').sort((a, b) => String(a.en).localeCompare(String(b.en)));
  if (per.length && +per[per.length - 1].datos.ingresos > 0){
    const v = +per[per.length - 1].datos.ingresos; let i = per.length - 1; while (i > 0 && +per[i - 1].datos.ingresos === v) i--;
    const f = aaDiaHN(per[i].en); cands.push({ prom:v, f, vence:aaMas(f, AA_VIGENCIA_DIAS), de:'ingresos comprobados en YIT' });
  }
  const conIng = D.sols.find(s => D.ingresos.some(i => i.solicitud_id === s.id));
  if (conIng){
    const ing = D.ingresos.filter(i => i.solicitud_id === conIng.id), c = calcular(ing, conIng.tipo_pago, conIng.rubro_especial);
    const f = aaMax(ing.map(i => i.fecha)) || aaDiaHN(conIng.creado_en);
    if (c.promedio > 0) cands.push({ prom:c.promedio, f, vence:aaMas(f, AA_VIGENCIA_DIAS), de:`solicitud ${conIng.codigo || ''}`.trim(), rubro:!!conIng.rubro_especial });
  }
  cands.sort((a, b) => String(a.f || '').localeCompare(String(b.f || '')));
  const vig = cands.filter(x => x.vence && x.vence >= hoy);
  return { usa:vig[vig.length - 1] || null, ultimo:cands[cands.length - 1] || null };
}
function aaDomicilio(D){
  const hoy = hoyHN(), xs = [];
  (D.ev || []).filter(e => e.tipo === 'casa' && /verificacion|version/.test(e.evento || '')).forEach(e => xs.push({ f:aaDiaHN(e.en), de:e.evento === 'verificacion' ? `verificación ${e.modo ? e.modo.toLowerCase() : ''}`.trim() + ' en YIT' : 'cambio de dirección en YIT' }));
  D.sols.filter(s => s.verificado_en && (s.tipo === 'nuevo' || s.actualizar_domicilio)).forEach(s => xs.push({ f:aaDiaHN(s.verificado_en), de:`verificación de la solicitud ${s.codigo || ''}`.trim() }));
  const dom = ((D.f?.domicilios) || []).find(d => d.tipo === 'casa');
  if (dom && dom.ubicacion_en) xs.push({ f:aaDiaHN(dom.ubicacion_en), de:'ubicación tomada en una visita', ub:true });
  // "desde" no cuenta: en los domicilios copiados de YIT es la fecha de la copia, no de una actualización
  const u = xs.filter(x => x.f).sort((a, b) => a.f.localeCompare(b.f) || (a.ub ? -1 : b.ub ? 1 : 0)).pop() || null;   // mismo día: se nombra la verificación
  return u ? { ...u, vence:aaMas(u.f, AA_VIGENCIA_DIAS), vigente:aaMas(u.f, AA_VIGENCIA_DIAS) >= hoy } : null;
}
function aaCartera(D){
  const k = D.ex && D.ex.cartera, cs = (S.carteras || []);
  let c = k && k.id ? cs.find(x => x.id === +k.id) || k : null;
  if (!c && D.hist && D.hist.zona){ const z = aaNorm(D.hist.zona); c = cs.find(x => aaNorm(x.nombre) === z) || { nombre:D.hist.zona }; }
  return c || null;
}

// (31-dic-2026, Somar) Intereses de la cuota en curso: solo préstamos nivelados/insolutos y solo la cuota en curso, si el cliente
// aún no la ha pagado y faltan 7 días o menos (quincenal) o 15 días o menos (mensual). Sale del plan del préstamo en VerifyCredit
// (propios o copiados de YIT con plan). Un préstamo de YIT sin plan copiado no trae el interés de la cuota que viene.
function aaIntCurso(D, desde){
  const hoy = hoyHN(), out = [], sin = [], vistos = [];
  const prs = (D.f?.prestamos || []).filter(p => p.estado === 'activo' && /nivelado|insoluto/.test(p.modalidad || '') && (p.origen !== 'importado_yit' || p.yit_plan_completo))
    .sort((a, b) => (a.origen === 'importado_yit') - (b.origen === 'importado_yit'));
  prs.forEach(p => {
    if (vistos.some(v => Math.abs(diasEntre(v.f, p.fecha_desembolso)) <= 10 && Math.round(v.m) === Math.round(+p.monto))) return;
    vistos.push({ f:p.fecha_desembolso, m:+p.monto });
    const fr = pgFrec(p.frecuencia || ''), max = fr === 'Mensual' ? 15 : fr === 'Quincenal' ? 7 : null; if (max == null) return;
    const q = (p.cuotas || []).filter(q => q.fecha && q.fecha > desde).sort((a, b) => a.fecha.localeCompare(b.fecha) || a.numero - b.numero)[0]; if (!q) return;
    const pend = q.int_pendiente != null ? +q.int_pendiente : Math.max(+q.interes - +(q.pagado_interes || 0), 0);
    const dias = diasEntre(hoy, q.fecha);
    if (q.pagada_en || pend <= 0.005 || dias < 0 || dias > max) return;
    out.push({ fecha:q.fecha, monto:Math.round(pend * 100) / 100, dias, de:p.origen === 'importado_yit' ? 'plan copiado de YIT' : 'préstamo de VerifyCredit' });
  });
  (D.ex2?.yit_prestamos || []).filter(y => +y.saldo > 0 && /NIVELADO|INSOLUTO/i.test(y.tipo || '')).forEach(y => {
    if (!vistos.some(v => Math.abs(diasEntre(v.f, y.fecha)) <= 10 && Math.round(v.m) === Math.round(+y.capital))) sin.push(y);
  });
  return { items:out, total:Math.round(out.reduce((t, x) => t + x.monto, 0) * 100) / 100, sin };
}

// ---------- Análisis ----------
function aaAnalizar(D){
  const P = S.params || {}, RG = reglasCredito(), hoy = hoyHN(), c = D.f?.cliente || {};
  const faltas = [], bloqueos = [], avisos = [];
  const cart = aaCartera(D), sinRefi = !!(cart && cart.sin_refinanciamiento);
  const bloq = /bloqueado|vetado/i.test(c.estado_credito || '') || !!(D.hist && (D.hist.bloqueado || D.hist.incobrable));
  const L0 = aaLimite(D), ING = aaIngreso(D), DOM = aaDomicilio(D);
  // Saldo que cuenta: el de YIT más los préstamos de VerifyCredit que YIT todavía no muestra. Si uno de esos es un
  // refinanciamiento, el préstamo viejo de YIT ya quedó pagado con él: su saldo, intereses, mora y atraso no cuentan.
  const A = D.ex2 || {}, vcP = A.vc_pendientes || [], reemp = !!A.yit_reemplazado, sum = (xs, k) => xs.reduce((t, x) => t + (+x[k] || 0), 0);
  const yit = { saldo:reemp ? 0 : +(D.cobro?.saldo_capital) || 0, intereses:reemp ? 0 : +(D.cobro?.intereses) || 0, mora:reemp ? 0 : +A.mora || 0 };
  const saldo = yit.saldo + sum(vcP, 'saldo'), intereses = Math.round((yit.intereses + sum(vcP, 'intereses')) * 100) / 100;
  const mora = Math.round((yit.mora + sum(vcP, 'mora')) * 100) / 100, activo = saldo > 0;
  const CUR = activo ? aaIntCurso(D, A.carga_fecha || D.cobro?.carga_fecha || hoy) : { items:[], total:0, sin:[] };
  const ultPr = L0.prs[L0.prs.length - 1];
  const frec = pgFrec((ultPr && ultPr.modalidad) || c.frecuencia_pago || '');
  const pagos = aaPagos(D);
  const prom = ING.usa ? ING.usa.prom : 0;
  const s = { tipo:activo ? 'refinanciamiento' : 'reingreso', fecha_ingreso:L0.ingreso, ultimo_aumento:prom ? (L0.aum ? L0.aum.f : null) : hoy,
    limite_actual:L0.lim.v, saldo_capital:saldo, saldo_intereses:intereses + mora + CUR.total, pagos_historial:pagos, tipo_pago:frec, plan_pago:'insoluto', rubro_especial:!!(ING.usa && ING.usa.rubro) };
  const X = calcRefi(s, { promedio:prom });
  const noAplicaDesde = +(P.refi_tardios_no_aplica) || 2;
  // historial de pagos: cuántos de los últimos N hay. Si el préstamo es nuevo y están todos sus pagos, se analizan los que tenga.
  const PA = X.pa, viejo = pagos.length ? pagos[pagos.length - 1].fecha : null;
  const inicioPr = ultPr ? ultPr.fecha : null, cortos = PA.rev.length < PA.n;
  const huecos = cortos && (!viejo || !inicioPr || diasEntre(inicioPr, viejo) > (frec === 'Mensual' ? 40 : 25));
  // ---- bloqueos ----
  if (sinRefi) bloqueos.push(`${cart.nombre}: cartera sin refinanciamiento`);
  if (bloq) bloqueos.push('Crédito bloqueado o vetado');
  if (!L0.lim.v) bloqueos.push('Sin límite de crédito');
  const at = reemp ? null : D.cobro?.atraso, diasAt = at && at.desde ? diasEntre(at.desde, D.cobro.carga_fecha || hoy) : 0;
  if (at && diasAt >= (P.bloqueo_dias_atraso ?? 45)) bloqueos.push(`${diasAt} días de atraso en Cobro`);
  if (PA.tard >= noAplicaDesde) bloqueos.push(`${PA.tard} pagos tardíos en los últimos ${PA.n}`);
  if (X.dictamen === 'RECHAZADO') X.motivos.forEach(m => bloqueos.push(m.charAt(0).toUpperCase() + m.slice(1)));
  // ---- faltas: pasa al asesor ----
  if (!pagos.length) faltas.push('Sin pagos con fecha de cuota');
  else if (huecos) faltas.push(`Solo hay ${PA.rev.length} de los últimos ${PA.n} pagos`);
  if (!ING.usa) faltas.push(ING.ultimo ? `Comprobantes vencidos (${fechaDMY(ING.ultimo.vence)})` : 'Sin comprobantes de ingreso');
  if (!DOM) faltas.push('Sin fecha de actualización del domicilio');
  else if (!DOM.vigente) faltas.push(`Domicilio sin actualizar desde ${fechaDMY(DOM.f)}`);
  if (at && diasAt < (P.bloqueo_dias_atraso ?? 45)) faltas.push(`${at.n} cuota${at.n > 1 ? 's' : ''} atrasada${at.n > 1 ? 's' : ''} en Cobro (${L(at.monto)})`);
  if (X.dictamen.startsWith('REQUIERE')) X.motivos.forEach(m => faltas.push(m.charAt(0).toUpperCase() + m.slice(1)));
  if (D.parcial) faltas.push('No se pudo leer el perfil completo del cliente');
  if (!activo && !(D.cobro?.pagos || []).length && !pagos.length) avisos.push('Sin préstamo activo: se analiza como reingreso');
  const disponible = Math.max(0, Math.round(X.disponible));
  const estado = bloqueos.length ? 'no' : faltas.length ? 'revisar' : 'si';
  return { estado, disponible, limite:X.limCalc, limAct:L0.lim.v, limDe:L0.lim.de, saldo, intereses, mora, CUR, vcP, reemp, refiF:A.refi_pendiente, yit, activo, tipo:s.tipo, frec, cart, X, PA, pagos, huecos,
    aum:L0.aum, ingreso:L0.ingreso, ING, DOM, faltas:[...new Set(faltas)], bloqueos:[...new Set(bloqueos)], avisos, sinProm:!prom,
    conComp: !prom && X.dictamen === 'RECHAZADO' && X.motivos.every(m => /disponible/.test(m)) };
}

// ---------- Pantalla ----------
const AA_EST = { si:['ve', 'Disponible', 'Puede pasar directo a desembolso.'], revisar:['am', 'Disponible, revisar', 'Pasa al asesor de crédito para completar lo que falta.'], no:['ro', 'No disponible', ''] };
// Cuántos pagos de Cobro tienen la fecha real de la lista de pagos de YIT
function aaRealTxt(R){
  const c = R.pagos.filter(p => p.de === 'Cobro'), r = c.filter(p => p.real), mov = r.filter(p => p.fecha !== p.carga).length;
  if (!c.length) return '';
  return r.length ? `Fecha real del pago según la lista de pagos de YIT en ${r.length} de ${c.length} pagos del reporte diario${mov ? ` (${mov} con fecha antes del día en que se detectaron)` : ''}. `
    : 'La lista de pagos de YIT no cubre estos pagos: se toma el día en que se subió el reporte de cuotas. ';
}
// Texto de los intereses de la cuota en curso
function aaCursoTxt(R){
  const C = R.CUR || { items:[], sin:[] };
  const a = C.items.map(x => ` Intereses de la cuota en curso (${fechaDMY(x.fecha)}, faltan ${x.dias} ${x.dias === 1 ? 'día' : 'días'}): ${L(x.monto)}.`).join('');
  const b = C.sin.length && !C.items.length ? ' El préstamo de YIT no tiene su plan copiado: no se sumaron intereses de la cuota en curso.' : '';
  return a + b;
}
function aaChecks(R){
  const P = R.PA, RG = reglasCredito(), ck = [];
  const tard = !R.pagos.length ? ['am', 'Sin pagos'] : P.tard >= (+(S.params?.refi_tardios_no_aplica) || 2) ? ['ro', `${P.tard} tardíos`] : P.tard ? ['am', `${P.tard} tardío`] : R.huecos ? ['am', `${P.rev.length} de ${P.n} pagos`] : ['ve', 'Sin tardíos'];
  ck.push({ t:'Pagos', c:tard[0], v:tard[1], i:`Últimos ${P.n} pagos ${R.frec === 'Mensual' ? 'mensuales' : 'quincenales'}: ${P.rev.length} con fecha de cuota${P.tard ? `, ${P.tard} después de los ${RG.tard} días de gracia` : ''}${P.maxDif > 0 ? `, mayor atraso ${P.maxDif} días` : ''}. Salen del reporte diario de YIT (desde el 30/11/2026), del plan de pagos de los préstamos copiados de YIT y de los préstamos de VerifyCredit. ${aaRealTxt(R)}No se usan los análisis de Refinanciar.` });
  const D = R.DOM;
  ck.push({ t:'Domicilio', c:!D ? 'am' : D.vigente ? 've' : 'am', v:!D ? 'Sin fecha' : D.vigente ? 'Vigente' : 'Vencido', i:D ? `Última actualización ${fechaDMY(D.f)} (${D.de}). Vale un año: ${D.vigente ? 'hasta' : 'venció el'} ${fechaDMY(D.vence)}.` : 'No hay verificación ni cambio de domicilio con fecha. Vale un año desde la última actualización.' });
  const I = R.ING.usa;
  ck.push({ t:'Ingresos', c:I ? 've' : 'am', v:I ? L(I.prom) : R.ING.ultimo ? 'Vencidos' : 'Faltan', i:I ? `De ${I.de}, del ${fechaDMY(I.f)}. Vale hasta ${fechaDMY(I.vence)}.` : `${R.ING.ultimo ? `El último (${R.ING.ultimo.de}, ${L(R.ING.ultimo.prom)}) venció el ${fechaDMY(R.ING.ultimo.vence)}. ` : ''}Sin comprobante vigente no se calcula aumento: se usa el límite actual.` });
  const r100 = R.X.r100 && R.X.r100.aplica ? (R.X.r100.frena ? ` Se queda en 80%: ${R.X.r100.tard} tardíos desde el ${fechaDMY(R.X.r100.desde)}.` : R.X.r100.incompleto ? ' Faltan pagos para confirmar el 100%.' : ' Pasa al 100%.') : '';
  ck.push({ t:'Límite', c:R.limite > R.limAct ? 've' : 'gr', v:R.limite > R.limAct ? `Sube a ${L(R.limite)}` : 'Se mantiene', i:`Límite actual ${L(R.limAct)} (${R.limDe}). ${R.sinProm ? 'Sin ingreso vigente no hay aumento.' : `Peldaño: ${R.X.peldano}.`}${R.aum ? (R.aum.primero ? ` Sin aumentos desde su primer préstamo (${fechaDMY(R.aum.f)}).` : ` Último aumento ${fechaDMY(R.aum.f)} (${R.aum.de}).`) : ''}${r100} ${R.X.penTxt ? `Pagos: ${R.X.penTxt}.` : ''}` });
  const at = (R.faltas.find(f => /atrasada/.test(f)) || R.bloqueos.find(f => /atraso en Cobro/.test(f)));
  const vcTxt = R.vcP.map(p => `${p.tipo === 'refinanciamiento' ? 'Refinanciamiento' : 'Préstamo'} de VerifyCredit del ${fechaDMY(p.fecha)} por ${L(p.monto)}, que YIT todavía no muestra: cuenta su saldo de ${L(p.saldo)}.`).join(' ')
    + (R.reemp ? ` El préstamo de YIT de antes ya quedó pagado con el refinanciamiento del ${fechaDMY(R.refiF)}.` : '');
  const saldoTxt = R.activo ? `Saldo ${L(R.saldo)}${R.intereses ? `, intereses pendientes ${L(R.intereses)}` : ''}${R.mora ? ` y mora ${L(R.mora)}` : ''}.${vcTxt ? ' ' + vcTxt : ' Según el último reporte de YIT.'}${aaCursoTxt(R)}` : 'No tiene préstamo activo en el último reporte de YIT ni en VerifyCredit.';
  ck.push({ t:'Cobro', c:at ? (R.bloqueos.includes(at) ? 'ro' : 'am') : 've', v:at ? 'Con atraso' : R.activo ? 'Al día' : 'Sin préstamo', i:at ? `${at}. ${saldoTxt}` : saldoTxt });
  return ck;
}
function aaHTML(R, op = {}){
  if (!R) return '';
  const [cls, tit, sub] = AA_EST[R.estado], ck = aaChecks(R);
  const lista = R.estado === 'no' ? R.bloqueos : R.faltas;
  const porque = lista.length ? `<div class="aa-por">${lista.slice(0, 3).map(x => `<span>${esc(x)}</span>`).join('')}${lista.length > 3 ? `<span>y ${lista.length - 3} más</span>` : ''}</div>` : '';
  const nota = R.estado === 'no' && R.conComp ? 'Con comprobantes de ingreso nuevos se puede revisar un aumento.' : sub;
  const info = ii(`<p>Lo calcula el sistema con las mismas reglas del análisis del analista: pagos tardíos (después de los días de gracia), escalones de límite y la regla del 100%. El domicilio y los comprobantes de ingreso valen un año.</p><p>Disponible = límite que le toca − saldo de capital − intereses pendientes − mora. Si falta un dato, pasa al asesor de crédito.</p>`, 'Análisis automático');
  return `<section class="cl-card aa-card aa-${cls}${op.compacto ? ' aa-comp' : ''}">
    <div class="aa-top"><div class="aa-tit"><span class="cl-lbl">Análisis automático${info}</span></div>
      <div class="aa-est"><span class="cl-chip ${cls}">${tit}</span>${R.cart && R.cart.nombre ? `<span class="small muted">${esc(R.cart.nombre)} · ${R.tipo === 'reingreso' ? 'Reingreso' : 'Refinanciamiento'}</span>` : ''}</div></div>
    <div class="aa-nums">
      <div class="aa-n pri"><small>Disponible</small><b>${R.estado === 'no' ? L(0) : L(R.disponible)}</b></div>
      <div class="aa-n"><small>Límite</small><b>${L(R.limite || R.limAct)}</b></div>
      <div class="aa-n"><small>Saldo</small><b>${L(Math.round((R.saldo + R.intereses + R.mora + R.CUR.total) * 100) / 100)}</b></div>
    </div>
    ${porque}${nota ? `<div class="small muted aa-nota">${esc(nota)}</div>` : ''}
    <div class="aa-cks">${ck.map(k => `<div class="aa-ck ${k.c}"><small>${esc(k.t)}${ii(esc(k.i), k.t)}</small><b>${esc(k.v)}</b></div>`).join('')}</div>
  </section>`;
}
// ---------- Ficha del cliente ----------
async function aaFicha(st){
  if (!aaOn() || !st || !st.f) return;
  st.aa = { cargando:true }; aaPintarFicha(st);
  try { const D = await aaCargar({ id:st.id, f:st.f, ex:st.ex, ph:st.ph, ev:st.ev, st }); st.aa = { R:aaAnalizar(D) }; }
  catch(e){ console.error(e); st.aa = { error:errMsg(e) }; }
  aaPintarFicha(st);
}
function aaFichaHTML(st){
  if (!aaOn() || !st.aa) return '';
  if (st.aa.cargando) return `<section class="cl-card aa-card"><span class="cl-lbl">Análisis automático</span><div class="small muted" style="margin-top:6px">${ico('loader', 'sm')} Calculando…</div></section>`;
  if (st.aa.error) return `<section class="cl-card aa-card"><span class="cl-lbl">Análisis automático</span><div class="small" style="color:var(--red);margin-top:6px">${esc(st.aa.error)}</div></section>`;
  return aaHTML(st.aa.R);
}
function aaPintarFicha(st){
  // (27-dic-2026, Somar) sin tarjeta aparte en la ficha: el resultado se ve en el Perfil de crédito
  const pc = st.w && st.w.isConnected && st.w.querySelector('.cl-centro .cl-credito');
  if (pc && typeof clCreditoHTML === 'function') pc.outerHTML = clCreditoHTML(st);
}
// Límite y disponible del análisis para el perfil de crédito
function aaPerfil(st){
  if (!aaOn() || !st || !st.aa) return null;
  const c = st.f.cliente || {}, guard = +c.limite_credito || 0;
  if (st.aa.cargando) return { limite:guard, sub:'Calculando análisis…', info:'' };
  if (st.aa.error) return null;   // sin datos para el análisis (por ejemplo, sin permiso): el perfil queda como siempre
  const R = st.aa.R, lim = R.limite || R.limAct || 0, disp = R.estado === 'no' ? 0 : Math.max(R.disponible || 0, 0);
  const est = AA_EST[R.estado], lista = R.estado === 'no' ? R.bloqueos : R.faltas;
  const cks = aaChecks(R).map(k => `<li><b>${esc(k.t)}:</b> ${esc(k.v)}. ${esc(k.i)}</li>`).join('');
  const t = `<p><b>${esc(est[1])}.</b>${R.cart && R.cart.nombre ? ` ${esc(R.cart.nombre)} · ${R.tipo === 'reingreso' ? 'Reingreso' : 'Refinanciamiento'}.` : ''}</p>`
    + (lista.length ? `<p>${R.estado === 'no' ? 'No disponible porque' : 'Falta'}:</p><ul>${lista.map(x => `<li>${esc(x)}</li>`).join('')}</ul>` : est[2] ? `<p>${esc(est[2])}</p>` : '')
    + `<ul>${cks}</ul>`
    + `<p>Disponible = límite que le toca − saldo de capital − intereses pendientes − mora${R.CUR.total ? ' − intereses de la cuota en curso' : ''} (${L(Math.round((R.saldo + R.intereses + R.mora + R.CUR.total) * 100) / 100)}).${guard !== lim ? ` Límite guardado en el perfil: ${L(guard)}.` : ''}</p>`;
  const marca = R.estado === 'si' ? '' : ` · <b>${R.estado === 'no' ? 'No disponible' : 'Revisar'}</b>`;
  return { limite:lim, sub:`Disponible ${L(disp)}${marca}`, info:ii(t, 'Análisis automático') + ' <span class="beta-tag aa-beta">AUTO</span>' };
}
// ---------- Nueva solicitud ----------
async function aaNueva(box, dni, nombre){
  if (!aaOn() || !box) return;
  box.innerHTML = `<div class="small muted" style="margin-top:8px">${ico('loader', 'sm')} Análisis automático…</div>`;
  try { const D = await aaPorDni(dni, nombre); if (!box.isConnected) return;
    box.innerHTML = aaHTML(aaAnalizar(D), { compacto:true }); }
  catch(e){ console.error(e); if (box.isConnected) box.innerHTML = ''; }
}
