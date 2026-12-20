// =====================================================================================================
// VerifyCredit · Estadísticas · Calidad de colocación (cosechas)
// Archivo propio del módulo. Mide, por cosecha (ciclo contable del 9 al 8 o mes calendario de desembolso):
//   - cuántos clientes pararon en Presencial (30 días o más de atraso, o cartera Gestión Presencial),
//   - cuántos se atrasaron en la primera cuota y en las 3 primeras,
//   - cuántos llegaron a 30 días o más de atraso dentro de los primeros 60, 90 y 120 días.
// Los datos salen de la función calidad_colocacion (solo administrador y analista). Usa las funciones comunes del index
// (se resuelven al momento de usarse): S, rpc, $, esc, L, ico, stCard, stKp, graficoBarras, MESES_C, hoyHN, errMsg, fDate.
// =====================================================================================================

const CAL = {
  f: { agrupar: 'ciclo', meses: 12, frecuencia: '', modalidad: '', tipo: '', monto: '', asesor: '', analista: '', verificador: '' },
  dim: 'frecuencia', abierto: false, datos: null, seq: 0,
  sec: 'colocacion', seg: null, res: null, segDim: 'canal', ing: null, ingVista: 'maduros'
};
const CAL_MONTO = { b1: [null, 4999.99, 'Menos de L 5,000'], b2: [5000, 9999.99, 'L 5,000 a 9,999'], b3: [10000, 19999.99, 'L 10,000 a 19,999'], b4: [20000, null, 'L 20,000 o más'] };
const CAL_TIPO = { nuevo: 'Nuevo', reingreso: 'Reingreso', refinanciamiento: 'Refinanciamiento', cambio_modalidad: 'Cambio de modalidad', reestructuracion: 'Reestructuración', sin_solicitud: 'Sin solicitud en VerifyCredit' };
const CAL_FREC = { semanal: 'Semanal', quincenal: 'Quincenal', mensual: 'Mensual', otra: 'Otra' };
const CAL_MODAL = { insoluto: 'Insoluto', nivelado: 'Nivelado', solo_interes: 'Solo interés' };
const CAL_DIMS = [['frecuencia', 'Frecuencia'], ['modalidad', 'Modalidad'], ['tipo', 'Tipo de solicitud'], ['monto', 'Monto'], ['asesor', 'Asesor'], ['analista', 'Analista'], ['verificador', 'Verificador']];

// ---------------------------------------------------------------- utilidades
const calNum = n => Number(n || 0).toLocaleString('es-HN');
const calTxt = p => p == null ? '—' : (p === 0 ? '0' : p < 10 ? p.toLocaleString('es-HN', { maximumFractionDigits: 1 }) : Math.round(p).toLocaleString('es-HN')) + '%';
// Sombreado rojo según el porcentaje (sin umbrales inventados: entre más alto, más intenso)
const calHeat = p => p == null || p <= 0 ? '' : `background:color-mix(in srgb,var(--red) ${Math.min(32, Math.max(4, Math.round(p * 1.1)))}%,transparent)`;
const calFecha = d => d ? fDate(String(d).slice(0, 10) + 'T12:00') : '—';
function calEtiqueta(k, ag, corta){
  const y = +k.slice(0, 4), m = +k.slice(5, 7) - 1;
  if (corta) return `${MESES_C[m]} ${String(y).slice(2)}`;
  return ag === 'mes' ? `${MESES_C[m]} ${y}` : `9 ${MESES_C[m]} – 8 ${MESES_C[(m + 1) % 12]} ${m === 11 ? y + 1 : y}`;
}
function calNombre(dim, k, op){
  if (dim === 'frecuencia') return CAL_FREC[k] || k;
  if (dim === 'modalidad') return CAL_MODAL[k] || k;
  if (dim === 'tipo') return CAL_TIPO[k] || k;
  if (dim === 'monto') return (CAL_MONTO[k] || [])[2] || k;
  if (k === 'sin_solicitud') return 'Sin solicitud en VerifyCredit';
  const lista = dim === 'asesor' ? op.asesores : dim === 'analista' ? op.analistas : op.verificadores;
  return (lista || []).find(x => x.id === k)?.nombre || 'Otra persona';
}
// Celda de porcentaje con su detalle (a de b). "ocultar" = la cosecha no tiene datos completos para ese indicador.
function calCel(a, b, ocultar, sep, dinero){
  const c = sep ? ' cal-sep' : '';
  if (!b) return `<td class="num cal-na${c}" title="${ocultar ? 'Ningún préstamo de este grupo se puede medir todavía: o se desembolsó antes de empezar el registro diario, o aún no pasa el tiempo necesario' : 'Todavía no pasa el tiempo necesario para medirlo'}">—</td>`;
  const p = a / b * 100;
  if (dinero) return `<td class="num${c}" style="${calHeat(p)}" title="${L(Math.round(a))} de ${L(Math.round(b))}"><b>${calTxt(p)}</b></td>`;
  return `<td class="num${c}" style="${calHeat(p)}" title="${a} de ${b}"><b>${calTxt(p)}</b><small>${a}/${b}</small></td>`;
}
const calTH = `<tr><th>{et}</th><th class="num">Colocados</th><th class="num">Capital</th>
  <th class="num cal-sep">Pararon en Presencial</th><th class="num">% del capital</th><th class="num">En Presencial hoy</th>
  <th class="num cal-sep">Primera cuota tardía</th><th class="num">Tardío en las 3 primeras</th>
  <th class="num cal-sep">30+ días en 60 días</th><th class="num">30+ días en 90 días</th><th class="num">30+ días en 120 días</th></tr>`;
