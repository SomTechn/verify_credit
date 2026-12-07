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
  dim: 'frecuencia', abierto: false, datos: null, seq: 0
};
const CAL_MONTO = { b1: [null, 4999.99, 'Menos de L 5,000'], b2: [5000, 9999.99, 'L 5,000 a 9,999'], b3: [10000, 19999.99, 'L 10,000 a 19,999'], b4: [20000, null, 'L 20,000 o más'] };
const CAL_TIPO = { nuevo: 'Nuevo', reingreso: 'Reingreso', refinanciamiento: 'Refinanciamiento', cambio_modalidad: 'Cambio de modalidad', reestructuracion: 'Reestructuración', sin_solicitud: 'Sin solicitud en VerifyCredit' };
const CAL_FREC = { semanal: 'Semanal', quincenal: 'Quincenal', mensual: 'Mensual', otra: 'Otra' };
const CAL_MODAL = { nivelado: 'Nivelado', solo_interes: 'Solo interés' };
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
  const mt = f.monto ? CAL_MONTO[f.monto] : null;
  return {
    p_desde: desde, p_hasta: null, p_agrupar: f.agrupar, p_frecuencia: f.frecuencia || null, p_modalidad: f.modalidad || null,
    p_monto_min: mt ? mt[0] : null, p_monto_max: mt ? mt[1] : null, p_asesor: f.asesor || null, p_analista: f.analista || null,
    p_verificador: f.verificador || null, p_tipo_sol: f.tipo || null
  };
}
function calEsqueleto(){
  const fila = '<span class="sk sk-b" style="height:34px;border-radius:8px;margin-bottom:8px"></span>';
  return `<div class="cal-kps">${'<span class="sk sk-b" style="height:92px;border-radius:18px"></span>'.repeat(4)}</div>${fila.repeat(6)}`;
}
// Tarjeta de la pestaña (se pinta al abrir "Calidad" en Estadísticas)
function calidadHTML(){
  return stCard('Calidad de colocación', 'Cómo les va a los préstamos de cada cosecha: cuántos se atrasan en las primeras cuotas y cuántos terminan en Presencial. No depende del período elegido arriba.',
    '<div id="stCal">' + calEsqueleto() + '</div>');
}
async function calidadPintar(){
  const el = $('#stCal'); if (!el) return;
  const mi = ++CAL.seq;
  if (!CAL.datos) el.innerHTML = calEsqueleto();
  let r;
  try { r = await rpc('calidad_colocacion', calArgs()); }
  catch(e){ if (mi !== CAL.seq || !$('#stCal')) return; return $('#stCal').innerHTML = `<div class="alert err">${esc(errMsg(e))}</div>`; }
  if (mi !== CAL.seq || !$('#stCal')) return;
  CAL.datos = r; calRender();
}

// ---------------------------------------------------------------- pantalla
function calControles(op){
  const f = CAL.f, chip = (k, v, t) => `<button data-cf="${k}" data-v="${v}" class="${String(f[k]) === String(v) ? 'on' : ''}">${t}</button>`;
  const sel = (k, t, opts) => `<label>${t}<select data-cs="${k}"><option value="">Todos</option>${opts.map(([v, x]) => `<option value="${esc(v)}"${f[k] === v ? ' selected' : ''}>${esc(x)}</option>`).join('')}</select></label>`;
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
      <div class="st-nota">${ico('alert')}Asesor, analista, verificador y tipo de solicitud solo existen para préstamos desde octubre de 2026, cuando empezaron a pasar por VerifyCredit.</div>` : ''}`;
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
  return `<div class="st-nota">${ico('cal')}Registro diario desde el ${calFecha(meta.primera_foto)} (${calNum(meta.dias_foto)} día${meta.dias_foto === 1 ? '' : 's'} guardados, último ${calFecha(meta.ultima_foto)}). Antes de esa fecha solo entran los préstamos que siguen activos, porque el sistema anterior no entrega los ya cancelados: por eso las cosechas viejas se ven peor de lo real.</div>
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
  el.querySelectorAll('[data-cs]').forEach(s => s.onchange = () => { CAL.f[s.dataset.cs] = s.value; calidadPintar(); });
  el.querySelectorAll('[data-cd]').forEach(b => b.onclick = () => { CAL.dim = b.dataset.cd; calRender(); });
  $('#calMas') && ($('#calMas').onclick = () => { CAL.abierto = !CAL.abierto; calRender(); });
  $('#calLimpiar') && ($('#calLimpiar').onclick = () => { Object.assign(CAL.f, { frecuencia: '', modalidad: '', tipo: '', monto: '', asesor: '', analista: '', verificador: '' }); calidadPintar(); });
}
