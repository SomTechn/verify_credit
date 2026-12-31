// ================== Oportunidad de colocación: Reingresar y Estadísticas ==================
// (22-dic-2026, pedido de Somar) El módulo Refinanciar pasa a llamarse «Oportunidad de colocación» con tres pestañas:
//  · Refinanciar: lo de siempre (index.html, rfPintar).
//  · Reingresar: clientes que cancelaron su préstamo y ya no tienen préstamo activo. Se detectan solos con la lista de
//    préstamos de la carga diaria de Cobro (reing_sync) y al empezar se tomaron los cancelados de la exportación del
//    04/12/2026. El análisis y la gestión (Aplica, contactado, límite, comentarios) se guardan en refi_clientes con la
//    misma clave, así que el detalle es el mismo de Refinanciar con balance 0 (la oferta es el monto completo).
//  · Estadísticas: refinanciamientos y reingresos desembolsados que salen de esta gestión (oport_estadisticas).
// RF se declara en index.html después de cargar este archivo: no tocarlo al cargar.

const RG = { d:null, cargado:false, cargando:false, cargadoAt:0, q:'', gf:'listos', etapa:'pendiente', orden:'reciente' };
const OC = { pest:'refi', est:{ rango:null, d:null, n:0 } };
// Carteras que no se ofrecen de nuevo sin revisar: cobro presencial, mora, incobrables, recuperación, investigación, zonas
const RG_CART_MAL = /presencial|mora|incobr|recuper|investig|zona|tipo b/i;
const RG_TARD = () => +(S.params?.refi_tardios_no_aplica) || 2;

async function rgCargar(forzar){
  if (RG.cargando || (RG.cargado && !forzar)) return;
  RG.cargando = true;
  try {
    if (navigator.onLine && (rol() === 'admin' || rol() === 'analista' || rol() === 'asesor' || esGerente())) await rpc('reing_sync').catch(() => null);
    RG.d = await rpc('reing_datos') || []; RG.cargado = true; RG.cargadoAt = Date.now();
    KV.set(ck('reing'), RG.d);
  } catch(e){
    const k = await KV.get(ck('reing'));
    if (k){ RG.d = k; RG.cargado = true; toast(esRed(e) ? 'Sin señal: mostrando la última copia guardada' : errMsg(e), !esRed(e)); }
    else toast(esRed(e) ? 'Sin señal: esta sección necesita conexión la primera vez' : errMsg(e), true);
  } finally { RG.cargando = false; }
}

// Fila con la misma forma que las de Refinanciar (rfCalcular) para usar el mismo detalle y análisis
function rgArmar(x){
  const g = RF.gest?.[x.k] || {}, carts = (x.carts || []).filter(Boolean);
  const presCart = carts.find(c => RG_CART_MAL.test(c));
  const motivos = [];
  if (x.pres || presCart) motivos.push({ k:'pres', t:presCart ? `Estuvo en ${presCart}` : 'Estuvo en cobro presencial' });
  if (x.arreglo) motivos.push({ k:'arreglo', t:'Tuvo arreglo de pago' });
  if (+x.tard > 0) motivos.push({ k:'tard', t:`${x.tard} pago${x.tard > 1 ? 's' : ''} tardío${x.tard > 1 ? 's' : ''} (hasta ${x.tard_max} días)` });
  if (+x.atr_salida > 3) motivos.push({ k:'atr', t:`Tenía ${x.atr_salida} días de atraso al salir` });
  const bloqEstado = /bloque|vetad/i.test(x.estado || '');
  const bloq = !!g.bloqueado || bloqEstado;
  const limG = g.limite == null ? null : Number(g.limite);
  const base = limG ?? (+x.cap || 0);
  const noAplica = g.aplica === 'no', reingreso = !x.activo;
  const listo = !bloq && !motivos.length && !reingreso;
  const elegible = !bloq && !noAplica && !reingreso && base > 0;
  const pausa = typeof rfPausa === 'function' ? rfPausa(g) : null;
  const etapa = reingreso ? 'reingreso' : bloq ? 'bloqueado' : noAplica ? 'noaplica' : g.contactado ? 'contactado' : g.aplica === 'si' ? 'aplica' : pausa ? 'pausa' : 'pendiente';
  // Antigüedad del cliente (desde su primer préstamo) para el análisis
  let an = null;
  if (x.primero){ const d0 = new Date(String(x.primero).slice(0, 10) + 'T12:00'), dias = Math.max(0, Math.round((new Date(hoyHN() + 'T12:00') - d0) / 864e5));
    an = { dias, meses:Math.floor(dias / 30.44), txt:aniosMeses(String(x.primero).slice(0, 10)), cumple:dias > (S.params?.refi_meses_aumento ?? 3) * 30 }; }
  const sol = (S.sols || []).find(s => s.tipo !== 'nuevo' && s.id > 0 && rfKey(s.nombre_cliente) === x.k && !CERRADAS.includes(s.estado)) || null;
  return { reing:true, x, k:x.k, nombre:x.nombre, tipo:x.t || '', dia:'', fecha:x.f, capital:+x.cap || 0, nPrest:+x.n || 1,
    prest:[{ f:x.f, t:x.t || '', cap:+x.cap || 0, bal:0 }], balance:0,
    pd:{ monto:0, n:0, max:0, list:[], total:0, maxTot:0, menor:0, nm:0 }, atraso:false, debeCuota:false,
    limG, sugerido:+x.cap || 0, bruto:base, disp:elegible ? base : 0, elegible, noAplica, bloq, bloqEstado, pres:null,
    motivos, listo, reingreso, etapa, g, sol, an, aumento:false, nv:null, nvAum:false, pausa };
}
function rgFilas(){ return (RG.d || []).map(rgArmar); }
// Para el detalle (rfPintarDetalle) y rfGuardar: busca la fila de un cliente de Reingresar
function rgFila(k){ const x = (RG.d || []).find(y => y.k === k); return x ? rgArmar(x) : null; }

