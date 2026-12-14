// =====================================================================================================
// VerifyCredit · Módulo Caja y bancos (núcleo financiero que reemplaza a YIT)
// Saldos por cuenta, movimientos del día por cuenta (como el reporte de caja de YIT), período con filtros,
// registro de movimientos con documentos contables, traslados entre cuentas, cierre diario y bitácora.
// Los pagos de clientes y los desembolsos de préstamos llegan solos desde la base (asientos automáticos).
// Usa funciones del index y de clientes.js: S, sb, $, rpc, run, toast, esc, hoyHN, ico, errMsg, dialogo, cerrarDialogo,
// clL2, clF, clFH, clCampoArchivo, clVisor, clComprimir, abrirFichaCliente.
// =====================================================================================================

const CJ = { modo:'dia', dia:null, desde:null, hasta:null, d:null, cargando:0, f:{ cuenta:'', doc:'', q:'' }, urls:{}, rt:null, rtT:null, abiertas:{},
  // cómo ver la lista del período: 'fecha', 'banco' o 'lista'
  agrupar:(() => { try { const v = localStorage.getItem('cj_agrupar'); return v === '0' ? 'lista' : v === 'banco' ? 'banco' : 'fecha'; } catch(e){ return 'fecha'; } })() };

// ---------------------------------------------------------------- utilidades
const cjHoy = () => hoyHN();
const cjSumar = (f, n) => { const d = new Date(f + 'T12:00:00'); d.setDate(d.getDate() + n); return d.toISOString().slice(0, 10); };
// mes contable: del 9 al 8 del mes siguiente
function cjMesContable(f){
  const [y, m, d] = f.split('-').map(Number);
  const ini = d >= 9 ? new Date(y, m - 1, 9) : new Date(y, m - 2, 9);
  const fin = new Date(ini.getFullYear(), ini.getMonth() + 1, 8);
  const iso = x => `${x.getFullYear()}-${String(x.getMonth() + 1).padStart(2, '0')}-${String(x.getDate()).padStart(2, '0')}`;
  return [iso(ini), iso(fin)];
}
const cjFLarga = f => { const t = new Date(f + 'T12:00:00').toLocaleDateString('es-HN', { weekday:'long', day:'numeric', month:'long', year:'numeric' }); return t.charAt(0).toUpperCase() + t.slice(1); };
const cjFCorta = f => new Date(f + 'T12:00:00').toLocaleDateString('es-HN', { day:'2-digit', month:'short', year:'numeric' });
const cjN = n => Number(n || 0).toLocaleString('es-HN', { minimumFractionDigits:2, maximumFractionDigits:2 });
const cjNorm = t => String(t || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();
const cjCuenta = id => (CJ.d?.cuentas || []).find(c => c.id === +id);
const cjDoc = cod => (CJ.d?.documentos || []).find(d => d.codigo === cod);
const cjCierre = (f, c) => (CJ.d?.cierres || []).find(x => x.fecha === f && x.cuenta_id === +c);
const cjCuenta2 = m => (CJ.d?.movimientos || []).find(x => x.traslado_id && x.traslado_id === m.traslado_id && x.id !== m.id);
const cjCuenta2Nombre = m => { const o = cjCuenta2(m); return o ? cjCuenta(o.cuenta_id)?.nombre : null; };
// no suman: anulados, pruebas y los que no mueven dinero (condonación de intereses al refinanciar)
const cjNoSuma = m => m.anulado || m.es_prueba || m.sin_efectivo;
const cjSuma = m => cjNoSuma(m) ? 0 : (m.tipo === 'ingreso' ? +m.monto : -m.monto);
const CJ_TIPO = { ingreso:'Ingreso', egreso:'Egreso', ambos:'Ingreso o egreso', traslado:'Traslado entre cuentas' };
const CJ_ORIGEN = { pago:'Pago de cliente (automático)', desembolso:'Desembolso de préstamo (automático)', manual:'Registrado a mano', migracion:'Migrado de YIT',
  refinanciamiento:'Cierre del préstamo anterior al refinanciar (automático)', traslado_desembolso:'Traslado del banco a caja para el desembolso (automático)' };
const CJ_AUTO = ['pago', 'desembolso', 'refinanciamiento', 'traslado_desembolso'];
// documentos que siempre son de un empleado: si no lo tienen, se avisa "Empleado sin indicar"
const CJ_DOC_EMP = ['AS', 'RAS', 'AC', 'RAC', 'PPP', 'PCM', 'DAT', 'DPC', 'DSE', 'PS', 'VIA', 'UNI', 'CAR'];
const CJ_SVG = {
  izq:'<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 5l-7 7 7 7"/></svg>',
  der:'<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 5l7 7-7 7"/></svg>',
  candado:'<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/></svg>',
  clip:'<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 11l-8.5 8.5a5 5 0 0 1-7-7L14 4a3.5 3.5 0 0 1 5 5l-8.5 8.5a2 2 0 0 1-3-3L15 7"/></svg>',
  auto:'<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M13 3L5 14h6l-1 7 8-11h-6z"/></svg>',
  flecha:'<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6"/></svg>',
  chev:'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M6 9l6 6 6-6"/></svg>'
};

// enlaces firmados de los comprobantes (bucket privado "caja"; los pagos de clientes están en "clientes")
async function cjUrl(m){
  if (!m.comprobante_path) return null;
  const bucket = m.origen === 'pago' ? 'clientes' : /(^|\/)desembolso-/.test(m.comprobante_path) ? 'evidencias' : 'caja', k = bucket + ':' + m.comprobante_path;
  if (CJ.urls[k] && CJ.urls[k].exp > Date.now()) return CJ.urls[k].url;
  const { data, error } = await sb.storage.from(bucket).createSignedUrl(m.comprobante_path, 3600);
  if (error || !data) throw error || new Error('No se pudo abrir el comprobante');
  CJ.urls[k] = { url:data.signedUrl, exp:Date.now() + 50 * 60e3 };
  return data.signedUrl;
}
async function cjSubir(fecha, file){
  const esPdf = file.type === 'application/pdf' || /\.pdf$/i.test(file.name);
  if (!esPdf && !(file.type || '').startsWith('image/')) throw new Error('Solo se aceptan imágenes o PDF');
  if (file.size > 15 * 1024 * 1024) throw new Error('El archivo pasa de 15 MB');
  const f = esPdf ? file : await clComprimir(file);
  const mime = esPdf ? 'application/pdf' : (f.type || 'image/jpeg');
  const ext = esPdf ? 'pdf' : (mime.split('/')[1] || 'jpg').replace('jpeg', 'jpg');
  const path = `${fecha.slice(0, 7)}/${Date.now()}-${Math.random().toString(36).slice(2, 8)}.${ext}`;
  const { error } = await sb.storage.from('caja').upload(path, f, { contentType:mime });
  if (error) throw error;
  return { path, mime };
}

// ---------------------------------------------------------------- carga
function cjRango(){
  if (CJ.modo === 'dia') return [CJ.dia, CJ.dia];
  return [CJ.desde, CJ.hasta];
}
async function cjCargar(silencioso){
  const n = ++CJ.cargando, [a, b] = cjRango();
  if (!silencioso && $('#cjCuerpo')) $('#cjCuerpo').innerHTML = cjSkeleton();
  try {
    const d = await rpc('caja_datos', { p_desde:a, p_hasta:b });
    if (n !== CJ.cargando || S.tab !== 'caja') return;
    CJ.d = d; cjPintarCuerpo();
  } catch(e){ if (n === CJ.cargando && $('#cjCuerpo')) $('#cjCuerpo').innerHTML = `<div class="card"><div class="alert err">${esc(errMsg(e))}</div></div>`; }
}
// tiempo real: otro usuario registra un pago o un movimiento y la pantalla se actualiza sola (si no hay una ventana abierta)
function cjTiempoReal(){
  if (CJ.rt || !window.sb) return;
  const avisar = () => { clearTimeout(CJ.rtT); CJ.rtT = setTimeout(() => {
    if (S.tab !== 'caja') return;
    if ((S.dlgs || []).some(w => w.isConnected)){ CJ.pendiente = true; return avisar(); }
    cjCargar(true);
  }, CJ.pendiente ? 2500 : 600); };
  CJ.rt = sb.channel('caja-bancos')
    .on('postgres_changes', { event:'*', schema:'public', table:'cj_movimientos' }, avisar)
    .on('postgres_changes', { event:'*', schema:'public', table:'cj_cierres' }, avisar)
    .subscribe();
}
async function cjRecargarTrasDialogo(){ CJ.pendiente = false; await cjCargar(true); }

// ---------------------------------------------------------------- pantalla
function pintarCaja(){
  if (!CJ.dia) CJ.dia = cjHoy();
  if (!CJ.desde){ [CJ.desde, CJ.hasta] = cjMesContable(cjHoy()); }
  const m = $('#main');
  m.innerHTML = `<div class="card cj-top">
      <div class="cj-tit"><div><h2>Caja y bancos</h2><div class="small muted">Movimientos de caja y de cada banco, con cierre diario</div></div>
        <div class="cj-acc">
          <button class="btn ghost sm" id="cjDocs">${ico('list', 'sm')}Documentos</button>
          <button class="btn ghost sm" id="cjCtas">${ico('bank', 'sm')}Cuentas</button>
          <button class="btn pri" id="cjNuevo">${ico('plus', 'sm')}Nuevo movimiento</button>
        </div></div>
      <div class="cj-barra">
        <div class="cj-seg" role="tablist">
          <button role="tab" data-modo="dia" class="${CJ.modo === 'dia' ? 'on' : ''}" aria-selected="${CJ.modo === 'dia'}">Día</button>
          <button role="tab" data-modo="periodo" class="${CJ.modo === 'periodo' ? 'on' : ''}" aria-selected="${CJ.modo === 'periodo'}">Período</button>
        </div>
        ${CJ.modo === 'dia' ? `<div class="cj-nav">
            <button class="cj-nb" data-dia="-1" aria-label="Día anterior">${CJ_SVG.izq}</button>
            <label class="cj-fecha"><input type="date" id="cjDia" value="${CJ.dia}" max="${cjHoy()}"><span>${esc(cjFLarga(CJ.dia))}</span></label>
            <button class="cj-nb" data-dia="1" aria-label="Día siguiente"${CJ.dia >= cjHoy() ? ' disabled' : ''}>${CJ_SVG.der}</button>
            ${CJ.dia !== cjHoy() ? '<button class="cl-link" id="cjHoyB">Hoy</button>' : ''}
          </div>` : `<div class="cj-nav">
            <button class="cj-nb" data-mes="-1" aria-label="Mes contable anterior">${CJ_SVG.izq}</button>
            <div class="cj-rango"><input type="date" id="cjDesde" value="${CJ.desde}"><span>a</span><input type="date" id="cjHasta" value="${CJ.hasta}"></div>
            <button class="cj-nb" data-mes="1" aria-label="Mes contable siguiente">${CJ_SVG.der}</button>
            <span class="small muted">Mes contable: del 9 al 8</span>
          </div>`}
      </div>
    </div>
    <div id="cjCuerpo">${cjSkeleton()}</div>`;
  $('#cjNuevo').onclick = () => dlgCajaMov();
  $('#cjDocs').onclick = () => dlgCajaDocs();
  $('#cjCtas').onclick = () => dlgCajaCuentas();
  m.querySelectorAll('[data-modo]').forEach(b => b.onclick = () => { if (CJ.modo === b.dataset.modo) return; CJ.modo = b.dataset.modo; pintarCaja(); });
  m.querySelectorAll('[data-dia]').forEach(b => b.onclick = () => { CJ.dia = cjSumar(CJ.dia, +b.dataset.dia); if (CJ.dia > cjHoy()) CJ.dia = cjHoy(); pintarCaja(); });
  m.querySelectorAll('[data-mes]').forEach(b => b.onclick = () => { const ref = cjSumar(+b.dataset.mes < 0 ? CJ.desde : CJ.hasta, +b.dataset.mes); [CJ.desde, CJ.hasta] = cjMesContable(ref); pintarCaja(); });
  const di = $('#cjDia'); if (di) di.onchange = () => { if (di.value){ CJ.dia = di.value > cjHoy() ? cjHoy() : di.value; pintarCaja(); } };
  const hb = $('#cjHoyB'); if (hb) hb.onclick = () => { CJ.dia = cjHoy(); pintarCaja(); };
  const de = $('#cjDesde'), ha = $('#cjHasta');
  if (de) de.onchange = () => { if (de.value){ CJ.desde = de.value; if (CJ.hasta < CJ.desde) CJ.hasta = CJ.desde; pintarCaja(); } };
  if (ha) ha.onchange = () => { if (ha.value){ CJ.hasta = ha.value; if (CJ.hasta < CJ.desde) CJ.desde = CJ.hasta; pintarCaja(); } };
  $('#cjCuerpo').onclick = cjClick;
  cjTiempoReal();
  cjCargar();
}
function cjSkeleton(){
  const sk = (w, h) => `<span class="sk sk-b" style="width:${w};height:${h}px;border-radius:8px"></span>`;
  return `<div class="cj-saldos">${Array.from({ length:4 }, () => `<div class="cj-sal" aria-hidden="true">${sk('50%', 12)}<div style="height:8px"></div>${sk('80%', 20)}</div>`).join('')}</div>
    ${Array.from({ length:2 }, () => `<div class="card" aria-hidden="true">${sk('30%', 16)}<div style="height:12px"></div>${Array.from({ length:4 }, () => `${sk('100%', 14)}<div style="height:8px"></div>`).join('')}</div>`).join('')}`;
}
function cjPintarCuerpo(){
  const box = $('#cjCuerpo'); if (!box || !CJ.d) return;
  box.innerHTML = cjSaldosHTML() + (CJ.modo === 'dia' ? cjDiaHTML() : cjPeriodoHTML());
  if (CJ.modo === 'periodo') cjEnlazarFiltros();
}

// tarjetas de saldo por cuenta
function cjSaldosHTML(){
  const ctas = CJ.d.cuentas.filter(c => c.activa || CJ.d.movimientos.some(m => m.cuenta_id === c.id));
  const movs = CJ.d.movimientos;
  const fin = c => +c.saldo_antes + movs.filter(m => m.cuenta_id === c.id).reduce((a, m) => a + cjSuma(m), 0);
  const tot = ctas.reduce((a, c) => a + fin(c), 0);
  const ref = CJ.modo === 'dia' ? (CJ.dia === cjHoy() ? 'Saldo actual' : 'Saldo al cierre del día') : 'Saldo al final del período';
  return `<div class="cj-saldos">
    <div class="cj-sal tot"><span class="l">Total en cuentas</span><b class="${tot < 0 ? 'neg' : ''}">${clL2(tot)}</b><span class="s">${ref}</span></div>
    ${ctas.map(c => { const f = fin(c); return `<button class="cj-sal" data-vercta="${c.id}" title="Ver solo ${esc(c.nombre)}"><span class="l">${esc(c.nombre)}</span><b class="${f < 0 ? 'neg' : ''}">${clL2(f)}</b>
      <span class="s">${+c.saldo_antes !== f ? `Inicio ${clL2(c.saldo_antes)}` : 'Sin movimientos'}</span></button>`; }).join('')}
  </div>`;
}

// día: un bloque por cuenta, como el reporte de caja de YIT
function cjDiaHTML(){
  const movs = CJ.d.movimientos, f = CJ.dia;
  const ctas = CJ.d.cuentas.filter(c => c.activa || movs.some(m => m.cuenta_id === c.id));
  const conMov = ctas.filter(c => movs.some(m => m.cuenta_id === c.id));
  const sinMov = ctas.filter(c => !movs.some(m => m.cuenta_id === c.id));
  const bloques = conMov.map(c => cjBloqueHTML(c, f, movs.filter(m => m.cuenta_id === c.id))).join('');
  const vacias = sinMov.length ? `<div class="card cj-vacias"><div class="cj-lbl">Sin movimientos este día</div>
      <div class="cj-vls">${sinMov.map(c => { const ci = cjCierre(f, c.id);
        return `<div class="cj-vit"><span><b>${esc(c.nombre)}</b><i>${clL2(c.saldo_antes)}</i></span>${ci ? `<span class="cj-cerr" title="Cerrado por ${esc(ci.por || '')} · ${esc(clFH(ci.en))}">${CJ_SVG.candado}Cerrado</span>` : `<button class="btn ghost sm" data-cierre="${c.id}">Cierre diario</button>`}</div>`; }).join('')}</div></div>` : '';
  if (!conMov.length) return `<div class="card"><div class="empty">No hay movimientos el ${esc(cjFLarga(f))}.</div></div>` + vacias;
  return bloques + vacias;
}
function cjBloqueHTML(c, f, movs){
  let saldo = +c.saldo_antes;
  const ing = movs.reduce((a, m) => a + (cjNoSuma(m) || m.tipo !== 'ingreso' ? 0 : +m.monto), 0);
  const egr = movs.reduce((a, m) => a + (cjNoSuma(m) || m.tipo !== 'egreso' ? 0 : +m.monto), 0);
  const ci = cjCierre(f, c.id);
  const filas = movs.map(m => { saldo += cjSuma(m); return cjFilaHTML(m, saldo); }).join('');
  const cambio = ci && Math.abs(+ci.saldo_actual - +ci.saldo_sistema) > 0.005;
  return `<div class="card cj-bloque">
    <div class="cj-bhd"><h3>${esc(c.nombre)}</h3><span class="small muted">${movs.length} ${movs.length === 1 ? 'movimiento' : 'movimientos'}</span></div>
    <div class="cj-tabla"><table>
      <thead><tr><th class="doc">Doc.</th><th>Movimiento</th><th class="n">Ingreso</th><th class="n">Egreso</th><th class="n">Saldo</th></tr></thead>
      <tbody><tr class="cj-ini"><td></td><td>Saldo inicial del día</td><td></td><td></td><td class="n">${cjN(c.saldo_antes)}</td></tr>${filas}</tbody>
      <tfoot><tr><td></td><td>Total del día</td><td class="n">${cjN(ing)}</td><td class="n">${cjN(egr)}</td><td class="n ${saldo < 0 ? 'neg' : ''}">${cjN(saldo)}</td></tr></tfoot>
    </table></div>
    <div class="cj-cierre">${ci
      ? `<div class="cj-cerr-ok">${CJ_SVG.candado}<span><b>Día cerrado</b> por ${esc(ci.por || '—')} · ${esc(clFH(ci.en))} · saldo ${clL2(ci.saldo_sistema)}${ci.contado != null ? ` · contado ${clL2(ci.contado)}${+ci.diferencia ? ` · <b class="${+ci.diferencia < 0 ? 'neg' : ''}">diferencia ${clL2(ci.diferencia)}</b>` : ' · cuadra'}` : ''}${ci.nota ? ' · ' + esc(ci.nota) : ''}</span>
          <button class="cl-link" data-reabrir="${c.id}">Reabrir</button></div>
         ${cambio ? `<div class="cl-aviso am" style="margin-top:6px"><span>Después del cierre el saldo cambió a ${clL2(ci.saldo_actual)} (se registró o cambió un movimiento).</span></div>` : ''}`
      : `<button class="btn sm" data-cierre="${c.id}">${CJ_SVG.candado}Cierre diario</button>`}</div>
  </div>`;
}
// quién está detrás del movimiento: cliente (préstamos) o empleado (planilla y personal)
function cjPersonaHTML(m){
  const d = cjDoc(m.documento);
  if (m.cliente) return `<span class="cj-per"><i>Cliente</i><b>${esc(m.cliente)}</b></span>`;
  if (m.empleado) return `<span class="cj-per"><i>Empleado</i><b>${esc(m.empleado)}</b></span>`;
  if (CJ_DOC_EMP.includes(m.documento)) return '<span class="cj-per falta"><i>Empleado</i><b>sin indicar</b></span>';
  if (d && d.grupo === 'Préstamos') return '<span class="cj-per falta"><i>Cliente</i><b>sin indicar</b></span>';
  return '';
}
// la descripción sin repetir el documento ni el nombre del cliente (los automáticos los traen escritos)
function cjNota(m){
  let t = String(m.descripcion || '').trim();
  // "Ingreso de fondos entre BAC a CAJA, Préstamo aprobado" en Caja y "Traslado de fondos ..." en el banco; el cliente ya se ve arriba
  if (m.origen === 'traslado_desembolso' && m.cliente && t.endsWith('(' + m.cliente + ')')) return t.slice(0, -(m.cliente.length + 2)).trim();
  if (m.cliente){ const k = ' · ' + m.cliente, i = t.indexOf(k);
    // al refinanciar la explicación va antes del nombre ("Capital del préstamo anterior · Cliente")
    if (i >= 0) t = m.origen === 'refinanciamiento' ? t.slice(0, i).trim() : t.slice(i + k.length).trim().replace(/^·\s*/, '').replace(/^\((.*)\)$/, '$1').trim(); }
  const nom = cjNorm(cjDoc(m.documento)?.nombre);
  return !t || cjNorm(t) === nom ? '' : t;
}
function cjSubidoHTML(m){
  return m.creado_por
    ? `<span class="cj-sub" title="${esc(clFH(m.creado_en))}">${ico('user', 'sm')}Subido por <b>${esc(m.creado_por)}</b> · ${esc(clFH(m.creado_en))}</span>`
    : `<span class="cj-sub sin">${ico('user', 'sm')}Sin usuario registrado${CJ_AUTO.includes(m.origen) ? ' (lo creó el sistema)' : ''}</span>`;
}
// conFecha: columna de fecha (lista); conCuenta: columna de cuenta (lista y agrupado por fecha)
function cjFilaHTML(m, saldo, conFecha, conCuenta = conFecha){
  const otra = m.traslado_id ? cjCuenta2Nombre(m) : null;
  const est = [m.anulado ? '<span class="cl-chip ro">Anulado</span>' : '', m.es_prueba ? '<span class="cl-chip vi">Prueba</span>' : '',
    m.conciliado && !m.anulado ? '<span class="cl-chip ve">Conciliado</span>' : '',
    m.sin_efectivo && !m.anulado ? '<span class="cl-chip vi" title="Queda registrado, pero no suma ni resta en el saldo">No mueve dinero</span>' : '',
    CJ_AUTO.includes(m.origen) ? `<span class="cj-auto" title="${esc(CJ_ORIGEN[m.origen])}">${CJ_SVG.auto}</span>` : '',
    m.comprobante_path ? `<span class="cj-auto" title="Tiene comprobante">${CJ_SVG.clip}</span>` : ''].filter(Boolean).join('');
  const nombreDoc = cjDoc(m.documento)?.nombre || m.documento;
  const nota = cjNota(m), per = cjPersonaHTML(m);
  const tit = esc(nombreDoc) + (otra ? ` <span class="small muted">(${m.tipo === 'egreso' ? 'hacia' : 'desde'} ${esc(otra)})</span>` : '');
  return `<tr class="cj-fila${m.anulado ? ' anul' : ''}${m.es_prueba ? ' prueba' : ''}" data-mov="${m.id}" tabindex="0">
    ${conFecha ? `<td class="fe">${esc(clF(m.fecha))}</td>` : ''}${conCuenta ? `<td class="cta">${esc(cjCuenta(m.cuenta_id)?.nombre || '')}</td>` : ''}
    <td class="doc"><span class="cj-cod" title="${esc(nombreDoc)}">${esc(m.documento)}</span></td>
    <td class="de"><div class="cj-dtit">${tit}</div>${per ? `<div class="cj-dper">${per}</div>` : ''}${nota ? `<div class="cj-dnota">${esc(nota)}</div>` : ''}
      <div class="cj-dpie">${cjSubidoHTML(m)}${est ? `<span class="cj-est">${est}</span>` : ''}</div></td>
    <td class="n ing${m.sin_efectivo ? ' ns' : ''}">${m.tipo === 'ingreso' ? cjN(m.monto) : ''}</td><td class="n egr${m.sin_efectivo ? ' ns' : ''}">${m.tipo === 'egreso' ? cjN(m.monto) : ''}</td>
    ${saldo != null ? `<td class="n sal ${saldo < 0 ? 'neg' : ''}" data-l="Saldo">${cjN(saldo)}</td>` : ''}</tr>`;
}
// período agrupado: un encabezado por día con su cantidad y totales
function cjPorFechaHTML(vis){
  const dias = [];
  vis.forEach(m => { const u = dias[dias.length - 1]; if (u && u.f === m.fecha) u.ms.push(m); else dias.push({ f:m.fecha, ms:[m] }); });
  dias.forEach(d => d.ms.sort((a, b) => a.id - b.id));   // dentro del día, en el orden en que se registraron
  return dias.map(({ f, ms }) => {
    const ing = ms.reduce((a, m) => a + (cjNoSuma(m) || m.tipo !== 'ingreso' ? 0 : +m.monto), 0);
    const egr = ms.reduce((a, m) => a + (cjNoSuma(m) || m.tipo !== 'egreso' ? 0 : +m.monto), 0);
    return `<tr class="cj-dia"><td colspan="5"><div class="cj-diah"><b>${esc(cjFLarga(f))}</b><span class="small muted">${ms.length} ${ms.length === 1 ? 'movimiento' : 'movimientos'}</span>
        <span class="cj-diat">${ing ? `<span class="ing">+ ${cjN(ing)}</span>` : ''}${egr ? `<span>− ${cjN(egr)}</span>` : ''}</span></div></td></tr>`
      + ms.map(m => cjFilaHTML(m, null, false, true)).join('');
  }).join('');
}

// período agrupado por banco: un bloque por cuenta (en su orden), con sus totales; dentro, por fecha y en el orden de registro
function cjPorBancoHTML(vis){
  const orden = new Map(CJ.d.cuentas.map((c, i) => [c.id, i]));
  const grupos = new Map();
  vis.forEach(m => { if (!grupos.has(m.cuenta_id)) grupos.set(m.cuenta_id, []); grupos.get(m.cuenta_id).push(m); });
  return [...grupos.entries()].sort((a, b) => (orden.get(a[0]) ?? 999) - (orden.get(b[0]) ?? 999)).map(([cta, ms]) => {
    ms.sort((a, b) => a.fecha < b.fecha ? 1 : a.fecha > b.fecha ? -1 : a.id - b.id);
    const ing = ms.reduce((a, m) => a + (cjNoSuma(m) || m.tipo !== 'ingreso' ? 0 : +m.monto), 0);
    const egr = ms.reduce((a, m) => a + (cjNoSuma(m) || m.tipo !== 'egreso' ? 0 : +m.monto), 0);
    return `<tr class="cj-dia"><td colspan="5"><div class="cj-diah"><b>${esc(cjCuenta(cta)?.nombre || 'Cuenta ' + cta)}</b><span class="small muted">${ms.length} ${ms.length === 1 ? 'movimiento' : 'movimientos'}</span>
        <span class="cj-diat">${ing ? `<span class="ing">+ ${cjN(ing)}</span>` : ''}${egr ? `<span>− ${cjN(egr)}</span>` : ''}</span></div></td></tr>`
      + ms.map(m => cjFilaHTML(m, null, true, false)).join('');
  }).join('');
}

// período: lista filtrable y resumen por documento
function cjFiltrados(){
  const q = cjNorm(CJ.f.q);
  return CJ.d.movimientos.filter(m => mfIn(CJ.f.cuenta, m.cuenta_id) && mfIn(CJ.f.doc, m.documento)
    && (!q || cjNorm(`${m.descripcion} ${m.documento} ${cjDoc(m.documento)?.nombre || ''} ${m.cliente || ''} ${m.empleado || ''} ${m.creado_por || ''} ${m.monto}`).includes(q)));
}
function cjPeriodoHTML(){
  const ls = cjFiltrados();
  const ing = ls.reduce((a, m) => a + (cjNoSuma(m) || m.tipo !== 'ingreso' ? 0 : +m.monto), 0);
  const egr = ls.reduce((a, m) => a + (cjNoSuma(m) || m.tipo !== 'egreso' ? 0 : +m.monto), 0);
  const docsUsados = [...new Set(CJ.d.movimientos.map(m => m.documento))].sort();
  // resumen por documento (sin anulados ni pruebas)
  const res = {};
  ls.filter(m => !m.anulado && !m.es_prueba).forEach(m => { const r = res[m.documento] || (res[m.documento] = { n:0, ing:0, egr:0, sin:0 }); r.n++; r[m.sin_efectivo ? 'sin' : m.tipo === 'ingreso' ? 'ing' : 'egr'] += +m.monto; });
  const resLs = Object.entries(res).sort((a, b) => (b[1].ing + b[1].egr + b[1].sin) - (a[1].ing + a[1].egr + a[1].sin));
  const MAX = 400, vis = ls.slice(-MAX).reverse();
  return `<div class="card cj-fil">
      <label class="cl-q cj-q">${ico('search')}<input id="cjQ" placeholder="Buscar cliente, empleado, usuario o monto" value="${esc(CJ.f.q)}" autocomplete="off"></label>
      ${mfHtml('id="cjFC" aria-label="Cuenta"', 'Todas las cuentas', CJ.d.cuentas.map(c => [c.id, c.nombre]), CJ.f.cuenta)}
      ${mfHtml('id="cjFD" aria-label="Documento"', 'Todos los documentos', docsUsados.map(d => [d, `${d} · ${cjDoc(d)?.nombre || ''}`]), CJ.f.doc)}
      ${CJ.f.cuenta || CJ.f.doc || CJ.f.q ? '<button class="cl-link" id="cjFX">Quitar filtros</button>' : ''}
      <div class="cj-seg cj-agr" role="group" aria-label="Cómo ver la lista">${[['fecha', 'Por fecha'], ['banco', 'Por banco'], ['lista', 'Lista']].map(([k, t]) => `<button type="button" data-agr="${k}" class="${CJ.agrupar === k ? 'on' : ''}" aria-pressed="${CJ.agrupar === k}">${t}</button>`).join('')}</div>
    </div>
    <div class="cj-tots"><div><span>Ingresos</span><b class="ing">${clL2(ing)}</b></div><div><span>Egresos</span><b class="egr">${clL2(egr)}</b></div><div><span>Neto</span><b class="${ing - egr < 0 ? 'neg' : ''}">${clL2(ing - egr)}</b></div><div><span>Movimientos</span><b>${ls.length}</b></div></div>
    ${resLs.length ? `<details class="card cj-res"${CJ.abiertas.res ? ' open' : ''} data-det="res"><summary><b>Resumen por documento</b>${CJ_SVG.chev}</summary>
      <div class="cj-tabla"><table><thead><tr><th class="doc">Doc.</th><th>Documento</th><th class="n">Cant.</th><th class="n">Ingresos</th><th class="n">Egresos</th></tr></thead>
      <tbody>${resLs.map(([k, r]) => `<tr class="cj-fila" data-fdoc="${esc(k)}"><td class="doc"><span class="cj-cod">${esc(k)}</span></td><td>${esc(cjDoc(k)?.nombre || '')}<div class="small muted">${esc(cjDoc(k)?.grupo || '')}${r.sin ? ` · ${cjN(r.sin)} sin mover dinero` : ''}</div></td><td class="n">${r.n}</td><td class="n ing">${r.ing ? cjN(r.ing) : ''}</td><td class="n egr">${r.egr ? cjN(r.egr) : ''}</td></tr>`).join('')}</tbody></table></div></details>` : ''}
    <div class="card cj-bloque">
      ${!ls.length ? '<div class="empty">No hay movimientos con estos filtros.</div>' : CJ.agrupar === 'fecha' ? `<div class="cj-tabla"><table class="per agr">
        <thead><tr><th class="cta">Cuenta</th><th class="doc">Doc.</th><th>Movimiento</th><th class="n">Ingreso</th><th class="n">Egreso</th></tr></thead>
        <tbody>${cjPorFechaHTML(vis)}</tbody></table></div>` : CJ.agrupar === 'banco' ? `<div class="cj-tabla"><table class="per agr">
        <thead><tr><th class="fe">Fecha</th><th class="doc">Doc.</th><th>Movimiento</th><th class="n">Ingreso</th><th class="n">Egreso</th></tr></thead>
        <tbody>${cjPorBancoHTML(vis)}</tbody></table></div>` : `<div class="cj-tabla"><table class="per">
        <thead><tr><th class="fe">Fecha</th><th class="cta">Cuenta</th><th class="doc">Doc.</th><th>Movimiento</th><th class="n">Ingreso</th><th class="n">Egreso</th></tr></thead>
        <tbody>${vis.map(m => cjFilaHTML(m, null, true)).join('')}</tbody></table></div>
        ${ls.length > MAX ? `<div class="small muted" style="padding:8px 2px">Se muestran los ${MAX} más recientes de ${ls.length}. Use los filtros para ver los demás (los totales sí incluyen todo).</div>` : ''}`}
    </div>`;
}
function cjEnlazarFiltros(){
  let t = null;
  const q = $('#cjQ'); if (q) q.oninput = () => { CJ.f.q = q.value; clearTimeout(t); t = setTimeout(() => { const p = q.selectionStart; cjPintarCuerpo(); const n = $('#cjQ'); if (n){ n.focus(); n.setSelectionRange(p, p); } }, 300); };
  const fc = $('#cjFC'); if (fc) fc.onchange = () => { CJ.f.cuenta = fc.dataset.v || ''; cjPintarCuerpo(); };
  const fd = $('#cjFD'); if (fd) fd.onchange = () => { CJ.f.doc = fd.dataset.v || ''; cjPintarCuerpo(); };
  const fx = $('#cjFX'); if (fx) fx.onclick = () => { CJ.f = { cuenta:'', doc:'', q:'' }; cjPintarCuerpo(); toast('Filtros quitados'); };
  document.querySelectorAll('#cjCuerpo [data-agr]').forEach(b => b.onclick = () => {
    CJ.agrupar = b.dataset.agr; try { localStorage.setItem('cj_agrupar', CJ.agrupar === 'lista' ? '0' : CJ.agrupar === 'banco' ? 'banco' : '1'); } catch(e){}
    cjPintarCuerpo();
  });
  document.querySelectorAll('#cjCuerpo details[data-det]').forEach(d => d.ontoggle = () => { CJ.abiertas[d.dataset.det] = d.open; });
}
function cjClick(e){
  const mv = e.target.closest('[data-mov]'); if (mv) return dlgCajaDetalle(+mv.dataset.mov);
  const ci = e.target.closest('[data-cierre]'); if (ci) return dlgCajaCierre(+ci.dataset.cierre, CJ.dia);
  const re = e.target.closest('[data-reabrir]'); if (re) return dlgCajaReabrir(+re.dataset.reabrir, CJ.dia);
  const fd = e.target.closest('[data-fdoc]'); if (fd){ CJ.f.doc = fd.dataset.fdoc; cjPintarCuerpo(); return; }
  const vc = e.target.closest('[data-vercta]');
  if (vc){ CJ.f.cuenta = vc.dataset.vercta; if (CJ.modo !== 'periodo'){ CJ.modo = 'periodo'; pintarCaja(); } else cjPintarCuerpo(); }
}
document.addEventListener('keydown', e => { if (e.key === 'Enter' && e.target.matches && e.target.matches('#cjCuerpo [data-mov]')) dlgCajaDetalle(+e.target.dataset.mov); });

// ---------------------------------------------------------------- selector de documento con buscador (agrupado como en YIT)
function cjSelectorDoc(box, actual, alCambiar, soloTraslado){
  let sel = actual || '';
  const docs = () => (CJ.d.documentos || []).filter(d => !d.automatico && (d.activo || d.codigo === actual) && (!soloTraslado || d.tipo === 'traslado'));
  const pintar = () => {
    const d = cjDoc(sel);
    box.innerHTML = `<button type="button" class="cj-dsel${sel ? ' on' : ''}">${d ? `<span class="cj-cod">${esc(d.codigo)}</span><span>${esc(d.nombre)}</span>` : '<span class="muted">Elija el tipo de documento</span>'}${CJ_SVG.chev}</button>
      <div class="cj-dpop" hidden><label class="cl-q cj-q">${ico('search')}<input placeholder="Buscar por código o nombre" autocomplete="off"></label><div class="cj-dls" role="listbox"></div></div>`;
    const bt = box.querySelector('.cj-dsel'), pop = box.querySelector('.cj-dpop'), inp = pop.querySelector('input'), ls = pop.querySelector('.cj-dls');
    const lista = () => {
      const q = cjNorm(inp.value), grupos = {};
      docs().filter(x => !q || cjNorm(x.codigo + ' ' + x.nombre + ' ' + x.grupo).includes(q)).forEach(x => (grupos[x.grupo] = grupos[x.grupo] || []).push(x));
      const ks = Object.keys(grupos);
      ls.innerHTML = ks.length ? ks.map(g => `<div class="cj-dgr">${esc(g)}</div>${grupos[g].map(x => `<button type="button" class="cj-dop${x.codigo === sel ? ' on' : ''}" data-cod="${esc(x.codigo)}" role="option"><span class="cj-cod">${esc(x.codigo)}</span><span>${esc(x.nombre)}</span><i>${esc(CJ_TIPO[x.tipo])}</i></button>`).join('')}`).join('')
        : '<div class="small muted" style="padding:10px">Sin coincidencias.</div>';
    };
    bt.onclick = () => { pop.hidden = !pop.hidden; if (!pop.hidden){ lista(); inp.focus(); const on = ls.querySelector('.on'); if (on) on.scrollIntoView({ block:'center' }); } };
    inp.oninput = lista;
    inp.onkeydown = e => { if (e.key === 'Enter'){ e.preventDefault(); const p = ls.querySelector('[data-cod]'); if (p) p.click(); } if (e.key === 'Escape'){ e.stopPropagation(); pop.hidden = true; } };
    ls.onclick = e => { const o = e.target.closest('[data-cod]'); if (!o) return; sel = o.dataset.cod; pintar(); alCambiar(sel); };
  };
  pintar();
  return () => sel;
}

// ---------------------------------------------------------------- nuevo / editar movimiento
function dlgCajaMov(m){
  if (!CJ.d) return toast('Espere a que cargue la caja', true);
  const edit = !!m, auto = edit && m.origen === 'desembolso';
  const otro = edit && m.traslado_id ? cjCuenta2(m) : null;
  // en un traslado, "origen" es el lado que sale (egreso) y "destino" el que entra
  const ladoSale = edit && m.traslado_id ? (m.tipo === 'egreso' ? m : otro) : null, ladoEntra = edit && m.traslado_id ? (m.tipo === 'egreso' ? otro : m) : null;
  const ctas = CJ.d.cuentas.filter(c => c.activa || (edit && (c.id === m.cuenta_id || (otro && c.id === otro.cuenta_id))));
  const optCtas = sel => ctas.map(c => `<option value="${c.id}"${+sel === c.id ? ' selected' : ''}>${esc(c.nombre)}</option>`).join('');
  const fechaIni = edit ? m.fecha : (CJ.modo === 'dia' ? CJ.dia : cjHoy());
  const w = dialogo(`<h3>${auto ? 'Editar desembolso' : edit ? 'Editar movimiento' : 'Nuevo movimiento'}</h3>
    ${auto ? `<div class="alert info">El valor y la fecha vienen del préstamo. Aquí puede cambiar la cuenta de donde salió el dinero, la descripción y el empleado.</div>` : ''}
    ${auto ? '' : `<label class="f">Tipo de documento</label><div id="mvDoc" class="cj-dbox"></div>`}
    <div id="mvTipoBox"></div>
    <div class="grid2">
      <div><label class="f" id="mvCtaL">Cuenta</label><select id="mvCta"><option value="">Elija…</option>${optCtas(edit ? (ladoSale ? ladoSale.cuenta_id : m.cuenta_id) : '')}</select></div>
      <div id="mvDestBox" hidden><label class="f">Cuenta de destino</label><select id="mvDest"><option value="">Elija…</option>${optCtas(ladoEntra ? ladoEntra.cuenta_id : '')}</select></div>
      ${auto ? '' : `<div><label class="f">Fecha</label><input id="mvF" type="date" max="${cjHoy()}" value="${esc(fechaIni)}"></div>
      <div><label class="f">Valor</label><input id="mvM" type="number" step="0.01" min="0" inputmode="decimal" placeholder="0.00" value="${edit ? esc(m.monto) : ''}"></div>`}
      <div><label class="f">Empleado relacionado <span class="muted">(opcional)</span></label><select id="mvEmp"><option value="">Ninguno</option>${(CJ.d.empleados || []).map(e => `<option value="${e.id}"${edit && m.empleado_id === e.id ? ' selected' : ''}>${esc(e.nombre)}</option>`).join('')}</select></div>
    </div>
    <label class="f">Descripción</label><textarea id="mvD" rows="2" placeholder="Detalle del movimiento">${edit ? esc(m.descripcion || '') : ''}</textarea>
    ${auto ? '' : `<label class="f">Comprobante <span class="muted">(imagen o PDF)</span></label><div id="mvC"></div>`}
    <div id="mvMotBox" hidden><label class="f">Motivo del cambio</label><input id="mvMot" placeholder="Obligatorio: día cerrado o movimiento conciliado"></div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="mvOk">${edit ? 'Guardar cambios' : 'Registrar'}</button></div>`);
  const q = s => w.querySelector(s);
  let tipoSel = edit ? m.tipo : '';
  const actualizar = cod => {
    const d = cod ? cjDoc(cod) : null, tr = d && d.tipo === 'traslado';
    q('#mvDestBox').hidden = !tr; q('#mvCtaL').textContent = tr ? 'Cuenta de origen (sale)' : 'Cuenta';
    q('#mvTipoBox').innerHTML = !d ? '' : d.tipo === 'ambos'
      ? `<label class="f">Tipo de movimiento</label><div class="cj-seg cj-seg2"><button type="button" data-tp="ingreso" class="${tipoSel === 'ingreso' ? 'on' : ''}">Ingreso</button><button type="button" data-tp="egreso" class="${tipoSel === 'egreso' ? 'on' : ''}">Egreso</button></div>`
      : `<div class="cj-tipo ${d.tipo}">${d.tipo === 'traslado' ? CJ_SVG.flecha : ''}${esc(CJ_TIPO[d.tipo])}</div>`;
    q('#mvTipoBox').querySelectorAll('[data-tp]').forEach(b => b.onclick = () => { tipoSel = b.dataset.tp; actualizar(cod); });
    motivoVisible();
  };
  const motivoVisible = () => {
    const f = auto ? m.fecha : q('#mvF').value, c = +q('#mvCta').value, cd = +q('#mvDest').value;
    const cerrado = (f && c && cjCierre(f, c)) || (f && cd && !q('#mvDestBox').hidden && cjCierre(f, cd)) || (edit && (m.conciliado || cjCierre(m.fecha, m.cuenta_id)));
    if (cerrado) q('#mvMotBox').hidden = false;
  };
  const docSel = auto ? () => m.documento : cjSelectorDoc(q('#mvDoc'), edit ? m.documento : '', actualizar, edit && !!m.traslado_id);
  if (!auto) actualizar(edit ? m.documento : '');
  ['#mvCta', '#mvDest'].forEach(s => q(s).addEventListener('change', motivoVisible));
  if (!auto) q('#mvF').addEventListener('change', motivoVisible);
  motivoVisible();
  const archivo = auto ? () => null : clCampoArchivo(q('#mvC'), null, { titulo:'Comprobante del movimiento' });
  q('#mvOk').onclick = b => run(b, async () => {
    const cod = docSel(), d = cjDoc(cod);
    if (!auto){
      if (!d) return toast('Elija el tipo de documento', true);
      if (!q('#mvF').value) return toast('Escriba la fecha', true);
      if (!(+q('#mvM').value > 0)) return toast('Escriba el valor', true);
      if (d.tipo === 'ambos' && !tipoSel) return toast('Elija si es ingreso o egreso', true);
      if (d.tipo === 'traslado' && (!q('#mvDest').value || q('#mvDest').value === q('#mvCta').value)) return toast('Elija la cuenta de destino (distinta a la de origen)', true);
    }
    if (!q('#mvCta').value) return toast('Elija la cuenta', true);
    if (!q('#mvMotBox').hidden && !q('#mvMot').value.trim()) return toast('Escriba el motivo del cambio', true);
    const file = archivo(), fecha = auto ? m.fecha : q('#mvF').value;
    const comp = file ? await cjSubir(fecha, file) : null;
    const esTr = d && d.tipo === 'traslado';
    // al editar un traslado se envía el lado que se abrió y la cuenta del otro lado
    let cta = q('#mvCta').value, dest = q('#mvDest').value;
    if (edit && m.traslado_id && m.tipo === 'ingreso'){ cta = q('#mvDest').value; dest = q('#mvCta').value; }
    const p = { id:edit ? m.id : null, fecha, cuenta_id:cta, cuenta_destino:esTr ? dest : null, documento:cod, tipo:tipoSel || null,
      monto:auto ? m.monto : q('#mvM').value, descripcion:q('#mvD').value.trim(), empleado_id:q('#mvEmp').value || null,
      comprobante_path:comp?.path || null, comprobante_mime:comp?.mime || null, motivo:q('#mvMot').value.trim() || null };
    try { await rpc('caja_mov_guardar', { p }); }
    catch(e){ if (/motivo/i.test(errMsg(e)) && q('#mvMotBox').hidden){ q('#mvMotBox').hidden = false; q('#mvMot').focus(); } throw e; }
    await cerrarDialogo(w);
    toast(edit ? 'Movimiento actualizado' : esTr ? 'Traslado registrado' : 'Movimiento registrado');
    if (!edit && CJ.modo === 'dia' && fecha !== CJ.dia){ CJ.dia = fecha; pintarCaja(); } else await cjRecargarTrasDialogo();
  });
}

// ---------------------------------------------------------------- detalle del movimiento
function dlgCajaDetalle(id){
  const m = CJ.d.movimientos.find(x => x.id === id); if (!m) return;
  const d = cjDoc(m.documento), otro = m.traslado_id ? cjCuenta2(m) : null;
  const fila = (l, x) => `<div><div class="cl-lbl">${l}</div><div class="cl-val">${x}</div></div>`;
  const est = m.anulado ? '<span class="cl-chip ro">Anulado</span>' : m.conciliado ? '<span class="cl-chip ve">Conciliado</span>' : '<span class="cl-chip gr">Sin conciliar</span>';
  const manual = m.origen === 'manual' || m.origen === 'migracion';
  const w = dialogo(`<h3>Detalle del movimiento</h3>
    <div class="cj-dt-hd"><span class="cj-cod grande">${esc(m.documento)}</span><div><b>${esc(d?.nombre || '')}</b><div class="small muted">${esc(d?.grupo || '')}</div></div></div>
    <div class="cj-dt-tot ${m.tipo}"><b>${m.tipo === 'egreso' ? '−' : '+'} ${clL2(m.monto)}</b>${est}${m.es_prueba ? '<span class="cl-chip vi">Prueba, no suma</span>' : ''}</div>
    <div class="cl-2" style="margin-top:10px">
      ${fila('Tipo de movimiento', m.tipo === 'ingreso' ? 'Ingreso' : 'Egreso')}
      ${fila(otro ? (m.tipo === 'egreso' ? 'Sale de' : 'Entra a') : 'Cuenta', esc(cjCuenta(m.cuenta_id)?.nombre || '—'))}
      ${otro ? fila(m.tipo === 'egreso' ? 'Entra a' : 'Sale de', esc(cjCuenta(otro.cuenta_id)?.nombre || '—')) : ''}
      ${fila('Fecha', esc(clF(m.fecha)))}
      ${m.cliente ? fila('Cliente', `<button class="cl-link" style="padding:0" data-cli="${m.cliente_id}">${esc(m.cliente)}</button>`) : ''}
      ${m.empleado ? fila('Empleado', esc(m.empleado)) : ''}
      ${fila('Origen', esc(CJ_ORIGEN[m.origen] || m.origen))}
    </div>
    ${m.descripcion ? `<div style="margin-top:10px">${fila('Descripción', esc(m.descripcion))}</div>` : ''}
    <div class="cl-lbl" style="margin:14px 0 4px">Registro</div>
    <div class="cl-datos">
      ${fila('Registrado por', `${esc(m.creado_por || (m.origen === 'manual' ? '—' : 'Sistema'))} · ${esc(clFH(m.creado_en))}`)}
      ${m.editado_en ? fila('Último cambio', `${esc(m.editado_por || 'Sistema')} · ${esc(clFH(m.editado_en))}`) : ''}
      ${m.anulado ? fila('Anulado por', `${esc(m.anulado_por || '—')} · ${esc(clFH(m.anulado_en))}${m.motivo_anulacion ? ' · ' + esc(m.motivo_anulacion) : ''}`) : ''}
    </div>
    ${m.origen === 'pago' ? '<div class="alert info" style="margin-top:10px">Es un pago de cliente: se edita o se anula desde el pago en la ficha del cliente, y aquí cambia solo.</div>' : ''}
    <div id="dtBit"></div>
    <div class="btns cj-dt-btns">
      ${m.comprobante_path ? '<button class="btn" id="dtComp">Ver comprobante</button>' : ''}
      <button class="btn ghost" id="dtHist">Historial</button>
      ${!m.anulado ? `<button class="btn ghost" id="dtCon">${m.conciliado ? 'Quitar conciliado' : 'Marcar conciliado'}</button>` : ''}
      ${!m.anulado && manual ? '<button class="btn bad" id="dtAn">Anular</button>' : ''}
      ${!m.anulado && (manual || m.origen === 'desembolso') ? '<button class="btn pri" id="dtEd">Editar</button>' : ''}
      ${m.origen === 'pago' && m.cliente_id ? '<button class="btn pri" id="dtFicha">Abrir ficha del cliente</button>' : ''}
    </div>`);
  const q = s => w.querySelector(s);
  const cli = q('[data-cli]'); if (cli) cli.onclick = () => abrirFichaCliente(+cli.dataset.cli);
  const fi = q('#dtFicha'); if (fi) fi.onclick = () => abrirFichaCliente(m.cliente_id);
  const co = q('#dtComp'); if (co) co.onclick = b => run(b, async () => { const url = await cjUrl(m);
    clVisor([{ url, pdf:(m.comprobante_mime || '').includes('pdf') || /\.pdf$/i.test(m.comprobante_path), titulo:`Comprobante · ${m.documento}`, sub:`${clF(m.fecha)} · ${clL2(m.monto)}` }]); });
  q('#dtHist').onclick = b => run(b, async () => {
    const ls = await rpc('caja_mov_bitacora', { p_id:m.id }) || [];
    const ACC = { registrado:'Registrado', editado:'Editado', anulado:'Anulado', conciliado:'Marcado como conciliado', 'conciliación quitada':'Se quitó la conciliación' };
    q('#dtBit').innerHTML = `<div class="cl-lbl" style="margin:14px 0 4px">Historial de cambios</div>${ls.length ? `<div class="cj-bit">${ls.map(x => {
      const camb = x.antes && x.despues ? cjCambios(x.antes, x.despues) : '';
      return `<div class="it"><b>${esc(ACC[x.accion] || x.accion)}</b><span class="small muted">${esc(x.por || 'Sistema')} · ${esc(clFH(x.en))}</span>${camb ? `<div class="small">${camb}</div>` : ''}${x.motivo ? `<div class="small">Motivo: ${esc(x.motivo)}</div>` : ''}</div>`; }).join('')}</div>`
      : `<div class="small muted">${m.origen === 'manual' ? 'Sin cambios registrados.' : 'Los cambios de este movimiento se registran en su origen (pago o préstamo).'}</div>`}`;
    b.hidden = true;
  });
  const cn = q('#dtCon'); if (cn) cn.onclick = b => run(b, async () => {
    await rpc('caja_mov_conciliar', { p_id:m.id, p_conciliado:!m.conciliado });
    await cerrarDialogo(w); toast(m.conciliado ? 'Se quitó la marca de conciliado' : 'Movimiento marcado como conciliado'); await cjRecargarTrasDialogo();
  });
  const an = q('#dtAn'); if (an) an.onclick = async () => { await cerrarDialogo(w); dlgCajaAnular(m); };
  const ed = q('#dtEd'); if (ed) ed.onclick = async () => { await cerrarDialogo(w); dlgCajaMov(m); };
}
function cjCambios(a, b){
  const C = { fecha:'Fecha', monto:'Valor', documento:'Documento', tipo:'Tipo', descripcion:'Descripción', cuenta_id:'Cuenta' };
  return Object.keys(C).filter(k => String(a[k] ?? '') !== String(b[k] ?? '')).map(k => {
    const v = x => k === 'cuenta_id' ? (cjCuenta(x)?.nombre || x) : k === 'monto' ? clL2(x) : k === 'fecha' ? clF(x) : (x ?? '—');
    return `${C[k]}: ${esc(String(v(a[k])))} ${'→'} ${esc(String(v(b[k])))}`; }).join(' · ');
}
function dlgCajaAnular(m){
  const otro = m.traslado_id ? cjCuenta2(m) : null;
  const w = dialogo(`<h3>Anular movimiento</h3>
    <div><span class="cj-cod">${esc(m.documento)}</span> del ${esc(clF(m.fecha))} por <b>${clL2(m.monto)}</b> en ${esc(cjCuenta(m.cuenta_id)?.nombre || '')}${m.descripcion ? ` · ${esc(m.descripcion)}` : ''}.</div>
    ${otro ? `<div class="alert info" style="margin-top:8px">Es un traslado: también se anula el lado de ${esc(cjCuenta(otro.cuenta_id)?.nombre || '')}.</div>` : ''}
    <div class="small muted" style="margin-top:6px">Queda registrado como anulado y deja de sumar en el saldo.</div>
    <label class="f">Motivo</label><input id="anM" placeholder="Ej.: se registró dos veces">
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn bad" id="anOk">Anular movimiento</button></div>`);
  w.querySelector('#anM').focus();
  w.querySelector('#anOk').onclick = b => run(b, async () => {
    const mot = w.querySelector('#anM').value.trim(); if (!mot) return toast('Escriba el motivo', true);
    await rpc('caja_mov_anular', { p_id:m.id, p_motivo:mot });
    await cerrarDialogo(w); toast('Movimiento anulado'); await cjRecargarTrasDialogo();
  });
}

// ---------------------------------------------------------------- cierre diario
function dlgCajaCierre(ctaId, fecha){
  const c = cjCuenta(ctaId); if (!c) return;
  const movs = CJ.d.movimientos.filter(m => m.cuenta_id === ctaId && m.fecha === fecha);
  const saldo = +c.saldo_antes + movs.reduce((a, m) => a + cjSuma(m), 0);
  const esCaja = /^caja$/i.test(c.nombre);
  const w = dialogo(`<h3>Cierre diario · ${esc(c.nombre)}</h3>
    <div class="small muted">${esc(cjFLarga(fecha))}</div>
    <div class="cj-cie-res">
      <div><span>Saldo inicial</span><b>${clL2(c.saldo_antes)}</b></div>
      <div><span>Movimientos</span><b>${movs.filter(m => !m.anulado && !m.es_prueba).length}</b></div>
      <div class="fin"><span>Saldo según el sistema</span><b class="${saldo < 0 ? 'neg' : ''}">${clL2(saldo)}</b></div>
    </div>
    <label class="f">${esCaja ? 'Efectivo contado' : 'Saldo según el banco'} <span class="muted">(opcional)</span></label>
    <input id="ciC" type="number" step="0.01" inputmode="decimal" placeholder="${esCaja ? 'Lo que hay físicamente en caja' : 'Saldo del estado de cuenta'}">
    <div id="ciDif" class="small" style="margin-top:6px"></div>
    <label class="f">Nota</label><input id="ciN" placeholder="Obligatoria si hay diferencia">
    <div class="small muted" style="margin-top:8px">Después del cierre, registrar o cambiar movimientos de ese día en esta cuenta pide motivo.</div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="ciOk">Cerrar el día</button></div>`);
  const q = s => w.querySelector(s);
  q('#ciC').oninput = () => { const v = q('#ciC').value; if (v === ''){ q('#ciDif').innerHTML = ''; return; }
    const dif = Math.round((+v - saldo) * 100) / 100;
    q('#ciDif').innerHTML = !dif ? '<span class="cl-chip ve">Cuadra</span>' : `<span class="cl-chip ${dif < 0 ? 'ro' : 'am'}">${dif < 0 ? 'Faltante' : 'Sobrante'} ${clL2(Math.abs(dif))}</span>`; };
  q('#ciOk').onclick = b => run(b, async () => {
    const v = q('#ciC').value, nota = q('#ciN').value.trim();
    if (v !== '' && Math.abs(+v - saldo) > 0.005 && !nota) return toast('Hay diferencia: escriba una nota', true);
    await rpc('caja_cierre', { p_fecha:fecha, p_cuenta:ctaId, p_contado:v === '' ? null : +v, p_nota:nota || null });
    await cerrarDialogo(w); toast(`Día cerrado en ${c.nombre}`); await cjRecargarTrasDialogo();
  });
}
function dlgCajaReabrir(ctaId, fecha){
  const c = cjCuenta(ctaId); if (!c) return;
  const w = dialogo(`<h3>Reabrir el día · ${esc(c.nombre)}</h3>
    <div>${esc(cjFLarga(fecha))}</div>
    <label class="f">Motivo</label><input id="raM" placeholder="Ej.: faltó registrar un gasto">
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="raOk">Reabrir</button></div>`);
  w.querySelector('#raM').focus();
  w.querySelector('#raOk').onclick = b => run(b, async () => {
    const mot = w.querySelector('#raM').value.trim(); if (!mot) return toast('Escriba el motivo', true);
    await rpc('caja_cierre_quitar', { p_fecha:fecha, p_cuenta:ctaId, p_motivo:mot });
    await cerrarDialogo(w); toast('Día reabierto'); await cjRecargarTrasDialogo();
  });
}

// ---------------------------------------------------------------- cuentas
function dlgCajaCuentas(){
  if (!CJ.d) return;
  const w = dialogo(`<h3>Cuentas</h3>
    <div class="small muted">El saldo inicial es el saldo de la cuenta antes del primer movimiento registrado en VerifyCredit.</div>
    <div class="cj-ctas">${CJ.d.cuentas.map(c => `<div class="cj-cta" data-id="${c.id}">
      <input class="nom" value="${esc(c.nombre)}" aria-label="Nombre">
      <label class="si"><span>Saldo inicial</span><input type="number" step="0.01" class="sal" value="${esc(c.saldo_inicial)}"></label>
      <label class="ac"><input type="checkbox" class="act"${c.activa ? ' checked' : ''}> Activa</label></div>`).join('')}
      <div class="cj-cta nueva" data-id=""><input class="nom" placeholder="Nueva cuenta (opcional)"><label class="si"><span>Saldo inicial</span><input type="number" step="0.01" class="sal" value="0"></label><label class="ac"><input type="checkbox" class="act" checked> Activa</label></div>
    </div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="ctOk">Guardar</button></div>`);
  w.querySelector('#ctOk').onclick = b => run(b, async () => {
    const filas = [...w.querySelectorAll('.cj-cta')];
    let n = 0;
    for (const f of filas){
      const id = f.dataset.id ? +f.dataset.id : null, nom = f.querySelector('.nom').value.trim(), sal = +f.querySelector('.sal').value || 0, act = f.querySelector('.act').checked;
      if (!id && !nom) continue;
      const c = id ? cjCuenta(id) : null;
      if (c && c.nombre === nom && +c.saldo_inicial === sal && c.activa === act) continue;
      if (!nom) return toast('Toda cuenta necesita nombre', true);
      await rpc('caja_cuenta_guardar', { p_id:id, p_nombre:nom, p_saldo_inicial:sal, p_activa:act }); n++;
    }
    await cerrarDialogo(w); toast(n ? 'Cuentas guardadas' : 'Sin cambios'); if (n) await cjRecargarTrasDialogo();
  });
}

// ---------------------------------------------------------------- documentos contables
function dlgCajaDocs(){
  if (!CJ.d) return;
  let q = '';
  const w = dialogo(`<h3>Documentos contables</h3>
    <div class="small muted">Los documentos de Préstamos los genera el sistema. Los desactivados no salen al registrar, pero se conservan en los movimientos viejos.</div>
    <div class="cj-dtop"><label class="cl-q cj-q">${ico('search')}<input id="dcQ" placeholder="Buscar documento" autocomplete="off"></label><button class="btn sm pri" id="dcNuevo">${ico('plus', 'sm')}Nuevo</button></div>
    <div id="dcLs" class="cj-dcls"></div>
    <div class="btns"><button class="btn pri" data-close>Cerrar</button></div>`, { pantalla:'Documentos contables' });
  w.classList.add('cj-docs-w');
  const pintar = () => {
    const nq = cjNorm(q), grupos = {};
    CJ.d.documentos.filter(d => !nq || cjNorm(d.codigo + ' ' + d.nombre + ' ' + d.grupo).includes(nq)).forEach(d => (grupos[d.grupo] = grupos[d.grupo] || []).push(d));
    w.querySelector('#dcLs').innerHTML = Object.keys(grupos).map(g => `<div class="cj-dgr">${esc(g)}</div>${grupos[g].map(d => `<button class="cj-dc${d.activo ? '' : ' off'}" data-cod="${esc(d.codigo)}">
      <span class="cj-cod">${esc(d.codigo)}</span><span class="n">${esc(d.nombre)}</span><span class="t ${d.tipo}">${esc(CJ_TIPO[d.tipo])}</span>${d.automatico ? '<span class="cl-chip az">Sistema</span>' : ''}${d.activo ? '' : '<span class="cl-chip gr">Desactivado</span>'}</button>`).join('')}`).join('')
      || '<div class="empty">Sin coincidencias.</div>';
  };
  w.querySelector('#dcQ').oninput = e => { q = e.target.value; pintar(); };
  w.querySelector('#dcLs').onclick = e => { const b = e.target.closest('[data-cod]'); if (b) dlgCajaDoc(cjDoc(b.dataset.cod), pintar); };
  w.querySelector('#dcNuevo').onclick = () => dlgCajaDoc(null, pintar);
  pintar();
}
function dlgCajaDoc(d, alGuardar){
  const nuevo = !d, grupos = [...new Set(CJ.d.documentos.map(x => x.grupo))];
  const w = dialogo(`<h3>${nuevo ? 'Nuevo documento' : `Documento ${esc(d.codigo)}`}</h3>
    <div class="grid2">
      <div><label class="f">Código</label><input id="doC" maxlength="6" value="${nuevo ? '' : esc(d.codigo)}"${nuevo ? '' : ' disabled'} style="text-transform:uppercase"></div>
      <div><label class="f">Tipo</label><select id="doT"${d && d.automatico ? ' disabled' : ''}>${Object.entries(CJ_TIPO).map(([k, t]) => `<option value="${k}"${(d ? d.tipo : 'egreso') === k ? ' selected' : ''}>${t}</option>`).join('')}</select></div>
    </div>
    <label class="f">Nombre</label><input id="doN" value="${nuevo ? '' : esc(d.nombre)}">
    <label class="f">Grupo</label><input id="doG" list="doGl" value="${nuevo ? '' : esc(d.grupo)}"><datalist id="doGl">${grupos.map(g => `<option value="${esc(g)}">`).join('')}</datalist>
    <label class="cj-chk"><input type="checkbox" id="doA"${!d || d.activo ? ' checked' : ''}> Activo (sale al registrar movimientos)</label>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="doOk">Guardar</button></div>`);
  const q = s => w.querySelector(s);
  q('#doOk').onclick = b => run(b, async () => {
    const cod = (nuevo ? q('#doC').value : d.codigo).trim().toUpperCase();
    if (!cod || !q('#doN').value.trim() || !q('#doG').value.trim()) return toast('Escriba el código, el nombre y el grupo', true);
    await rpc('caja_doc_guardar', { p_codigo:cod, p_nombre:q('#doN').value.trim(), p_grupo:q('#doG').value.trim(), p_tipo:q('#doT').value, p_activo:q('#doA').checked, p_nuevo:nuevo });
    await cerrarDialogo(w); toast(nuevo ? 'Documento creado' : 'Documento guardado');
    const [a, b2] = cjRango(); CJ.d = await rpc('caja_datos', { p_desde:a, p_hasta:b2 }); alGuardar(); cjPintarCuerpo();
  });
}