function calFila(f, etHTML, cls){
  const par = !!f.parcial;
  return `<tr${cls ? ` class="${cls}"` : ''}><td class="cal-et">${etHTML}</td><td class="num">${calNum(f.n)}</td><td class="num">${L(Math.round(f.cap))}</td>
    ${calCel(f.paro, f.n, false, true)}${calCel(f.paro_cap, f.cap, false, false, true)}${calCel(f.hoy, f.n, false)}
    ${calCel(f.p1, f.p1_n, par, true)}${calCel(f.t3, f.t3_n, par)}
    ${calCel(f.a60, f.a60_n, par, true)}${calCel(f.a90, f.a90_n, par)}${calCel(f.a120, f.a120_n, par)}</tr>`;
}

// ---------------------------------------------------------------- consulta
function calArgs(){
  const f = CAL.f, hoy = hoyHN(), y = +hoy.slice(0, 4), m = +hoy.slice(5, 7) - 1;
  const desde = f.meses === 0 ? '2025-01-01' : new Date(y, m - f.meses, f.agrupar === 'mes' ? 1 : 9, 12).toLocaleDateString('en-CA');
  const lista = v => v ? mfL(v) : null;
  return {
    p_desde: desde, p_hasta: null, p_agrupar: f.agrupar, p_frecuencias: lista(f.frecuencia), p_modalidades: lista(f.modalidad),
    p_bandas: lista(f.monto), p_asesores: lista(f.asesor), p_analistas: lista(f.analista),
    p_verificadores: lista(f.verificador), p_tipos_sol: lista(f.tipo)
  };
}
function calEsqueleto(){
  const fila = '<span class="sk sk-b" style="height:34px;border-radius:8px;margin-bottom:8px"></span>';
  return `<div class="cal-kps">${'<span class="sk sk-b" style="height:92px;border-radius:18px"></span>'.repeat(4)}</div>${fila.repeat(6)}`;
}
// Tarjeta de la pestaña (se pinta al abrir "Calidad" en Estadísticas)
const CAL_SECS = [['colocacion', 'Colocación'], ['segmentos', 'Análisis y origen'], ['ingreso', 'Por ingreso'], ['resultado', 'Resultado del negocio']];
function calidadHTML(){
  return stCard('Calidad de colocación', 'Cómo les va a los préstamos de cada cosecha: cuántos se atrasan en las primeras cuotas y cuántos terminan en Presencial. No depende del período elegido arriba.',
    `<div class="cal-dims" id="calSecs">${CAL_SECS.map(([k, t]) => `<button data-csec="${k}" class="${CAL.sec === k ? 'on' : ''}">${t}</button>`).join('')}</div><div id="stCal">` + calEsqueleto() + '</div>');
}
async function calidadPintar(){
  const el = $('#stCal'); if (!el) return;
  document.querySelectorAll('#calSecs [data-csec]').forEach(b => b.onclick = () => { CAL.sec = b.dataset.csec;
    document.querySelectorAll('#calSecs [data-csec]').forEach(x => x.classList.toggle('on', x === b)); calidadPintar(); });
  if (CAL.sec === 'segmentos') return calSegPintar();
  if (CAL.sec === 'resultado') return calResPintar();
  if (CAL.sec === 'ingreso') return calIngPintar();
  const mi = ++CAL.seq;
  if (!CAL.datos) el.innerHTML = calEsqueleto();
  else calRender();
  let r;
  try { r = await rpc('calidad_colocacion', calArgs()); }
  catch(e){ if (mi !== CAL.seq || !$('#stCal')) return; return $('#stCal').innerHTML = `<div class="alert err">${esc(errMsg(e))}</div>`; }
  if (mi !== CAL.seq || !$('#stCal') || CAL.sec !== 'colocacion') return;
  CAL.datos = r; calRender();
}