// Fecha en que canceló: exacta desde la carga diaria de Cobro; si no, aproximada con la última cuota del plan
// (reporte de cuotas de YIT desde el 01/05/2026: al cancelar, YIT marca pagadas las cuotas que faltaban)
const rgFin = r => r.x.cancelado || r.x.plan_fin || null;
const rgSeisMeses = () => { const d = new Date(hoyHN() + 'T12:00'); d.setMonth(d.getMonth() - 6); return d.toLocaleDateString('en-CA'); };
const RG_ETAPAS = [['pendiente','Pendiente'],['aplica','Aplica'],['pausa','En pausa'],['noaplica','No aplica'],['contactado','Contactado'],['todos','Todos']];
const RG_GF = {
  listos:r => r.listo,
  revisar:r => !r.reingreso && !r.bloq && r.motivos.length > 0,
  pres:r => !r.reingreso && r.motivos.some(m => m.k === 'pres'),
  tard:r => !r.reingreso && r.motivos.some(m => m.k !== 'pres'),
  seis:r => !r.reingreso && (rgFin(r) || '') >= rgSeisMeses(),
  bloq:r => !r.reingreso && r.bloq,
  reing:r => r.reingreso,
  todas:() => true };
const RG_GFS = [['listos','Listos para ofrecer'],['seis','Últimos 6 meses'],['revisar','Por revisar'],['pres','Pasaron por presencial'],['tard','Arreglo o atrasos'],['bloq','Bloqueados'],['reing','Ya reingresaron'],['todas','Todos']];
const rgSinEtapa = () => ['bloq','reing','todas'].includes(RG.gf);

function rgFiltrar(rows){
  const q = RG.q.trim() ? rfKey(RG.q).replace(/-/g, ' ') : '', f = RG_GF[RG.gf] || RG_GF.listos;
  const out = rows.filter(r => (rgSinEtapa() || RG.etapa === 'todos' || r.etapa === RG.etapa) && f(r) && (!q || rfKey(r.nombre).replace(/-/g, ' ').includes(q)));
  const fc = r => rgFin(r) || '0000';
  const by = { reciente:(a, b) => fc(b).localeCompare(fc(a)) || String(b.fecha || '').localeCompare(String(a.fecha || '')),
    monto:(a, b) => b.bruto - a.bruto, nombre:(a, b) => a.nombre.localeCompare(b.nombre, 'es'),
    prestamos:(a, b) => b.nPrest - a.nPrest || b.bruto - a.bruto, antig:(a, b) => (b.an?.dias ?? -1) - (a.an?.dias ?? -1) };
  return out.sort(by[RG.orden] || by.reciente);
}

