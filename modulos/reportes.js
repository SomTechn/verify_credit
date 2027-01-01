// VerifyCredit · Reportes (22-dic-2026, pedido de Somar)
// Listados de todos los préstamos, clientes y referencias, y el reporte de cuotas con el préstamo al que pertenece cada una.
// Solo administrador. Toma los préstamos de VerifyCredit (propios y copiados de YIT). Todo se baja a Excel.
const RP = { vista:'prestamos', q:'', cart:'', est:'', desde:null, hasta:null, d:{}, err:{}, n:0 };
const RP_VISTAS = [['prestamos', 'Préstamos'], ['clientes', 'Clientes'], ['referencias', 'Referencias'], ['cuotas', 'Cuotas']];
const RP_MOD = { nivelado:'Nivelado', insoluto:'Insoluto', solo_interes:'Solo interés' };
const RP_EST_PR = { activo:['Activo', 'c-blue'], cancelado:['Cancelado', 'c-gray'], refinanciado:['Refinanciado', 'c-violet'] };
const RP_EST_Q = { pagada:['Pagada', 'c-green'], parcial:['Pago parcial', 'c-amber'], vencida:['Vencida', 'c-red'], porvencer:['Por vencer', 'c-gray'] };
const rpL = n => n == null || n === '' || isNaN(n) ? '—' : 'L ' + Number(n).toLocaleString('es-HN', { minimumFractionDigits:2, maximumFractionDigits:2 });
const rpN = n => Number(n || 0).toLocaleString('es-HN');
const rpTipo = (m, f) => (RP_MOD[m] || m || '') + (f ? ' ' + f : '');
const rpHoy = () => new Date().toLocaleDateString('en-CA', { timeZone:'America/Tegucigalpa' });
const rpMas = (f, d) => { const x = new Date(f + 'T12:00'); x.setDate(x.getDate() + d); return x.toLocaleDateString('en-CA'); };
const rpNorm = s => String(s || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
const rpBloq = e => /bloqueado|vetado/i.test(e || '');

// filas de cada reporte (el servidor manda arreglos para que pese poco)
function rpFilas(v){
  const d = RP.d[v]; if (!d) return [];
  if (v === 'prestamos') return d.map(r => ({ cod:r[0], yit:r[1], cc:r[2], nombre:r[3], cid:r[4], cart:r[5], mod:r[6], frec:r[7], monto:+r[8] || 0, tasa:r[9], plazo:r[10],
    fecha:r[11], est:r[12], origen:r[13], cap:+r[14] || 0, venc:+r[15] || 0, pv:+r[16] || 0, prox:r[17] }));
  if (v === 'clientes') return d.map(r => ({ cc:r[0], nombre:r[1], cid:r[2], dni:r[3], tel:r[4], cart:r[5], aprob:r[6], tipo:r[7], lim:r[8], n:+r[9] || 0, act:+r[10] || 0,
    cap:+r[11] || 0, desde:r[12], ciudad:r[13], colonia:r[14], activo:r[15], creado:r[16] }));
  if (v === 'referencias') return d.map(r => ({ cc:r[0], nombre:r[1], cid:r[2], ref:r[3], par:r[4], cel:r[5], en:r[6], cart:r[7] }));
  const hoy = rpHoy();
  return d.map(r => ({ f:r[0], cod:r[1], yit:r[2], cc:r[3], nombre:r[4], cid:r[5], cart:r[6], mod:r[7], frec:r[8], n:r[9], plazo:r[10], cap:+r[11] || 0, i:+r[12] || 0,
    mora:+r[13] || 0, pag:+r[14] || 0, pend:+r[15] || 0, en:r[16], origen:r[17], estpr:r[18] }))
    .map(r => ({ ...r, est:r.pend <= 0.005 ? 'pagada' : r.f > hoy ? 'porvencer' : r.pag > 0.005 ? 'parcial' : 'vencida' }));
}
function rpFiltrar(v){
  const q = rpNorm(RP.q.trim());
  return rpFiltrarCart(v).filter(r => {
    if (RP.est && (v === 'prestamos' || v === 'cuotas') && r.est !== RP.est) return false;
    if (RP.est && v === 'clientes' && !(RP.est === 'activo' ? r.act > 0 : RP.est === 'bloq' ? rpBloq(r.aprob) : RP.est === 'sin' ? !r.act : true)) return false;
    if (!q) return true;
    return [r.nombre, r.cc, r.cod, r.dni, r.tel, r.ref, r.cel, r.yit != null ? 'yit ' + r.yit : ''].some(x => rpNorm(x).includes(q));
  });
}
const rpFiltrarCart = v => rpFilas(v).filter(r => !RP.cart || (r.cart || 'Sin cartera') === RP.cart);

async function rpCargar(v){
  const k = v === 'cuotas' ? 'cuotas|' + RP.desde + '|' + RP.hasta : v;
  if (RP.d[v] && RP.dk?.[v] === k) return;
  try {
    const r = await rpc('reporte_listado', { p_vista:v, p_desde:v === 'cuotas' ? RP.desde : null, p_hasta:v === 'cuotas' ? RP.hasta : null });
    RP.d[v] = r || []; RP.dk = { ...(RP.dk || {}), [v]:k }; RP.err[v] = null;
  } catch(e){ RP.err[v] = errMsg(e); RP.d[v] = null; }
}

async function pintarReportes(){
  const m = $('#main'), hoy = rpHoy();
  if (!RP.desde){ RP.desde = hoy.slice(0, 8) + '01'; RP.hasta = rpMas(rpMas(RP.desde, 32).slice(0, 8) + '01', -1); }
  const v = RP.vista;
  const estOps = v === 'prestamos' ? [['', 'Todos'], ['activo', 'Activos'], ['cancelado', 'Cancelados'], ['refinanciado', 'Refinanciados']]
    : v === 'cuotas' ? [['', 'Todas'], ['vencida', 'Vencidas'], ['parcial', 'Pago parcial'], ['pagada', 'Pagadas'], ['porvencer', 'Por vencer']]
    : v === 'clientes' ? [['', 'Todos'], ['activo', 'Con préstamo activo'], ['sin', 'Sin préstamo activo'], ['bloq', 'Bloqueados o vetados']] : null;
  m.innerHTML = `<div class="mt-hdr"><div><h2>Reportes</h2><div class="muted small">Listados de préstamos, clientes, referencias y cuotas${ii('Cada préstamo lleva su código de VerifyCredit (PR-) y, si viene de YIT, su número de préstamo en YIT. El código del cliente es el de YIT; los clientes que no vienen de YIT llevan CL- y su número en VerifyCredit. Toque una fila para abrir la ficha del cliente.', 'Reportes')}</div></div>
      <div class="row" style="gap:8px"><button class="btn ghost" id="rpX">${ico('download', 'sm')} Bajar esta hoja</button><button class="btn pri" id="rpXT">${ico('download', 'sm')} Bajar todo en Excel</button></div></div>
    <div class="bd-navw rp-segw"><button type="button" class="bd-f izq" data-f="-1" aria-label="Ver anteriores" hidden>${ico('chevL')}</button>
      <div class="bd-nav rp-segs">${RP_VISTAS.map(([k, t]) => `<button type="button" data-rpv="${k}" class="${v === k ? 'on' : ''}">${t}${RP.d[k] && k !== 'cuotas' ? ` <b>${rpN(RP.d[k].length)}</b>` : ''}</button>`).join('')}</div>
      <button type="button" class="bd-f der" data-f="1" aria-label="Ver más" hidden>${ico('chevR')}</button></div>
    <div class="cb-hf">${v === 'cuotas' ? `<div><label>Desde</label><input type="date" id="rpD" value="${RP.desde}"></div><div><label>Hasta</label><input type="date" id="rpH" value="${RP.hasta}"></div>` : ''}
      <div><label>Cartera</label><select id="rpK"><option value="">Todas</option></select></div>
      ${estOps ? `<div><label>${v === 'cuotas' ? 'Estado de la cuota' : 'Estado'}</label><select id="rpE">${estOps.map(([k, t]) => `<option value="${k}" ${RP.est === k ? 'selected' : ''}>${t}</option>`).join('')}</select></div>` : ''}
      <div style="flex:1;min-width:200px"><label>Buscar</label><input id="rpQ" data-busca placeholder="${v === 'referencias' ? 'Cliente, código, referencia o celular' : v === 'clientes' ? 'Nombre, código, DNI o teléfono' : 'Cliente, código o número de préstamo'}" value="${esc(RP.q)}"></div></div>
    <div id="rpOut"><div class="empty">Cargando…</div></div>`;
  bdFlechas(m.querySelector('.rp-segw'));
  m.querySelectorAll('[data-rpv]').forEach(b => b.onclick = () => { if (RP.vista === b.dataset.rpv) return; RP.vista = b.dataset.rpv; RP.est = ''; pintarReportes(); });
  $('#rpK').onchange = e => { RP.cart = e.target.value; rpPintarOut(); };
  if ($('#rpE')) $('#rpE').onchange = e => { RP.est = e.target.value; rpPintarOut(); };
  $('#rpQ').oninput = e => { RP.q = e.target.value; clearTimeout(RP.t); RP.t = setTimeout(rpPintarOut, 250); };
  const fch = (id, k) => { const e = $(id); if (e) e.onchange = () => { if (!e.value) return; RP[k] = e.value; if (RP.hasta < RP.desde){ if (k === 'desde') RP.hasta = RP.desde; else RP.desde = RP.hasta; } pintarReportes(); }; };
  fch('#rpD', 'desde'); fch('#rpH', 'hasta');
  $('#rpX').onclick = e => run(e.currentTarget, () => rpExcel(false));
  $('#rpXT').onclick = e => run(e.currentTarget, () => rpExcel(true));
  await rpCargar(v);
  if (S.tab !== 'reportes' || RP.vista !== v) return;
  // cuántos hay en el chip y carteras que traen los datos
  const seg = $('#main').querySelector(`[data-rpv="${v}"]`); if (seg && RP.d[v] && v !== 'cuotas') seg.innerHTML = `${RP_VISTAS.find(x => x[0] === v)[1]} <b>${rpN(RP.d[v].length)}</b>`;
  const carts = [...new Set(rpFilas(v).map(r => r.cart || 'Sin cartera'))].sort((a, b) => a === 'Sin cartera' ? 1 : b === 'Sin cartera' ? -1 : a.localeCompare(b));
  if (RP.cart && !carts.includes(RP.cart)) RP.cart = '';
  $('#rpK').innerHTML = `<option value="">Todas</option>${carts.map(k => `<option ${RP.cart === k ? 'selected' : ''}>${esc(k)}</option>`).join('')}`;
  rpPintarOut();
}

function rpPintarOut(){
  const out = $('#rpOut'); if (!out) return;
  const v = RP.vista;
  if (RP.err[v]){ out.innerHTML = `<div class="alert err">No se pudo cargar el reporte: ${esc(RP.err[v])}</div>`; return; }
  if (!RP.d[v]){ out.innerHTML = '<div class="empty">Cargando…</div>'; return; }
  const rs = rpFiltrar(v), max = 300;
  const k2 = (t, val, s, cls = '') => `<div class="mt-kpi ${cls}"><span>${t}</span><b>${val}</b>${s ? `<span class="small">${s}</span>` : ''}</div>`;
  const cli = r => `<b>${esc(r.nombre)}</b>${cpyBtn(r.nombre)} <span class="rp-cc">${esc(r.cc)}</span>`;
  const prCod = r => `<b class="rp-pr">${esc(r.cod)}</b>${r.yit != null ? `<div class="small muted">YIT n.º ${r.yit}</div>` : ''}`;
  const chip = (o, k) => o[k] ? `<span class="chip ${o[k][1]}">${o[k][0]}</span>` : esc(k || '—');
  const pie = rs.length > max ? `<div class="small muted" style="padding:6px 2px">Se muestran los primeros ${max} de ${rpN(rs.length)}. El Excel trae todos.</div>` : rs.length ? '' : '<div class="empty">Nada con estos filtros.</div>';
  let kp = '', th = '', tb = '';
  if (v === 'prestamos'){
    const act = rs.filter(r => r.est === 'activo');
    kp = k2('Préstamos', rpN(rs.length), `${rpN(act.length)} activos`) + k2('Monto desembolsado', rpL(rs.reduce((s, r) => s + r.monto, 0))) + k2('Saldo de capital', rpL(act.reduce((s, r) => s + r.cap, 0)), 'de los activos')
      + k2('Pendiente vencido', rpL(act.reduce((s, r) => s + r.pv, 0)), `${rpN(act.filter(r => r.venc).length)} con cuotas vencidas`, act.some(r => r.venc) ? '' : 'g');
    th = '<th>Préstamo</th><th>Cliente</th><th>Tipo</th><th class="num">Monto y desembolso</th><th class="num">Saldo capital</th><th class="num">Vencido</th><th>Próxima cuota</th>';
    tb = rs.slice(0, max).map(r => `<tr data-cid="${r.cid}"><td data-orden="${r.cod}"><b class="rp-pr">${esc(r.cod)}</b> ${chip(RP_EST_PR, r.est)}${r.yit != null ? `<div class="small muted">YIT n.º ${r.yit}</div>` : ''}</td><td>${cli(r)}<div class="small muted">${esc(r.cart || 'Sin cartera')}</div></td><td>${esc(rpTipo(r.mod, r.frec))}${r.tasa != null ? `<div class="small muted">${+r.tasa}% · ${r.plazo || '—'} cuotas</div>` : ''}</td>
      <td class="num" data-orden="${r.monto}">${rpL(r.monto)}<div class="small muted">${rfFd(r.fecha)}</div></td><td class="num">${r.est === 'activo' ? `<b>${rpL(r.cap)}</b>` : '—'}</td>
      <td class="num" data-orden="${r.pv}">${r.venc ? `<b class="rp-ven">${rpL(r.pv)}</b><div class="small muted">${r.venc} ${r.venc === 1 ? 'cuota' : 'cuotas'}</div>` : '<span class="muted">—</span>'}</td><td data-orden="${r.prox || ''}">${r.prox ? rfFd(r.prox) : '—'}</td></tr>`).join('');
  } else if (v === 'clientes'){
    kp = k2('Clientes', rpN(rs.length)) + k2('Con préstamo activo', rpN(rs.filter(r => r.act).length)) + k2('Saldo de capital', rpL(rs.reduce((s, r) => s + r.cap, 0)))
      + k2('Bloqueados o vetados', rpN(rs.filter(r => rpBloq(r.aprob)).length), '', rs.some(r => rpBloq(r.aprob)) ? '' : 'g');
    th = '<th>Código</th><th>Cliente</th><th>DNI</th><th>Teléfono</th><th>Cartera</th><th>Aprobación</th><th class="num">Préstamos</th><th class="num">Saldo capital</th><th>Cliente desde</th><th>Ciudad y colonia</th>';
    tb = rs.slice(0, max).map(r => `<tr data-cid="${r.cid}" class="${rpBloq(r.aprob) ? 'rp-bloq' : ''}"><td style="white-space:nowrap"><b>${esc(r.cc)}</b></td><td><b>${esc(r.nombre)}</b>${cpyBtn(r.nombre)}${r.activo === false ? ' <span class="chip c-gray">Inactivo</span>' : ''}</td><td>${esc(r.dni || '—')}</td><td>${esc(r.tel || '—')}</td><td>${esc(r.cart || '—')}</td>
      <td>${r.aprob ? `<span class="chip ${rpBloq(r.aprob) ? 'c-red' : r.aprob === 'Aprobado' ? 'c-green' : 'c-blue'}">${esc(r.aprob)}</span>` : '<span class="muted">—</span>'}</td>
      <td class="num" data-orden="${r.n}">${r.n ? `${r.act} activo${r.act === 1 ? '' : 's'}<div class="small muted">${r.n} en total</div>` : '<span class="muted">0</span>'}</td><td class="num">${r.cap ? rpL(r.cap) : '—'}</td>
      <td data-orden="${r.desde || ''}">${r.desde ? rfFd(r.desde) : '—'}</td><td>${esc([r.ciudad, r.colonia].filter(Boolean).join(' · ') || '—')}</td></tr>`).join('');
  } else if (v === 'referencias'){
    kp = k2('Referencias', rpN(rs.length)) + k2('Clientes', rpN(new Set(rs.map(r => r.cid)).size)) + k2('Sin celular', rpN(rs.filter(r => !r.cel).length), '', rs.some(r => !r.cel) ? '' : 'g');
    th = '<th>Cliente</th><th>Cartera</th><th>Referencia</th><th>Parentesco</th><th>Celular</th><th>Registrada</th>';
    tb = rs.slice(0, max).map(r => `<tr data-cid="${r.cid}"><td>${cli(r)}</td><td>${esc(r.cart || '—')}</td><td><b>${esc(r.ref || '—')}</b></td><td>${esc(r.par || '—')}</td><td>${esc(r.cel || '—')}</td><td data-orden="${r.en || ''}">${r.en ? rfFd(r.en) : '—'}</td></tr>`).join('');
  } else {
    const tot = rs.reduce((s, r) => s + r.cap + r.i + r.mora, 0), pag = rs.reduce((s, r) => s + r.pag, 0), ven = rs.filter(r => r.est === 'vencida' || r.est === 'parcial');
    const pct = (a, b) => b ? (a / b * 100).toFixed(1).replace('.0', '') + '%' : '—';
    kp = k2('Cuotas', rpN(rs.length), `${rpN(rs.filter(r => r.est === 'pagada').length)} pagadas`) + k2('Monto de las cuotas', rpL(tot), 'capital + intereses + mora') + k2('Cobrado', rpL(pag), pct(pag, tot) + ' del monto')
      + k2('Pendiente de lo vencido', rpL(ven.reduce((s, r) => s + r.pend, 0)), `${rpN(ven.length)} cuotas`, ven.length ? '' : 'g');
    th = `<th>Fecha</th><th>Préstamo</th><th>Cliente</th><th>Cartera y tipo</th><th class="num">Cuota</th><th class="num">Capital</th><th class="num">Interés</th><th class="num">Mora</th><th class="num">Pagado${ii('En los préstamos copiados de YIT, lo pagado y lo pendiente salen del plan de pago de YIT del día en que se copió el cliente. En los préstamos de VerifyCredit, de los pagos registrados al día de hoy.', 'Cómo se calcula lo pagado')}</th><th class="num">Pendiente</th><th>Estado</th>`;
    tb = rs.slice(0, max).map(r => `<tr data-cid="${r.cid}"><td data-orden="${r.f}">${rfFd(r.f)}</td><td>${prCod(r)}</td><td>${cli(r)}</td><td>${esc(r.cart || '—')}<div class="small muted">${esc(rpTipo(r.mod, r.frec))}</div></td>
      <td class="num" data-orden="${r.n}">${r.n}${r.plazo ? ` de ${r.plazo}` : ''}</td><td class="num">${rpL(r.cap)}</td><td class="num">${rpL(r.i)}</td><td class="num">${r.mora ? rpL(r.mora) : '—'}</td><td class="num">${rpL(r.pag)}</td><td class="num"><b>${rpL(r.pend)}</b></td>
      <td><span class="chip ${RP_EST_Q[r.est][1]}" ${r.en ? `title="Pagada el ${rfFd(r.en)}"` : ''}>${RP_EST_Q[r.est][0]}</span></td></tr>`).join('');
  }
  out.innerHTML = `<div class="mt-kpis">${kp}</div><div class="card" style="overflow-x:auto;padding:4px 10px"><table class="t cbr-t rp-t"><thead><tr>${th}</tr></thead><tbody>${tb}</tbody></table>${pie}</div>`;
  out.querySelectorAll('tr[data-cid]').forEach(tr => tr.onclick = () => { if (typeof abrirFichaCliente === 'function') abrirFichaCliente(+tr.dataset.cid); });
}

async function rpExcel(todo){
  const X = await rfXlsx(), wb = X.utils.book_new(), r2 = n => +(+n || 0).toFixed(2);
  const hoja = (nombre, filas, anchos) => { const ws = fechasExcel(X.utils.json_to_sheet(filas.length ? filas : [{ '':'Sin datos' }])); if (anchos) ws['!cols'] = anchos.map(wch => ({ wch })); X.utils.book_append_sheet(wb, ws, nombre); };
  const vistas = todo ? RP_VISTAS.map(x => x[0]) : [RP.vista];
  for (const v of vistas){
    await rpCargar(v); if (RP.err[v]) throw new Error(RP.err[v]);
    const rs = v === RP.vista ? rpFiltrar(v) : rpFilas(v);
    if (v === 'prestamos') hoja('Préstamos', rs.map(r => ({ 'Préstamo':r.cod, 'N.º en YIT':r.yit ?? '', 'Código cliente':r.cc, 'Cliente':r.nombre, 'Cartera':r.cart || '', 'Modalidad':RP_MOD[r.mod] || r.mod, 'Frecuencia':r.frec || '',
      'Tasa %':r.tasa == null ? '' : +r.tasa, 'Cuotas':r.plazo ?? '', 'Desembolso':r.fecha || '', 'Monto':r2(r.monto), 'Saldo capital':r.est === 'activo' ? r2(r.cap) : 0, 'Cuotas vencidas':r.venc, 'Pendiente vencido':r2(r.pv),
      'Próxima cuota':r.prox || '', 'Estado':RP_EST_PR[r.est]?.[0] || r.est, 'Origen':r.origen === 'importado_yit' ? 'YIT' : 'VerifyCredit' })), [11,9,10,34,20,12,11,7,7,11,11,12,9,12,11,12,12]);
    else if (v === 'clientes') hoja('Clientes', rs.map(r => ({ 'Código':r.cc, 'Cliente':r.nombre, 'DNI':r.dni || '', 'Teléfono':r.tel || '', 'Cartera':r.cart || '', 'Aprobación':r.aprob || '', 'Tipo':r.tipo || '',
      'Límite':r.lim == null ? '' : r2(r.lim), 'Préstamos':r.n, 'Activos':r.act, 'Saldo capital':r2(r.cap), 'Cliente desde':r.desde || '', 'Ciudad':r.ciudad || '', 'Colonia':r.colonia || '', 'Activo':r.activo === false ? 'No' : 'Sí' })),
      [10,34,15,12,20,14,6,10,9,8,12,12,16,22,7]);
    else if (v === 'referencias') hoja('Referencias', rs.map(r => ({ 'Código cliente':r.cc, 'Cliente':r.nombre, 'Cartera':r.cart || '', 'Referencia':r.ref || '', 'Parentesco':r.par || '', 'Celular':r.cel || '', 'Registrada':r.en || '' })), [10,34,20,30,14,12,11]);
    else hoja('Cuotas', rs.map(r => ({ 'Fecha':r.f, 'Préstamo':r.cod, 'N.º en YIT':r.yit ?? '', 'Código cliente':r.cc, 'Cliente':r.nombre, 'Cartera':r.cart || '', 'Tipo':rpTipo(r.mod, r.frec), 'Cuota':r.n, 'De':r.plazo ?? '',
      'Capital':r2(r.cap), 'Interés':r2(r.i), 'Mora':r2(r.mora), 'Pagado':r2(r.pag), 'Pendiente':r2(r.pend), 'Estado':RP_EST_Q[r.est][0], 'Pagada el':r.en || '' })), [11,11,9,10,34,20,18,6,5,11,11,9,11,11,12,11]);
  }
  const blob = new Blob([X.write(wb, { type:'array', bookType:'xlsx' })], { type:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' });
  const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = `reportes_${todo ? 'completo' : RP.vista}_${rpHoy()}.xlsx`;
  document.body.appendChild(a); a.click(); setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 2000);
}