// ---------------------------------------------------------------- pantalla
function calControles(op){
  const f = CAL.f, chip = (k, v, t) => `<button data-cf="${k}" data-v="${v}" class="${String(f[k]) === String(v) ? 'on' : ''}">${t}</button>`;
  const sel = (k, t, opts) => `<label>${t}${mfHtml(`data-cs="${k}"`, 'Todos', opts, f[k])}</label>`;
  const personas = l => (l || []).map(x => [x.id, x.nombre]);
  const hayFiltro = ['frecuencia', 'modalidad', 'tipo', 'monto', 'asesor', 'analista', 'verificador'].some(k => f[k]);
  return `<div class="cal-ctl">
    <div class="cal-g"><span class="cal-l">Agrupar</span><div class="st-chips">${chip('agrupar', 'ciclo', 'Ciclo contable (9 al 8)')}${chip('agrupar', 'mes', 'Mes calendario')}</div></div>
    <div class="cal-g"><span class="cal-l">Rango</span><div class="st-chips">${chip('meses', 6, '6 meses')}${chip('meses', 12, '12 meses')}${chip('meses', 0, 'Todo')}</div></div>
    <button class="cal-lim" id="calMas" aria-expanded="${CAL.abierto}">${CAL.abierto ? 'Ocultar filtros' : 'Filtros'}${hayFiltro ? ' (activos)' : ''}</button>
    ${hayFiltro ? '<button class="cal-lim" id="calLimpiar">Quitar filtros</button>' : ''}</div>
    ${CAL.abierto ? `<div class="cal-fil">
      ${sel('frecuencia', 'Frecuencia de pago', Object.entries(CAL_FREC).filter(([k]) => k !== 'otra'))}
      ${sel('modalidad', 'Modalidad', Object.entries(CAL_MODAL))}
      ${sel('tipo', 'Tipo de solicitud', Object.entries(CAL_TIPO))}
      ${sel('monto', 'Monto del préstamo', Object.entries(CAL_MONTO).map(([k, v]) => [k, v[2]]))}
      ${sel('asesor', 'Asesor', personas(op.asesores))}
      ${sel('analista', 'Analista', personas(op.analistas))}
      ${sel('verificador', 'Verificador', personas(op.verificadores))}</div>
      <div class="st-nota">${ico('alert')}Asesor, analista y verificador desde octubre de 2026${ii(`Asesor, analista, verificador y tipo de solicitud solo existen para préstamos desde octubre de 2026, cuando empezaron a pasar por VerifyCredit.`, 'Cómo leer estos datos')}</div>` : ''}`;
}
function calRender(){
  const el = $('#stCal'), r = CAL.datos; if (!el || !r) return;
  if (r.vacio){ el.innerHTML = '<div class="empty">Todavía no hay cargas de Cobro guardadas para medir.</div>'; return; }
  const op = r.opciones || {}, meta = r.meta || {}, ag = meta.agrupar || CAL.f.agrupar;
  const cos = (r.filas || []).filter(x => x.dim === 'cosecha'), tot = (r.filas || []).find(x => x.dim === 'total');
  const ind = (a, b) => { const A = +tot?.[a] || 0, B = +tot?.[b] || 0; return B ? { p: A / B * 100, A, B } : null; };
  const p1 = ind('p1', 'p1_n'), t3 = ind('t3', 't3_n'), a90 = ind('a90', 'a90_n');
  const kp = (ic, t, x, pie) => stKp(ic, t, x ? `${calTxt(x.p)}` : '—', x ? `${calNum(x.A)} de ${calNum(x.B)} préstamos` : pie);
  const sinCompletas = 'Aparece cuando los primeros préstamos con registro completo cumplan el plazo';
  let h = calControles(op);
  if (!tot || !tot.n){
    el.innerHTML = h + '<div class="empty">No hay préstamos con esos filtros en el rango elegido.</div>' + calNota(meta);
    return calEventos(el);
  }
  h += `<div class="cal-kps">
    ${stKp('alert', 'Pararon en Presencial', calTxt(tot.paro / tot.n * 100), `${calNum(tot.paro)} de ${calNum(tot.n)} préstamos · ${calTxt(tot.paro_cap / (tot.cap || 1) * 100)} del capital`)}
    ${stKp('users', 'En Presencial hoy', calTxt(tot.hoy / tot.n * 100), `${calNum(tot.hoy)} de ${calNum(tot.n)} préstamos · ${L(Math.round(tot.hoy_cap))}`)}
    ${kp('clock', 'Atraso en la primera cuota', p1, sinCompletas)}
    ${kp('bars', '30+ días en 90 días', a90, sinCompletas)}</div>`;

  // Gráfica: porcentaje que paró en Presencial por cosecha
  h += stCard('Pararon en Presencial por cosecha', `Porcentaje de los préstamos de cada ${ag === 'mes' ? 'mes' : 'ciclo contable'} cuyo cliente llegó a Presencial. Las cosechas recientes todavía no tuvieron tiempo de caer, así que suben con los días.`,
    '<div class="chart" id="calGraf"></div>');

  // Tabla por cosecha
  const filas = cos.map(f => calFila(f, `${esc(calEtiqueta(f.k, ag))}${f.parcial ? `<small>${f.okc_n ? `${calNum(f.okc_n)} con registro completo` : 'datos parciales'}</small>` : ''}`)).join('');
  h += stCard('Cosechas', `${ag === 'mes' ? 'Mes calendario' : 'Ciclo contable del 9 al 8'} de desembolso. Toque o deje el cursor sobre un porcentaje para ver el número de préstamos.`,
    `<div class="cal-tab"><table class="t"><thead>${calTH.replace('{et}', ag === 'mes' ? 'Mes' : 'Ciclo')}</thead><tbody>${filas}${calFila(tot, 'Total del rango', 'cal-tot')}</tbody></table></div>`);

  // Desglose por una dimensión
  const dimFilas = (r.filas || []).filter(x => x.dim === CAL.dim).sort((a, b) => b.n - a.n);
  const bt = CAL_DIMS.map(([k, t]) => `<button data-cd="${k}" class="${CAL.dim === k ? 'on' : ''}">${t}</button>`).join('');
  h += stCard('Dónde se está colocando mal', 'Mismos indicadores sobre todo el rango, separados por la característica que elija. Sirve para ver qué grupo concentra más atrasos.',
    `<div class="cal-dims">${bt}</div><div class="cal-tab"><table class="t"><thead>${calTH.replace('{et}', CAL_DIMS.find(d => d[0] === CAL.dim)[1])}</thead><tbody>${
      dimFilas.length ? dimFilas.map(f => calFila(f, esc(calNombre(CAL.dim, f.k, op)))).join('') : '<tr><td colspan="11" class="muted small">Sin datos para esta separación.</td></tr>'}</tbody></table></div>`);

  h += calNota(meta);
  el.innerHTML = h;
  calEventos(el);
  const g = $('#calGraf');
  if (g) graficoBarras(g, cos.map(f => { const p = f.n ? f.paro / f.n * 100 : 0;
    return { l: calEtiqueta(f.k, ag, true), v: p, t: calTxt(p), tip: `${esc(calEtiqueta(f.k, ag))}<br>${f.paro} de ${f.n} préstamos pararon en Presencial<br>${L(Math.round(f.paro_cap))} de ${L(Math.round(f.cap))}${f.parcial ? '<br>Datos parciales' : ''}` }; }));
}
function calNota(meta){
  return `<div class="st-nota">${ico('cal')}Registro diario desde el ${calFecha(meta.primera_foto)}${ii(`Registro diario desde el ${calFecha(meta.primera_foto)} (${calNum(meta.dias_foto)} día${meta.dias_foto === 1 ? '' : 's'} guardados, último ${calFecha(meta.ultima_foto)}). Antes de esa fecha solo entran los préstamos que siguen activos, porque el sistema anterior no entrega los ya cancelados: por eso las cosechas viejas se ven peor de lo real.`, 'Cómo leer estos datos')}</div>
  <details class="st-det cal-def"><summary>Cómo se calcula cada indicador</summary><dl>
    <dt>Pararon en Presencial</dt><dd>El cliente del préstamo estuvo en la cartera Gestión Presencial o llegó a 30 días o más de atraso en alguna de las fotos diarias guardadas.</dd>
    <dt>% del capital</dt><dd>Lo mismo, pero medido en dinero colocado en vez de en número de préstamos.</dd>
    <dt>En Presencial hoy</dt><dd>Siguen en Presencial o con 30 días o más de atraso en la última carga.</dd>
    <dt>Primera cuota tardía</dt><dd>La cuota más antigua sin pagar es la primera del préstamo y lleva más de 3 días vencida. Solo cuenta préstamos que ya tuvieron tiempo de que esa cuota se venza.</dd>
    <dt>Tardío en las 3 primeras</dt><dd>Alguna de las 3 primeras cuotas pasó de 3 días vencida.</dd>
    <dt>30+ días en 60, 90 y 120</dt><dd>El préstamo llegó a 30 días o más de atraso antes de cumplir 60, 90 o 120 días de desembolsado. Solo cuenta préstamos que ya cumplieron ese tiempo.</dd>
    <dt>Registro completo</dt><dd>Los indicadores por cuota (primera cuota, 3 primeras y 30+ en 60, 90 y 120 días) solo cuentan préstamos desembolsados desde que empezó el registro diario, porque un atraso que ya se pagó antes no quedó guardado. Los préstamos más viejos sí cuentan para "Pararon en Presencial".</dd>
    <dt>Atraso por préstamo</dt><dd>El sistema reporta el atraso por cliente. Cada cuota vencida se asigna al préstamo más reciente del cliente que ya existía cuando esa cuota venció.</dd></dl></details>`;
}
function calEventos(el){
  el.querySelectorAll('[data-cf]').forEach(b => b.onclick = () => { const k = b.dataset.cf; CAL.f[k] = k === 'meses' ? +b.dataset.v : b.dataset.v; calidadPintar(); });
  el.querySelectorAll('[data-cs]').forEach(s => s.onchange = () => { CAL.f[s.dataset.cs] = s.dataset.v || ''; calidadPintar(); });
  el.querySelectorAll('[data-cd]').forEach(b => b.onclick = () => { CAL.dim = b.dataset.cd; calRender(); });
  $('#calMas') && ($('#calMas').onclick = () => { CAL.abierto = !CAL.abierto; calRender(); });
  $('#calLimpiar') && ($('#calLimpiar').onclick = () => { Object.assign(CAL.f, { frecuencia: '', modalidad: '', tipo: '', monto: '', asesor: '', analista: '', verificador: '' }); calidadPintar(); });
}