// ---------- Pestañas del módulo ----------
function ocTabsHTML(){
  const p = [['refi','Refinanciar'],['reing','Reingresar'],['est','Estadísticas']];
  return `<div class="bd-navw oc-navw"><button type="button" class="bd-f izq" data-f="-1" aria-label="Anterior" hidden>${ico('chevL')}</button>
    <div class="subtabs bd-nav oc-tabs">${p.map(([k, t]) => `<button type="button" data-oc="${k}" class="${OC.pest === k ? 'on' : ''}">${t}</button>`).join('')}</div>
    <button type="button" class="bd-f der" data-f="1" aria-label="Siguiente" hidden>${ico('chevR')}</button></div>`;
}
function ocTabsEnlazar(){
  const w = $('#main .oc-navw'); if (!w) return;
  w.querySelectorAll('[data-oc]').forEach(b => b.onclick = () => { if (OC.pest === b.dataset.oc) return; OC.pest = b.dataset.oc; window.scrollTo(0, 0); pintarRefi(); });
  if (typeof bdFlechas === 'function') bdFlechas(w);
}
// Fila de botones con flechas en PC (se desliza en el celular)
const rgFila3 = (id, html) => `<div class="bd-navw" id="${id}W"><button type="button" class="bd-f izq" data-f="-1" aria-label="Anterior" hidden>${ico('chevL')}</button><div class="subtabs bd-nav" id="${id}">${html}</div><button type="button" class="bd-f der" data-f="1" aria-label="Siguiente" hidden>${ico('chevR')}</button></div>`;

// ---------- Reingresar ----------
async function rgPintarPantalla(){
  $('#main').innerHTML = `${ocTabsHTML()}<div id="rgHead"></div><div id="rgTop"></div>
    ${rgFila3('rgEst', '')}
    ${rgFila3('rgGf', '')}
    <div class="search"><input id="rgQ" type="search" placeholder="Buscar cliente…" value="${esc(RG.q)}" autocomplete="off">
      <select id="rgOrden" style="width:auto;flex:none">
        <option value="reciente">Canceló más reciente</option><option value="monto">Mayor oferta</option><option value="prestamos">Más préstamos</option>
        <option value="antig">Más antigüedad</option><option value="nombre">Nombre A-Z</option></select></div>
    <div class="small muted" id="rgCount" style="margin:-2px 0 8px"></div>
    <div id="rgLista"><div class="empty">Cargando…</div></div>`;
  ocTabsEnlazar();
  $('#rgOrden').value = RG.orden;
  let tq; $('#rgQ').oninput = e => { clearTimeout(tq); tq = setTimeout(() => { RG.q = e.target.value; rgPintarLista(); }, 150); };
  $('#rgOrden').onchange = e => { RG.orden = e.target.value; rgPintarLista(); };
  await Promise.all([rfCargar(), rgCargar(Date.now() - RG.cargadoAt > 120000)]);
  if (S.tab !== 'refi' || OC.pest !== 'reing') return;
  if (RF.det && rfPintarDetalle()) return;
  rgPintar();
}
function rgPintar(){
  if (S.tab !== 'refi' || OC.pest !== 'reing' || !$('#rgTop')) return;
  const rows = rgFilas(), act = rows.filter(r => !r.reingreso);
  const listos = act.filter(r => r.listo), cont = act.filter(r => r.g.contactado), ap = act.filter(r => r.g.aplica === 'si'), reing = rows.filter(r => r.reingreso);
  const seis = act.filter(RG_GF.seis);
  $('#rgHead').innerHTML = `<div class="row" style="flex-wrap:wrap;margin-bottom:10px">
    <div style="flex:1;min-width:200px"><div style="font:700 calc(17px + var(--fs,0px)) Poppins,Inter,sans-serif">Clientes para reingresar${ii(`<p>Clientes de las carteras <b>Gestión Telefónica</b> y <b>Telefónica #2</b> que <b>cancelaron</b> su préstamo y ya no tienen préstamo activo.</p><p>Se agregan solos cada día con la lista de préstamos de la carga de <b>Cobro</b>: el cliente que estaba ayer y hoy ya no aparece (y no refinanció) entra aquí con la fecha exacta en que canceló.</p><p>Para los que cancelaron antes, la fecha es <b>aproximada</b>: es la última cuota de su plan en el reporte de cuotas de YIT (desde el 01/05/2026), porque al cancelar YIT marca pagadas las cuotas que faltaban. Si no tiene cuotas en ese reporte, canceló antes del 01/05/2026.</p><p><b>Listos para ofrecer</b>: sin paso por cobro presencial, mora o incobrables, sin arreglo de pago, sin pagos tardíos registrados y sin bloqueo. Los pagos de antes del 30/11/2026 no están en VerifyCredit: se revisan en el análisis, pegando el reporte de pagos.</p><p>La oferta es el límite que ponga el analista o, si no tiene, el monto de su último préstamo.</p>`, 'Clientes para reingresar')}</div>
      <div class="small muted">${act.length} clientes sin préstamo activo · ${seis.length} cancelaron en los últimos 6 meses</div></div>
    <button class="btn sm ghost" id="rgExp">⬇ Exportar Excel</button></div>`;
  $('#rgExp').onclick = e => run(e.target, rgExportar);
  const sum = l => l.reduce((a, r) => a + (r.elegible ? r.bruto : 0), 0);
  $('#rgTop').innerHTML = `<div class="kpis">
    <div class="kpi" style="border-top:3px solid var(--brand)"><div class="l" style="color:var(--brand)">Listos para ofrecer</div><div class="v" style="font-size:calc(21px + var(--fs,0px))">${rfL0(sum(listos))}</div><div class="s">${listos.length} clientes</div></div>
    <div class="kpi" style="border-top:3px solid var(--teal)"><div class="l" style="color:var(--teal)">Aplica</div><div class="v">${ap.length}</div><div class="s">${rfL0(sum(ap))}</div></div>
    <div class="kpi" style="border-top:3px solid var(--violet)"><div class="l" style="color:var(--violet)">Contactados</div><div class="v">${cont.length}</div><div class="s">${rfL0(sum(cont))}</div></div>
    <div class="kpi" style="border-top:3px solid var(--green)"><div class="l" style="color:var(--green)">Ya reingresaron</div><div class="v">${reing.length}</div><div class="s">${rfL0(reing.reduce((a, r) => a + (+r.x.reing_monto || 0), 0))} · últimos 120 días</div></div>
  </div>`;
  if (!RG_GF[RG.gf]) RG.gf = 'listos';
  const sinEt = rgSinEtapa(), enGf = rows.filter(r => RG_GF[sinEt ? 'listos' : RG.gf](r));
  const nEt = k => k === 'todos' ? enGf.length : enGf.filter(r => r.etapa === k).length;
  $('#rgEst').innerHTML = RG_ETAPAS.map(([k, t]) => `<button type="button" data-e="${k}" class="${!sinEt && RG.etapa === k ? 'on' : ''}">${t}<span class="n">${nEt(k)}</span></button>`).join('');
  if (typeof bdFlechas === 'function') bdFlechas($('#rgEstW'));
  const nGf = k => rows.filter(r => RG_GF[k](r) && (['bloq','reing','todas'].includes(k) || RG.etapa === 'todos' || r.etapa === RG.etapa)).length;
  $('#rgGf').innerHTML = RG_GFS.map(([k, t]) => `<button data-g="${k}" class="${RG.gf === k ? 'on' : ''}">${t} <b>${nGf(k)}</b></button>`).join('');
  if (typeof bdFlechas === 'function') bdFlechas($('#rgGfW'));
  $('#rgEst').querySelectorAll('[data-e]').forEach(b => b.onclick = () => { RG.etapa = b.dataset.e; if (sinEt) RG.gf = 'listos'; rgPintar(); });
  $('#rgGf').querySelectorAll('[data-g]').forEach(b => b.onclick = () => { RG.gf = b.dataset.g; rgPintar(); });
  rgPintarLista(rows);
}
function rgCancTxt(r){ return r.x.cancelado ? `Canceló el ${rfFd(r.x.cancelado)}` : r.x.plan_fin ? `Canceló aprox. ${rfFd(r.x.plan_fin)}` : 'Canceló antes del 01/05/2026'; }
function rgTarjeta(r){
  const g = r.g, ch = [];
  if (r.reingreso) ch.push(`<span class="chip c-green">Reingresó ${rfFd(r.x.reing_en)}${r.x.reing_monto ? ' · ' + rfL0(r.x.reing_monto) : ''}</span>`);
  else ch.push(`<span class="chip ${r.x.cancelado ? 'c-blue' : r.x.plan_fin ? 'c-teal' : 'c-gray'}"${!r.x.cancelado && r.x.plan_fin ? ' title="Última cuota de su plan en el reporte de cuotas de YIT"' : ''}>${rgCancTxt(r)}</span>`);
  if (g.bloqueado) ch.push(`<span class="chip c-red" title="${esc(g.motivo_bloqueo || '')}">🔒 Bloqueado</span>`);
  else if (r.bloqEstado) ch.push(`<span class="chip c-red">${esc(r.x.estado)} en su perfil</span>`);
  r.motivos.forEach(m => ch.push(`<span class="chip ${m.k === 'pres' ? 'c-red' : 'c-amber'}">${esc(m.t)}</span>`));
  if (r.listo) ch.push('<span class="chip c-green">Listo para ofrecer</span>');
  if (r.pausa && !r.reingreso) ch.push(`<span class="chip c-violet">En pausa hasta ${rfFdT(r.pausa.hasta)}</span>`);
  if (g.aplica === 'si') ch.push('<span class="chip c-teal">Aplica</span>'); else if (g.aplica === 'no') ch.push('<span class="chip c-gray">No aplica</span>');
  if (g.contactado) ch.push(`<span class="chip c-violet">☎ Contactado ${g.fecha_contacto ? rfFd(g.fecha_contacto) : ''}</span>`);
  if (r.sol) ch.push(`<span class="chip c-gray" style="border:1px solid var(--line)">${esc(r.sol.codigo || 'Solicitud')} · ${esc(EST[r.sol.estado]?.t || r.sol.estado)}</span>`);
  if (!r.x.tel && !r.reingreso) ch.push('<span class="chip c-gray">Sin teléfono</span>');
  const oferta = r.reingreso ? '' : `<div class="amt" style="font-size:calc(16px + var(--fs,0px));${r.elegible ? '' : 'text-decoration:line-through;color:var(--muted);font-weight:500'}">${rfL0(r.bruto)}</div>
    <div class="small muted">${r.limG == null ? 'último préstamo' : 'límite'}</div>`;
  return `<div class="card sol" data-gk="${esc(r.k)}">
    <div class="main"><div class="name-row"><div class="name">${esc(r.nombre)}</div>${cpyBtn(r.nombre)}</div>
      <div class="sub"><span>${esc(r.tipo)}</span><span>Último ${rfL0(r.capital)} · ${rfFd(r.fecha)}</span><span>${r.nPrest} préstamo${r.nPrest > 1 ? 's' : ''}</span>${r.x.cart ? `<span>${esc(r.x.cart)}</span>` : ''}</div>
      <div style="display:flex;flex-wrap:wrap;gap:4px;margin-top:6px">${ch.join('')}</div>
      ${g.comentario ? `<div class="small muted" style="margin-top:5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">💬 ${esc(g.comentario)}</div>` : ''}</div>
    <div class="right">${oferta}
      ${rfGestiona() && !g.contactado && r.elegible ? `<button class="btn sm ghost" data-gc="${esc(r.k)}" style="margin-top:6px">☎ Contactado</button>` : ''}</div>
  </div>`;
}
function rgPintarLista(rows){
  if (S.tab !== 'refi' || OC.pest !== 'reing' || !$('#rgLista')) return;
  rows = rows || rgFilas();
  const lista = rgFiltrar(rows), tot = lista.reduce((a, r) => a + (r.elegible ? r.bruto : 0), 0);
  $('#rgCount').innerHTML = `${lista.length} cliente(s) · oferta <b>${rfL0(tot)}</b>`;
  if (!lista.length){ $('#rgLista').innerHTML = `<div class="empty">Ningún cliente con estos filtros.</div>`; return; }
  const MAX = 300;
  $('#rgLista').innerHTML = lista.slice(0, MAX).map(rgTarjeta).join('') + (lista.length > MAX ? `<div class="empty small">Se muestran los primeros ${MAX}. Use el buscador o los filtros para ver los demás.</div>` : '');
  $('#rgLista').querySelectorAll('[data-gk]').forEach(c => c.onclick = e => {
    const b = e.target.closest('[data-gc]');
    if (b){ e.stopPropagation(); return run(b, async () => { await rfGuardar(b.dataset.gc, { contactado:true, fecha_contacto:hoyHN() }, 'Marcado como contactado'); rgPintar(); }); }
    if (e.target.closest('button,a')) return;
    rfAbrir(c.dataset.gk);
  });
}
async function rgExportar(){
  const X = await rfXlsx(), d = v => v ? new Date(String(v).slice(0, 10) + 'T12:00') : '';
  const rows = rgFiltrar(rgFilas()).map(r => ({
    'Cliente':r.nombre, 'Identidad':r.x.dni || '', 'Teléfono':r.x.tel || '', 'Canceló':rgFin(r) ? d(rgFin(r)) : 'Antes del 01/05/2026', 'Fecha aproximada':!r.x.cancelado && r.x.plan_fin ? 'SÍ' : '',
    'Préstamos':r.nPrest, 'Primer préstamo':d(r.x.primero), 'Último préstamo':d(r.fecha), 'Monto último':r.capital, 'Modalidad último':r.tipo, 'Cartera':r.x.cart || '',
    'Listo para ofrecer':r.listo ? 'SÍ' : 'NO', 'Por revisar':r.motivos.map(m => m.t).join(' · '), 'Oferta':r.elegible ? r.bruto : '',
    'Límite asignado':r.limG ?? '', 'Aplica':r.g.aplica === 'si' ? 'SÍ' : r.g.aplica === 'no' ? 'NO' : '', 'Contactado':r.g.contactado ? 'SÍ' : '', 'Fecha contacto':d(r.g.fecha_contacto),
    'Reingresó':r.reingreso ? d(r.x.reing_en) : '', 'Comentarios':r.g.comentario || '' }));
  const ws = X.utils.json_to_sheet(rows, { cellDates:true });
  // Fechas reales en dd/mm/aaaa
  const rg = X.utils.decode_range(ws['!ref'] || 'A1');
  for (let R = 1; R <= rg.e.r; R++) for (let C = 0; C <= rg.e.c; C++){ const c = ws[X.utils.encode_cell({ r:R, c:C })]; if (c && c.v instanceof Date){ c.t = 'd'; c.z = 'dd/mm/yyyy'; } }
  ws['!cols'] = [34,15,12,14,9,12,12,11,20,20,10,40,10,10,7,9,12,12,40].map(wch => ({ wch }));
  const wb = X.utils.book_new(); X.utils.book_append_sheet(wb, ws, 'Reingresos');
  const blob = new Blob([X.write(wb, { type:'array', bookType:'xlsx', cellDates:true })], { type:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' });
  const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = `reingresos_${hoyHN()}.xlsx`;
  document.body.appendChild(a); a.click(); setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 2000);
}
// Crea la solicitud de reingreso con el nombre ya puesto y deja el registro para la estadística
function rgCrearSolicitud(nombreCli, k, pest){
  oportLog(k, pest || 'reing', 'solicitud');
  nuevaSolicitudDlg();
  document.querySelector(`#nTipo [data-v="${pest === 'refi' ? 'refinanciamiento' : 'reingreso'}"]`)?.click();
  const n = document.querySelector('#nNombre'); if (n){ n.value = nombreCli; n.dispatchEvent(new Event('input')); document.querySelector('#nDni')?.focus(); }
}
function oportLog(k, pest, accion){ if (!k) return; sb.from('oport_gestiones').insert({ clave:k, pestana:pest, accion }).then(() => {}, () => {}); }