// ---------------------------------------------------------------- Análisis y origen (segmentos)
const CAL_SEGS = [
  ['canal', 'Canal de llegada', 'De dónde llegó el cliente'],
  ['verificacion', 'Tipo de verificación', 'Si se verificó solo el domicilio o también el trabajo'],
  ['nivel', 'Nivel de límite', 'Peldaño del análisis con el que se aprobó'],
  ['ingreso', 'Ingreso del cliente', 'Ingreso con el que se analizó'],
  ['monto_ingreso', 'Monto sobre ingreso', 'Cuánto pesa el préstamo frente al ingreso'],
  ['zona', 'Zona (ciudad)', 'Ciudad del domicilio'],
  ['velocidad', 'Velocidad de aprobación', 'Horas hábiles desde que se creó la solicitud hasta cerrarse'],
  ['excepcion', 'Excepciones', 'Política B, monto manual o tasa preferencial']];
const CAL_SEGN = { sin_dato: 'Sin dato', sin_solicitud: 'Sin solicitud en VerifyCredit', solo_domicilio: 'Solo domicilio', domicilio_y_trabajo: 'Domicilio y trabajo',
  facebook: 'Facebook', referido_cliente: 'Referido por cliente', referido_empleado: 'Referido por empleado', otro: 'Otro' };
async function calSegPintar(){
  const el = $('#stCal'); if (!el) return;
  const mi = ++CAL.seq;
  if (CAL.seg) calSegRender(); else el.innerHTML = calEsqueleto();
  let r;
  try { r = await rpc('calidad_segmentos', { p_desde: calArgs().p_desde, p_hasta: null }); }
  catch(e){ if (mi !== CAL.seq || !$('#stCal')) return; return $('#stCal').innerHTML = `<div class="alert err">${esc(errMsg(e))}</div>`; }
  if (mi !== CAL.seq || !$('#stCal') || CAL.sec !== 'segmentos') return;
  CAL.seg = r; calSegRender();
}
function calSegRender(){
  const el = $('#stCal'), r = CAL.seg; if (!el || !r) return;
  if (r.vacio){ el.innerHTML = '<div class="empty">Todavía no hay cargas de Cobro guardadas para medir.</div>'; return; }
  const meta = r.meta || {}, def = CAL_SEGS.find(x => x[0] === CAL.segDim) || CAL_SEGS[0];
  const filas = (r.filas || []).filter(x => x.dim === CAL.segDim);
  const tot = filas.reduce((a, f) => a + f.n, 0);
  const bt = CAL_SEGS.map(([k, t]) => `<button data-cg="${k}" class="${CAL.segDim === k ? 'on' : ''}">${t}</button>`).join('');
  const fila = f => { const p = f.n ? f.paro / f.n * 100 : 0, pc = f.cap ? f.paro_cap / f.cap * 100 : 0;
    return `<tr><td class="cal-et">${esc(CAL_SEGN[f.k] || f.k)}${f.n < 30 ? '<small>muestra pequeña</small>' : ''}</td><td class="num">${calNum(f.n)}</td><td class="num">${L(Math.round(f.cap || 0))}</td>
      ${calCel(f.paro, f.n, false, true)}<td class="num" style="${calHeat(pc)}" title="${L(Math.round(f.paro_cap))} de ${L(Math.round(f.cap || 0))}"><b>${calTxt(pc)}</b></td></tr>`; };
  el.innerHTML = `<div class="st-nota">${ico('alert')}Préstamos desde el ${calFecha(meta.primera_foto)}: ${calNum(tot)}${ii(`Mide los préstamos desembolsados desde que empezó el registro diario (${calFecha(meta.primera_foto)}), porque son los únicos con la historia completa de atraso. Hoy son ${calNum(tot)} préstamos: con tan pocos, los porcentajes todavía no son concluyentes. Se irán afinando solos cada día.`, 'Cómo leer estos datos')}</div>
    <div class="cal-dims">${bt}</div>
    ${stCard(def[1], def[2] + '. Porcentaje que paró en Presencial dentro de cada grupo.',
      `<div class="cal-tab"><table class="t"><thead><tr><th>${def[1]}</th><th class="num">Colocados</th><th class="num">Capital</th><th class="num cal-sep">Pararon en Presencial</th><th class="num">% del capital</th></tr></thead><tbody>${
        filas.length ? filas.map(fila).join('') : '<tr><td colspan="5" class="muted small">Sin datos para esta separación.</td></tr>'}</tbody></table></div>`)}
    ${stCard('Indicadores que se activarán con más datos', 'Estos indicadores necesitan información que hoy no se está guardando o que aún no existe.',
      `<ul class="cal-pend">
        <li><b>Referencias que contestaron:</b> requiere registrar el resultado de cada llamada a referencias en la verificación.</li>
        <li><b>Cruce de teléfonos:</b> requiere guardar si el teléfono del cliente coincidía con otros clientes en el momento de la solicitud.</li>
        <li><b>Fecha de pago contra día de planilla:</b> requiere la fecha de pago de cada cuota, que YIT no permite exportar.</li></ul>`)}`;
  el.querySelectorAll('[data-cg]').forEach(b => b.onclick = () => { CAL.segDim = b.dataset.cg; calSegRender(); });
}