// Mi trabajo del asesor: reingresos que el analista marcó «Aplica» (igual que los refinanciamientos)
function rgParaAsesor(){
  if (!RG.cargado) return [];
  const vigente = r => { const v = typeof rfVenceAnalisis === 'function' ? rfVenceAnalisis(r.g) : null; return !v || hoyHN() <= v; };
  return rgFilas().filter(r => r.etapa === 'aplica' && !r.sol && vigente(r)).sort((a, b) => String(a.g.aplica_si_en || '').localeCompare(String(b.g.aplica_si_en || '')));
}
function rgTrabajoHTML(){
  const l = rgParaAsesor(); if (!l.length) return '';
  return `<div class="mt-sec" style="margin-top:18px">Reingresos que aplican <small>${l.length} cliente(s)</small></div>
    <div class="mt-kpi" style="margin-bottom:10px"><span>Suman las ofertas de reingreso</span><b>${rfL0(l.reduce((t, r) => t + (+r.bruto || 0), 0))}</b></div>
    ${l.map(r => `<div class="mt-c vi" data-rgk="${esc(r.k)}"><div class="mt-tx"><div class="mt-nm">${esc(r.nombre)}${cpyBtn(r.nombre)} <span class="chip c-teal">Aplica</span></div>
      <div class="mt-meta">${esc(rgCancTxt(r))} · último ${rfL0(r.capital)}${r.g.aplica_si_en ? ` · marcado ${hace(r.g.aplica_si_en)}` : ''}</div>
      <div class="mt-why">Oferta <b>${rfL0(r.bruto)}</b>${r.g.comentario ? `<br><span class="muted">${esc(String(r.g.comentario).slice(0, 160))}</span>` : ''}</div></div>
      <div class="mt-acc"><button class="mt-b" data-rga="sol" data-rgk="${esc(r.k)}">${ico('plus')}Crear solicitud</button>
        <button class="mt-b gh" data-rga="con" data-rgk="${esc(r.k)}">${ico('check')}Marcar contactado</button></div></div>`).join('')}`;
}
function rgTrabajoMontar(){
  const pintar = () => {
    const el = document.getElementById('mtReing'); if (S.tab !== 'trabajo' || !el) return;
    try { el.innerHTML = rgTrabajoHTML(); } catch(e){ el.innerHTML = ''; return; }
    el.querySelectorAll('.mt-c').forEach(c => c.onclick = e => { if (e.target.closest('button,a')) return; RF.volverSig = 'trabajo'; OC.pest = 'reing'; S.tab = 'refi'; pintarTabs(); rfAbrir(c.dataset.rgk); });
    el.querySelectorAll('[data-rga]').forEach(b => b.onclick = e => {
      e.stopPropagation(); const r = rgFila(b.dataset.rgk); if (!r) return;
      if (b.dataset.rga === 'sol') return rgCrearSolicitud(r.nombre, r.k, 'reing');
      run(b, async () => { await rfGuardar(r.k, { contactado:true, fecha_contacto:hoyHN() }, `${r.nombre}: marcado como contactado`); pintar(); pintarTabs(); });
    });
  };
  pintar();
  if (!RG.cargado || Date.now() - RG.cargadoAt > 120000) Promise.all([rfCargar(), rgCargar(RG.cargado)]).then(pintar).catch(() => {});
}