// ---------------------------------------------------------------- Resultado del negocio
async function calResPintar(){
  const el = $('#stCal'); if (!el) return;
  const mi = ++CAL.seq;
  if (CAL.res) calResRender(); else el.innerHTML = calEsqueleto();
  const a = calArgs();
  let r;
  try { r = await rpc('calidad_resultado', { p_desde: a.p_desde, p_hasta: null, p_agrupar: a.p_agrupar }); }
  catch(e){ if (mi !== CAL.seq || !$('#stCal')) return; return $('#stCal').innerHTML = `<div class="alert err">${esc(errMsg(e))}</div>`; }
  if (mi !== CAL.seq || !$('#stCal') || CAL.sec !== 'resultado') return;
  CAL.res = r; calResRender();
}
function calResRender(){
  const el = $('#stCal'), r = CAL.res; if (!el || !r) return;
  if (r.vacio){ el.innerHTML = '<div class="empty">Todavía no hay préstamos cargados desde Históricos.</div>'; return; }
  const meta = r.meta || {}, ag = meta.agrupar || CAL.f.agrupar, fs = r.filas || [];
  const S_ = k => fs.reduce((a, f) => a + (+f[k] || 0), 0);
  const n = S_('n'), cap = S_('cap'), mala = S_('mala_n'), malac = S_('mala_cap'), inc = S_('incob_cap'), saldo = S_('saldo'), saldom = S_('saldo_mala');
  const pc = (a, b) => b ? calTxt(a / b * 100) : '—';
  const fila = (f, et, cls) => { const p = f.n ? f.mala_n / f.n * 100 : 0, pcap = f.cap ? f.mala_cap / f.cap * 100 : 0;
    return `<tr${cls ? ` class="${cls}"` : ''}><td class="cal-et">${esc(et ?? calEtiqueta(f.k, ag))}</td><td class="num">${calNum(f.n)}</td><td class="num">${L(Math.round(f.cap))}</td>
      <td class="num cal-sep" style="${calHeat(p)}" title="${f.mala_n} de ${f.n}"><b>${calTxt(p)}</b><small>${f.mala_n}/${f.n}</small></td>
      <td class="num" style="${calHeat(pcap)}" title="${L(Math.round(f.mala_cap))} de ${L(Math.round(f.cap))}"><b>${calTxt(pcap)}</b></td>
      <td class="num">${calNum(f.presencial)}</td><td class="num">${calNum(f.recup)}</td><td class="num">${calNum(f.incob)}</td>
      <td class="num cal-sep">${L(Math.round(f.saldo))}</td><td class="num">${L(Math.round(f.saldo_mala))}</td><td class="num">${calNum(f.cancelados)}</td></tr>`; };
  const tot = { k: '', n, cap, mala_n: mala, mala_cap: malac, presencial: S_('presencial'), recup: S_('recup'), incob: S_('incob'), saldo, saldo_mala: saldom, cancelados: S_('cancelados') };
  el.innerHTML = `<div class="st-nota">${ico('cal')}YIT al ${calFecha(meta.base)}, actualizado con Cobro (última: ${calFecha(meta.cobro)})${meta.completa ? '' : ' · falta la lista con todas las carteras'}${ii(`Parte del listado de préstamos de YIT cargado en Históricos (${calFecha(meta.base)}) y se actualiza solo con cada carga de Cobro (última: ${calFecha(meta.cobro)}): cada préstamo toma su cartera de hoy y, si ya no viene en la lista, cuenta como cancelado. ${meta.completa ? 'La última carga trae todas las carteras, incluidas Recuperación, Investigación e Incobrables.' : 'La última carga solo trae las carteras de Cobro: para que Recuperación, Investigación e Incobrables también se actualicen, suba la lista de préstamos con todas las carteras.'} Incluye los préstamos ya cancelados, así que no tiene el sesgo de las cosechas viejas.`, 'Cómo leer estos datos')}</div>
    ${calControlesRes()}
    <div class="cal-kps">
      ${stKp('alert', 'Colocado que cayó en mora', pc(mala, n), `${calNum(mala)} de ${calNum(n)} préstamos en Presencial, Recuperación, Investigación o Incobrables`)}
      ${stKp('bars', 'Capital colocado en mora', pc(malac, cap), `${L(Math.round(malac))} de ${L(Math.round(cap))}`)}
      ${stKp('users', 'Capital ya incobrable', pc(inc, cap), `${L(Math.round(inc))} en carteras de Incobrables`)}
      ${stKp('clock', 'Saldo pendiente en mora', pc(saldom, saldo), `${L(Math.round(saldom))} de ${L(Math.round(saldo))} de saldo`)}</div>
    ${stCard('Resultado por cosecha', `Cartera actual de los préstamos desembolsados en cada ${ag === 'mes' ? 'mes' : 'ciclo contable'}. "En mora" suma Presencial, Recuperación, Investigación e Incobrables.`,
      `<div class="cal-tab"><table class="t"><thead><tr><th>${ag === 'mes' ? 'Mes' : 'Ciclo'}</th><th class="num">Colocados</th><th class="num">Capital</th><th class="num cal-sep">En mora</th><th class="num">% del capital</th><th class="num">Presencial</th><th class="num">Recup. / Invest.</th><th class="num">Incobrables</th><th class="num cal-sep">Saldo pendiente</th><th class="num">Saldo en mora</th><th class="num">Cancelados</th></tr></thead><tbody>${
        fs.map(f => fila(f)).join('')}${fs.length ? fila(tot, 'Total del rango', 'cal-tot') : '<tr><td colspan="11" class="muted small">Sin datos.</td></tr>'}</tbody></table></div>`)}
    ${stCard('Todavía no se pueden medir', 'Se activarán cuando se acumulen los datos.',
      `<ul class="cal-pend">
        <li><b>Recuperación tras el primer atraso:</b> cuánto se recupera de lo que se atrasó. Hay registro diario desde el ${calFecha('2026-11-28')}; los primeros atrasos reales de préstamos nuevos aparecen desde finales de diciembre.</li>
        <li><b>Intereses cobrados contra pérdida:</b> el listado actual no separa interés de capital por cohorte; se habilitará con el registro de pagos.</li>
        <li><b>Refinanciamientos:</b> el listado no marca el origen del refinanciamiento; se medirá desde las solicitudes de VerifyCredit.</li></ul>`)}`;
}
function calControlesRes(){
  const f = CAL.f, chip = (k, v, t) => `<button data-cr="${k}" data-v="${v}" class="${String(f[k]) === String(v) ? 'on' : ''}">${t}</button>`;
  setTimeout(() => document.querySelectorAll('#stCal [data-cr]').forEach(b => b.onclick = () => { const k = b.dataset.cr; CAL.f[k] = k === 'meses' ? +b.dataset.v : b.dataset.v; CAL.res = null; calResPintar(); }), 0);
  return `<div class="cal-ctl"><div class="cal-g"><span class="cal-l">Agrupar</span><div class="st-chips">${chip('agrupar', 'ciclo', 'Ciclo contable (9 al 8)')}${chip('agrupar', 'mes', 'Mes calendario')}</div></div>
    <div class="cal-g"><span class="cal-l">Rango</span><div class="st-chips">${chip('meses', 6, '6 meses')}${chip('meses', 12, '12 meses')}${chip('meses', 0, 'Todo')}</div></div></div>`;
}