// ---------- Estadísticas ----------
// Estadísticas siempre por mes contable (del 9 al 8), pedido de Somar 22/12/2026. La clave es 'YYYY-MM' del día 9.
const ocP2 = n => String(n).padStart(2, '0');
function ocMesActual(){ const [y, m, d] = hoyHN().split('-').map(Number), x = new Date(y, m - 1 - (d < 9 ? 1 : 0), 1, 12); return `${x.getFullYear()}-${ocP2(x.getMonth() + 1)}`; }
function ocMeses(n = 6){ const [y, m] = ocMesActual().split('-').map(Number); return Array.from({ length:n }, (_, i) => { const x = new Date(y, m - 1 - (n - 1 - i), 1, 12); return `${x.getFullYear()}-${ocP2(x.getMonth() + 1)}`; }); }
function ocRango(k){
  const [y, m] = k.split('-').map(Number), f = new Date(y, m, 8, 12), fin = `${f.getFullYear()}-${ocP2(f.getMonth() + 1)}-08`, h = hoyHN();
  return [`${y}-${ocP2(m)}-09`, fin < h ? fin : h];
}
async function ocEstPintarPantalla(){
  const E = OC.est;
  if (!E.rango || !ocMeses().includes(E.rango)) E.rango = ocMesActual();
  if (!E.desde){ [E.desde, E.hasta] = ocRango(E.rango); }
  $('#main').innerHTML = `${ocTabsHTML()}
    <div class="row" style="flex-wrap:wrap;margin-bottom:10px"><div style="flex:1;min-width:200px"><div style="font:700 calc(17px + var(--fs,0px)) Poppins,Inter,sans-serif">Colocación por esta gestión${ii(`<p>Capital nuevo colocado en refinanciamientos y reingresos <b>desembolsados</b> en el mes contable (del 9 al 8). En refinanciamiento se resta el saldo de capital del préstamo anterior.</p><p> Cuentan como «por esta gestión» si el cliente se marcó <b>Aplica</b>, se marcó <b>contactado</b> o se le creó la solicitud desde Oportunidad de colocación en los 60 días antes de crear la solicitud.</p><p>Las marcas hechas antes del 22/12/2026 se tomaron de la fecha guardada de «Aplica» y de contacto.</p>`, 'Colocación por esta gestión')}</div>
      <div class="small muted" id="ocEstSub"></div></div></div>
    ${rgFila3('ocRg', ocMeses().map(k => `<button type="button" data-r="${k}" class="${E.rango === k ? 'on' : ''}">${cicloDMY(+k.slice(0, 4), +k.slice(5, 7))}</button>`).join(''))}
    <div id="ocEstOut"><div class="empty">Cargando…</div></div>`;
  ocTabsEnlazar();
  { const ch = $('#ocRg'), on = ch?.querySelector('.on');   // el mes elegido a la vista (el actual queda a la derecha)
    if (on && on.offsetLeft + on.offsetWidth > ch.clientWidth) ch.scrollLeft = on.offsetLeft + on.offsetWidth - ch.clientWidth + 8; }
  if (typeof bdFlechas === 'function') bdFlechas($('#ocRgW'));
  $('#ocRg').querySelectorAll('[data-r]').forEach(b => b.onclick = () => { E.rango = b.dataset.r; [E.desde, E.hasta] = ocRango(E.rango); E.d = null; ocEstPintarPantalla(); });
  const n = ++E.n;
  try { E.d = await rpc('oport_estadisticas', { p_desde:E.desde, p_hasta:E.hasta }); E.err = null; } catch(e){ E.err = errMsg(e); }
  if (n !== E.n || S.tab !== 'refi' || OC.pest !== 'est') return;
  ocEstPintar();
}
function ocEstPintar(){
  const E = OC.est, out = $('#ocEstOut'); if (!out) return;
  if (E.err){ out.innerHTML = `<div class="alert err">No se pudo cargar la estadística: ${esc(E.err)}</div>`; return; }
  const d = E.d || {}, t = d.total || {}, g = d.gestion || {}, pt = d.por_tipo || {}, ac = d.acciones || {};
  $('#ocEstSub').textContent = `Mes contable del ${rfFd(d.desde)} al ${rfFd(d.hasta)}`;
  const pct = (a, b) => b ? Math.round(a / b * 100) + '%' : '—';
  const tipo = (k, nom) => { const x = pt[k] || {}, con = (ac[(k === 'reingreso' ? 'reing' : 'refi') + ':contactado'] || 0);
    return `<div class="card"><h4 class="rfd-sec" style="margin-top:0">${nom}</h4>
      <div class="mt-kpis">
        <div class="mt-kpi"><span>Capital nuevo por esta gestión</span><b>${rfL0(x.gcapital || 0)}</b><span class="small">${x.gn || 0} desembolsos</span></div>
        <div class="mt-kpi"><span>Capital nuevo en total</span><b>${rfL0(x.capital || 0)}</b><span class="small">${x.n || 0} desembolsos</span></div>
        <div class="mt-kpi"><span>Parte que viene de la gestión</span><b>${pct(x.gcapital || 0, x.capital || 0)}</b><span class="small">del capital nuevo</span></div>
        <div class="mt-kpi"><span>Clientes contactados en el período</span><b>${con}</b><span class="small">${(ac[(k === 'reingreso' ? 'reing' : 'refi') + ':aplica'] || 0)} marcados Aplica</span></div>
      </div></div>`; };
  const ases = (d.por_asesor || []).filter(a => a.gn > 0 || a.n > 0);
  const lista = d.lista || [];
  out.innerHTML = `<div class="kpis">
      <div class="kpi" style="border-top:3px solid var(--green)"><div class="l" style="color:var(--green)">Capital nuevo por esta gestión</div><div class="v" style="font-size:calc(21px + var(--fs,0px))">${rfL0(g.capital || 0)}</div><div class="s">${g.n || 0} desembolsos</div></div>
      <div class="kpi" style="border-top:3px solid var(--brand)"><div class="l" style="color:var(--brand)">Capital nuevo en refi. y reingresos</div><div class="v" style="font-size:calc(21px + var(--fs,0px))">${rfL0(t.capital || 0)}</div><div class="s">${t.n || 0} desembolsos en total</div></div>
      <div class="kpi" style="border-top:3px solid var(--teal)"><div class="l" style="color:var(--teal)">Parte que viene de la gestión</div><div class="v">${pct(g.capital || 0, t.capital || 0)}</div><div class="s">del capital nuevo · ${g.n || 0} de ${t.n || 0} desembolsos</div></div>
    </div>
    ${tipo('refinanciamiento', 'Refinanciamientos')}
    ${tipo('reingreso', 'Reingresos')}
    ${ases.length ? `<div class="card"><h4 class="rfd-sec" style="margin-top:0">Por asesor</h4><table class="t small"><thead><tr><th>Asesor</th><th class="num">Por esta gestión</th><th class="num">Capital nuevo</th><th class="num">Total refi. y reingresos</th></tr></thead>
      <tbody>${ases.map(a => `<tr><td>${esc(a.a ? nombre(a.a) : 'Sin asesor')}</td><td class="num"><b>${a.gn}</b></td><td class="num">${rfL0(a.gcapital || 0)}</td><td class="num">${a.n}</td></tr>`).join('')}</tbody></table></div>` : ''}
    <div class="card"><h4 class="rfd-sec" style="margin-top:0">Clientes que salieron de esta gestión <small class="muted">${lista.length}</small></h4>
      ${lista.length ? `<table class="t small"><thead><tr><th>Cliente</th><th>Tipo</th><th>Desembolso</th><th class="num">Capital nuevo</th><th>Gestión desde</th></tr></thead><tbody>
        ${lista.map(s => `<tr data-sid="${s.id}" style="cursor:pointer"><td><b>${esc(s.nombre)}</b>${cpyBtn(s.nombre)}<div class="muted">${esc(s.codigo || '')}${s.asesor ? ' · ' + esc(nombre(s.asesor)) : ''}</div></td><td>${s.tipo === 'reingreso' ? 'Reingreso' : 'Refinanciamiento'}</td><td>${rfFd(s.dia)}</td><td class="num">${rfL0(s.capital || 0)}</td><td>${rfFdT(s.gestion_en)}</td></tr>`).join('')}
      </tbody></table>` : '<div class="empty">Todavía no hay desembolsos que salgan de esta gestión en el período.</div>'}</div>`;
  out.querySelectorAll('tr[data-sid]').forEach(tr => tr.onclick = () => abrirDetalle(+tr.dataset.sid));
}