// ---------------------------------------------------------------- Por ingreso (rangos de L 3,000)
// Clientes con préstamo desembolsado en VerifyCredit, según el ingreso promedio con el que se analizó su última solicitud.
async function calIngPintar(){
  const el = $('#stCal'); if (!el) return;
  const mi = ++CAL.seq;
  if (CAL.ing) calIngRender(); else el.innerHTML = calEsqueleto();
  let r;
  try { r = await rpc('calidad_ingreso', { p_paso: 3000, p_inicio: 10000 }); }
  catch(e){ if (mi !== CAL.seq || !$('#stCal')) return; return $('#stCal').innerHTML = `<div class="alert err">${esc(errMsg(e))}</div>`; }
  if (mi !== CAL.seq || !$('#stCal') || CAL.sec !== 'ingreso') return;
  CAL.ing = calIngTope(r, 31000); calIngRender();
}
// Junta en un solo rango todo lo que va de "tope" en adelante (L 31,000 o más)
function calIngTope(r, tope){
  const fs = r?.filas || [], bajo = fs.filter(f => f.desde == null || f.desde < tope), alto = fs.filter(f => f.desde != null && f.desde >= tope);
  if (!alto.length) return { ...r, meta: { ...(r?.meta || {}), tope } };
  const sum = k => alto.reduce((a, f) => a + (+f[k] || 0), 0), n = sum('n'), prom = k => n ? Math.round(alto.reduce((a, f) => a + (+f[k] || 0) * f.n, 0) / n) : 0;
  const u = { desde: tope, hasta: null, ing: prom('ing'), monto: prom('monto') };
  ['n', 'pres', 'hoy', 'n30', 'pres30', 'activos', 'buenos', 'al_dia', 'atraso', 'cancel'].forEach(k => u[k] = sum(k));
  return { ...r, filas: [...bajo, u], meta: { ...(r.meta || {}), tope } };
}
// Celda verde: porcentaje al día sobre los buenos (entre más alto, más intenso)
function calBueno(a, b){
  if (!b) return '<td class="num cal-sep cal-na">—</td>';
  const p = a / b * 100;
  return `<td class="num cal-sep" style="background:color-mix(in srgb,var(--green) ${Math.min(30, Math.max(4, Math.round(p * 0.3)))}%,transparent)" title="${a} de ${b} buenos clientes"><b>${calTxt(p)}</b><small>${a}/${b}</small></td>`;
}
function calIngRango(f){ return f.desde == null ? `Menos de ${L(f.hasta)}` : f.hasta == null ? `${L(f.desde)} o más` : `${L(f.desde)} a ${L(f.hasta - 1)}`; }
function calIngRender(){
  const el = $('#stCal'), r = CAL.ing; if (!el || !r) return;
  const fs = r.filas || [], meta = r.meta || {}, mad = CAL.ingVista === 'maduros';
  if (!fs.length){ el.innerHTML = '<div class="empty">Todavía no hay préstamos desembolsados con ingreso promedio registrado.</div>'; return; }
  const S_ = k => fs.reduce((a, f) => a + (+f[k] || 0), 0);
  const n = S_('n'), pres = S_('pres'), hoy = S_('hoy'), n30 = S_('n30'), p30 = S_('pres30');
  const base = f => mad ? f.n30 : f.n, cae = f => mad ? f.pres30 : f.pres;
  const pc = (a, b) => b ? calTxt(a / b * 100) : '—';
  // Rango con más caída (solo grupos de 10 o más para no exagerar con muestras mínimas)
  const peor = fs.filter(f => base(f) >= 10).sort((a, b) => cae(b) / base(b) - cae(a) / base(a))[0];
  const chip = (v, t) => `<button data-ciw="${v}" class="${CAL.ingVista === v ? 'on' : ''}">${t}</button>`;
  const fila = f => { const b = base(f), a = cae(f);
    return `<tr><td class="cal-et">${esc(calIngRango(f))}${b < 30 ? '<small>muestra pequeña</small>' : ''}</td><td class="num">${calNum(f.n)}</td><td class="num">${calNum(f.n30)}</td>
      ${calCel(a, b, false, true)}<td class="num">${calNum(f.hoy)}</td>
      <td class="num cal-sep">${L(Math.round(f.ing))}</td><td class="num">${L(Math.round(f.monto))}</td></tr>`; };
  el.innerHTML = `<div class="st-nota">${ico('alert')}Cómo se cuenta cada cliente${ii(`Cada cliente cuenta una vez, con el ingreso promedio de su última solicitud desembolsada en VerifyCredit (nuevos, reingresos y refinanciamientos). Un cliente "pasó a Presencial" si estuvo en Gestión Presencial, llegó a 30 días o más de atraso en el registro diario (desde el ${calFecha(meta.primera_foto)}) o hoy está en Presencial según Cobro. La situación de hoy (Presencial, al día o con atraso) sale de la <b>carga de Cobro del ${calFecha(meta.ultima_foto)}</b>. El listado de YIT cargado en Históricos solo se usa como antecedente: si un cliente llegó a Recuperación, Investigación o Incobrables, cuenta como que pasó a Presencial.`, 'Cómo leer estos datos')}</div>
    <div class="cal-ctl"><div class="cal-g"><span class="cal-l">Medir sobre</span><div class="st-chips">${chip('maduros', 'Préstamos con 30 días o más')}${chip('todos', 'Todos los préstamos')}</div></div></div>
    <div class="cal-kps">
      ${stKp('alert', 'Pasaron a Presencial', pc(mad ? p30 : pres, mad ? n30 : n), `${calNum(mad ? p30 : pres)} de ${calNum(mad ? n30 : n)} clientes`)}
      ${stKp('users', 'En Presencial hoy', pc(hoy, n), `${calNum(hoy)} de ${calNum(n)} clientes`)}
      ${stKp('bars', 'Rango con más caída', peor ? pc(cae(peor), base(peor)) : '—', peor ? `${calIngRango(peor)} · ${cae(peor)} de ${base(peor)}` : 'Sin grupos de 10 o más')}
      ${stKp('cal', 'Ingreso más alto registrado', L(Math.round(meta.max || 0)), `Rangos de ${L(meta.paso || 3000)} de ${L(meta.inicio || 10000)} a ${L(meta.tope || 31000)}, y uno de ${L(meta.tope || 31000)} en adelante`)}</div>
    ${stCard('Pasaron a Presencial por rango de ingreso', mad ? 'Solo clientes cuyo último préstamo ya cumplió 30 días: los recientes todavía no tuvieron tiempo de atrasarse.' : 'Todos los clientes, incluidos los desembolsados hace menos de 30 días (bajan el porcentaje porque aún no pueden caer).', '<div class="chart" id="calIngGraf"></div>')}
    ${stCard('Tabla por rango', 'Los rangos sin clientes no se muestran. Toque o deje el cursor sobre un porcentaje para ver el número de clientes.',
      `<div class="cal-tab"><table class="t"><thead><tr><th>Ingreso promedio</th><th class="num">Clientes</th><th class="num">Con 30+ días</th><th class="num cal-sep">Pasaron a Presencial</th><th class="num">En Presencial hoy</th><th class="num cal-sep">Ingreso prom.</th><th class="num">Monto prom.</th></tr></thead><tbody>${
        fs.map(fila).join('')}<tr class="cal-tot"><td class="cal-et">Total</td><td class="num">${calNum(n)}</td><td class="num">${calNum(n30)}</td>${calCel(mad ? p30 : pres, mad ? n30 : n, false, true)}<td class="num">${calNum(hoy)}</td><td class="num cal-sep"></td><td class="num"></td></tr></tbody></table></div>`)}
    ${stCard('Buenos clientes por rango de ingreso', `Clientes desembolsados en VerifyCredit (desde el ${calFecha(meta.desde_vc)}) cuyo préstamo sigue vigente y no están en Presencial, Recuperación, Investigación ni Incobrables. "Al día" = sin cuotas vencidas en la última carga de Cobro (${calFecha(meta.ultima_foto)}).`,
      `<div class="cal-tab"><table class="t"><thead><tr><th>Ingreso promedio</th><th class="num">Clientes</th><th class="num">Buenos</th><th class="num cal-sep">Al día</th><th class="num">Con atraso (1 a 29 días)</th><th class="num cal-sep">Cancelaron sin caer</th></tr></thead><tbody>${
        fs.map(f => `<tr><td class="cal-et">${esc(calIngRango(f))}${(f.buenos || 0) < 30 ? '<small>muestra pequeña</small>' : ''}</td><td class="num">${calNum(f.n)}</td>
          <td class="num" title="${f.buenos || 0} de ${f.n} clientes">${calNum(f.buenos)}<small>${calTxt(f.n ? (f.buenos || 0) / f.n * 100 : 0)}</small></td>
          ${calBueno(f.al_dia, f.buenos)}<td class="num">${calNum(f.atraso)}</td><td class="num cal-sep">${calNum(f.cancel)}</td></tr>`).join('')}
        <tr class="cal-tot"><td class="cal-et">Total</td><td class="num">${calNum(n)}</td><td class="num">${calNum(S_('buenos'))}<small>${pc(S_('buenos'), n)}</small></td>${calBueno(S_('al_dia'), S_('buenos'))}<td class="num">${calNum(S_('atraso'))}</td><td class="num cal-sep">${calNum(S_('cancel'))}</td></tr></tbody></table></div>`)}`;
  el.querySelectorAll('[data-ciw]').forEach(b => b.onclick = () => { CAL.ingVista = b.dataset.ciw; calIngRender(); });
  const g = $('#calIngGraf');
  if (g) graficoBarras(g, fs.filter(f => base(f) > 0).map(f => { const p = cae(f) / base(f) * 100;
    return { l: f.desde == null ? '<10k' : f.hasta == null ? `${Math.round(f.desde / 1000)}k+` : `${Math.round(f.desde / 1000)}-${Math.round(f.hasta / 1000)}k`, v: p, t: calTxt(p),
      tip: `${esc(calIngRango(f))}<br>${cae(f)} de ${base(f)} clientes pasaron a Presencial${base(f) < 30 ? '<br>Muestra pequeña' : ''}` }; }));
}
