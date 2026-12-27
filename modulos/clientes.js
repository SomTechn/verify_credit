// =====================================================================================================
// VerifyCredit · Módulo Clientes (núcleo financiero que reemplaza a YIT)
// Archivo propio del módulo: lista de clientes y ficha completa (perfil, documentos, referencias,
// perfil de crédito, préstamos con plan y pagos, domicilio y trabajo con mapa, fotos, comprobantes e historial).
// Usa las funciones comunes del index (se resuelven al momento de usarse): S, sb, $, rpc, run, toast, esc, L,
// fDate, hoyHN, ico, es, errMsg, dialogo, cerrarDialogo, cargarScript, rtLeaflet, LOGO_MP.
// =====================================================================================================

const CL = { lista:null, listaQ:null, q:'', busq:0, prod:null, urls:{} };
const puedeEditarCliente = () => es('analista');   // en la base, por ahora, solo el administrador

// ---------------------------------------------------------------- utilidades
const CL_SVG = {
  recortar:'<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M6 2v14a2 2 0 0 0 2 2h14"/><path d="M18 22V8a2 2 0 0 0-2-2H2"/></svg>',
  menos:'<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5M8 11h6"/></svg>',
  mas:'<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5M8 11h6M11 8v6"/></svg>',
  x:'<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>',
  bajar:'<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 4v11M7 10l5 5 5-5M5 20h14"/></svg>',
  izq:'<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 5l-7 7 7 7"/></svg>',
  der:'<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 5l7 7-7 7"/></svg>',
  ok:'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12l4 4 10-10"/></svg>',
  alerta:'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3l10 18H2z"/><path d="M12 10v5M12 18h.01"/></svg>',
  reloj:'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>',
  mira:'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M12 2v4M12 18v4M2 12h4M18 12h4"/></svg>',
  foto:'<svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" aria-hidden="true"><rect x="3" y="5" width="18" height="14" rx="2"/><circle cx="9" cy="10" r="1.6"/><path d="M4 17l5-5 4 4 3-3 4 4"/></svg>',
  basura:'<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3"/></svg>',
  wa:'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 11.5a8.4 8.4 0 0 1-12.4 7.4L3 21l2.1-5.6A8.5 8.5 0 1 1 21 11.5z"/><path d="M9 9.5c.3 2.2 1.9 4 4.5 4.7l1-1.2 1.6.8"/></svg>',
  tels:'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01"/></svg>',
  tel:'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2"/></svg>'
};
const CL_BANCOS = ['Caja', 'BAC', 'Ficohsa', 'Atlántida', 'Banpaís', 'Banrural', 'BAC Recuperación'];
const CL_DOCS = [
  { tipo:'dni_frente', t:'DNI frontal' }, { tipo:'dni_reverso', t:'DNI trasero' },
  { tipo:'contrato', t:'Contrato' }, { tipo:'autorizacion_terceros', t:'Autorización a terceros', sub:'Solo cuando aplique' }
];

const clDia = s => String(s || '').slice(0, 10);
const clF = d => fechaDMY(d, '—');
// días con meses de 30 (regla de la empresa): el 31 y el último día del mes cuentan como 30, igual que _d360 en la base de datos
const clD30 = d => { const [y, m, x] = clDia(d).split('-').map(Number), fin = new Date(Date.UTC(y, m, 0)).getUTCDate(); return [y, m, x >= 30 || x === fin ? 30 : x]; };
const clD360 = (a, b) => { const [y1, m1, d1] = clD30(a), [y2, m2, d2] = clD30(b); return (y2 - y1) * 360 + (m2 - m1) * 30 + (d2 - d1); };
const clDiasTxt = d => (d || []).length === 2 ? `${d[0]} y ${d[1]}` : (d || []).length ? `${d[0]} de cada mes` : '';
// Fechas de pago del perfil: frecuencia (semanal, quincenal, mensual) y días. Quincenal: la segunda es 15 días después (o antes si pasa del 30), igual que en la hoja de solicitud.
const CL_FRECS = [['semanal', 'Semanal'], ['quincenal', 'Quincenal'], ['mensual', 'Mensual']];
const CL_SEMANA = ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'];
const clQuincena = d => { const a = Math.min(30, Math.max(1, d)), b = a + 15 <= 30 ? a + 15 : a - 15; return [Math.min(a, b), Math.max(a, b)]; };
function clFechasLeer(c){
  const t = c?.fechas_pago || '', n = (t.match(/\d{1,2}/g) || []).map(Number).filter(x => x >= 1 && x <= 31);
  const sem = CL_SEMANA.find(d => norm(t).includes(norm(d))) || '';
  const frec = c?.frecuencia_pago || (sem && !n.length ? 'semanal' : n.length >= 2 ? 'quincenal' : n.length === 1 ? 'mensual' : '');
  return { frec, sem, d1: n.length ? Math.min(...n) : null };
}
const clFechasSub = c => { const f = clFechasLeer(c).frec; return f === 'semanal' ? 'Semanal · cada semana' : f === 'quincenal' ? 'Quincenal · de cada mes' : f === 'mensual' ? 'Mensual · de cada mes' : 'De cada mes'; };
const clEntre = (a, b) => Math.round((Date.parse(clDia(b) + 'T00:00:00Z') - Date.parse(clDia(a) + 'T00:00:00Z')) / 864e5);
const clL2 = n => n == null || n === '' || isNaN(n) ? '—' : 'L ' + Number(n).toLocaleString('es-HN', { minimumFractionDigits:2, maximumFractionDigits:2 });
const clFc = d => { const x = clDia(d); return x ? fechaDMY(x, '—') : '—'; };
const clIni = n => String(n || '?').trim().split(/\s+/).filter(Boolean).slice(0, 2).map(x => x[0]).join('').toUpperCase();
const clMasAnio = d => { const x = new Date(clDia(d) + 'T12:00:00'); x.setFullYear(x.getFullYear() + 1); return x.toISOString().slice(0, 10); };
function clMeses(desde, hasta){ const a = new Date(clDia(desde) + 'T12:00:00'), b = new Date(clDia(hasta || hoyHN()) + 'T12:00:00');
  let m = (b.getFullYear() - a.getFullYear()) * 12 + (b.getMonth() - a.getMonth()); if (b.getDate() < a.getDate()) m--; return Math.max(m, 0); }
function clTiempo(m){ const a = Math.floor(m / 12), r = m % 12;
  if (!a) return r ? `${r} ${r === 1 ? 'mes' : 'meses'}` : 'menos de un mes';
  return `${a} ${a === 1 ? 'año' : 'años'}${r ? ` ${r} ${r === 1 ? 'mes' : 'meses'}` : ''}`; }
function clHace(d){ const n = clEntre(d, hoyHN()); if (n <= 0) return 'hoy'; if (n === 1) return 'ayer'; if (n < 31) return `hace ${n} días`; return 'hace ' + clTiempo(clMeses(d)); }
// fecha con hora (los historiales siempre muestran fecha y hora)
const clFH = d => fechaHoraDMY(d, '—');
// años, meses y días entre dos fechas (antigüedad)
function clAMD(desde, hasta){
  const a = new Date(clDia(desde) + 'T12:00:00'), b = new Date(clDia(hasta || hoyHN()) + 'T12:00:00');
  if (isNaN(a) || b < a) return null;
  let y = b.getFullYear() - a.getFullYear(), m = b.getMonth() - a.getMonth(), d = b.getDate() - a.getDate();
  if (d < 0){ m--; d += new Date(b.getFullYear(), b.getMonth(), 0).getDate(); }
  if (m < 0){ y--; m += 12; }
  return { y, m, d };
}
function clAntiguedad(desde){
  const r = clAMD(desde); if (!r) return '';
  const p = [];
  if (r.y) p.push(`${r.y} ${r.y === 1 ? 'año' : 'años'}`);
  if (r.m) p.push(`${r.m} ${r.m === 1 ? 'mes' : 'meses'}`);
  if (r.d || !p.length) p.push(`${r.d} ${r.d === 1 ? 'día' : 'días'}`);
  return p.length > 1 ? p.slice(0, -1).join(', ') + ' y ' + p[p.length - 1] : p[0];
}
const clEdad = nac => { const r = nac ? clAMD(nac) : null; return r ? `${r.y} ${r.y === 1 ? 'año' : 'años'}` : ''; };
// llamar y WhatsApp: el componente común (modulos/comun/telefono.js) valida el país y el largo del número
const clContacto = (t, quien) => Tel.contacto(t, quien);
const clEsPdf = a => (a.mime || '').includes('pdf') || /\.pdf$/i.test(a.path || '');
const clSk = (w = '100%', h = 14, r = 6, b) => `<span class="sk${b ? ' sk-b' : ''}" style="width:${w};height:${h}px;border-radius:${r}px"></span>`;

// Enlaces firmados de los archivos (privados): se piden en lote y se guardan 50 minutos
// Los archivos que vienen de la solicitud (contrato firmado, comprobante del desembolso) llevan el prefijo 'ev:' y viven en 'evidencias'.
async function clFirmar(paths){
  const falta = [...new Set((paths || []).filter(p => p && !(CL.urls[p] && CL.urls[p].exp > Date.now())))];
  for (const [bucket, lista, pre] of [['clientes', falta.filter(p => !p.startsWith('ev:')), ''], ['evidencias', falta.filter(p => p.startsWith('ev:')).map(p => p.slice(3)), 'ev:']]){
    for (let i = 0; i < lista.length; i += 100){
      const { data } = await sb.storage.from(bucket).createSignedUrls(lista.slice(i, i + 100), 3600);
      (data || []).forEach(d => { if (d.signedUrl && d.path) CL.urls[pre + d.path] = { url:d.signedUrl, exp:Date.now() + 50 * 60e3 }; });
    }
  }
}
const clUrl = p => p && CL.urls[p] ? CL.urls[p].url : null;

// ---------------------------------------------------------------- lista
// Filtros con lista desplegable y buscador. El de monto usa el préstamo más reciente del cliente.
const CL_MONTOS = [
  { v:'0-5000', t:'Hasta L 5,000', min:null, max:5000 },
  { v:'5000-10000', t:'L 5,001 a L 10,000', min:5000.01, max:10000 },
  { v:'10000-20000', t:'L 10,001 a L 20,000', min:10000.01, max:20000 },
  { v:'20000-30000', t:'L 20,001 a L 30,000', min:20000.01, max:30000 },
  { v:'30000-50000', t:'L 30,001 a L 50,000', min:30000.01, max:50000 },
  { v:'50000-', t:'Más de L 50,000', min:50000.01, max:null }
];
// filtros de selección múltiple: cada uno es una lista (vacía = todas)
const CL_FVACIO = () => ({ ciudad:[], sector:[], colonia:[], monto:[] });
CL.f = CL.f && Array.isArray(CL.f.ciudad) ? CL.f : CL_FVACIO();
const clHayF = () => Object.values(CL.f).some(v => v.length);
const clFiltroClave = () => JSON.stringify([CL.q.trim(), CL.f]);
const clUnicos = xs => [...new Set(xs.filter(Boolean))].sort((a, b) => a.localeCompare(b, 'es'));
function clOpcFiltro(k){
  const fs = CL.filtros || [];
  if (k === 'monto') return CL_MONTOS.map(m => ({ v:m.v, t:m.t }));
  const cumple = x => (k === 'ciudad' || !CL.f.ciudad.length || CL.f.ciudad.includes(x.ciudad)) && (k !== 'colonia' || !CL.f.sector.length || CL.f.sector.includes(x.sector));
  return clUnicos(fs.filter(cumple).map(x => x[k])).map(v => ({ v, t:v }));
}
function pintarClientes(){
  const m = $('#main');
  const hayF = clHayF();
  m.innerHTML = `<div class="card"><div class="cl-busca">
      <label class="cl-q">${ico('search')}<input id="clQ" placeholder="Buscar por nombre, DNI o teléfono" aria-label="Buscar cliente" autocomplete="off" value="${esc(CL.q)}"></label>
      ${puedeEditarCliente() ? `<button class="btn pri" id="clNuevo">${ico('plus', 'sm')}Nuevo cliente</button>` : ''}
    </div>
    <div class="cl-filtros" id="clFil">
      ${[['ciudad', 'Ciudad'], ['sector', 'Sector'], ['colonia', 'Colonia'], ['monto', 'Monto de préstamo']].map(([k, t]) => {
        return `<button type="button" class="cl-fsel${CL.f[k].length ? ' on' : ''}" data-f="${k}" aria-haspopup="listbox"><span class="l">${t}</span><span class="v">${esc(clFiltroTxt(k))}</span>${ico('chevD', 'sm')}</button>`; }).join('')}
      ${hayF ? '<button type="button" class="cl-link" id="clFilX">Quitar filtros</button>' : ''}
    </div>
    <div class="small muted" style="margin-top:8px">Préstamos más recientes primero</div></div>
    <div id="clRes" class="cl-lista"></div>`;
  let t = null;
  $('#clQ').oninput = e => { CL.q = e.target.value; clearTimeout(t); t = setTimeout(clBuscar, 320); };
  const bn = $('#clNuevo'); if (bn) bn.onclick = () => dlgNuevoCliente();
  $('#clRes').onclick = e => { const r = e.target.closest('[data-cl]'); if (r) abrirFichaCliente(+r.dataset.cl); };
  $('#clFil').onclick = e => {
    if (e.target.closest('#clFilX')){ CL.f = CL_FVACIO(); pintarClientes(); toast('Filtros quitados'); return; }
    const b = e.target.closest('[data-f]'); if (b) clAbrirFiltro(b, b.dataset.f);
  };
  if (!CL.filtros) rpc('clientes_filtros', {}).then(r => { CL.filtros = r || []; }).catch(() => { CL.filtros = []; });
  if (CL.lista && CL.listaQ === clFiltroClave()) clPintarLista(); else clBuscar();
}
function clFiltroTxt(k){
  const v = CL.f[k]; if (!v.length) return 'Todas';
  if (v.length > 1) return `${v.length} seleccionadas`;
  return k === 'monto' ? (CL_MONTOS.find(x => x.v === v[0]) || {}).t || v[0] : v[0];
}
// Lista desplegable con buscador incluido y selección múltiple
function clAbrirFiltro(btn, k){
  document.querySelectorAll('.cl-pop').forEach(x => x.remove());
  const pop = document.createElement('div'); pop.className = 'cl-pop'; pop.setAttribute('role', 'dialog');
  const titulo = { ciudad:'Ciudad', sector:'Sector', colonia:'Colonia', monto:'Monto de préstamo' }[k];
  pop.innerHTML = `<div class="cl-pop-hd"><b>${titulo}</b><button type="button" class="cl-pop-x" aria-label="Cerrar">${CL_SVG.x}</button></div>
    <label class="cl-q cl-pop-q">${ico('search')}<input placeholder="Buscar ${titulo.toLowerCase()}" aria-label="Buscar ${titulo.toLowerCase()}" autocomplete="off"></label>
    <div class="cl-pop-ls" role="listbox" aria-multiselectable="true"></div>
    <div class="cl-pop-pie"><span class="small muted" id="clPopN"></span><button type="button" class="btn sm pri" data-a="listo">Listo</button></div>`;
  document.body.appendChild(pop);
  const r = btn.getBoundingClientRect(), ancho = Math.min(320, window.innerWidth - 16);
  if (window.innerWidth > 640){
    pop.style.left = Math.max(8, Math.min(r.left, window.innerWidth - ancho - 8)) + 'px';
    pop.style.top = Math.min(r.bottom + 6, window.innerHeight - 380) + 'px'; pop.style.width = ancho + 'px';
  } else pop.classList.add('abajo');
  const inp = pop.querySelector('input'), ls = pop.querySelector('.cl-pop-ls');
  const pintar = () => {
    if (k !== 'monto' && !CL.filtros){ ls.innerHTML = `<div class="small muted" style="padding:10px">Cargando…</div>`; rpc('clientes_filtros', {}).then(x => { CL.filtros = x || []; pintar(); }).catch(() => {}); return; }
    const q = _clN(inp.value), ops = clOpcFiltro(k).filter(o => !q || _clN(o.t).includes(q));
    const sel = CL.f[k], chk = on => `<span class="cl-ck${on ? ' on' : ''}" aria-hidden="true">${on ? CL_SVG.ok : ''}</span>`;
    ls.innerHTML = (q ? '' : `<button type="button" class="cl-op${!sel.length ? ' on' : ''}" data-v="" role="option" aria-selected="${!sel.length}">${chk(!sel.length)}Todas</button>`)
      + ops.map(o => { const on = sel.includes(o.v); return `<button type="button" class="cl-op${on ? ' on' : ''}" data-v="${esc(o.v)}" role="option" aria-selected="${on}">${chk(on)}${esc(o.t)}</button>`; }).join('')
      + (!ops.length ? '<div class="small muted" style="padding:10px">Sin coincidencias.</div>' : '');
  };
  const antes = JSON.stringify(CL.f);
  const cerrar = () => { pop.remove(); document.removeEventListener('pointerdown', fuera, true); document.removeEventListener('keydown', tecla, true);
    if (JSON.stringify(CL.f) !== antes) pintarClientes(); };
  const fuera = e => { if (!pop.contains(e.target) && !btn.contains(e.target)) cerrar(); };
  const tecla = e => { if (e.key === 'Escape'){ e.stopPropagation(); cerrar(); } };
  document.addEventListener('pointerdown', fuera, true); document.addEventListener('keydown', tecla, true);
  inp.oninput = pintar;
  pop.querySelector('.cl-pop-x').onclick = cerrar;
  const contar = () => { const n = CL.f[k].length; pop.querySelector('#clPopN').textContent = n ? `${n} ${n === 1 ? 'seleccionada' : 'seleccionadas'}` : 'Todas'; };
  ls.onclick = e => { const o = e.target.closest('[data-v]'); if (!o) return;
    const v = o.dataset.v, sel = CL.f[k];
    CL.f[k] = !v ? [] : sel.includes(v) ? sel.filter(x => x !== v) : [...sel, v];
    // al cambiar ciudad o sector se quitan los sectores y colonias que ya no corresponden
    if (k === 'ciudad' || k === 'sector'){ const ok = t => new Set(clOpcFiltro(t).map(x => x.v));
      if (k === 'ciudad'){ const s2 = ok('sector'); CL.f.sector = CL.f.sector.filter(x => s2.has(x)); }
      const c2 = ok('colonia'); CL.f.colonia = CL.f.colonia.filter(x => c2.has(x)); }
    const y = ls.scrollTop; pintar(); ls.scrollTop = y; contar();
    btn.classList.toggle('on', CL.f[k].length > 0); btn.querySelector('.v').textContent = clFiltroTxt(k); };
  pop.querySelector('[data-a="listo"]').onclick = cerrar;
  pintar(); contar(); if (window.innerWidth > 640) inp.focus();
}
const _clN = t => String(t || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();
function clSkLista(n = 7){
  return Array.from({ length:n }, () => `<div class="cl-row" aria-hidden="true">${clSk('40px', 40, 12)}
    <span>${clSk('60%', 14, 6, 1)}</span>${clSk('80px', 30, 8)}</div>`).join('');
}
async function clBuscar(){
  const t = ++CL.busq, box = $('#clRes'); if (!box) return;
  box.innerHTML = clSkLista();
  try {
    const mos = CL.f.monto.map(v => CL_MONTOS.find(x => x.v === v)).filter(Boolean).map(m => [m.min ?? null, m.max ?? null]);
    const r = await rpc('clientes_lista', { p_q:CL.q.trim() || null, p_ciudades:CL.f.ciudad, p_sectores:CL.f.sector,
      p_colonias:CL.f.colonia, p_montos:mos }) || [];
    if (t !== CL.busq) return;
    await clFirmar(r.map(c => c.foto_path)).catch(() => {});
    if (t !== CL.busq) return;
    CL.lista = r; CL.listaQ = clFiltroClave(); clPintarLista();
  } catch(e){ if (t === CL.busq && $('#clRes')) $('#clRes').innerHTML = `<div class="card"><div class="alert err">${esc(errMsg(e))}</div></div>`; }
}
function clPintarLista(){
  const box = $('#clRes'); if (!box) return;
  const ls = CL.lista || [];
  if (!ls.length){ box.innerHTML = `<div class="card"><div class="empty">${CL.q.trim() || clHayF() ? 'Sin resultados.' : 'Sin clientes registrados.'}</div></div>`; return; }
  box.innerHTML = ls.map(c => { const u = clUrl(c.foto_path), mi = +c.mora_interes || 0;
    return `<button class="cl-row" data-cl="${c.id}">
      <span class="cl-av">${u ? `<img src="${esc(u)}" alt="" loading="lazy">` : esc(clIni(c.nombre))}</span>
      <span class="n">${esc(c.nombre)}${c.activo === false ? ' <span class="cl-chip gr">Inactivo</span>' : ''}${c.es_prueba ? ' <span class="cl-chip vi">Prueba</span>' : ''}</span>
      <span class="cl-sal"><span><b>${clL2(+c.saldo_capital || 0)}</b><i>Capital</i></span><span class="${mi > 0 ? 'mora' : ''}"><b>${clL2(mi)}</b><i>Mora e int.</i></span></span>
    </button>`; }).join('')
    + (ls.length >= 80 ? '<div class="small muted" style="text-align:center;padding:6px">Primeros 80 resultados. Afine la búsqueda o use los filtros.</div>' : '');
}

function dlgNuevoCliente(){
  const w = dialogo(`<h3>Nuevo cliente</h3>
    <label class="f">Nombre completo</label><input id="ncNom" placeholder="Nombre y apellidos">
    <label class="f">DNI</label><input id="ncDni" placeholder="Identidad" inputmode="numeric">
    <label class="f">Teléfono</label><input id="ncTel" placeholder="Teléfono" inputmode="tel">
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="ncOk">Crear</button></div>`);
  w.querySelector('#ncNom').focus();
  w.querySelector('#ncOk').onclick = b => run(b, async () => {
    const nombre = w.querySelector('#ncNom').value.trim();
    if (!nombre) return toast('Escriba el nombre del cliente', true);
    const tel = w.querySelector('#ncTel').value.trim();
    if (tel && !Tel.valido('504', tel.replace(/\D/g, '').replace(/^504(?=\d{8}$)/, ''))) return toast('El teléfono debe tener 8 dígitos', true);
    const id = await rpc('cliente_crear', { p_nombre:nombre, p_dni:w.querySelector('#ncDni').value.trim() || null, p_telefono:tel ? tel.replace(/\D/g, '').replace(/^504(?=\d{8}$)/, '') : null });
    await cerrarDialogo(w); CL.lista = null; if (S.tab === 'clientes') pintarClientes(); toast('Cliente creado');
    abrirFichaCliente(id);
  });
}

// ---------------------------------------------------------------- ficha
async function abrirFichaCliente(id){
  const w = dialogo(clSkFicha(), { pantalla:'Cliente' });
  w.classList.add('cl-ficha');
  if (typeof navSobreFicha === 'function') navSobreFicha();   // el menú lateral queda visible sobre la ficha
  const st = { id, w, sel:-1, hist:false };
  w.querySelector('.dlg-in').addEventListener('click', e => clAccion(st, e));
  w.querySelector('.dlg-in').addEventListener('change', e => clCambio(st, e));
  await clCargar(st);
}
async function clCargar(st){
  try {
    const famP = typeof famCargar === 'function' ? famCargar(st) : null;   // familia y referencias (familia.js)
    const [f, ex, tels, ev, ph] = await Promise.all([rpc('cliente_ficha', { p_id:st.id }), rpc('cliente_ficha_extra', { p_id:st.id }).catch(() => null), rpc('cliente_telefonos', { p_id:st.id }).catch(() => null), rpc('cliente_domicilio_eventos', { p_cliente_id:st.id }).catch(() => []), rpc('cliente_perfil_historial', { p_cliente_id:st.id }).catch(() => [])]);
    st.ex = ex || { abonos:{} }; st.ev = ev || []; st.ph = ph || [];
    st.tels = clTelsLista(f.cliente, tels);
    await clFirmar([f.cliente.foto_path, ...f.archivos.map(a => a.path), ...f.prestamos.flatMap(p => [p.desembolso_comprobante_path, ...(p.abonos || []).map(a => a.comprobante_path)])]).catch(() => {});
    [st.ubic, st.refi, st.tardCobro] = await Promise.all([clUbicaciones(f), clRefiDe(f.cliente), clTardCobro(f.cliente)]);
    await famP;
    st.f = f; if (st.sel < 0 || st.sel >= f.prestamos.length || (!st.hist && clCerrado(f.prestamos[st.sel]))) st.sel = clSelInicial(st);
    clPintar(st);
    if (typeof aaFicha === 'function') aaFicha(st);   // análisis automático de disponible (solo versión de prueba)
  } catch(e){ if (st.w.isConnected) st.w.querySelector('.dlg-in').innerHTML = `<div class="cl-card"><div class="alert err">${esc(errMsg(e))}</div></div>`; }
}
// Ubicación del momento de cada pago y desembolso (solo admin y quien tiene permiso de ver GPS)
async function clUbicaciones(f){
  if (typeof verGps !== 'function' || !verGps()) return {};
  const ab = f.prestamos.flatMap(p => (p.abonos || []).map(a => a.id)), sol = f.prestamos.map(p => p.solicitud_id).filter(Boolean);
  if (!ab.length && !sol.length) return {};
  try { const r = await rpc('ubicacion_momento_ver', { p_abonos:ab, p_solicitudes:sol }); return Object.fromEntries((r || []).map(u => [u.evento + ':' + u.ref, u])); } catch(e){ return {}; }
}
// Nivel y límite del cliente en Refinanciar (refi_clientes, clave = nombre): para las marcas del plan de pago
async function clRefiDe(c){
  if (!c || typeof rfKey !== 'function') return null;
  try { const r = await sb.from('refi_clientes').select('nivel,limite,analisis').eq('clave', rfKey(c.nombre)).maybeSingle(); return r?.data || null; } catch(e){ return null; }
}
// (22-dic-2026, Somar) Pagos tardíos de los últimos 4 meses en el perfil de crédito. Fuentes: reporte de cuotas de Cobro
// (desde el 30/11/2026), cuotas de los préstamos de VerifyCredit y pagos pegados en el análisis de Refinanciar. Un mismo
// pago que sale en dos fuentes (misma cuota, pago con 1 día o menos de diferencia) se cuenta una vez.
const CL_TARD_MESES = 4;
function clTardDesde(){ const d = new Date(hoyHN() + 'T12:00'); d.setMonth(d.getMonth() - CL_TARD_MESES); return d.toLocaleDateString('en-CA'); }
async function clTardCobro(c){
  if (!c || typeof rfKey !== 'function') return null;
  try { return await rpc('refi_revision_cobro', { p_clave:String(c.cod_yit || '').trim() || rfKey(c.nombre), p_desde:clTardDesde() }); } catch(e){ return null; }
}
function clTardios(st){
  const tol = typeof reglasCredito === 'function' ? reglasCredito().tard : 3, desde = clTardDesde(), hoy = hoyHN(), xs = [];
  const dif = (a, b) => Math.abs(Math.round((new Date(a + 'T12:00') - new Date(b + 'T12:00')) / 864e5));
  const add = (cuota, pago, dias, monto, de) => {
    cuota = clDia(cuota); pago = clDia(pago); if (!cuota || !pago || pago < desde || pago > hoy) return;
    if (xs.some(x => x.cuota === cuota && dif(x.pago, pago) <= 1)) return;
    xs.push({ cuota, pago, dias:+dias || 0, monto: monto == null || monto === '' ? null : +monto, de });
  };
  (st.tardCobro?.pagos || []).forEach(p => add(p.fecha_cuota, p.fecha_pago, p.dias, p.monto, 'Cobro'));
  ((st.f && st.f.prestamos) || []).filter(p => p.origen !== 'importado_yit' && p.estado !== 'anulado')
    .forEach(p => (p.cuotas || []).forEach(q => { if (q.pagada_en) add(q.fecha, q.pagada_en, clD360(q.fecha, q.pagada_en), q.cuota, 'Préstamo ' + clCodigo(p)); }));
  (st.refi?.analisis?.pagos || []).forEach(p => { if (p.cuota && p.fecha) add(p.cuota, p.fecha, diasEntre(p.cuota, p.fecha), p.valor, 'Análisis de Refinanciar'); });
  const todos = xs.sort((a, b) => b.pago.localeCompare(a.pago) || b.cuota.localeCompare(a.cuota));
  const inicio = [st.tardCobro?.pagos_desde, ...todos.map(x => x.pago)].filter(Boolean).sort()[0] || null;
  return { tol, desde, todos, tard:todos.filter(x => x.dias > tol), inicio: inicio && inicio > desde ? inicio : null };
}
// (22-dic-2026, Somar) "solo era mostrar cuántos tiene y de cuántos días ha sido el mayor atraso, en una sola tarjeta"
function clTardKpiHTML(st){
  const t = clTardios(st), n = t.tard.length, rojo = +(S.params?.refi_tardios_no_aplica) || 2, max = t.todos.reduce((m, x) => Math.max(m, x.dias), 0);
  const info = ii(`<p>Pagos hechos más de ${t.tol} días después de la fecha de su cuota, desde el ${fechaDMY(t.desde)}: ${t.todos.length} ${t.todos.length === 1 ? 'pago revisado' : 'pagos revisados'}${t.inicio ? `, con datos desde el ${fechaDMY(t.inicio)}` : ''}.</p><p>Salen del reporte de cuotas de Cobro, de los préstamos de VerifyCredit y de los pagos pegados en el análisis de Refinanciar. Los pagos de antes del 30/11/2026 solo aparecen si se pegó el reporte de pagos en el análisis.</p>`, 'Pagos tardíos');
  const col = !t.todos.length ? '' : n >= rojo ? 'color:var(--red)' : n ? 'color:var(--amber)' : 'color:var(--green)';
  return `<div class="cl-kpi"><div class="cl-lbl">Tardíos · ${CL_TARD_MESES} meses${info}</div><div class="v" style="${col}">${t.todos.length ? n : '—'}</div>
    <div class="s">${!t.todos.length ? 'Sin pagos registrados' : max > 0 ? `Mayor atraso ${max} ${max === 1 ? 'día' : 'días'}` : 'Sin atrasos'}</div></div>`;
}
async function clRefrescar(st){ await clCargar(st); CL.lista = null; }
function clPintar(st){
  if (!st.w.isConnected) return;
  const t = st.w.querySelector('.dlg-top b'); if (t) t.textContent = st.f.cliente.nombre + ' · ' + clCodCli(st.f.cliente);
  st.w.classList.toggle('cl-bloq', clBloq(st.f.cliente));
  st.w.querySelector('.dlg-in').innerHTML = clFichaHTML(st);
  // (23-dic-2026, Somar) paneles de la ficha que se ajustan con el mouse
  if (typeof Paneles === 'object'){ const g = st.w.querySelector('.cl-grid'), q = s => st.w.querySelector(s);
    if (g){ Paneles.enlazar(q('[data-pn="cl-izq"]'), { cont:g, v:'--clIzq', panel:q('.cl-izq'), lado:'izq', min:260, max:() => g.getBoundingClientRect().width * .4 });
      Paneles.enlazar(q('[data-pn="cl-der"]'), { cont:g, v:'--clDer', panel:q('.cl-der'), lado:'der', min:260, max:() => g.getBoundingClientRect().width * .4 }); } }
  clMapas(st);
  clGestionCargar(st);
}

function clSkFicha(){
  const card = inner => `<div class="cl-card" aria-hidden="true">${inner}</div>`;
  const lineas = n => Array.from({ length:n }, (_, i) => `<div style="margin-top:10px">${clSk('35%', 10, 5, 1)}<div style="height:5px"></div>${clSk(i % 2 ? '60%' : '80%', 14, 6, 1)}</div>`).join('');
  return `<div class="cl-grid">
    <div class="cl-izq">${card(`${clSk('100%', 220, 14, 1)}<div style="height:12px"></div>${clSk('80%', 18, 6, 1)}<div style="height:8px"></div>${clSk('50%', 12, 6, 1)}`)}${card(clSk('45%', 15, 6, 1) + lineas(5))}${card(clSk('45%', 15, 6, 1) + `<div class="cl-docs" style="margin-top:12px">${clSk('100%', 140, 12, 1).repeat(4)}</div>`)}</div>
    <div class="cl-centro">${card(clSk('40%', 16, 6, 1) + `<div class="cl-kpis" style="margin-top:12px">${clSk('100%', 78, 14, 1).repeat(4)}</div>`)}${card(clSk('30%', 16, 6, 1) + `<div class="cl-prs" style="margin-top:12px">${clSk('100%', 58, 12, 1).repeat(3)}</div>`)}${card(clSk('35%', 16, 6, 1) + Array.from({ length:7 }, () => `<div style="margin-top:10px">${clSk('100%', 16, 6, 1)}</div>`).join(''))}</div>
    <div class="cl-der">${card(clSk('45%', 15, 6, 1) + `<div style="height:12px"></div>${clSk('100%', 34, 10, 1)}<div style="height:10px"></div>${clSk('100%', 160, 12, 1)}<div class="cl-fotos">${clSk('100%', 150, 12, 1)}</div>`)}${card(clSk('35%', 15, 6, 1) + `<div style="height:12px"></div>${clSk('100%', 160, 12, 1)}` + lineas(3))}</div>
  </div>`;
}

// ---- cálculos de la ficha
function clDom(st, tipo){ return (st.f.domicilios || []).find(d => d.tipo === tipo) || null; }
function clArch(st, filtro){ return (st.f.archivos || []).filter(filtro); }
function clComprobantes(st){ const tr = clDom(st, 'trabajo'); return clArch(st, a => a.tipo === 'comprobante' && (!tr || a.domicilio_id === tr.id || a.domicilio_id == null)); }
function clIngreso(st){
  const cs = clComprobantes(st).filter(a => +a.monto > 0), hoy = hoyHN();
  const vig = cs.filter(a => !a.vence_en || a.vence_en >= hoy), base = vig.length ? vig : cs;
  return { prom: base.length ? base.reduce((s, a) => s + +a.monto, 0) / base.length : null, n:base.length, vencidos: !vig.length && cs.length > 0 };
}
function clVence(fechaVence){
  if (!fechaVence) return null;
  const d = clEntre(hoyHN(), fechaVence);
  return { dias:d, cls: d < 0 ? 'ro' : d <= 30 ? 'am' : 've' };
}
function clPlan(pr){
  const hoy = hoyHN();
  if (pr.origen === 'importado_yit' && pr.yit_plan_completo){
    const solo = pr.modalidad === 'solo_interes';
    return { yit:true, completo:true, solo, filas: (pr.cuotas || []).map(q => {
      const bal = +(q.yit_balance || 0), cap = +(q.capital || 0), int = +(q.interes || 0), mora = +(q.mora || 0);
      const dias = bal > 0.005 ? Math.max(+(q.yit_dias || 0), q.fecha < hoy ? clEntre(q.fecha, hoy) : 0) : 0;
      return { n:q.numero, fecha:q.fecha, cap, int, mora, total: Math.round(((solo ? 0 : cap) + int + mora) * 100) / 100, bal, dias,
        vencida: bal > 0.005 && q.fecha < hoy, pagada: bal <= 0.005, capPend: bal <= 0.005 || solo ? 0 : Math.min(cap, bal) };
    }) };
  }
  if (pr.origen === 'importado_yit'){
    return { yit:true, filas: (pr.cuotas || []).map(q => ({ n:q.numero, fecha:q.fecha, cap:+(q.cap_pendiente || 0), int:+(q.int_pendiente || 0), mora:+(q.mora || 0), dias:Math.max(clEntre(q.fecha, hoy), 0) })) };
  }
  const cs = pr.cuotas || [];
  // Solo interés sin plazo (refinanciamientos desde 14-dic-2026): las cuotas son de intereses y se van cargando; el capital no es
  // parte de la cuota (se abona cuando el cliente quiera), aunque la base lo guarde en la última cuota cargada.
  const abierto = pr.modalidad === 'solo_interes' && (pr.dias_pago || []).length > 0;
  const saldoAb = Math.max(cs.reduce((s, q) => s + +q.capital - +(q.pagado_capital || 0), 0), 0);
  const filas = cs.map((q, k) => {
    const saldo = Math.round(cs.slice(k + 1).reduce((s, x) => s + +x.capital, 0) * 100) / 100;
    const pagCI = +(q.pagado_capital || 0) + +(q.pagado_interes || 0), d = clD360(q.fecha, hoy);
    // mora: la cargada al registrar pagos; si aún no se cargó y la cuota pasa de 3 días vencida, la que corresponde hoy
    let mora = +(q.mora_cargo || 0);
    if (!mora && !q.pagada_en && d > 3) mora = clMora(+q.cuota, pr.frecuencia);
    const pend = q.pagada_en ? 0 : abierto ? Math.max(+q.interes - +(q.pagado_interes || 0), 0) + Math.max(mora - +(q.pagado_mora || 0), 0)
      : Math.max(+q.cuota - pagCI, 0) + Math.max(mora - +(q.pagado_mora || 0), 0);
    let est, cls, vencida = false;
    if (q.pagada_en){ const t = clD360(q.fecha, q.pagada_en); est = t > 0 ? `Pagada · ${t} ${t === 1 ? 'día' : 'días'} tarde` : 'Pagada'; cls = t > 3 ? 'am' : 've'; }
    else if (d > 0){ est = (pagCI > 0 ? 'Parcial' : 'Vencida') + ` · ${d} ${d === 1 ? 'día' : 'días'}`; cls = d > 3 ? 'ro' : 'am'; vencida = true; }
    else { est = pagCI > 0 ? 'Parcial' : 'Pendiente'; cls = 'gr'; }
    if (abierto) return { n:q.numero, fecha:q.fecha, cap:0, int:+q.interes, mora, moraPend:Math.max(mora - +(q.pagado_mora || 0), 0), cuota:+q.interes,
      saldo:saldoAb, est, cls, vencida, pagada:!!q.pagada_en, pend, capPend:0 };
    return { n:q.numero, fecha:q.fecha, cap:+q.capital, int:+q.interes, mora, moraPend:Math.max(mora - +(q.pagado_mora || 0), 0), cuota:+q.cuota,
      saldo:Math.max(saldo, 0), est, cls, vencida, pagada:!!q.pagada_en, pend, capPend: q.pagada_en ? 0 : Math.max(+q.capital - +(q.pagado_capital || 0), 0) };
  });
  if (abierto){
    // Intereses al día de hoy: la base ya carga la cuota en curso solo con los días que van (se suma cada mañana)
    let prev = pr.fecha_desembolso, hoyI = 0, curso = null;
    const tm = +pr.tasa_mensual || (+pr.tasa / 100) * (pr.frecuencia === 'mensual' ? 1 : 2);
    for (const q of cs){
      if (!q.pagada_en) hoyI += Math.max(+q.interes - +(q.pagado_interes || 0), 0);
      // la cuota con que pasó de YIT lleva los intereses que traía (int_inicial), no un período completo
      if (!curso && q.fecha >= hoy) curso = { fecha:q.fecha, total: pr.inicio_vc && q.fecha === pr.inicio_vc && +pr.int_inicial > 0 ? +pr.int_inicial
        : Math.round(saldoAb * tm / 30 * Math.max(clD360(prev, q.fecha), 0) * 100) / 100 };
      prev = q.fecha;
    }
    return { yit:false, abierto:true, filas, saldo:saldoAb, intHoy:Math.round(hoyI * 100) / 100, curso };
  }
  return { yit:false, filas };
}
// Igual que YIT: semanal 10% tope L 100; quincenal 15% tope L 200; mensual 15% tope L 400.
const clMora = (cuota, frecuencia) => Math.round(Math.min(cuota * (frecuencia === 'semanal' ? 0.10 : 0.15), frecuencia === 'mensual' ? 400 : frecuencia === 'semanal' ? 100 : 200) * 100) / 100;
function clResumen(pr, plan){
  const pagado = (pr.abonos || []).filter(a => !a.anulado).reduce((s, a) => s + +a.monto, 0);
  if (plan.completo) return { pagado: (pr.yit_pagos || []).filter(g => !g.es_desembolso).reduce((s, g) => s + +g.valor, 0),
    saldo:+(pr.saldo_capital || 0), cuotas:`${plan.filas.filter(f => f.pagada).length} de ${plan.filas.length} sin saldo`, mora:+(pr.saldo_mora || 0) };
  if (plan.yit) return { pagado, saldo:+(pr.saldo_capital || 0), cuotas:`${plan.filas.length} vencidas`, mora:+(pr.saldo_mora || 0) };
  return { pagado,
    saldo: Math.max((pr.cuotas || []).reduce((s, q) => s + +q.capital - +(q.pagado_capital || 0), 0), 0),
    cuotas: plan.abierto ? `${plan.filas.filter(f => f.pagada).length} pagadas · sin plazo` : `${plan.filas.filter(f => f.pagada).length} de ${(pr.cuotas || []).length}`,
    mora: plan.filas.reduce((s, f) => s + f.moraPend, 0) };
}
// ---- marcas del plan de pago: cuotas atrasadas, cuota desde la que alcanza el mínimo para refinanciar y cuota del aumento de límite
// Refinanciar: disponible = límite − saldo de capital (de este préstamo y de los otros activos) ≥ disponible mínimo (Parámetros, L 2,000).
//   Límite: el del perfil de crédito; si no tiene, el de Refinanciar; si tampoco, el monto del préstamo (como en Refinanciar).
//   Es dinámico: se parte del saldo de capital de hoy (ya baja con abonos a capital) y se resta el capital pendiente de cada cuota.
// Aumento de límite: como en Refinanciar, cuando el préstamo pasa de refi_meses_aumento × 30 días (90) y no antes de
//   aum_dias_ultimo (90) desde el último aumento; no aplica si en Refinanciar el cliente está en nivel Máximo.
const clMasDias = (f, n) => { const d = new Date(String(f).slice(0, 10) + 'T12:00:00'); d.setDate(d.getDate() + n); return d.toLocaleDateString('en-CA'); };
function clMarcas(st, p, plan){
  const P = (typeof S !== 'undefined' && S.params) || {}, c = st.f.cliente, hoy = hoyHN();
  const out = { atr: plan.yit && !plan.completo ? plan.filas.filter(f => f.dias > 0).length : plan.filas.filter(f => f.vencida).length, refi:null, aum:null };
  if (p.estado !== 'activo') return out;
  const min = +(P.disponible_minimo ?? 2000), rf = st.refi || {};
  const lim = +c.limite_credito > 0 ? +c.limite_credito : +rf.limite > 0 ? +rf.limite : +p.monto, limDe = +c.limite_credito > 0 ? 'perfil' : +rf.limite > 0 ? 'refi' : 'monto';
  const otros = st.f.prestamos.filter(o => o !== p && o.estado === 'activo').reduce((s, o) => s + clResumen(o, clPlan(o)).saldo, 0);
  const s0 = clResumen(p, plan).saldo, dispHoy = lim - s0 - otros;
  const fs = plan.yit && !plan.completo ? [] : plan.filas;
  // saldo de capital que queda después de cada cuota
  let ult = -1; fs.forEach((f, i) => { if (f.pagada) ult = i; });
  const prog = fs.map((f, i, a) => plan.solo ? s0 : plan.completo ? a.slice(i + 1).reduce((s, x) => s + x.cap, 0) : f.saldo);
  let acum = 0;
  const tras = fs.map((f, i) => { if (i < ult) return prog[i]; if (i === ult) return Math.min(prog[i], s0); acum += f.capPend || 0; return Math.max(s0 - acum, 0); });
  const k = tras.findIndex(x => lim - x - otros >= min - 0.005);
  out.refi = { lim, limDe, min, otros, dispHoy, ya: dispHoy >= min - 0.005, i:k, n: k >= 0 ? fs[k].n : null, fecha: k >= 0 ? fs[k].fecha : null,
    disp: k >= 0 ? lim - tras[k] - otros : null, falta: Math.max(min - dispHoy, 0), desdeInicio: lim - +p.monto - otros >= min - 0.005 };
  // aumento de límite
  if (+rf.nivel === 100){ out.aum = { max:true }; return out; }
  const dAum = (+(P.refi_meses_aumento ?? 3)) * 30, dUlt = +(P.aum_dias_ultimo ?? 90);
  let fecha = p.fecha_desembolso ? clMasDias(p.fecha_desembolso, dAum + 1) : null;
  const subidas = (st.f.limite_historial || []).filter(h => +h.limite_anterior > 0 && +h.limite_nuevo > +h.limite_anterior).map(h => String(h.en).slice(0, 10));
  if (rf.analisis?.ultimo_aumento) subidas.push(String(rf.analisis.ultimo_aumento).slice(0, 10));
  const ultAum = subidas.sort().pop() || null, porUlt = ultAum ? clMasDias(ultAum, dUlt) : null;
  if (porUlt && (!fecha || porUlt > fecha)) fecha = porUlt;
  if (!fecha) return out;
  const j = fs.findIndex(f => f.fecha >= fecha);
  out.aum = { fecha, ya: fecha <= hoy, i:j, n: j >= 0 ? fs[j].n : null, cuotaFecha: j >= 0 ? fs[j].fecha : null, porUlt: porUlt === fecha ? ultAum : null, meses: dAum / 30, nivel: rf.nivel ?? null };
  return out;
}
// clase y etiqueta de una fila del plan
function clMarcaFila(m, i, f){
  const aumFila = m.aum && !m.aum.max && !m.aum.ya && m.aum.i === i;   // el aumento solo se marca mientras la fecha no ha llegado
  const cls = [f.vencida ? 'q-atr' : '', m.refi && m.refi.i === i ? 'q-refi' : '', aumFila ? 'q-aum' : ''].filter(Boolean).join(' ');
  const tags = (m.refi && m.refi.i === i ? `<span class="cl-qtag refi" title="Desde esta cuota el disponible llega a ${clL2(m.refi.disp)}">Refinanciar</span>` : '')
    + (aumFila ? `<span class="cl-qtag aum" title="Cumple el tiempo para aumento de límite el ${clF(m.aum.fecha)}">Aumento de límite</span>` : '');
  return { cls, tags };
}
// leyenda de colores con lo que significa cada marca para este préstamo
function clLeyendaHTML(m, plan){
  if (!m.refi && !m.atr) return '';
  const r = m.refi, a = m.aum, partes = [];
  partes.push(`<div class="cl-ley-i"><span class="sw atr"></span><span><b>Atrasada</b>${m.atr ? ` · ${m.atr} ${m.atr === 1 ? 'cuota' : 'cuotas'}` : ' · ninguna'}</span></div>`);
  if (r){
    const limTxt = `límite ${L(r.lim)}${r.limDe === 'refi' ? ' (de Refinanciar)' : r.limDe === 'monto' ? ' (sin límite en el perfil: se usa el monto del préstamo)' : ''}${r.otros > 0.005 ? `, menos ${clL2(r.otros)} de otros préstamos activos` : ''}`;
    const txt = r.ya
      ? `ya tiene ${clL2(r.dispHoy)} disponible${r.n != null ? (r.desdeInicio && r.i === 0 ? ' desde el desembolso' : ` desde la cuota #${r.n}`) : ''} (mínimo ${L(r.min)}; ${limTxt})`
      : r.n != null ? `desde la cuota #${r.n} (${clF(r.fecha)}) tendría ${clL2(r.disp)} disponible (mínimo ${L(r.min)}; ${limTxt})`
      : plan.yit && !plan.completo ? `hoy le faltan ${clL2(r.falta)} de capital por pagar para llegar al mínimo de ${L(r.min)} (${limTxt})`
      : `con este plan no llega al mínimo de ${L(r.min)} (${limTxt})`;
    partes.push(`<div class="cl-ley-i"><span class="sw refi"></span><span><b>Mínimo para refinanciar</b> · ${txt}</span></div>`);
  }
  if (a){
    const txt = a.max ? 'en Refinanciar está en su límite máximo: no aplica'
      : `${a.ya ? 'ya cumplió el tiempo el' : 'cumplirá el tiempo el'} ${clF(a.fecha)}${a.porUlt ? ` (90 días desde el último aumento, ${clF(a.porUlt)})` : ` (más de ${a.meses} ${a.meses === 1 ? 'mes' : 'meses'} del desembolso)`}${a.ya ? ' · ya no se marca en el plan' : a.n != null ? ` · cuota #${a.n}` : plan.yit && !plan.completo ? '' : ' · después de la última cuota'}${a.nivel ? ` · hoy en ${a.nivel}%` : ''}. Debe estar al día`;
    partes.push(`<div class="cl-ley-i"><span class="sw${a.max || a.ya ? '' : ' aum'}"></span><span><b>Aumento de límite</b> · ${txt}</span></div>`);
  }
  return `<div class="cl-ley">${partes.join('')}</div>`;
}
// lo que hace falta para quedar al día a una fecha (cuotas vencidas o que vencen ese día, con su mora)
function clParaAlDia(pr, fecha){
  return clPlan(pr).filas.filter(f => !f.pagada && f.fecha <= fecha).reduce((s, f) => s + f.pend, 0);
}
// misma repartición que hace la base al registrar el pago: mora, interés y capital, cuota por cuota
function clRepartir(pr, fecha, monto){
  let resto = Math.round(monto * 100) / 100; const out = []; const cs = pr.cuotas || [];
  for (const q of cs){
    if (q.pagada_en || resto <= 0) continue;
    let mc = +(q.mora_cargo || 0); if (!mc && clD360(q.fecha, fecha) > 3) mc = clMora(+q.cuota, pr.frecuencia);
    const vm = Math.max(mc - +(q.pagado_mora || 0), 0), vi = Math.max(+q.interes - +(q.pagado_interes || 0), 0), vc = Math.max(+q.capital - +(q.pagado_capital || 0), 0);
    const am = Math.min(resto, vm); resto -= am; const ai = Math.min(resto, vi); resto -= ai; const ac = Math.min(resto, vc); resto -= ac;
    resto = Math.round(resto * 100) / 100;
    const completa = (vm - am) + (vi - ai) + (vc - ac) <= 0.005;
    if (am + ai + ac > 0) out.push({ n:q.numero, mora:am, interes:ai, capital:ac, completa, dias:Math.max(clD360(q.fecha, fecha), 0) });
    // a tiempo o antes y sobra: abono a capital (las cuotas siguientes se recalculan)
    if (resto > 0.005 && completa && fecha <= q.fecha){
      const saldo = cs.filter(x => x.numero > q.numero).reduce((s, x) => s + +x.capital - +(x.pagado_capital || 0), 0);
      const ab = Math.min(resto, Math.round(saldo * 100) / 100);
      if (ab > 0){ out.push({ n:null, mora:0, interes:0, capital:ab, completa:true, dias:0, abonoCapital:true }); resto = Math.round((resto - ab) * 100) / 100; }
      break;
    }
  }
  return { filas:out, sobra:resto };
}
const clCodigo = pr => 'PR-' + String(pr.id).padStart(5, '0');
// Código del cliente (22-dic-2026, Somar: "el código de cliente puede aparecer junto al nombre"): el de YIT (4 dígitos) o CL- y su número en VerifyCredit
const clCodCli = c => c.yit_id != null ? String(c.yit_id).padStart(4, '0') : 'CL-' + String(c.id).padStart(5, '0');
const clBloq = c => /bloqueado|vetado/i.test(c?.estado_credito || '');
const clTipoPr = pr => ({ nivelado:'Nivelado', insoluto:'Insoluto', solo_interes:'Solo interés' }[pr.modalidad] || pr.modalidad) + ' ' + pr.frecuencia;
// Solicitud de la que nació el préstamo (fase 1: se crea al desembolsar)
const clSolDe = pr => pr.solicitud_id ? ((typeof S !== 'undefined' && S.sols || []).find(s => s.id === pr.solicitud_id)?.codigo || 'S-' + pr.solicitud_id) : '';
const CL_APROB = { Precalificando:'az', Aprobado:'ve', Bloqueado:'ro', Vetado:'ro' };
const CL_EST = { activo:['az', 'Activo'], cancelado:['gr', 'Cancelado'], refinanciado:['vi', 'Refinanciado'] };
// Préstamos cerrados (cancelados o refinanciados): solo se ven al abrir el historial de préstamos
const clCerrado = p => p.estado === 'cancelado' || p.estado === 'refinanciado';
function clSelInicial(st){ const ps = st.f.prestamos, i = ps.findIndex(p => !clCerrado(p)); return i >= 0 ? i : (st.hist && ps.length ? 0 : -1); }

// ---- HTML de la ficha
function clFichaHTML(st){
  const c = st.f.cliente, b = clBloq(c);
  // franja roja arriba de la ficha cuando el crédito está bloqueado o vetado
  return `${b ? `<div class="cl-veto" role="alert">${ico('alert', 'sm')}<b>Crédito ${/vetado/i.test(c.estado_credito) ? 'vetado' : 'bloqueado'}</b>${c.nota_credito ? `<span>${esc(c.nota_credito)}</span>` : ''}</div>` : ''}<div class="cl-grid">
    <div class="cl-izq">${clPerfilHTML(st)}${clDatosHTML(st)}${typeof famFichaHTML === 'function' ? famFichaHTML(st) : clRefsHTML(st)}${clDocsHTML(st)}</div>${typeof Paneles === 'object' ? Paneles.div('cl-izq') : ''}
    <div class="cl-centro"><div id="clAuto">${typeof aaFichaHTML === 'function' ? aaFichaHTML(st) : ''}</div>${clCreditoHTML(st)}${clPrestamosHTML(st)}<div id="clPlan">${clPlanHTML(st)}</div><div id="clPagos">${clPagosHTML(st)}</div></div>${typeof Paneles === 'object' ? Paneles.div('cl-der') : ''}
    <div class="cl-der">${clDomHTML(st, 'casa')}${clDomHTML(st, 'trabajo')}</div>
  </div>`;
}
function clPerfilHTML(st){
  const c = st.f.cliente, u = clUrl(c.foto_path), ed = puedeEditarCliente();
  const venc = st.f.prestamos.filter(p => p.estado === 'activo').reduce((s, p) => s + clPlan(p).filas.filter(f => f.dias > 0 || f.vencida).length, 0);
  const chips = [];
  if (venc) chips.push(`<span class="cl-chip ro">${venc} ${venc === 1 ? 'cuota vencida' : 'cuotas vencidas'}</span>`);
  if (st.f.prestamos.some(p => p.estado === 'activo')) chips.push('<span class="cl-chip az">Con préstamo activo</span>');
  if (c.activo === false) chips.push('<span class="cl-chip gr">Inactivo</span>');
  const bloq = /bloqueado|vetado/i.test(c.estado_credito || '');
  if (bloq) chips.push(`<span class="cl-chip ro">Crédito ${/vetado/i.test(c.estado_credito) ? 'vetado' : 'bloqueado'}</span>`);
  if (c.tipo_cliente) chips.push(`<span class="cl-chip az">Tipo ${esc(c.tipo_cliente)}</span>`);
  if (c.estado_credito && !bloq) chips.push(`<span class="cl-chip gr">${esc(c.estado_credito)}</span>`);
  if (c.privado) chips.push('<span class="cl-chip vi">Privado</span>');
  if (c.es_prueba) chips.unshift('<span class="cl-chip vi">Perfil de prueba</span>');
  return `<section class="cl-card">
    <div class="cl-foto">
      <button class="ver" data-a="ver-perfil" aria-label="Ver foto de perfil">${u ? `<img src="${esc(u)}" alt="Foto de ${esc(c.nombre)}">` : `<span>${esc(clIni(c.nombre))}</span>`}</button>
      ${ed ? `<button class="cam" data-a="subir" data-v="foto_perfil" aria-label="Cambiar foto de perfil">${ico('camera')}</button>` : ''}
    </div>
    <h2 class="cl-nombre">${esc(c.nombre)} <span class="cl-cod" title="${c.yit_id != null ? 'Código del cliente en YIT' : 'Código del cliente en VerifyCredit'}">${esc(clCodCli(c))}</span></h2>
    ${(() => { const pr1 = clPrimerPrestamo(st);   // (21-dic-2026, Somar) la antigüedad cuenta desde el primer préstamo
      const desde = pr1 || (c.yit_registrado_en && (!c.creado_en || c.yit_registrado_en < c.creado_en) ? c.yit_registrado_en : c.creado_en);
      return `<div class="cl-antig"><span>${pr1 ? 'Cliente desde' : 'Registrado'} ${clF(desde)}</span>${desde ? `<span class="cl-chip az">${clAntiguedad(desde)} de antigüedad</span>` : ''}${pr1 ? ii('Cuenta desde el desembolso de su primer préstamo.', 'Antigüedad') : ''}</div>`; })()}
    ${c.yit_copiado_en ? `<div class="small muted" style="margin-top:2px">Perfil copiado de YIT el ${clF(c.yit_copiado_en)}</div>` : ''}
    ${chips.length ? `<div class="cl-chips">${chips.join('')}</div>` : ''}
    ${clCarteraHTML(st)}
    ${clGestionHTML(st)}
  </section>`;
}
// ---- Gestión de cobro desde la ficha: abre la misma vista de Cobro (registrar gestión, WhatsApp si tiene número, historial).
// Solo para quien tiene Cobro; el cliente debe estar en los datos de cobro que el servidor le deja ver (sus carteras).
const clVeCobro = () => typeof cbDetalle === 'function' && typeof tabsRol === 'function' && tabsRol().some(x => x[0] === 'cobro');
function clCobroDe(st){
  if (!clVeCobro() || !CB.d) return null;
  const c = st.f.cliente, k = String(c.cod_yit || '').trim() || rfKey(c.nombre), ls = CB.d.clientes || [];
  return ls.find(x => x.cid === st.id) || ls.find(x => x.k === k) || null;
}
function clGestionHTML(st){
  if (!clVeCobro()) return '';
  const x = clCobroDe(st), carg = CB.cargado && CB.d;
  const est = !x ? '' : x.aldia ? '<span class="cl-chip ve">Al día</span>' : x.residual ? '<span class="cl-chip gr">Saldo residual</span>'
    : `<span class="cl-chip ${x.dias > 60 ? 'ro' : x.dias > 7 ? 'am' : 'az'}">${x.dias === 0 ? 'Vence hoy' : x.dias + (x.dias === 1 ? ' día' : ' días') + ' de atraso'}</span>${x.bt > 0 ? `<span class="small muted">${clL2(x.bt)} en mora</span>` : ''}`;
  const ult = x && x.g && x.g.en ? `<div class="small muted">Última gestión ${clFH(x.g.en)}${x.g.r && typeof CB_RES !== 'undefined' && CB_RES[x.g.r] ? ' · ' + esc(CB_RES[x.g.r][0]) : ''}${x.g.autor ? ' · ' + esc(x.g.autor) : ''}</div>` : '';
  const prom = x && x.pr ? `<div class="small muted">Promesa ${x.pr.monto ? clL2(x.pr.monto) + ' ' : ''}para el ${clF(x.pr.fecha)}</div>` : '';
  return `<div class="cl-gestion">
    <button class="btn pri cl-gesbtn" data-a="gestion"${carg && !x ? ' disabled' : ''}>${ico('phone', 'sm')} Abrir gestión de cobro</button>
    ${CB.cargado && !CB.d ? '<div class="small muted">No se pudo cargar Cobro. Toque el botón para intentar de nuevo.</div>' : !carg ? '<div class="small muted">Buscando al cliente en Cobro…</div>' : x ? `<div class="cl-gesest">${est}</div>${prom}${ult}` : '<div class="small muted">No aparece en Cobro: no tiene cuotas ni préstamos en el último reporte, o no es de sus carteras.</div>'}
  </div>`;
}
function clGestionRepintar(st){ const el = st.w.isConnected && st.w.querySelector('.cl-gestion'); if (el && st.f) el.outerHTML = clGestionHTML(st); }
// Carga los datos de cobro una vez, sin detener la ficha
async function clGestionCargar(st){
  if (!clVeCobro() || (CB.cargado && CB.d)) return;
  CL.cbCarga = CL.cbCarga || cbCargar(true).finally(() => { CL.cbCarga = null; });
  await CL.cbCarga; clGestionRepintar(st);
}
async function clAbrirGestion(st){
  if (!CB.cargado || !CB.d){ await clGestionCargar(st); }
  const x = clCobroDe(st);
  if (!x){ clGestionRepintar(st); return toast(CB.err ? 'No se pudo cargar Cobro: ' + CB.err : 'Este cliente no aparece en Cobro', true); }
  // La gestión es una pantalla de Cobro: la ficha se cierra mientras tanto. Si la ficha se abrió desde la vista de Cobro,
  // se vuelve a esa vista con este cliente; si no, al cerrar la gestión se abre la ficha otra vez, ya actualizada.
  const id = st.id, previa = (S.dlgs || []).find(v => v.classList?.contains('cb-vista'));
  await cerrarDialogo(st.w);
  cbDetalle(x.k);
  if (previa) return;
  const vw = (S.dlgs || []).find(v => v.classList?.contains('cb-vista'));
  if (!vw) return;
  vw._fichaCid = id;
  const obs = new MutationObserver(() => { if (!vw.isConnected){ obs.disconnect(); abrirFichaCliente(id); } });
  obs.observe(document.body, { childList:true });
}
// Primer y último préstamo del cliente (por fecha de desembolso; anulados fuera)
const clPrsOrden = st => ((st.f && st.f.prestamos) || []).filter(p => p.fecha_desembolso && p.estado !== 'anulado').slice().sort((a, b) => clDia(a.fecha_desembolso).localeCompare(clDia(b.fecha_desembolso)) || a.id - b.id);
const clPrimerPrestamo = st => { const p = clPrsOrden(st)[0], a = p ? clDia(p.fecha_desembolso) : null, y = st.f?.cliente?.yit_primer_prestamo ? clDia(st.f.cliente.yit_primer_prestamo) : null;   // YIT: el préstamo #1 aunque no se haya copiado
  return a && y ? (y < a ? y : a) : a || y; };
const clUltimoPrestamo = st => clPrsOrden(st).pop() || null;
function clCarteraHTML(st){
  const k = st.ex && st.ex.cartera, ed = st.ex && st.ex.cartera_editable && typeof carterasLista === 'function', cambios = (st.ex && st.ex.cartera_cambios) || [];
  if (st.cartEd && ed) return `<div class="cl-cartera cl-carted"><span>Cartera</span><select id="clCartSel" aria-label="Nueva cartera">${carterasLista().map(c => `<option value="${c.id}" ${k && c.id === k.id ? 'selected' : ''}>${esc(c.nombre)}</option>`).join('')}</select>
    <button class="cl-mini" data-a="cartera-guardar">Guardar</button><button class="cl-link" data-a="cartera-cancelar">Cancelar</button>
    ${ii('Cambia la cartera de sus préstamos activos de VerifiCrédito. El gestor de la nueva cartera lo verá en Cobro.', 'Cambiar cartera')}</div>`;
  return `<div class="cl-cartera"><span>Cartera</span>${k && k.nombre ? `<b>${esc(k.nombre)}</b>${k.de ? `<span class="small muted">· según ${esc(k.de === 'YIT' ? 'YIT' : k.de.toLowerCase())}</span>` : ''}` : '<b>Sin cartera</b>'}${ed ? '<button class="cl-link" data-a="cartera-cambiar" style="margin-left:auto">Cambiar</button>' : ''}
    ${cambios.length ? `<div class="cl-cartcamb">${cambios.slice(0, 3).map(h => `<div>${clF(h.en)} · ${esc(h.antes || 'Sin cartera')} → <b>${esc(h.despues || 'Sin cartera')}</b>${h.por ? ` · ${esc(h.por)}` : ''}</div>`).join('')}</div>` : ''}</div>`;
}
function clDatosHTML(st){
  const c = st.f.cliente;
  const v = (l, x) => `<div><div class="cl-lbl">${l}</div><div class="cl-val">${x}</div></div>`;
  return `<section class="cl-card">
    <div class="cl-hd"><h3>Datos generales</h3>${puedeEditarCliente() ? '<div class="acc"><button class="cl-mini" data-a="completar" title="Completar lo vacío con sus solicitudes y los históricos">Completar</button><button class="cl-link" data-a="editar-datos">Editar</button></div>' : ''}</div>
    <div class="cl-datos">
      ${v('DNI', esc(c.dni || '—'))}
      ${clTelefonosFila(st)}
      <div class="cl-2">${v('Nacimiento', c.fecha_nacimiento ? clF(c.fecha_nacimiento) : '—')}${v('Edad', c.fecha_nacimiento ? clEdad(c.fecha_nacimiento) : '—')}</div>
      ${v('Sexo', c.sexo === 'M' ? 'Masculino' : c.sexo === 'F' ? 'Femenino' : '—')}
      ${v('Correo', esc(c.correo || '—'))}
      ${c.nota_contacto ? v('Nota de contacto', `<span style="font-weight:500;white-space:pre-wrap">${esc(c.nota_contacto)}</span>`) : ''}
      ${v('Referente', !c.referente_nombre ? '—' : st.ex && st.ex.referente_cliente_id
        ? `<button class="cl-refbtn" data-a="referente" data-v="${st.ex.referente_cliente_id}" title="Ver perfil del referente">${esc(c.referente_nombre)}${CL_SVG.der}</button>${c.referente_telefono ? `<span class="small muted"> · ${esc(c.referente_telefono)}</span>` : ''}<div class="small" style="color:var(--green);font-weight:600">Es cliente</div>`
        : esc(c.referente_nombre) + (c.referente_telefono ? ` · ${esc(c.referente_telefono)}` : ''))}
      ${c.referente_nombre && Tel.parse(c.referente_telefono) ? `<div class="cl-telrow" style="margin-top:-4px"><span class="small muted">Contactar al referente</span>${clContacto(c.referente_telefono, c.referente_nombre)}</div>` : ''}
    </div>
  </section>`;
}
function clRefsHTML(st){
  const rs = st.f.referencias || [], ed = puedeEditarCliente();
  return `<section class="cl-card">
    <div class="cl-hd"><h3>Referencias</h3>${ed ? '<button class="cl-link" data-a="ref">Agregar</button>' : ''}</div>
    ${rs.length ? `<div class="cl-datos">${rs.map(r => `<div class="cl-ref">
        <div class="t"><b>${esc(r.nombre)}</b><span>${esc([r.parentesco, r.celular].filter(Boolean).join(' · ') || 'Sin datos')}</span></div>
        ${ed ? `<button class="cl-mini" data-a="ref" data-v="${r.id}">Editar</button>` : ''}
        ${clContacto(r.celular, r.nombre)}
      </div>`).join('')}</div>` : '<div class="small muted">Sin referencias.</div>'}
  </section>`;
}
function clDocsHTML(st){
  const ed = puedeEditarCliente();
  const tiles = CL_DOCS.map(d => {
    const a = clArch(st, x => x.tipo === d.tipo).pop();
    if (!a) return ed ? `<button class="cl-doc vacio" data-a="subir" data-v="${d.tipo}"><span class="th">${ico('plus')}</span><span class="pie"><b>${d.t}</b><span>${d.sub || 'Subir imagen o PDF'}</span></span></button>`
                      : `<div class="cl-doc vacio"><span class="th">—</span><span class="pie"><b>${d.t}</b><span>Sin cargar</span></span></div>`;
    const u = clUrl(a.path), pdf = clEsPdf(a);
    return `<div style="display:flex;flex-direction:column;gap:4px">
      <button class="cl-doc" data-a="ver" data-v="${a.id}"><span class="th${pdf ? ' pdf' : ''}">${pdf ? 'PDF' : u ? `<img src="${esc(u)}" alt="${esc(d.t)}" loading="lazy">` : ico('file')}</span>
        <span class="pie"><b>${d.t}</b><span>${pdf ? 'PDF' : 'Imagen'} · ${clF(a.subido_en)}</span></span></button>
      ${ed ? `<button class="cl-link" style="padding:2px;align-self:flex-start;font-size:calc(12px + var(--fs,0px))" data-a="subir" data-v="${d.tipo}">Reemplazar</button>` : ''}
    </div>`;
  }).join('');
  const n = CL_DOCS.slice(0, 3).filter(d => clArch(st, x => x.tipo === d.tipo).length).length;
  return `<section class="cl-card">
    <div class="cl-hd"><h3>Documentos</h3><span class="cl-chip ${n === 3 ? 've' : 'am'}">${n} de 3</span></div>
    <div class="cl-docs">${tiles}</div>
  </section>`;
}
function clCreditoHTML(st){
  const c = st.f.cliente, ed = puedeEditarCliente();
  const usado = st.f.prestamos.filter(p => p.estado === 'activo').reduce((s, p) => s + clResumen(p, clPlan(p)).saldo, 0);
  const ing = clIngreso(st), cs = clComprobantes(st), prox = cs.map(a => a.vence_en).filter(Boolean).sort()[0], vc = clVence(prox);
  const lh = st.f.limite_historial || [];
  // (27-dic-2026, Somar) versión de prueba: el resultado del análisis automático se ve directo en el perfil de crédito
  const AR = typeof aaPerfil === 'function' ? aaPerfil(st) : null;
  const limKpi = AR ? `<div class="cl-kpi pri"><div class="cl-lbl">Límite de crédito${AR.info}</div><div class="v">${L(AR.limite)}</div><div class="s">Disponible ${L(AR.disponible)}</div></div>`
    : `<div class="cl-kpi pri"><div class="cl-lbl">Límite de crédito</div><div class="v">${L(c.limite_credito)}</div><div class="s">Disponible ${L(Math.max(+c.limite_credito - usado, 0))}</div></div>`;
  return `<section class="cl-card cl-credito">
    <div class="cl-hd"><h3>Perfil de crédito</h3>${ed ? '<div class="acc"><button class="cl-mini" data-a="perfil">Editar perfil</button><button class="cl-mini" data-a="limite">Cambiar límite</button></div>' : ''}</div>
    <div class="cl-estcli">
      <div><span class="cl-lbl">Estado del cliente</span>${c.activo === false ? '<span class="cl-chip gr">Inactivo</span>' : '<span class="cl-chip ve">Activo</span>'}</div>
      <div><span class="cl-lbl">Aprobación</span>${c.estado_credito ? `<span class="cl-chip ${CL_APROB[c.estado_credito] || 'gr'}">${esc(c.estado_credito)}</span>` : '<span class="small muted">Sin definir</span>'}</div>
    </div>
    <div class="cl-kpis">
      ${limKpi}
      <div class="cl-kpi"><div class="cl-lbl">Ingreso promedio</div><div class="v">${ing.prom != null ? L(Math.round(ing.prom)) : +c.ingreso_verificado > 0 ? L(c.ingreso_verificado) : '—'}</div>
        <div class="s" style="${vc && vc.cls !== 've' ? `color:var(--${vc.cls === 'ro' ? 'red' : 'amber'});font-weight:600` : ''}">${!ing.n ? (+c.ingreso_verificado > 0 ? 'Según el análisis de la solicitud' : 'Sin comprobantes') : vc && vc.dias < 0 ? 'Comprobantes vencidos' : vc && vc.cls === 'am' ? `Comprobantes vencen en ${vc.dias} ${vc.dias === 1 ? 'día' : 'días'}` : `De ${ing.n} ${ing.n === 1 ? 'comprobante' : 'comprobantes'}`}</div></div>
      ${(() => { const u = clUltimoPrestamo(st), tasa = u && +u.tasa > 0 ? +u.tasa : c.tasa_aprobada != null ? +c.tasa_aprobada : null;   // (21-dic-2026, Somar) tasa y fechas salen del último préstamo
        const fu = u && (u.dias_pago || []).length ? { t:clDiasTxt(u.dias_pago), frecuencia_pago:u.frecuencia } : null, ft = fu ? fu.t : c.fechas_pago || '';
        const de = u ? ii(`Del último préstamo (${clCodigo(u)}, desembolsado ${clF(u.fecha_desembolso)}).`, 'Tasa y fechas') : '';
        return `<div class="cl-kpi"><div class="cl-lbl">Tasa aprobada${u && +u.tasa > 0 ? de : ''}</div><div class="v">${tasa != null ? tasa.toLocaleString('es-HN') + '%' : '—'}</div><div class="s">Por cuota</div></div>
      <div class="cl-kpi"><div class="cl-lbl">Fechas de pago${fu ? de : ''}</div><div class="v" style="font-size:${ft.length > 10 ? 15 : 21}px">${esc(ft || '—')}</div><div class="s">${clFechasSub(fu ? { fechas_pago:ft, frecuencia_pago:fu.frecuencia_pago } : c)}</div></div>`; })()}
      ${clTardKpiHTML(st)}
    </div>
    ${c.nota_credito ? `<div class="cl-notas"><div class="cl-lbl" style="margin-bottom:3px">Nota de crédito</div>${esc(c.nota_credito)}</div>` : ''}
    ${c.notas ? `<div class="cl-notas"><div class="cl-lbl" style="margin-bottom:3px">Notas</div>${esc(c.notas)}</div>` : ''}
    ${clPerfilHistHTML(st)}
    ${lh.length ? `<details style="margin-top:10px"><summary class="small" style="cursor:pointer;color:var(--ink2)">Historial de cambios de límite (${lh.length})</summary>
      <div class="cl-tabla" style="margin-top:6px"><table style="min-width:420px"><tbody>${lh.map(h => `<tr><td>${clFH(h.en)}</td><td>${L(h.limite_anterior)} → ${L(h.limite_nuevo)}</td><td class="small muted">${esc([h.motivo, h.por].filter(Boolean).join(' · '))}</td></tr>`).join('')}</tbody></table></div></details>` : ''}
  </section>`;
}
// (21-dic-2026, Somar) Historial de cambios del perfil de crédito: cada cambio es una foto del perfil, como en YIT
function clPerfilHistHTML(st){
  const hs = st.ph || []; if (!hs.length) return '';
  const lim = n => n == null || n === '' ? '' : L(n);
  const campos = d => [['Aprobación', d.aprobacion], ['Cliente privado', d.privado == null ? '' : d.privado ? 'Activado' : 'Desactivado'], ['Límite', lim(d.limite)], ['Ingresos comprobados', lim(d.ingresos)], ['Cartera', d.cartera], ['Tipo', d.tipo_cliente]]
    .filter(([, v]) => v !== '' && v != null).map(([k, v]) => `<span><span class="muted">${k}:</span> ${esc(String(v))}</span>`).join(' · ');
  return `<details style="margin-top:10px"><summary class="small" style="cursor:pointer;color:var(--ink2)">Historial de cambios del perfil (${hs.length})</summary>
    <div class="cl-phist">${hs.map(h => { const d = h.datos || {};
      return `<div class="cl-phit"><div class="small"><b>${h.tipo === 'cartera' ? 'Cambio de cartera' : 'Actualización de perfil'}</b> <span class="muted">· ${clFH(h.en)}${h.usuario ? ' · ' + esc(h.usuario) : ''}${h.origen === 'yit' ? ' · YIT' : ''}</span></div>
        <div class="small">${campos(d)}</div>${d.nota_credito ? `<div class="small muted" style="white-space:pre-wrap">${esc(d.nota_credito)}</div>` : ''}</div>`; }).join('')}</div></details>`;
}
function clPrestamosHTML(st){
  const ps = st.f.prestamos, abiertos = ps.map((p, i) => [p, i]).filter(([p]) => !clCerrado(p)), cerrados = ps.map((p, i) => [p, i]).filter(([p]) => clCerrado(p));
  const fila = ([p, i], k) => { const plan = clPlan(p), r = clResumen(p, plan), e = CL_EST[p.estado] || ['gr', p.estado];
      const venc = plan.yit && !plan.completo ? plan.filas.length : plan.filas.filter(f => f.vencida).length;
      return `<button class="cl-pr${i === st.sel ? ' on' : ''}" data-a="sel-prestamo" data-v="${i}" aria-pressed="${i === st.sel}">
        <span class="num">${k + 1}</span>
        <span class="t"><b>${clCodigo(p)} · ${esc(clTipoPr(p))}</b><span>Desembolsado ${clF(p.fecha_desembolso)} · ${L(p.monto)}${plan.yit && !plan.completo ? '' : ` · ${(p.cuotas || []).length} cuotas`}${clSolDe(p) ? ` · de la solicitud ${esc(clSolDe(p))}` : ''}</span></span>
        <span class="ch">
          ${+p.pagos_tardios ? `<span class="cl-chip am" title="Más de 3 días de atraso">${p.pagos_tardios} ${+p.pagos_tardios === 1 ? 'pago tardío' : 'pagos tardíos'}</span>` : (p.abonos || []).some(a => !a.anulado) ? '<span class="cl-chip ve">Sin pagos tardíos</span>' : ''}
          ${p.estado === 'activo' && venc ? `<span class="cl-chip ro">${venc} ${venc === 1 ? 'vencida' : 'vencidas'}</span>` : ''}
          ${plan.completo ? `<span class="cl-chip gr" title="Tipo de préstamo en YIT">YIT · ${esc(p.yit_tipo || 'importado')}</span>` : plan.yit ? '<span class="cl-chip gr">De YIT</span>' : ''}
        </span>
        <span class="sal"><b>${clL2(p.estado === 'activo' ? r.saldo : 0)}</b><span>Saldo capital</span></span>
        <span class="cl-chip ${e[0]}">${e[1]}</span>
      </button>`; };
  return `<section class="cl-card">
    <div class="cl-hd"><h3>Préstamos</h3><div class="acc"><span class="small muted" style="align-self:center">${abiertos.length} ${abiertos.length === 1 ? 'activo' : 'activos'}</span>${cerrados.length ? `<button class="cl-mini" data-a="prestamos-historial" aria-expanded="${!!st.hist}">${st.hist ? 'Ocultar historial' : `Historial de préstamos (${cerrados.length})`}</button>` : ''}${puedeEditarCliente() ? '<button class="btn sm pri" data-a="nuevo-prestamo">Nuevo préstamo</button>' : ''}</div></div>
    ${abiertos.length ? `<div class="cl-prs">${abiertos.map(fila).join('')}</div>` : `<div class="empty">${cerrados.length ? 'Sin préstamos activos. Los anteriores están en el historial de préstamos.' : 'Sin préstamos.'}</div>`}
    ${st.hist && cerrados.length ? `<div class="cl-prhist"><div class="cl-lbl">Historial de préstamos · ${cerrados.length} ${cerrados.length === 1 ? 'cerrado' : 'cerrados'}</div><div class="cl-prs">${cerrados.map(fila).join('')}</div></div>` : ''}
  </section>`;
}
function clPlanHTML(st){
  const p = st.f.prestamos[st.sel]; if (!p) return '';
  const plan = clPlan(p), r = clResumen(p, plan), m = clMarcas(st, p, plan), ley = clLeyendaHTML(m, plan);
  const subirDs = !p.desembolso_comprobante_path && p.origen === 'propio' && p.solicitud_id && p.desembolso_forma === 'transferencia' && clPuedeDesembolso(st);
  const bajar = k => `<div class="acc">${k === 'plan' && p.desembolso_comprobante_path ? `<button class="cl-mini" data-a="ver-desembolso" title="Comprobante con que se hizo el desembolso">Ver comprobante del desembolso</button>` : ''}${k === 'plan' && st.ubic?.['desembolso:' + p.solicitud_id]?.lat != null ? `<a class="cl-mini" style="text-decoration:none" target="_blank" rel="noopener" href="${linkMapa(st.ubic['desembolso:' + p.solicitud_id].lat, st.ubic['desembolso:' + p.solicitud_id].lng)}" title="Dónde estaba quien confirmó el desembolso">Ubicación del desembolso</a>` : ''}${k === 'plan' && subirDs ? `<button class="cl-mini" data-a="subir-desembolso" title="Este desembolso se hizo sin subir el comprobante">Subir comprobante del desembolso</button>` : ''}<button class="cl-mini" data-a="bajar" data-v="${k}:pdf">${CL_SVG.bajar} PDF</button><button class="cl-mini" data-a="bajar" data-v="${k}:img">${CL_SVG.bajar} Imagen</button></div>`;
  const tot = k => plan.filas.reduce((s, f) => s + f[k], 0);
  const tabla = plan.completo
    ? `<div class="cl-nota">Copiado de YIT el ${clF(p.saldo_en)} con el plan completo y todos sus pagos.${plan.solo ? ' Préstamo de solo interés: cada cuota muestra el saldo de capital de ese periodo.' : ''}${p.notas && /residuo|redondeo/i.test(p.notas) ? ' ' + esc(p.notas.replace(/^Copiado de YIT[^.]*\.\s*/, '')) : ''}</div>
       <div class="cl-tabla compacta"><table><thead><tr><th>#</th><th>Fecha</th><th>Atraso</th><th class="n">${plan.solo ? 'Saldo de capital' : 'Capital'}</th><th class="n">Interés</th><th class="n">Mora</th>${plan.solo ? '' : '<th class="n">Total</th>'}<th class="n">Balance</th></tr></thead><tbody>
        ${plan.filas.map((f, i) => { const mk = clMarcaFila(m, i, f); return `<tr class="${mk.cls}"><td class="muted">${f.n}</td><td>${clFc(f.fecha)}${mk.tags}</td><td>${f.dias > 0 ? `<span class="cl-chip ${f.dias > 3 ? 'ro' : 'am'}">${f.dias} ${f.dias === 1 ? 'día' : 'días'}</span>` : f.pagada ? '<span class="cl-chip ve">Sin saldo</span>' : '<span class="muted">0</span>'}</td><td class="n">${clL2(f.cap)}</td><td class="n">${clL2(f.int)}</td><td class="n">${f.mora ? clL2(f.mora) : '—'}</td>${plan.solo ? '' : `<td class="n fuerte">${clL2(f.total)}</td>`}<td class="n" style="font-weight:600;color:${f.bal <= 0.005 ? 'var(--green)' : f.vencida ? 'var(--red)' : 'inherit'}">${clL2(f.bal)}</td></tr>`; }).join('')}
        <tr style="font-weight:700"><td></td><td>Total</td><td></td><td class="n">${plan.solo ? '' : clL2(tot('cap'))}</td><td class="n">${clL2(tot('int'))}</td><td class="n">${clL2(tot('mora'))}</td>${plan.solo ? '' : `<td class="n">${clL2(tot('total'))}</td>`}<td class="n">${clL2(tot('bal'))}</td></tr>
       </tbody></table></div>`
    : plan.yit
    ? `<div class="cl-nota">Importado de YIT el ${clF(p.saldo_en)}. Solo cuotas vencidas a esa fecha.</div>
       ${plan.filas.length ? `<div class="cl-tabla"><table><thead><tr><th>#</th><th>Fecha</th><th class="n">Capital pend.</th><th class="n">Interés pend.</th><th class="n">Mora</th><th>Días vencida</th></tr></thead><tbody>
        ${plan.filas.map((f, i) => `<tr class="${f.dias > 0 ? 'q-atr' : ''}"><td class="muted">${i + 1}</td><td>${clF(f.fecha)}</td><td class="n">${clL2(f.cap)}</td><td class="n">${clL2(f.int)}</td><td class="n">${f.mora ? clL2(f.mora) : '—'}</td><td><span class="cl-chip ${f.dias > 3 ? 'ro' : 'am'}">${f.dias} ${f.dias === 1 ? 'día' : 'días'}</span></td></tr>`).join('')}
       </tbody></table></div>` : '<div class="empty">Sin cuotas vencidas.</div>'}`
    : `<div class="cl-tabla"><table><thead><tr><th>#</th><th>Fecha</th><th class="n">Capital</th><th class="n">Interés</th><th class="n">Mora</th><th class="n">Cuota</th><th class="n">Pendiente de la cuota</th><th class="n">Saldo capital</th><th>Estado</th></tr></thead><tbody>
        ${plan.filas.map((f, i) => { const mk = clMarcaFila(m, i, f); return `<tr class="${mk.cls}"><td class="muted">${f.n}</td><td>${clF(f.fecha)}${mk.tags}</td><td class="n">${clL2(f.cap)}</td><td class="n">${clL2(f.int)}</td><td class="n">${f.mora ? clL2(f.mora) : '—'}</td><td class="n fuerte">${clL2(f.cuota)}</td><td class="n" style="font-weight:600;color:${f.pend <= 0.005 ? 'var(--green)' : f.vencida ? 'var(--red)' : 'inherit'}">${f.pend <= 0.005 ? 'Sin saldo' : clL2(f.pend)}</td><td class="n muted">${clL2(f.saldo)}</td><td><span class="cl-chip ${f.cls}">${esc(f.est)}</span></td></tr>`; }).join('')}
       </tbody></table></div>`;
  return `<section class="cl-card">
    <div class="cl-hd"><div><h3>Plan de pago · ${clCodigo(p)}</h3><div class="small muted">${plan.completo && p.yit_tipo ? `${esc(p.yit_tipo)} en YIT` : esc(clTipoPr(p))} · ${L(p.monto)}${plan.yit ? '' : ` · tasa ${p.modalidad === 'insoluto' && p.tasa_mensual ? `${(+p.tasa_mensual * 100).toLocaleString('es-HN')}% mensual (${(+p.tasa).toLocaleString('es-HN')}% por ${p.frecuencia === 'mensual' ? 'mes' : 'quincena'})` : `${(+p.tasa).toLocaleString('es-HN')}%`} · cuota ${clL2(plan.filas[0]?.cuota)}${p.modalidad === 'insoluto' && clDiasTxt(p.dias_pago) ? ` · días de pago ${clDiasTxt(p.dias_pago)}` : ''}`}</div></div>${bajar('plan')}</div>
    <div class="cl-res">
      <div><span class="cl-lbl">Pagado</span><b>${clL2(r.pagado)}</b></div>
      <div><span class="cl-lbl">Saldo capital</span><b>${clL2(p.estado === 'activo' ? r.saldo : 0)}</b></div>
      <div><span class="cl-lbl">Cuotas</span><b>${esc(r.cuotas)}</b></div>
      <div><span class="cl-lbl">Mora</span><b style="${r.mora > 0 ? 'color:var(--red)' : ''}">${clL2(r.mora)}</b></div>
    </div>
    ${plan.abierto && p.estado === 'activo' ? `<div class="small muted" style="margin:6px 0 8px"><b>Intereses al día de hoy: ${clL2(plan.intHoy)}</b>${plan.curso ? ` (al ${clF(plan.curso.fecha)} serán ${clL2(plan.curso.total)})` : ''}${ii(`<p>Solo interés sin plazo: las cuotas son solo de intereses y se cargan una a la vez, en sus días de pago (${esc((p.dias_pago || []).join(' y '))}). Los intereses se generan cada día y la cuota en curso los va sumando.</p><p>El capital (${clL2(plan.saldo)}) se paga cuando el cliente quiera, como abono a capital o al cancelar.</p>`, 'Solo interés sin plazo')}</div>` : ''}
    ${ley}${tabla}
  </section>`;
}
const clCuotasTxt = a => { const c = [...new Set((a.cuotas || []).filter(x => x != null))]; return !c.length ? (+a.abono_capital ? 'Capital' : '—') : c.length === 1 ? '#' + c[0] : `#${c[0]} a #${c[c.length - 1]}`; };
function clPagosYitHTML(p){
  const gs = p.yit_pagos || [], pagos = gs.filter(g => !g.es_desembolso), tot = pagos.reduce((s, g) => s + +g.valor, 0);
  return `<section class="cl-card">
    <div class="cl-hd"><div><h3>Pagos realizados · ${clCodigo(p)}</h3><div class="small muted">${pagos.length} ${pagos.length === 1 ? 'pago' : 'pagos'} en YIT · total pagado ${clL2(tot)}</div></div>
      ${gs.length ? `<div class="acc"><button class="cl-mini" data-a="bajar" data-v="pagos:pdf">${CL_SVG.bajar} PDF</button><button class="cl-mini" data-a="bajar" data-v="pagos:img">${CL_SVG.bajar} Imagen</button></div>` : ''}</div>
    ${gs.length ? `<div class="cl-tabla compacta"><table><thead><tr><th>#</th><th>Documento</th><th>Fecha</th><th>Tipo</th><th class="n">Valor</th></tr></thead><tbody>
      ${gs.map(g => `<tr><td class="muted">${g.yit_id}</td><td>${esc(g.documento || '—')}</td><td>${clFc(g.fecha)}</td><td>${g.es_desembolso ? '<span class="cl-chip az">Desembolso</span>' : 'Pago'}</td><td class="n fuerte">${clL2(g.valor)}</td></tr>`).join('')}
      <tr style="font-weight:700"><td></td><td colspan="3">Total pagado (sin el desembolso)</td><td class="n">${clL2(tot)}</td></tr>
    </tbody></table></div>` : '<div class="empty">Sin pagos en YIT.</div>'}
  </section>`;
}
// Pagos que se pasan solos desde el reporte de YIT (préstamos que están en YIT y en VerifyCredit)
const clAbonoYit = a => a.banco === 'YIT' && !a.comprobante_path;
const CL_YIT_INFO = '<p>Este préstamo también está en YIT. Al subir el reporte de cuotas de YIT, los pagos que se detectan se registran aquí solos.</p><p>No entran a Caja y bancos, porque el dinero se recibió en YIT. La fecha es la del reporte. Si YIT anula el pago, anúlelo aquí.</p>';
function clPagosHTML(st){
  const p = st.f.prestamos[st.sel]; if (!p) return '';
  if (p.yit_plan_completo) return clPagosYitHTML(p);
  const ab = p.abonos || [], vivos = ab.filter(a => !a.anulado), ed = puedeEditarCliente(), ger = !!st.f.gerencia;
  const puedePagar = ed && p.origen !== 'importado_yit' && p.estado === 'activo';
  const exc = vivos.reduce((s, a) => s + +a.excedente, 0);
  return `<section class="cl-card">
    <div class="cl-hd"><div><h3>Pagos realizados · ${clCodigo(p)}</h3><div class="small muted">${vivos.length} ${vivos.length === 1 ? 'pago' : 'pagos'}${vivos.length ? ' · toque un pago para ver el detalle' : ''}${+p.pagos_tardios ? ` · ${p.pagos_tardios} con más de 3 días de atraso` : ''}${ab.length > vivos.length ? ` · ${ab.length - vivos.length} ${ab.length - vivos.length === 1 ? 'anulado' : 'anulados'}` : ''}</div></div>
      <div class="acc">
        ${puedePagar ? '<button class="btn sm pri" data-a="pagar">Registrar pago</button>' : ''}
        ${vivos.length ? `<button class="cl-mini" data-a="bajar" data-v="pagos:pdf">${CL_SVG.bajar} PDF</button><button class="cl-mini" data-a="bajar" data-v="pagos:img">${CL_SVG.bajar} Imagen</button>` : ''}
      </div></div>
    ${exc > 0 ? `<div class="cl-aviso am">${CL_SVG.alerta}<span><b>Saldo a favor: ${clL2(exc)}</b></span></div>` : ''}
    ${ab.length ? `<div class="cl-tabla"><table><thead><tr><th>Fecha</th><th>Cuotas</th><th>Descripción</th><th class="n">Capital</th><th class="n">Interés</th><th class="n">Mora</th><th class="n">Total</th><th>Días tarde</th><th>Banco</th><th></th></tr></thead><tbody>
      ${ab.map(a => { const yit = clAbonoYit(a), puede = !a.anulado && ed && (!a.conciliado || ger) && !yit;
        return `<tr class="cl-fila" data-a="abono-detalle" data-v="${a.id}" title="Ver detalle del pago" style="${a.anulado ? 'opacity:.55;text-decoration:line-through' : ''}">
        <td>${clFc(a.fecha)}</td><td class="muted">${clCuotasTxt(a)}</td>
        <td class="muted" style="white-space:normal;min-width:120px">${st.ex?.abonos?.[a.id]?.cancelacion ? '<span class="cl-chip ve" style="margin-bottom:3px">Cancelación total</span><br>' : ''}${yit ? `<span class="cl-chip az">Desde YIT</span>${ii(CL_YIT_INFO, 'Pago desde YIT')}` : esc(a.descripcion || '—')}${a.anulado ? `<div class="small" style="color:var(--red)">Anulado${a.motivo_anulacion ? ': ' + esc(a.motivo_anulacion) : ''}</div>` : ''}${+a.abono_capital ? `<div class="small" style="color:var(--brand-dk)">Abono a capital: ${clL2(a.abono_capital)}</div>` : ''}${+a.excedente ? `<div class="small" style="color:var(--amber)">A favor: ${clL2(a.excedente)}</div>` : ''}</td>
        <td class="n">${clL2(a.capital)}</td><td class="n">${clL2(a.interes)}</td><td class="n">${+a.mora ? clL2(a.mora) : '—'}</td><td class="n fuerte">${clL2(a.monto)}</td>
        <td>${a.anulado ? '' : +a.dias_tarde > 0 ? `<span class="cl-chip ${+a.dias_tarde > 3 ? 'am' : 'gr'}">${a.dias_tarde} ${+a.dias_tarde === 1 ? 'día' : 'días'}</span>` : '<span class="cl-chip ve">A tiempo</span>'}</td>
        <td>${esc(a.banco || '—')}</td>
        <td><div class="cl-acc-ico">
          ${a.comprobante_path ? `<button data-a="abono-ver" data-v="${a.id}" aria-label="Ver comprobante" title="Ver comprobante">${ico('file')}</button>` : ''}
          ${puede ? `<button data-a="abono-editar" data-v="${a.id}" aria-label="Editar pago" title="Editar pago">${ico('edit')}</button><button class="rojo" data-a="abono-anular" data-v="${a.id}" aria-label="Anular pago" title="Anular pago">${CL_SVG.basura}</button>` : ''}
          ${yit && !a.anulado && ger ? `<button class="rojo" data-a="abono-anular" data-v="${a.id}" aria-label="Anular pago" title="Anular pago">${CL_SVG.basura}</button>` : ''}
          ${!a.anulado && ger && !yit ? `<button data-a="abono-conciliar" data-v="${a.id}" aria-label="${a.conciliado ? 'Quitar marca de conciliado' : 'Marcar como conciliado'}" title="${a.conciliado ? 'Quitar marca de conciliado' : 'Marcar como conciliado'}">${ico(a.conciliado ? 'checksq' : 'check')}</button>` : ''}
        </div></td></tr>`; }).join('')}
    </tbody></table></div>`
    : `<div class="empty">${p.origen === 'importado_yit' ? 'Pagos registrados en YIT.' : 'Sin pagos.'}</div>`}
  </section>`;
}
// Verificaciones y cambios de cada dirección (copiados de YIT o registrados en VerifyCredit)
function clEventos(st, tipo, evento){ return (st.ev || []).filter(e => e.tipo === tipo && (!evento || e.evento === evento)); }
function clModoTxt(m){ return m === 'Presencial' ? 'En persona' : m || 'Sin modo'; }
function clVerifLinea(st, tipo){
  const v = clEventos(st, tipo, 'verificacion')[0]; if (!v) return '';
  return `<div class="cl-verif">${CL_SVG.ok}<span><b>Última verificación:</b> ${clFH(v.en)} · ${esc(clModoTxt(v.modo))}${v.usuario ? ' · ' + esc(v.usuario) : ''}</span></div>`;
}
function clVersionTxt(d){
  d = d || {};
  const lugar = [d.barrio, d.sector, d.ciudad, d.departamento].filter(Boolean).join(', ');
  return [d.nombre, d.puesto, lugar, d.referencia ? 'Ref.: ' + d.referencia : '', d.tipo_propiedad ? 'Vivienda: ' + d.tipo_propiedad : '', d.salario ? 'Salario ' + L(d.salario) : '', d.prestaciones ? 'Prestaciones: ' + d.prestaciones : '', d.antiguedad ? 'Desde ' + clF(d.antiguedad) : ''].filter(Boolean).join(' · ');
}
function clEventosHTML(st, tipo){
  const vs = clEventos(st, tipo, 'verificacion'), cs = clEventos(st, tipo, 'version');
  if (!vs.length && !cs.length) return '';
  const vH = vs.map(v => { const coord = v.lat != null && v.lng != null;
    return `<div class="it"><span class="pt act"></span><div style="flex:1;min-width:0">
      <div style="display:flex;justify-content:space-between;gap:8px;flex-wrap:wrap"><b>${clFH(v.en)}</b><span class="cl-chip ${v.modo === 'Presencial' ? 've' : 'az'}">${esc(clModoTxt(v.modo))}</span></div>
      <div class="small muted">${v.usuario ? 'Verificó ' + esc(v.usuario) : 'Sin nombre de quien verificó'}</div>
      ${v.nota ? `<div class="small" style="margin-top:4px;white-space:pre-wrap">${esc(v.nota)}</div>` : ''}
      <div class="small muted" style="margin-top:4px">${coord ? `<a target="_blank" rel="noopener" href="https://www.google.com/maps?q=${v.lat},${v.lng}">${ico('map', 'sm')} Ver ubicación (${(+v.lat).toFixed(6)}, ${(+v.lng).toFixed(6)})</a>` : 'Sin coordenadas registradas'}</div>
    </div></div>`; }).join('');
  const cH = cs.map(c => { const d = c.datos || {};
    return `<div class="it"><span class="pt${d.actual ? ' act' : ''}"></span><div style="flex:1;min-width:0">
      <div style="display:flex;justify-content:space-between;gap:8px;flex-wrap:wrap"><b>${clFH(c.en)}</b>${d.actual ? '<span class="cl-chip ve">Actual</span>' : d.original ? '<span class="cl-chip gr">Original</span>' : ''}</div>
      <div class="small muted">${esc(clVersionTxt(d) || 'Sin detalle')}</div>
      ${c.nota ? `<div class="small" style="margin-top:4px;white-space:pre-wrap">${esc(c.nota)}</div>` : ''}
      ${c.usuario ? `<div class="small muted" style="margin-top:4px">Registró ${esc(c.usuario)}</div>` : ''}
    </div></div>`; }).join('');
  return `${vs.length ? `<h4 class="cl-hist-t">Verificaciones (${vs.length})</h4>${vH}` : ''}${cs.length ? `<h4 class="cl-hist-t">Cambios de la dirección (${cs.length})</h4>${cH}` : ''}`;
}
function clDomHTML(st, tipo){
  const d = clDom(st, tipo), ed = puedeEditarCliente(), esT = tipo === 'trabajo';
  const titulo = esT ? 'Trabajo' : 'Domicilio actual', nombre = esT ? 'trabajo' : 'domicilio';
  if (!d) return `<section class="cl-card"><div class="cl-hd"><h3>${titulo}</h3></div>
    <div class="empty" style="padding:18px 8px">Sin ${nombre} registrado.</div>
    ${ed ? `<button class="btn pri" style="width:100%;justify-content:center" data-a="dom-editar" data-v="${tipo}">Agregar ${nombre}</button>` : ''}</section>`;
  const hist = (+d.n_historial || 0) + clEventos(st, tipo).length;
  const vu = d.ubicacion_en ? clVence(clMasAnio(d.ubicacion_en)) : null;
  const aviso = !d.ubicacion_en
    ? `<div class="cl-aviso am">${CL_SVG.alerta}<span><b>Sin ubicación</b></span></div>`
    : `<div class="cl-aviso ${vu.cls}">${vu.cls === 've' ? CL_SVG.ok : CL_SVG.alerta}<span>${vu.dias < 0 ? '<b>Ubicación vencida</b> · ' : vu.cls === 'am' ? '<b>Por vencer</b> · ' : ''}Actualizada ${clFH(d.ubicacion_en)} · vence ${clF(clMasAnio(d.ubicacion_en))}</span></div>`;
  const fotos = clArch(st, a => a.tipo === (esT ? 'foto_trabajo' : 'foto_domicilio') && a.domicilio_id === d.id);
  const lugar = [d.colonia, d.sector, d.ciudad, d.departamento].filter(Boolean).join(', ');
  const tieneMapa = d.lat != null && d.lng != null;
  return `<section class="cl-card">
    <div class="cl-hd"><h3>${titulo}</h3><div class="acc">
      <button class="cl-mini" data-a="historial" data-v="${tipo}">Historial${hist ? ` (${hist})` : ''}</button>
      ${ed ? `<button class="cl-mini" data-a="dom-editar" data-v="${tipo}">Editar</button><button class="cl-mini" data-a="dom-cambio" data-v="${tipo}">Cambió de ${nombre}</button>` : ''}
    </div></div>
    ${aviso}
    ${clVerifLinea(st, tipo)}
    ${tieneMapa ? `<div class="cl-mapa" data-lat="${d.lat}" data-lng="${d.lng}" data-color="${esT ? '#E4630B' : '#1877F2'}" role="img" aria-label="Mapa del ${nombre}"></div>` : `<div class="cl-mapa sin">Sin ubicación en el mapa</div>`}
    <div class="cl-dom-acc">
      ${ed ? `<button class="btn pri sm" data-a="ubicacion" data-v="${tipo}">${CL_SVG.mira} Actualizar ubicación</button>` : ''}
      ${tieneMapa ? `<a class="btn sm" target="_blank" rel="noopener" href="https://www.google.com/maps?q=${d.lat},${d.lng}">${ico('map', 'sm')} Abrir mapa</a>` : ''}
    </div>
    ${esT ? `<div class="cl-dir">${esc(d.empresa || 'Empresa sin nombre')}</div>
      <div class="cl-dir-s">${esc([d.cargo, d.fecha_ingreso ? `desde ${clF(d.fecha_ingreso)} (${clTiempo(clMeses(d.fecha_ingreso))})` : ''].filter(Boolean).join(' · ') || 'Sin cargo ni fecha de ingreso')}</div>
      ${d.salario != null || d.prestaciones != null ? `<div class="cl-dir-s">${esc([d.salario != null ? `Salario ${L(d.salario)}` : '', d.prestaciones === true ? 'con prestaciones' : d.prestaciones === false ? 'sin prestaciones' : ''].filter(Boolean).join(' · '))}</div>` : ''}
      ${d.direccion || lugar ? `<div class="cl-dir-s">${esc([d.direccion, lugar].filter(Boolean).join(' · '))}</div>` : ''}`
    : `<div class="cl-dir">${esc(d.direccion || lugar || 'Sin dirección escrita')}</div>${d.direccion ? `<div class="cl-dir-s">${esc(lugar || '—')}</div>` : ''}${d.tipo_vivienda ? `<div class="cl-dir-s">Vivienda: ${esc(d.tipo_vivienda)}</div>` : ''}`}
    ${d.referencia ? `<div class="cl-dir-s">Referencia: ${esc(d.referencia)}</div>` : ''}
    <div class="small muted" style="margin-top:4px">Desde ${clF(d.desde)}</div>
    <div class="cl-fotos">
      ${fotos.map(a => { const u = clUrl(a.path); return `<button class="f" data-a="ver" data-v="${a.id}" aria-label="Ver foto">${u ? `<img src="${esc(u)}" alt="Foto del ${nombre}" loading="lazy">` : CL_SVG.foto}</button>`; }).join('')}
      ${ed ? `<button class="mas" data-a="subir" data-v="${esT ? 'foto_trabajo' : 'foto_domicilio'}">${ico('plus')}Agregar foto</button>` : ''}
    </div>
    ${esT ? clComprobantesHTML(st, d) : ''}
  </section>`;
}
function clMontoComp(a, ed, editar){
  if (a.monto != null && !editar) return ed
    ? `<button class="monto" data-a="monto-editar" data-v="${a.id}" title="Toque para corregir el monto">${L(a.monto)}</button>`
    : `<span class="monto">${L(a.monto)}</span>`;
  if (!ed) return '<span class="monto muted">—</span>';
  return `<label>L<input data-monto="${a.id}" inputmode="decimal" value="${a.monto != null ? esc(a.monto) : ''}" placeholder="0" aria-label="Monto del comprobante"></label>`;
}
function clComprobantesHTML(st, d){
  const cs = clComprobantes(st), ed = puedeEditarCliente(), ing = clIngreso(st);
  const prox = cs.map(a => a.vence_en).filter(Boolean).sort()[0], vc = clVence(prox);
  const aviso = !cs.length ? '' : vc && vc.dias < 0
    ? `<div class="cl-aviso ro" style="margin-top:6px">${CL_SVG.alerta}<span><b>Comprobantes vencidos</b> · ${clF(prox)}</span></div>`
    : vc && vc.cls === 'am' ? `<div class="cl-aviso am" style="margin-top:6px">${CL_SVG.reloj}<span><b>Vencen en ${vc.dias} ${vc.dias === 1 ? 'día' : 'días'}</b> · ${clF(prox)}</span></div>` : '';
  return `<div class="cl-hd" style="margin:16px 0 0"><h3 style="font-size:calc(13.5px + var(--fs,0px))">Comprobantes de ingreso</h3>${ed ? '<button class="cl-link" data-a="comprobante">Subir comprobante</button>' : ''}</div>
    ${aviso}
    ${cs.length ? `<div class="cl-comps">${cs.map(a => { const pdf = clEsPdf(a), v = clVence(a.vence_en);
      return `<div class="cl-comp">
        <button class="bd ${pdf ? 'pdf' : 'img'}" data-a="ver" data-v="${a.id}" aria-label="Abrir ${esc(a.nombre || 'comprobante')}">${pdf ? 'PDF' : 'IMG'}</button>
        <div class="t"><b>${esc(a.nombre || 'Comprobante')}</b><span>${esc(a.periodo || 'Sin período')} · <span style="${v && v.cls !== 've' ? `color:var(--${v.cls === 'ro' ? 'red' : 'amber'});font-weight:600` : ''}">${v && v.dias < 0 ? 'venció' : 'vence'} ${clF(a.vence_en)}</span></span></div>
        ${clMontoComp(a, ed)}
      </div>`; }).join('')}</div>` : '<div class="small muted" style="margin-top:6px">Sin comprobantes.</div>'}
    <div class="cl-ingreso">
      <div><div class="cl-lbl">Ingreso promedio</div><b>${ing.prom != null ? L(Math.round(ing.prom)) : +st.f.cliente.ingreso_verificado > 0 ? L(st.f.cliente.ingreso_verificado) : '—'}</b></div>
      <div><div class="cl-lbl">Antigüedad laboral</div><b style="font-size:calc(15px + var(--fs,0px))">${d.fecha_ingreso ? clTiempo(clMeses(d.fecha_ingreso)) : '—'}</b></div>
      <div style="grid-column:1/-1;font-size:calc(11.5px + var(--fs,0px));color:var(--brand-dk)">${!ing.n ? (+st.f.cliente.ingreso_verificado > 0 ? 'Según el análisis de la solicitud' : 'Sin comprobantes') : ing.vencidos ? 'Con comprobantes vencidos' : 'Comprobantes vigentes'}</div>
    </div>`;
}

// ---- acciones (un solo manejador por ficha)
function clAccion(st, e){
  const b = e.target.closest('[data-a]'); if (!b || !st.f) return;
  const a = b.dataset.a, v = b.dataset.v;
  if (a.startsWith('fam-') && typeof famAccion === 'function') return famAccion(st, b);
  if (a === 'sel-prestamo'){ st.sel = +v; st.w.querySelectorAll('.cl-pr').forEach(x => { const on = +x.dataset.v === st.sel; x.classList.toggle('on', on); x.setAttribute('aria-pressed', on); });
    st.w.querySelector('#clPlan').innerHTML = clPlanHTML(st); st.w.querySelector('#clPagos').innerHTML = clPagosHTML(st); return; }
  if (a === 'prestamos-historial'){ st.hist = !st.hist; if (!st.hist && st.sel >= 0 && clCerrado(st.f.prestamos[st.sel])) st.sel = clSelInicial(st);
    const sec = b.closest('.cl-card'); if (sec) sec.outerHTML = clPrestamosHTML(st);
    st.w.querySelector('#clPlan').innerHTML = clPlanHTML(st); st.w.querySelector('#clPagos').innerHTML = clPagosHTML(st);
    if (st.hist) st.w.querySelector('.cl-prhist')?.scrollIntoView({ block:'nearest', behavior:'smooth' }); return; }
  if (a === 'ver') return clVerArchivo(st, +v);
  if (a === 'gestion') return run(b, () => clAbrirGestion(st));
  if (a === 'cartera-cambiar' || a === 'cartera-cancelar'){ st.cartEd = a === 'cartera-cambiar'; const el = st.w.querySelector('.cl-cartera'); if (el) el.outerHTML = clCarteraHTML(st); return; }
  if (a === 'cartera-guardar'){ const sel = st.w.querySelector('#clCartSel'); if (!sel) return;
    if (st.ex.cartera && +sel.value === st.ex.cartera.id){ st.cartEd = false; const el = st.w.querySelector('.cl-cartera'); if (el) el.outerHTML = clCarteraHTML(st); return; }
    return run(b, async () => { const r = await rpc('cliente_cartera_cambiar', { p_cliente_id:st.id, p_cartera_id:+sel.value }); st.cartEd = false;
      toast(r && r.cambiados ? 'Cartera cambiada' : 'No había préstamos activos para cambiar'); if (typeof CB !== 'undefined') CB.cargado = false; await clRefrescar(st); }); }
  if (a === 'ver-perfil'){ const u = clUrl(st.f.cliente.foto_path); if (u) clVisor([{ url:u, titulo:'Foto de perfil', sub:st.f.cliente.nombre }]); else if (puedeEditarCliente()) clSubir(st, 'foto_perfil'); return; }
  if (a === 'ver-desembolso') return clVerDesembolso(st);
  if (a === 'subir-desembolso') return dlgSubirDesembolso(st);
  if (a === 'subir') return clSubir(st, v);
  if (a === 'monto-editar'){ const ar = (st.f.archivos || []).find(x => x.id === +v); if (!ar) return;
    const t = document.createElement('template'); t.innerHTML = clMontoComp(ar, true, true); const lb = t.content.firstElementChild; b.replaceWith(lb);
    const i = lb.querySelector('input'); i.focus(); i.select();
    i.addEventListener('keydown', ev => { if (ev.key === 'Enter') i.blur(); if (ev.key === 'Escape'){ i.value = ar.monto; i.blur(); } });
    i.addEventListener('blur', () => { if (lb.isConnected && String(+String(i.value).replace(/[^\d.]/g, '')) === String(+ar.monto)) clMontoPintar(st, lb, ar); });
    return; }
  if (a === 'comprobante') return dlgComprobante(st);
  if (a === 'editar-datos') return dlgDatosCliente(st);
  if (a === 'telefonos') return dlgTelefonos(st);
  if (a === 'completar') return run(b, () => clCompletar(st));
  if (a === 'pagar') return dlgPago(st);
  if (a === 'abono-ver') return clVerAbono(st, +v);
  if (a === 'abono-detalle') return dlgDetalleAbono(st, +v);
  if (a === 'referente') return abrirFichaCliente(+v);
  if (a === 'abono-editar') return dlgPago(st, +v);
  if (a === 'abono-anular') return dlgAnularAbono(st, +v);
  if (a === 'abono-conciliar') return run(b, () => clConciliar(st, +v));
  if (a === 'perfil') return dlgPerfilCredito(st);
  if (a === 'limite') return dlgLimiteCliente(st);
  if (a === 'ref') return dlgReferencia(st, v ? +v : null);
  if (a === 'dom-editar') return dlgDomicilio(st, v, false);
  if (a === 'dom-cambio') return dlgDomicilio(st, v, true);
  if (a === 'ubicacion') return dlgUbicacion(st, v);
  if (a === 'historial') return dlgHistorial(st, v);
  if (a === 'nuevo-prestamo') return dlgNuevoPrestamo(st.id, () => clRefrescar(st), /\d/.test(st.f?.cliente?.fechas_pago || '') ? st.f.cliente.fechas_pago : '');
  if (a === 'bajar'){ const [k, fmt] = v.split(':'); return run(b, () => clExportar(st, k, fmt)); }
}
function clMontoPintar(st, nodo, a){
  if (!nodo || !nodo.isConnected) return;
  const t = document.createElement('template'); t.innerHTML = clMontoComp(a, puedeEditarCliente()); nodo.replaceWith(t.content.firstElementChild);
}
async function clCambio(st, e){
  const i = e.target.closest('[data-monto]'); if (!i) return;
  const a = (st.f.archivos || []).find(x => x.id === +i.dataset.monto); if (!a) return;
  const n = i.value.trim() === '' ? null : +String(i.value).replace(/[^\d.]/g, '');
  if (n != null && !(n >= 0)) return toast('Monto no válido', true);
  try { await rpc('cliente_archivo_actualizar', { p_id:a.id, p_monto:n, p_periodo:a.periodo || null }); a.monto = n;
    clMontoPintar(st, i.closest('label'), a);
    st.w.querySelector('.cl-centro .cl-credito').outerHTML = clCreditoHTML(st);
    const box = st.w.querySelector('.cl-ingreso'); if (box){ const ing = clIngreso(st); box.querySelector('b').textContent = ing.prom != null ? L(Math.round(ing.prom)) : '—'; }
    toast('Monto guardado');
  } catch(err){ toast(errMsg(err), true); }
}

// ---- archivos: elegir, comprimir, subir
function clElegir(accept, multiple){
  return new Promise(res => { const i = document.createElement('input'); i.type = 'file'; i.accept = accept; i.multiple = !!multiple;
    i.onchange = () => res([...i.files]); i.click(); });
}
async function clComprimir(file){
  if (!/^image\/(jpeg|png|webp|heic|heif)/.test(file.type)) return file;
  try {
    const bmp = await createImageBitmap(file);
    const k = Math.min(1, 1800 / Math.max(bmp.width, bmp.height));
    const c = document.createElement('canvas'); c.width = Math.round(bmp.width * k); c.height = Math.round(bmp.height * k);
    c.getContext('2d').drawImage(bmp, 0, 0, c.width, c.height);
    const blob = await new Promise(r => c.toBlob(r, 'image/jpeg', 0.85));
    return blob && blob.size < file.size ? new File([blob], file.name.replace(/\.\w+$/, '') + '.jpg', { type:'image/jpeg' }) : file;
  } catch(e){ return file; }
}
async function clSubirStorage(clienteId, carpeta, file){
  const esPdf = file.type === 'application/pdf' || /\.pdf$/i.test(file.name);
  if (!esPdf && !(file.type || '').startsWith('image/')) throw new Error(`"${file.name}": solo se aceptan imágenes o PDF`);
  if (file.size > 15 * 1024 * 1024) throw new Error(`"${file.name}" pasa de 15 MB`);
  const f = esPdf ? file : await clComprimir(file);
  const mime = esPdf ? 'application/pdf' : (f.type || 'image/jpeg');
  const ext = esPdf ? 'pdf' : (mime.split('/')[1] || 'jpg').replace('jpeg', 'jpg');
  const path = `${clienteId}/${carpeta}/${Date.now()}-${Math.random().toString(36).slice(2, 8)}.${ext}`;
  const { error } = await sb.storage.from('clientes').upload(path, f, { contentType:mime });
  if (error) throw error;
  return { path, mime };
}
async function clSubirArchivo(clienteId, tipo, file, extra = {}){
  const esPdf = file.type === 'application/pdf' || /\.pdf$/i.test(file.name);
  if (!esPdf && !(file.type || '').startsWith('image/')) throw new Error(`"${file.name}": solo se aceptan imágenes o PDF`);
  if (file.size > 15 * 1024 * 1024) throw new Error(`"${file.name}" pasa de 15 MB`);
  const f = esPdf ? file : await clComprimir(file);
  const mime = esPdf ? 'application/pdf' : (f.type || 'image/jpeg');
  const ext = esPdf ? 'pdf' : (mime.split('/')[1] || 'jpg').replace('jpeg', 'jpg');
  const path = `${clienteId}/${tipo}/${Date.now()}-${Math.random().toString(36).slice(2, 8)}.${ext}`;
  const { error } = await sb.storage.from('clientes').upload(path, f, { contentType:mime });
  if (error) throw error;
  await rpc('cliente_archivo_registrar', { p_cliente_id:clienteId, p_tipo:tipo, p_path:path, p_nombre:file.name, p_mime:mime,
    p_domicilio_id:extra.domId ?? null, p_monto:extra.monto ?? null, p_periodo:extra.periodo ?? null });
}
const CL_DOC_RECORTE = { dni_frente:'DNI frontal', dni_reverso:'DNI trasero', contrato:'Contrato', autorizacion_terceros:'Autorización a terceros' };
async function clSubir(st, tipo){
  const foto = tipo === 'foto_perfil' || tipo === 'foto_domicilio' || tipo === 'foto_trabajo';
  let domId = null;
  if (tipo === 'foto_domicilio' || tipo === 'foto_trabajo'){
    const d = clDom(st, tipo === 'foto_trabajo' ? 'trabajo' : 'casa');
    if (!d) return toast(`Primero registre el ${tipo === 'foto_trabajo' ? 'trabajo' : 'domicilio'}`, true);
    domId = d.id;
  }
  let files = await clElegir(foto ? 'image/*' : 'image/*,application/pdf', tipo === 'foto_domicilio' || tipo === 'foto_trabajo');
  if (!files.length) return;
  // documentos (DNI, contrato, autorización): antes de subir se recorta y se gira (los PDF pasan igual)
  if (CL_DOC_RECORTE[tipo] && typeof docPreparar === 'function'){
    const f = await docPreparar(files[0], { titulo:CL_DOC_RECORTE[tipo] });
    if (!f) return;
    files = [f];
  }
  toast(files.length > 1 ? `Subiendo ${files.length} archivos…` : 'Subiendo…');
  try { for (const f of files) await clSubirArchivo(st.id, tipo, f, { domId }); toast(files.length > 1 ? 'Archivos guardados' : 'Archivo guardado'); }
  catch(e){ toast(errMsg(e), true); }
  await clRefrescar(st);
}
function clVerArchivo(st, id){
  const a = (st.f.archivos || []).find(x => x.id === id); if (!a) return;
  const NOM = { dni_frente:'DNI frontal', dni_reverso:'DNI trasero', contrato:'Contrato', autorizacion_terceros:'Autorización a terceros', foto_domicilio:'Foto del domicilio', foto_trabajo:'Foto del trabajo', comprobante:'Comprobante de ingreso', foto_perfil:'Foto de perfil' };
  // las fotos del mismo lugar se recorren con las flechas
  const grupo = (a.tipo === 'foto_domicilio' || a.tipo === 'foto_trabajo') ? st.f.archivos.filter(x => x.tipo === a.tipo && x.domicilio_id === a.domicilio_id)
              : a.tipo === 'comprobante' ? clComprobantes(st) : [a];
  const items = grupo.map(x => ({ url:clUrl(x.path), pdf:clEsPdf(x), titulo:x.tipo === 'comprobante' ? (x.nombre || NOM.comprobante) : NOM[x.tipo],
    sub:[x.periodo, x.monto != null ? L(x.monto) : '', x.vence_en ? 'vence ' + clF(x.vence_en) : '', 'subido ' + clF(x.subido_en)].filter(Boolean).join(' · '), nombre:x.nombre }));
  clVisor(items, Math.max(grupo.indexOf(a), 0));
}

// Campo para elegir un archivo con vista previa (imagen o primera página del PDF) y opción de quitarlo
function clCampoArchivo(box, actual, op = {}){
  let file = null, url = null, mostrarActual = !!(actual && actual.url);
  const limpiar = () => { if (url) URL.revokeObjectURL(url); url = null; };
  const vista = (src, esPdf, nombre, sub, quitarTxt, recortar) => `<div class="cl-up-prev">
      <button type="button" class="grande" aria-label="Ver en grande">${esPdf ? '<canvas></canvas><span class="pdf">PDF</span>' : `<img src="${esc(src)}" alt="Comprobante">`}</button>
      <div class="pie"><div class="t"><b>${esc(nombre)}</b><span>${sub}</span></div>
        ${recortar ? `<button type="button" class="recortar" title="Recortar o girar">${CL_SVG.recortar}<span>Recortar o girar</span></button>` : ''}
        <button type="button" class="quitar" aria-label="${quitarTxt}" title="${quitarTxt}">${CL_SVG.basura}</button></div>
    </div>`;
  const pdfPrimera = (src, cv, etq) => clPdfLib().then(lib => lib.getDocument(src).promise).then(doc => doc.getPage(1)).then(pg => {
    const vp = pg.getViewport({ scale:1 }), k = (box.clientWidth || 320) / vp.width, v2 = pg.getViewport({ scale:k * (window.devicePixelRatio || 1) });
    cv.width = v2.width; cv.height = v2.height; cv.style.width = '100%'; cv.style.height = 'auto'; if (etq) etq.style.display = 'none';
    return pg.render({ canvasContext:cv.getContext('2d'), viewport:v2 }).promise;
  }).catch(() => {});
  const elegir = () => {
    box.innerHTML = `<label class="cl-up">${ico('camera')}<span>Subir imagen o PDF</span><input type="file" accept="image/*,application/pdf" hidden></label>
      ${actual && actual.url ? '<button type="button" class="cl-link" style="padding:6px 0 0" data-volver>Mantener el comprobante actual</button>' : ''}`;
    box.querySelector('input').onchange = async e => {
      let f = e.target.files[0]; e.target.value = ''; if (!f) return;
      const esPdf = f.type === 'application/pdf' || /\.pdf$/i.test(f.name);
      if (!esPdf && !(f.type || '').startsWith('image/')) return toast('Solo se aceptan imágenes o PDF', true);
      if (f.size > 15 * 1024 * 1024) return toast('El archivo pasa de 15 MB', true);
      // foto: se recorta y se gira antes de quedar elegida
      if (!esPdf && typeof docPreparar === 'function'){ f = await docPreparar(f, { titulo:op.titulo || 'Comprobante' }); if (!f) return; }
      file = f; pintar();
    };
    const v = box.querySelector('[data-volver]'); if (v) v.onclick = () => { mostrarActual = true; pintar(); };
  };
  const pintar = () => {
    if (file){
      limpiar(); url = URL.createObjectURL(file);
      const esPdf = file.type === 'application/pdf' || /\.pdf$/i.test(file.name);
      const rec = !esPdf && typeof docReajustar === 'function';
      box.innerHTML = vista(url, esPdf, file.name, `${esPdf ? 'PDF' : 'Imagen'} · ${(file.size / 1048576).toFixed(1)} MB`, 'Quitar y elegir otro', rec);
      box.querySelector('.grande').onclick = () => clVisor([{ url, pdf:esPdf, titulo:file.name }]);
      if (rec) box.querySelector('.recortar').onclick = async () => { const f = await docReajustar(file, { titulo:op.titulo || 'Comprobante' }); if (f && f !== file){ file = f; pintar(); } };
      box.querySelector('.quitar').onclick = () => { limpiar(); file = null; pintar(); };
      if (esPdf) pdfPrimera(url, box.querySelector('canvas'), box.querySelector('.pdf'));
      return;
    }
    if (mostrarActual){
      box.innerHTML = vista(actual.url, actual.pdf, actual.nombre || 'Comprobante actual', 'Comprobante registrado', 'Reemplazar comprobante');
      box.querySelector('.grande').onclick = () => clVisor([{ url:actual.url, pdf:actual.pdf, titulo:actual.nombre || 'Comprobante' }]);
      box.querySelector('.quitar').onclick = () => { mostrarActual = false; pintar(); };
      if (actual.pdf) pdfPrimera(actual.url, box.querySelector('canvas'), box.querySelector('.pdf'));
      return;
    }
    elegir();
  };
  pintar();
  return () => file;
}

// ---------------------------------------------------------------- visor (fotos y PDF) con zoom
async function clPdfLib(){
  if (window.pdfjsLib) return window.pdfjsLib;
  await cargarScript('https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.min.js');
  window.pdfjsLib.GlobalWorkerOptions.workerSrc = 'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.worker.min.js';
  return window.pdfjsLib;
}
function clVisor(items, inicio = 0){
  let i = inicio, z = 1, pdf = null, tRender = null, natW = 0, natH = 0;
  const v = document.createElement('div'); v.className = 'cl-visor'; v.setAttribute('role', 'dialog'); v.setAttribute('aria-modal', 'true');
  v.innerHTML = `<div class="bar">
      <div class="tt"><b></b><span></span></div>
      <div class="zg"><button class="vb" data-z="-" aria-label="Alejar">${CL_SVG.menos}</button><button class="pct" data-z="0" aria-label="Volver al tamaño normal">100%</button><button class="vb" data-z="+" aria-label="Acercar">${CL_SVG.mas}</button></div>
      <a class="vb" data-dl target="_blank" rel="noopener" aria-label="Descargar" style="color:#fff">${CL_SVG.bajar}</a>
      <button class="cerrar" data-x aria-label="Cerrar">${CL_SVG.x}</button>
    </div>
    <div class="lienzo"></div>
    ${items.length > 1 ? `<button class="nav izq" data-n="-1" aria-label="Anterior">${CL_SVG.izq}</button><button class="nav der" data-n="1" aria-label="Siguiente">${CL_SVG.der}</button>` : ''}`;
  // entra a la pila de ventanas de la app: el botón "atrás" del teléfono cierra el visor y no la ficha
  document.body.appendChild(v); history.pushState({ dlg:1 }, ''); v._hist = true; S.dlgs = (S.dlgs || []).concat(v);
  const lz = v.querySelector('.lienzo'), pct = v.querySelector('.pct');
  const cerrar = () => { document.removeEventListener('keydown', tecla, true); cerrarDialogo(v); };
  const tecla = e => { if (!v.isConnected){ document.removeEventListener('keydown', tecla, true); return; }
    if (e.key === 'Escape'){ e.stopPropagation(); e.preventDefault(); cerrar(); }
    else if (e.key === 'ArrowRight' && items.length > 1) ir(1); else if (e.key === 'ArrowLeft' && items.length > 1) ir(-1);
    else if (e.key === '+' || e.key === '=') zoom(z * 1.25); else if (e.key === '-') zoom(z / 1.25); };
  document.addEventListener('keydown', tecla, true);
  const ajustarImg = () => { const img = lz.querySelector('img'); if (!img || !natW) return;
    const base = Math.min((lz.clientWidth - 32) / natW, (lz.clientHeight - 32) / natH, 1);
    img.style.width = Math.round(natW * base * z) + 'px'; };
  async function pintarPdf(){
    if (!pdf) return;
    const box = document.createElement('div'); box.className = 'pdfp';
    const n = Math.min(pdf.numPages, 30), dpr = window.devicePixelRatio || 1;
    for (let p = 1; p <= n; p++){
      const pg = await pdf.getPage(p), vp1 = pg.getViewport({ scale:1 });
      const base = Math.min((lz.clientWidth - 32) / vp1.width, 1.6), vp = pg.getViewport({ scale:base * z * dpr });
      const c = document.createElement('canvas'); c.width = vp.width; c.height = vp.height;
      c.style.width = Math.round(vp.width / dpr) + 'px'; c.style.height = Math.round(vp.height / dpr) + 'px';
      box.appendChild(c); if (p === 1){ lz.innerHTML = ''; lz.appendChild(box); }
      await pg.render({ canvasContext:c.getContext('2d'), viewport:vp }).promise;
    }
    if (pdf.numPages > n){ const m = document.createElement('div'); m.className = 'msg'; m.textContent = `Se muestran ${n} de ${pdf.numPages} páginas. Descárguelo para ver el resto.`; box.appendChild(m); }
  }
  function zoom(nz){ z = Math.min(4, Math.max(0.5, Math.round(nz * 100) / 100)); pct.textContent = Math.round(z * 100) + '%';
    if (pdf){ clearTimeout(tRender); tRender = setTimeout(pintarPdf, 180); } else ajustarImg(); }
  async function mostrar(){
    const it = items[i]; z = 1; pct.textContent = '100%'; pdf = null; natW = 0;
    v.querySelector('.tt b').textContent = it.titulo || 'Archivo';
    v.querySelector('.tt span').textContent = (items.length > 1 ? `${i + 1} de ${items.length} · ` : '') + (it.sub || '');
    const dl = v.querySelector('[data-dl]'); dl.href = it.url || '#'; dl.setAttribute('download', it.nombre || '');
    if (!it.url){ lz.innerHTML = '<div class="msg">No se pudo abrir el archivo. Revise su conexión.</div>'; return; }
    if (it.pdf){
      lz.innerHTML = '<div class="msg">Abriendo PDF…</div>';
      try { const lib = await clPdfLib(); pdf = await lib.getDocument(it.url).promise; if (items[i] === it) await pintarPdf(); }
      catch(e){ lz.innerHTML = `<div class="msg">No se pudo mostrar el PDF aquí.<br><a href="${esc(it.url)}" target="_blank" rel="noopener" style="color:#fff;text-decoration:underline">Abrirlo en otra pestaña</a></div>`; }
    } else {
      lz.innerHTML = `<img alt="${esc(it.titulo || 'Imagen')}" src="${esc(it.url)}">`;
      const img = lz.querySelector('img');
      img.onload = () => { natW = img.naturalWidth; natH = img.naturalHeight; ajustarImg(); };
      img.ondblclick = () => zoom(z > 1 ? 1 : 2);
    }
  }
  const ir = d => { i = (i + d + items.length) % items.length; mostrar(); };
  v.addEventListener('click', e => {
    if (e.target.closest('[data-x]')) return cerrar();
    const zb = e.target.closest('[data-z]'); if (zb) return zoom(zb.dataset.z === '+' ? z * 1.25 : zb.dataset.z === '-' ? z / 1.25 : 1);
    const nb = e.target.closest('[data-n]'); if (nb) return ir(+nb.dataset.n);
  });
  lz.addEventListener('wheel', e => { if (e.ctrlKey){ e.preventDefault(); zoom(e.deltaY < 0 ? z * 1.12 : z / 1.12); } }, { passive:false });
  // pellizco con dos dedos en el teléfono
  let d0 = 0, z0 = 1;
  lz.addEventListener('touchstart', e => { if (e.touches.length === 2){ d0 = Math.hypot(e.touches[0].clientX - e.touches[1].clientX, e.touches[0].clientY - e.touches[1].clientY); z0 = z; } }, { passive:true });
  lz.addEventListener('touchmove', e => { if (e.touches.length === 2 && d0){ e.preventDefault(); const d = Math.hypot(e.touches[0].clientX - e.touches[1].clientX, e.touches[0].clientY - e.touches[1].clientY); zoom(z0 * d / d0); } }, { passive:false });
  lz.addEventListener('touchend', () => { d0 = 0; });
  v.querySelector('[data-x]').focus();
  mostrar();
}

// ---------------------------------------------------------------- mapas
async function clMapas(st){
  const els = [...st.w.querySelectorAll('.cl-mapa[data-lat]')]; if (!els.length) return;
  let LF; try { LF = await rtLeaflet(); } catch(e){ els.forEach(el => { el.classList.add('sin'); el.textContent = 'No se pudo cargar el mapa'; }); return; }
  els.forEach(el => {
    if (!el.isConnected || el._mapa) return;
    const ll = [+el.dataset.lat, +el.dataset.lng];
    const m = LF.map(el, { zoomControl:false, dragging:false, scrollWheelZoom:false, doubleClickZoom:false, touchZoom:false, boxZoom:false, keyboard:false, tap:false }).setView(ll, 16);
    m.attributionControl.setPrefix(false);
    LF.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', { maxZoom:19, attribution:'© OpenStreetMap' }).addTo(m);
    LF.circleMarker(ll, { radius:9, color:'#fff', weight:3, fillColor:el.dataset.color || '#1877F2', fillOpacity:1 }).addTo(m);
    el._mapa = m; setTimeout(() => m.invalidateSize(), 250);
  });
}

// ---------------------------------------------------------------- teléfonos (varios números, uno principal)
function clTelsLista(c, tels){
  if (Array.isArray(tels)) return tels;
  // si la función de teléfonos aún no responde, se muestran los dos números guardados en la ficha
  return [c.telefono, c.telefono2].filter(Boolean).map((t, i) => { const p = Tel.parse(t) || { codigo:'504', numero:Tel.digitos(t) };
    return { id:null, pais:p.codigo === '504' ? 'HN' : 'XX', codigo:p.codigo, numero:p.numero, principal:i === 0, completo:Tel.valido(p.codigo, p.numero) }; });
}
function clTelefonosFila(st){
  const c = st.f.cliente, ts = st.tels || [], pri = ts.find(t => t.principal) || ts[0], otros = ts.length - (pri ? 1 : 0), edita = puedeEditarCliente();
  if (!pri) return `<div><div class="cl-lbl">Teléfono</div><div class="cl-telrow"><span class="cl-val">—</span>${edita ? '<button class="cl-mini" data-a="telefonos">Agregar</button>' : ''}</div></div>`;
  const pais = pri.codigo !== '504' ? `<div class="small muted">${esc(Tel.nombrePais(pri.codigo, pri.pais))}</div>` : '';
  const inc = pri.completo === false ? '<div class="small" style="color:var(--red);font-weight:600">Número incompleto, corríjalo</div>' : '';
  const lista = (otros > 0 || edita) ? `<button type="button" class="tel-btn lista" data-a="telefonos" aria-label="Ver los teléfonos del cliente" title="Teléfonos">${CL_SVG.tels}${otros > 0 ? `<i class="tel-n">${otros}</i>` : ''}</button>` : '';
  return `<div><div class="cl-lbl">Teléfono principal</div><div class="cl-telrow"><span class="cl-val">${esc(Tel.formato(pri.codigo, pri.numero))}${pais}${inc}</span><span class="tel-acc">${Tel.contacto(pri, c.nombre)}${lista}</span></div></div>`;
}
function dlgTelefonos(st){
  const edita = puedeEditarCliente(), c = st.f.cliente;
  const w = dialogo('<div id="tlBody"></div>');
  const pintar = () => {
    const ts = st.tels || [];
    w.querySelector('#tlBody').innerHTML = `<h3>Teléfonos</h3><div class="small muted" style="margin:-4px 0 10px">${esc(c.nombre)}</div>`
      + (ts.length ? `<div class="tl-lista">${ts.map(t => `<div class="tl-it${t.principal ? ' pri' : ''}">
          <div class="tl-top"><div><div class="tl-num">${esc(Tel.formato(t.codigo, t.numero))}</div>
            <div class="small muted">${esc(Tel.nombrePais(t.codigo, t.pais))}${t.principal ? ' · <b>Principal</b>' : ''}${t.completo === false ? ' · <span style="color:var(--red);font-weight:600">Incompleto</span>' : ''}</div></div>
            ${Tel.contacto(t, c.nombre)}</div>
          ${edita && t.id ? `<div class="tl-acc">${t.principal ? '' : `<button class="cl-link" data-t="pri" data-v="${t.id}">Hacer principal</button>`}<button class="cl-link" data-t="ed" data-v="${t.id}">Editar</button><button class="cl-link" style="color:var(--red)" data-t="del" data-v="${t.id}">Quitar</button></div>` : ''}
        </div>`).join('')}</div>` : '<div class="small muted" style="padding:6px 0 12px">Este cliente no tiene teléfonos registrados.</div>')
      + `<div class="btns">${edita ? '<button class="btn pri" data-t="add">Agregar número</button>' : ''}<button class="btn ghost" data-close>Cerrar</button></div>`;
  };
  pintar();
  w.addEventListener('click', e => {
    const b = e.target.closest('[data-t]'); if (!b) return;
    const k = b.dataset.t, id = +b.dataset.v, t = (st.tels || []).find(x => x.id === id);
    if (k === 'add') return dlgTelefono(st, null, pintar);
    if (k === 'ed' && t) return dlgTelefono(st, t, pintar);
    if (k === 'pri') return run(b, async () => { await rpc('cliente_telefono_principal', { p_id:id }); await clRefrescar(st); pintar(); toast('Teléfono principal actualizado'); });
    if (k === 'del' && t) return run(b, async () => {
      if (!confirm(`¿Quitar el número ${Tel.formato(t.codigo, t.numero)}?`)) return;
      await rpc('cliente_telefono_eliminar', { p_id:id }); await clRefrescar(st); pintar(); toast('Número quitado');
    });
  });
}
function dlgTelefono(st, tel, fin){
  // el selector de país solo aparece cuando el cliente ya tiene otro número (se fue a vivir al extranjero, por ejemplo)
  const otros = (st.tels || []).filter(t => !tel || t.id !== tel.id).length, conPais = otros > 0;
  const w = dialogo(`<h3>${tel ? 'Editar teléfono' : 'Nuevo teléfono'}</h3>
    ${conPais ? '' : '<div class="small muted" style="margin-bottom:4px">El primer número del cliente es de Honduras.</div>'}
    <label class="f">Número</label>${Tel.campo('tl', { conPais, iso:tel && tel.pais, codigo:tel && tel.codigo, numero:tel ? tel.numero : '' })}
    ${conPais ? `<label class="f" style="display:flex;gap:8px;align-items:center;margin-top:14px"><input type="checkbox" id="tlPri" ${!tel || tel.principal ? 'checked' : ''} ${tel && tel.principal ? 'disabled' : ''} style="width:auto"> Usar como principal</label>` : ''}
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="tlOk">Guardar</button></div>`);
  Tel.enlazar(w, 'tl');
  w.querySelector('#tlOk').onclick = b => run(b, async () => {
    const r = Tel.leer(w, 'tl'); if (!r.ok) return toast(r.error, true);
    const pri = w.querySelector('#tlPri');
    await rpc('cliente_telefono_guardar', { p_cliente:st.id, p_id:tel ? tel.id : null, p_pais:r.iso, p_codigo:r.codigo, p_numero:r.numero, p_principal:!!(pri && pri.checked) });
    await cerrarDialogo(w); await clRefrescar(st); if (fin) fin(); toast(tel ? 'Teléfono actualizado' : 'Teléfono agregado');
  });
}

// ---------------------------------------------------------------- diálogos
function dlgDatosCliente(st){
  const c = st.f.cliente;
  const w = dialogo(`<h3>Datos generales</h3>
    <label class="f">Nombre completo</label><input id="dNom" value="${esc(c.nombre || '')}">
    <div class="grid2">
      <div><label class="f">DNI</label><input id="dDni" value="${esc(c.dni || '')}" inputmode="numeric"></div>
      <div><label class="f">Fecha de nacimiento</label><input id="dNac" type="date" value="${esc(c.fecha_nacimiento || '')}"></div>
      <div><label class="f">Teléfonos</label><button type="button" class="btn ghost" id="dTels" style="width:100%">Administrar teléfonos (${st.tels.length})</button></div>
      <div><label class="f">Sexo</label><select id="dSexo"><option value="">—</option><option value="F" ${c.sexo === 'F' ? 'selected' : ''}>Femenino</option><option value="M" ${c.sexo === 'M' ? 'selected' : ''}>Masculino</option></select></div>
      <div><label class="f">Correo</label><input id="dCorreo" type="email" value="${esc(c.correo || '')}"></div>
      <div><label class="f">Referente (quien lo refirió)</label><input id="dRefN" value="${esc(c.referente_nombre || '')}"></div>
      <div><label class="f">Teléfono del referente</label><input id="dRefT" value="${esc(c.referente_telefono || '')}" inputmode="tel"></div>
    </div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="dOk">Guardar</button></div>`);
  const g = s => w.querySelector(s).value.trim();
  w.querySelector('#dTels').onclick = () => dlgTelefonos(st);
  w.querySelector('#dOk').onclick = b => run(b, async () => {
    if (!g('#dNom')) return toast('El nombre no puede quedar vacío', true);
    await rpc('cliente_guardar', { p_id:st.id, p_campos:{ nombre:g('#dNom'), dni:g('#dDni'), fecha_nacimiento:g('#dNac'), 
      sexo:g('#dSexo'), correo:g('#dCorreo'), referente_nombre:g('#dRefN'), referente_telefono:g('#dRefT') } });
    await cerrarDialogo(w); toast('Datos guardados'); await clRefrescar(st);
  });
}
function dlgPerfilCredito(st){
  // (22-dic-2026, Somar) "¿aquí no debería aparecer cargado el dato que tiene actualmente el cliente?": la tasa y las fechas
  // vienen llenas con lo mismo que muestra el perfil (las del último préstamo, si tiene; si no, las guardadas en el cliente)
  const c = st.f.cliente, u = clUltimoPrestamo(st), uf = u && (u.dias_pago || []).length;
  const fp = clFechasLeer(uf ? { fechas_pago:u.dias_pago.join(' y '), frecuencia_pago:u.frecuencia || '' } : c);
  const tasa0 = u && +u.tasa > 0 ? +u.tasa : c.tasa_aprobada ?? '';
  const w = dialogo(`<h3>Perfil de crédito</h3>
    <div class="grid2">
      <div><label class="f">Estado del cliente</label><select id="pActivo"><option value="true" ${c.activo !== false ? 'selected' : ''}>Activo</option><option value="false" ${c.activo === false ? 'selected' : ''}>Inactivo</option></select></div>
      <div><label class="f">Aprobación</label><select id="pAprob"><option value="">Sin definir</option>${['Precalificando', 'Aprobado', 'Bloqueado', 'Vetado'].map(x => `<option ${c.estado_credito === x ? 'selected' : ''}>${x}</option>`).join('')}</select></div>
    </div>
    <label class="f">Tasa aprobada por cuota (%)</label><input id="pTasa" type="number" step="0.01" min="0" value="${tasa0}">
    <div class="cl-fpago">
      <div class="cl-lbl" style="margin-bottom:2px">Fechas de pago</div>
      <label class="f">Frecuencia de pago</label><select id="pFrec"><option value="">Sin definir</option>${CL_FRECS.map(([k, t]) => `<option value="${k}" ${fp.frec === k ? 'selected' : ''}>${t}</option>`).join('')}</select>
      <div class="grid2" id="pDiasRow">
        <div id="pSemBox"><label class="f">Día de pago</label><select id="pSem"><option value="">Elija el día…</option>${CL_SEMANA.map(d => `<option ${fp.sem === d ? 'selected' : ''}>${d}</option>`).join('')}</select></div>
        <div id="pD1Box"><label class="f" id="pD1L">Primera fecha</label><input id="pD1" type="number" step="1" min="1" max="31" inputmode="numeric" placeholder="Ej.: 15" value="${fp.d1 || ''}"></div>
        <div id="pD2Box"><label class="f">Segunda fecha <span class="muted">(se calcula sola)</span></label><input id="pD2" readonly tabindex="-1" class="cl-calc" placeholder="—"></div>
      </div>
      <div class="small muted" id="pFechasTxt" style="margin-top:4px"></div>
    </div>
    <label class="f">Nota de crédito</label><textarea id="pNotaCr" rows="4">${esc(c.nota_credito || '')}</textarea>
    <label class="f">Notas</label><textarea id="pNotas" rows="3">${esc(c.notas || '')}</textarea>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="pOk">Guardar</button></div>`);
  const q = x => w.querySelector(x);
  const verFechas = () => {
    const f = q('#pFrec').value, d = parseInt(q('#pD1').value, 10), ok = d >= 1 && d <= 31;
    q('#pSemBox').style.display = f === 'semanal' ? '' : 'none';
    q('#pD1Box').style.display = f === 'quincenal' || f === 'mensual' ? '' : 'none';
    q('#pD2Box').style.display = f === 'quincenal' ? '' : 'none';
    q('#pDiasRow').style.display = f ? '' : 'none';
    q('#pD1L').textContent = f === 'quincenal' ? 'Primera fecha' : 'Día del mes';
    q('#pD1').max = f === 'quincenal' ? 30 : 31;
    q('#pD2').value = f === 'quincenal' && ok && d <= 30 ? clQuincena(d).find(x => x !== d) : '';
    const sem = q('#pSem').value;
    q('#pFechasTxt').textContent = f === 'quincenal' && ok && d <= 30 ? `Le pagan el ${clQuincena(d).join(' y el ')} de cada mes.`
      : f === 'mensual' && ok ? `Le pagan el ${d} de cada mes.` : f === 'semanal' && sem ? `Le pagan cada ${sem.toLowerCase()}.` : '';
  };
  q('#pFrec').onchange = verFechas; q('#pD1').oninput = verFechas; q('#pSem').onchange = verFechas; verFechas();
  q('#pOk').onclick = b => run(b, async () => {
    const f = q('#pFrec').value, d = parseInt(q('#pD1').value, 10), sem = q('#pSem').value;
    let fechas = null;
    if (f === 'semanal'){ if (!sem) return toast('Elija el día de la semana en que le pagan', true); fechas = sem; }
    if (f === 'quincenal'){ if (!(d >= 1 && d <= 30)) return toast('Escriba la primera fecha de pago (1 a 30)', true); fechas = clQuincena(d).join(' y '); }
    if (f === 'mensual'){ if (!(d >= 1 && d <= 31)) return toast('Escriba el día del mes en que le pagan (1 a 31)', true); fechas = String(d); }
    await rpc('cliente_guardar', { p_id:st.id, p_campos:{ tasa_aprobada:q('#pTasa').value.trim(), frecuencia_pago:f, fechas_pago:fechas ?? '', notas:q('#pNotas').value.trim(),
      activo:w.querySelector('#pActivo').value, estado_credito:w.querySelector('#pAprob').value, nota_credito:w.querySelector('#pNotaCr').value.trim() } });
    await cerrarDialogo(w); toast('Perfil guardado'); await clRefrescar(st);
  });
}
function dlgLimiteCliente(st){
  const w = dialogo(`<h3>Cambiar límite de crédito</h3>
    <div class="small muted">Límite actual: ${L(st.f.cliente.limite_credito)}</div>
    <label class="f">Nuevo límite</label><input id="lNuevo" type="number" step="100" min="0" value="${st.f.cliente.limite_credito || ''}">
    <label class="f">Motivo</label><input id="lMot" placeholder="Ej.: aumento por buen historial">
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="lOk">Guardar</button></div>`);
  w.querySelector('#lOk').onclick = b => run(b, async () => {
    const n = +w.querySelector('#lNuevo').value, mot = w.querySelector('#lMot').value.trim();
    if (!(n >= 0)) return toast('Escriba el nuevo límite', true);
    if (!mot) return toast('Escriba el motivo del cambio', true);
    await rpc('cliente_limite_guardar', { p_cliente_id:st.id, p_nuevo:n, p_motivo:mot });
    await cerrarDialogo(w); toast('Límite actualizado'); await clRefrescar(st);
  });
}
function dlgReferencia(st, id){
  const r = id ? (st.f.referencias || []).find(x => x.id === id) || {} : {};
  const w = dialogo(`<h3>${id ? 'Editar referencia' : 'Nueva referencia'}</h3>
    <label class="f">Nombre</label><input id="rNom" value="${esc(r.nombre || '')}">
    <div class="grid2">
      <div><label class="f">Parentesco</label><input id="rPar" list="clParentescos" value="${esc(r.parentesco || '')}" placeholder="Ej.: Hermana"></div>
      <div><label class="f">Celular</label><input id="rCel" value="${esc(r.celular || '')}" inputmode="tel"></div>
    </div>
    <datalist id="clParentescos">${['Esposo', 'Esposa', 'Padre', 'Madre', 'Hermano', 'Hermana', 'Hijo', 'Hija', 'Tío', 'Tía', 'Primo', 'Prima', 'Amigo', 'Amiga', 'Compañero de trabajo', 'Vecino'].map(x => `<option value="${x}">`).join('')}</datalist>
    <div class="btns">${id ? '<button class="btn bad ghost" id="rDel" style="margin-right:auto">Borrar</button>' : ''}<button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="rOk">Guardar</button></div>`);
  w.querySelector('#rOk').onclick = b => run(b, async () => {
    const nom = w.querySelector('#rNom').value.trim(); if (!nom) return toast('Escriba el nombre', true);
    await rpc('cliente_referencia_guardar', { p_cliente_id:st.id, p_id:id, p_nombre:nom, p_parentesco:w.querySelector('#rPar').value.trim(), p_celular:w.querySelector('#rCel').value.trim() });
    await cerrarDialogo(w); toast('Referencia guardada'); await clRefrescar(st);
  });
  const del = w.querySelector('#rDel'); if (del) del.onclick = b => run(b, async () => {
    if (!confirm('¿Borrar esta referencia?')) return;
    await rpc('cliente_referencia_borrar', { p_id:id }); await cerrarDialogo(w); toast('Referencia borrada'); await clRefrescar(st);
  });
}
function dlgDomicilio(st, tipo, cambio){
  const esT = tipo === 'trabajo', d = cambio ? {} : (clDom(st, tipo) || {});
  const nombre = esT ? 'trabajo' : 'domicilio';
  const titulo = cambio ? `Cambió de ${nombre}` : (clDom(st, tipo) ? `Editar ${nombre}` : `Agregar ${nombre}`);
  const w = dialogo(`<h3>${titulo}</h3>
    ${cambio ? `<div class="alert info" style="margin-bottom:8px">El ${nombre} actual pasará al historial.</div>` : ''}
    ${esT ? `<label class="f">Empresa</label><input id="oEmp" value="${esc(d.empresa || '')}">
      <div class="grid2"><div><label class="f">Cargo</label><input id="oCargo" value="${esc(d.cargo || '')}"></div>
      <div><label class="f">Fecha de ingreso</label><input id="oIng" type="date" value="${esc(d.fecha_ingreso || '')}"></div></div>` : ''}
    <label class="f">Dirección</label><input id="oDir" value="${esc(d.direccion || '')}" placeholder="Colonia, bloque, casa / nave">
    <div class="grid2">
      <div><label class="f">Colonia</label><input id="oCol" value="${esc(d.colonia || '')}"></div>
      <div><label class="f">Sector</label><input id="oSec" value="${esc(d.sector || '')}"></div>
      <div><label class="f">Ciudad</label><input id="oCiu" value="${esc(d.ciudad || '')}"></div>
      <div><label class="f">Departamento</label><input id="oDep" value="${esc(d.departamento || 'Cortés')}"></div>
    </div>
    <label class="f">Referencia para llegar</label><input id="oRef" value="${esc(d.referencia || '')}">
    ${cambio ? '<label class="f">Motivo del cambio</label><input id="oMot" placeholder="Ej.: se mudó / cambió de empleo">' : ''}
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="oOk">Guardar</button></div>`);
  const g = s => { const x = w.querySelector(s); return x ? x.value.trim() : ''; };
  w.querySelector('#oOk').onclick = b => run(b, async () => {
    if (esT && !g('#oEmp')) return toast('Escriba el nombre de la empresa', true);
    if (!esT && !g('#oDir') && !g('#oCol')) return toast('Escriba la dirección', true);
    await rpc('cliente_domicilio_guardar', { p_cliente_id:st.id, p_tipo:tipo, p_cambio:!!cambio, p_datos:{ empresa:g('#oEmp'), cargo:g('#oCargo'), fecha_ingreso:g('#oIng'),
      direccion:g('#oDir'), colonia:g('#oCol'), sector:g('#oSec'), ciudad:g('#oCiu'), departamento:g('#oDep'), referencia:g('#oRef'), motivo:g('#oMot') } });
    await cerrarDialogo(w); toast(cambio ? 'Cambio registrado; el anterior quedó en el historial' : 'Guardado'); await clRefrescar(st);
  });
}
async function dlgUbicacion(st, tipo){
  const d = clDom(st, tipo); if (!d) return toast('Primero registre la dirección', true);
  const w = dialogo(`<h3>Actualizar ubicación · ${tipo === 'trabajo' ? 'trabajo' : 'domicilio'}</h3>
    <div class="small muted" style="margin-bottom:8px">Toque el mapa o arrastre el punto.</div>
    <div id="ubMap" style="height:320px;border-radius:12px;overflow:hidden;border:1px solid var(--line)"></div>
    <div class="small muted" id="ubTxt" style="margin-top:6px"></div>
    <div class="btns"><button class="btn" id="ubGps">${CL_SVG.mira} Usar mi ubicación</button><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="ubOk">Guardar ubicación</button></div>`);
  let LF; try { LF = await rtLeaflet(); } catch(e){ w.querySelector('#ubMap').innerHTML = `<div class="empty">${esc(errMsg(e))}</div>`; return; }
  let pos = d.lat != null ? [+d.lat, +d.lng] : null;
  const m = LF.map(w.querySelector('#ubMap')).setView(pos || [15.5042, -88.025], pos ? 17 : 12);
  m.attributionControl.setPrefix(false);
  LF.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', { maxZoom:19, attribution:'© OpenStreetMap' }).addTo(m);
  let mk = null;
  const poner = ll => { pos = [ll[0], ll[1]];
    if (!mk){ mk = LF.marker(pos, { draggable:true }).addTo(m); mk.on('dragend', () => { const p = mk.getLatLng(); poner([p.lat, p.lng]); }); } else mk.setLatLng(pos);
    w.querySelector('#ubTxt').textContent = `Punto: ${pos[0].toFixed(6)}, ${pos[1].toFixed(6)}`; };
  if (pos) poner(pos);
  m.on('click', e => poner([e.latlng.lat, e.latlng.lng]));
  setTimeout(() => m.invalidateSize(), 250);
  w.querySelector('#ubGps').onclick = b => {
    if (!navigator.geolocation) return toast('Este teléfono no da la ubicación', true);
    b.disabled = true;
    navigator.geolocation.getCurrentPosition(p => { b.disabled = false; poner([p.coords.latitude, p.coords.longitude]); m.setView(pos, 18); },
      () => { b.disabled = false; toast('No se pudo obtener la ubicación. Revise el permiso del navegador.', true); }, { enableHighAccuracy:true, timeout:15000 });
  };
  w.querySelector('#ubOk').onclick = b => run(b, async () => {
    if (!pos) return toast('Marque el punto en el mapa', true);
    await rpc('cliente_ubicacion_actualizar', { p_domicilio_id:d.id, p_lat:pos[0], p_lng:pos[1] });
    await cerrarDialogo(w); toast('Ubicación actualizada'); await clRefrescar(st);
  });
}
async function dlgHistorial(st, tipo){
  const esT = tipo === 'trabajo';
  const w = dialogo(`<h3>Historial de ${esT ? 'trabajos' : 'domicilios'}</h3><div id="hBox" class="cl-hist">${Array.from({ length:2 }, () => `<div class="it">${clSk('12px', 12, 6)}<span style="flex:1">${clSk('70%', 14, 6, 1)}<div style="height:6px"></div>${clSk('50%', 11, 6, 1)}</span></div>`).join('')}</div>
    <div class="btns"><button class="btn pri" data-close>Cerrar</button></div>`);
  try {
    const hs = await rpc('cliente_domicilio_historial', { p_cliente_id:st.id, p_tipo:tipo }) || [];
    const box = w.querySelector('#hBox'); if (!box) return;
    const evH = clEventosHTML(st, tipo);
    box.innerHTML = evH + (evH ? `<h4 class="cl-hist-t">${esT ? 'Trabajos' : 'Direcciones'} (${hs.length})</h4>` : '') + (hs.length ? hs.map(h => {
      const lugar = [h.direccion, h.colonia, h.sector, h.ciudad].filter(Boolean).join(', ');
      return `<div class="it"><span class="pt${h.vigente ? ' act' : ''}"></span><div style="flex:1;min-width:0">
        <div style="display:flex;justify-content:space-between;gap:8px;flex-wrap:wrap"><b>${esc(esT ? (h.empresa || 'Empresa sin nombre') : (lugar || 'Sin dirección'))}</b><span class="cl-chip ${h.vigente ? 've' : 'gr'}">${h.vigente ? 'Actual' : 'Anterior'}</span></div>
        ${esT ? `<div class="small muted">${esc([h.cargo, lugar].filter(Boolean).join(' · ') || '—')}</div>` : h.referencia ? `<div class="small muted">${esc(h.referencia)}</div>` : ''}
        <div class="small muted" style="margin-top:4px">${h.vigente ? 'Desde ' + clF(h.desde) : `${clF(h.desde)} a ${clF(h.hasta)}`}${h.motivo_cambio ? ' · ' + esc(h.motivo_cambio) : ''}</div>
        <div class="small muted">Registrado ${clFH(h.creado_en)}</div>
        <div class="small muted">${h.n_fotos} ${+h.n_fotos === 1 ? 'foto' : 'fotos'}${esT ? ` · ${h.n_comprobantes} ${+h.n_comprobantes === 1 ? 'comprobante' : 'comprobantes'}` : ''}${h.ubicacion_en ? ' · ubicación del ' + clFH(h.ubicacion_en) : ''}</div>
      </div></div>`; }).join('') : '<div class="empty">Sin registros.</div>');
  } catch(e){ const box = w.querySelector('#hBox'); if (box) box.innerHTML = `<div class="alert err">${esc(errMsg(e))}</div>`; }
}
function dlgComprobante(st){
  const tr = clDom(st, 'trabajo'); if (!tr) return toast('Primero registre el trabajo del cliente', true);
  const w = dialogo(`<h3>Subir comprobante de ingreso</h3>
    <div class="small muted">Vigencia de un año.</div>
    <label class="f">Archivo</label><div id="cpArch"></div>
    <div class="grid2">
      <div><label class="f">Período</label><input id="cpPer" placeholder="Ej.: Noviembre 2026"></div>
      <div><label class="f">Monto del ingreso</label><input id="cpMon" type="number" step="0.01" min="0" inputmode="decimal"></div>
    </div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="cpOk">Subir</button></div>`);
  const archivo = clCampoArchivo(w.querySelector('#cpArch'), null, { titulo:'Comprobante de ingreso' });
  w.querySelector('#cpOk').onclick = b => run(b, async () => {
    const f = archivo(), monto = +w.querySelector('#cpMon').value;
    if (!f) return toast('Elija el archivo', true);
    if (!(monto > 0)) return toast('Escriba el monto del comprobante', true);
    await clSubirArchivo(st.id, 'comprobante', f, { domId:tr.id, monto, periodo:w.querySelector('#cpPer').value.trim() });
    await cerrarDialogo(w); toast('Comprobante guardado'); await clRefrescar(st);
  });
}
async function dlgNuevoPrestamo(clienteId, onOk, fechasPago){
  if (!CL.prod) CL.prod = await rpc('productos_credito_listar', {}).catch(() => []);
  const prod = CL.prod || [];
  const w = dialogo(`<h3>Nuevo préstamo</h3>
    <label class="f">Producto</label><select id="npProd">${prod.map(p => `<option value="${p.id}" data-mod="${p.modalidad}" data-frec="${p.frecuencia}" data-tasa="${p.tasa}">${esc(p.nombre)}</option>`).join('')}<option value="">Personalizado</option></select>
    <div class="grid2">
      <div><label class="f">Modalidad</label><select id="npMod"><option value="insoluto">Insoluto (cuotas en los días de pago)</option><option value="nivelado">Nivelado</option><option value="solo_interes">Solo interés</option></select></div>
      <div><label class="f">Frecuencia</label><select id="npFrec"><option value="semanal">Semanal</option><option value="quincenal">Quincenal</option><option value="mensual">Mensual</option></select></div>
      <div><label class="f">Monto</label><input id="npMonto" type="number" step="0.01" min="0"></div>
      <div><label class="f">Tasa por cuota (%)</label><input id="npTasa" type="number" step="0.01" min="0"></div>
      <div><label class="f">Plazo (número de cuotas)</label><input id="npPlazo" type="number" step="1" min="1"></div>
      <div><label class="f">Fecha de desembolso</label><input id="npFecha" type="date" value="${hoyHN()}"></div>
      <div id="npDiasBox"><label class="f">Días en que le pagan el salario${ii('Las cuotas caen en esos días. Si le pagan semanal, van los 15 y 30. Los meses se cuentan de 30 días.', 'Días de pago')}</label><input id="npDias" placeholder="Ej.: 15 y 30" value="${esc(fechasPago || '15 y 30')}"></div>
    </div>
    <div id="npDiasNota"></div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="npOk">Crear préstamo</button></div>`);
  const aplicarProd = () => { const o = w.querySelector('#npProd').selectedOptions[0]; if (!o || !o.value) return;
    w.querySelector('#npMod').value = o.dataset.mod; w.querySelector('#npFrec').value = o.dataset.frec; w.querySelector('#npTasa').value = o.dataset.tasa; };
  const verDias = () => { const ins = w.querySelector('#npMod').value === 'insoluto';
    w.querySelector('#npDiasBox').style.display = w.querySelector('#npDiasNota').style.display = ins ? '' : 'none';
    w.querySelector('#npDias').disabled = ['semanal'].includes(w.querySelector('#npFrec').value); };
  w.querySelector('#npProd').onchange = () => { aplicarProd(); verDias(); }; aplicarProd(); verDias();
  w.querySelector('#npMod').onchange = w.querySelector('#npFrec').onchange = verDias;
  w.querySelector('#npOk').onclick = b => run(b, async () => {
    const monto = +w.querySelector('#npMonto').value, tasa = +w.querySelector('#npTasa').value, plazo = +w.querySelector('#npPlazo').value;
    if (!(monto > 0) || !(tasa > 0) || !(plazo > 0)) return toast('Revise monto, tasa y plazo', true);
    const prodId = w.querySelector('#npProd').value || null, mod = w.querySelector('#npMod').value, frec = w.querySelector('#npFrec').value;
    const dias = (w.querySelector('#npDias').value.match(/\d+/g) || []).map(Number).filter(n => n >= 1 && n <= 31).slice(0, 2);
    if (mod === 'insoluto' && frec !== 'semanal' && !dias.length) return toast('Escriba los días en que le pagan (ej.: 15 y 30)', true);
    await rpc('prestamo_crear', { p_cliente_id:clienteId, p_modalidad:w.querySelector('#npMod').value, p_frecuencia:w.querySelector('#npFrec').value,
      p_monto:monto, p_tasa:tasa, p_plazo:plazo, p_fecha_desembolso:w.querySelector('#npFecha').value, p_producto_id:prodId,
      p_dias_pago: mod === 'insoluto' ? (frec === 'semanal' ? [15, 30] : dias) : null });
    await cerrarDialogo(w); toast('Préstamo creado'); await onOk();
  });
}

// ---------------------------------------------------------------- pagos (registrar, editar, anular, conciliar)
function dlgPago(st, abonoId){
  const p = st.f.prestamos[st.sel]; if (!p) return;
  const a = abonoId ? (p.abonos || []).find(x => x.id === abonoId) : null;
  if (abonoId && !a) return;
  const hoy = hoyHN(), edit = !!a, pideMotivo = edit && a.conciliado;
  const w = dialogo(`<h3>${edit ? 'Editar pago' : 'Registrar pago'} · ${clCodigo(p)}</h3>
    <div class="small muted">${esc(clTipoPr(p))} · Orden: mora, interés, capital</div>
    ${edit && a.conciliado ? '<div class="alert info" style="margin-top:8px">Pago conciliado: el motivo es obligatorio.</div>' : ''}
    <div class="grid2">
      <div><label class="f">Fecha del pago</label><input id="pgF" type="date" max="${hoy}" min="${esc(p.fecha_desembolso)}" value="${edit ? esc(a.fecha) : hoy}"></div>
      <div><label class="f">Monto que pagó el cliente</label><input id="pgM" type="number" step="0.01" min="0" inputmode="decimal" placeholder="Escriba el monto" value="${edit ? esc(a.monto) : ''}">
        ${edit ? '' : '<button type="button" class="cl-cancel" id="pgCan" hidden></button>'}</div>
      <div><label class="f">Banco o caja</label><select id="pgB"><option value="">Elija…</option>${CL_BANCOS.map(b => `<option${edit && a.banco === b ? ' selected' : ''}>${b}</option>`).join('')}</select></div>
      <div><label class="f">Descripción</label><input id="pgD" placeholder="Referencia, número de depósito…" value="${edit ? esc(a.descripcion || '') : ''}"></div>
    </div>
    <label class="f">Comprobante</label>
    <div id="pgC"></div>
    ${pideMotivo ? '<label class="f">Motivo del cambio</label><input id="pgMot" placeholder="Obligatorio en pagos conciliados">' : edit ? '<label class="f">Motivo del cambio (opcional)</label><input id="pgMot">' : ''}
    <div class="small" id="pgSug" style="margin-top:8px"></div>
    <div id="pgPrev" style="margin-top:8px"></div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="pgOk">${edit ? 'Guardar cambios' : 'Registrar pago'}</button></div>`);
  const q = s => w.querySelector(s);
  // la vista previa parte del estado actual sin este pago (si se está editando, se descuenta el pago original)
  const base = edit ? null : p;
  // cancelación total: capital + mora + intereses vencidos + interés de los días corridos del período (lo calcula la base)
  let canc = null, cancOn = false, cancReq = 0;
  const cancTxt = c => [`Capital ${clL2(c.capital)}`, +c.interes_vencido ? `intereses vencidos ${clL2(c.interes_vencido)}` : '',
    c.dias_periodo ? `intereses del período ${clL2(c.interes_periodo)} (${c.dias} de ${c.dias_periodo} días)` : '', +c.mora ? `mora ${clL2(c.mora)}` : ''].filter(Boolean).join(' + ');
  const cargarCanc = async () => {
    const bt = q('#pgCan'); if (!bt) return;
    const f = q('#pgF').value || hoy, n = ++cancReq;
    try { const c = await rpc('prestamo_cancelacion', { p_prestamo_id:p.id, p_fecha:f }); if (n !== cancReq || !w.isConnected) return;
      canc = c && +c.total > 0 ? c : null;
      if (cancOn && canc) q('#pgM').value = (+canc.total).toFixed(2); else if (cancOn) cancOn = false;
    } catch(e){ if (n === cancReq) canc = null; }
    pintarCanc(); previa();
  };
  const pintarCanc = () => {
    const bt = q('#pgCan'); if (!bt) return;
    bt.hidden = !canc; if (!canc) return;
    const f = q('#pgF').value || hoy;
    if (canc.ultimo_pago && f < canc.ultimo_pago){
      if (cancOn){ cancOn = false; }
      bt.classList.remove('on'); bt.disabled = true;
      bt.innerHTML = `<b>Cancelación total</b><span>Para cancelar, la fecha del pago debe ser desde el ${clF(canc.ultimo_pago)} (último pago registrado).</span>`;
      return;
    }
    bt.disabled = false;
    bt.classList.toggle('on', cancOn);
    bt.innerHTML = `<b>${cancOn ? 'Cancelación total aplicada' : 'Cancelación total'} · ${clL2(canc.total)}</b><span>${esc(cancTxt(canc))}</span>`;
  };
  const previa = () => {
    const f = q('#pgF').value || hoy, m = +q('#pgM').value || 0;
    if (cancOn && canc){
      q('#pgSug').innerHTML = '';
      q('#pgPrev').innerHTML = `<div class="cl-aviso ve">${CL_SVG.ok}<span><b>Con este pago el préstamo queda cancelado.</b> ${esc(cancTxt(canc))}. Las cuotas que aún no vencen no cobran interés.</span></div>`;
      return;
    }
    if (!edit){ const ad = clParaAlDia(p, f), prox = clPlan(p).filas.find(x => !x.pagada);
      q('#pgSug').innerHTML = ad > 0 ? `A esa fecha debe <b>${clL2(ad)}</b> para quedar al día.` : prox ? `Está al día. Próxima cuota: ${clF(prox.fecha)} por ${clL2(prox.pend)}.` : ''; }
    if (!base || !(m > 0)){ q('#pgPrev').innerHTML = edit ? '' : ''; return; }
    const r = clRepartir(base, f, m);
    q('#pgPrev').innerHTML = `<div class="cl-lbl" style="margin-bottom:4px">Así se aplicaría</div><div class="cl-tabla"><table style="min-width:420px"><thead><tr><th>Cuota</th><th class="n">Capital</th><th class="n">Interés</th><th class="n">Mora</th><th>Queda</th></tr></thead><tbody>
      ${r.filas.map(x => x.abonoCapital ? `<tr><td><b>Abono a capital</b></td><td class="n fuerte">${clL2(x.capital)}</td><td class="n">—</td><td class="n">—</td><td><span class="small muted">${p.modalidad !== 'solo_interes' ? 'Reduce el plazo' : 'Baja el interés'}</span></td></tr>` : `<tr><td>#${x.n}${x.dias ? ` <span class="small muted">(${x.dias} d)</span>` : ''}</td><td class="n">${clL2(x.capital)}</td><td class="n">${clL2(x.interes)}</td><td class="n">${x.mora ? clL2(x.mora) : '—'}</td><td><span class="cl-chip ${x.completa ? 've' : 'am'}">${x.completa ? 'Pagada' : 'Parcial'}</span></td></tr>`).join('')}
      </tbody></table></div>${r.sobra > 0 ? `<div class="cl-aviso am" style="margin-top:6px">${CL_SVG.alerta}<span>Saldo a favor: ${clL2(r.sobra)}</span></div>` : ''}
      ${f < (p.abonos || []).filter(x => !x.anulado).map(x => x.fecha).sort().pop() ? '' : ''}`;
  };
  ['#pgF', '#pgM'].forEach(s => q(s).addEventListener('input', previa)); previa();
  if (!edit){
    q('#pgF').addEventListener('change', cargarCanc);
    q('#pgM').addEventListener('input', () => { if (cancOn && canc && Math.abs(+q('#pgM').value - +canc.total) > 0.005){ cancOn = false; pintarCanc(); previa(); } });
    q('#pgCan').onclick = () => { if (!canc) return; cancOn = !cancOn; if (cancOn) q('#pgM').value = (+canc.total).toFixed(2); pintarCanc(); previa(); };
    cargarCanc();
  }
  const archivo = clCampoArchivo(q('#pgC'), edit && a.comprobante_path ? { url:clUrl(a.comprobante_path), pdf:(a.comprobante_mime || '').includes('pdf') || /\.pdf$/i.test(a.comprobante_path), nombre:'Comprobante actual' } : null, { titulo:'Comprobante del pago' });
  q('#pgOk').onclick = b => run(b, async () => {
    const m = +q('#pgM').value, f = q('#pgF').value, banco = q('#pgB').value, file = archivo();
    if (!f) return toast('Escriba la fecha del pago', true);
    if (!(m > 0)) return toast('Escriba el monto que pagó el cliente', true);
    if (!banco) return toast('Elija el banco o caja', true);
    if (!edit && !file) return toast('Suba el comprobante del pago', true);
    const mot = q('#pgMot') ? q('#pgMot').value.trim() : '';
    if (pideMotivo && !mot) return toast('Escriba el motivo del cambio', true);
    const ubic = edit ? null : gpsMomento();
    const comp = file ? await clSubirStorage(st.id, 'pago', file) : null;
    const r = edit
      ? await rpc('prestamo_abono_editar', { p_abono_id:a.id, p_fecha:f, p_monto:m, p_banco:banco, p_descripcion:q('#pgD').value.trim() || null, p_motivo:mot || null, p_comprobante_path:comp?.path || null, p_comprobante_mime:comp?.mime || null })
      : await rpc('prestamo_pago_registrar', { p_prestamo_id:p.id, p_fecha:f, p_monto:m, p_banco:banco, p_descripcion:q('#pgD').value.trim() || null, p_comprobante_path:comp.path, p_comprobante_mime:comp.mime, p_cancelacion:!!(cancOn && canc) });
    if (!edit && r?.id) guardarUbicMomento('pago', r.id, ubic);
    await cerrarDialogo(w);
    toast((edit ? 'Pago actualizado' : r && r.cancelado ? 'Pago registrado. El préstamo quedó cancelado' : 'Pago registrado') + (r && +r.excedente > 0 ? `. Quedó ${clL2(r.excedente)} a favor del cliente` : ''));
    await clRefrescar(st);
  });
}
function dlgAnularAbono(st, id){
  const p = st.f.prestamos[st.sel], a = (p?.abonos || []).find(x => x.id === id); if (!a) return;
  const w = dialogo(`<h3>Anular pago</h3>
    <div>Pago del ${clF(a.fecha)} por <b>${clL2(a.monto)}</b> (${esc(a.banco || '—')}${a.descripcion ? ', ' + esc(a.descripcion) : ''}), aplicado a ${clCuotasTxt(a)}.</div>
    <div class="small muted" style="margin-top:6px">Quedará registrado como anulado.</div>
    ${a.conciliado ? '<div class="alert info" style="margin-top:8px">Pago conciliado.</div>' : ''}
    <label class="f">Motivo</label><input id="anM" placeholder="Ej.: el depósito nunca llegó al banco">
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn bad" id="anOk">Anular pago</button></div>`);
  w.querySelector('#anOk').onclick = b => run(b, async () => {
    const m = w.querySelector('#anM').value.trim(); if (!m) return toast('Escriba el motivo', true);
    await rpc('prestamo_abono_anular', { p_abono_id:a.id, p_motivo:m });
    await cerrarDialogo(w); toast('Pago anulado'); await clRefrescar(st);
  });
}
async function clConciliar(st, id){
  const p = st.f.prestamos[st.sel], a = (p?.abonos || []).find(x => x.id === id); if (!a) return;
  await rpc('prestamo_abono_conciliar', { p_abono_id:a.id, p_conciliado:!a.conciliado });
  toast(a.conciliado ? 'Se quitó la marca de conciliado' : 'Pago marcado como conciliado'); await clRefrescar(st);
}
function clVerAbono(st, id){
  const p = st.f.prestamos[st.sel], a = (p?.abonos || []).find(x => x.id === id); if (!a || !a.comprobante_path) return;
  clVisor([{ url:clUrl(a.comprobante_path), pdf:(a.comprobante_mime || '').includes('pdf') || /\.pdf$/i.test(a.comprobante_path),
    titulo:`Comprobante de pago · ${clCodigo(p)}`, sub:`${clF(a.fecha)} · ${clL2(a.monto)} · ${a.banco}${a.descripcion ? ' · ' + a.descripcion : ''}` }]);
}
function clVerDesembolso(st){
  const p = st.f.prestamos[st.sel]; if (!p || !p.desembolso_comprobante_path) return;
  const u = clUrl(p.desembolso_comprobante_path); if (!u) return toast('No se pudo abrir el comprobante. Intenta de nuevo.', true);
  clVisor([{ url:u, pdf:(p.desembolso_comprobante_mime || '').includes('pdf') || /\.pdf$/i.test(p.desembolso_comprobante_path),
    titulo:`Comprobante del desembolso · ${clCodigo(p)}`, sub:[clF(p.fecha_desembolso), L(p.monto), p.desembolso_banco].filter(Boolean).join(' · ') }]);
}
const clPuedeDesembolso = st => (typeof rol === 'function' && ['admin', 'asesor', 'analista'].includes(rol())) || !!(st.f && st.f.gerencia);
// Desembolso por transferencia que se hizo sin comprobante: subirlo después (y el banco si falta)
function dlgSubirDesembolso(st){
  const p = st.f.prestamos[st.sel]; if (!p || !p.solicitud_id) return;
  let archivo = null;
  const w = dialogo(`<h3>Comprobante del desembolso</h3>
    <div class="small muted">${clCodigo(p)} · ${clF(p.fecha_desembolso)} · ${L(p.monto)}</div>
    ${p.desembolso_banco ? `<div class="small">Banco: <b>${esc(p.desembolso_banco)}</b></div>`
      : `<label class="f">Banco de donde salió la transferencia</label><select id="sdBanco"><option value="">Elija el banco</option>${DS_BANCOS.map(b => `<option>${esc(b)}</option>`).join('')}</select>`}
    <label class="f">Comprobante de la transferencia</label>
    <button type="button" class="btn ghost" id="sdArch">Elegir imagen o PDF</button>
    <div class="small muted" id="sdNom">Ningún archivo elegido</div>
    <div class="small muted">También queda en caja, en el movimiento del desembolso.</div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="sdOk">Guardar</button></div>`);
  w.querySelector('#sdArch').onclick = async () => { let f = (await clElegir('image/*,application/pdf'))[0]; if (!f) return;
    if (typeof docPreparar === 'function'){ f = await docPreparar(f, { titulo:'Comprobante del desembolso' }); if (!f) return; }
    archivo = f; w.querySelector('#sdNom').textContent = f.name; };
  w.querySelector('#sdOk').onclick = b => run(b, async () => {
    const banco = p.desembolso_banco || w.querySelector('#sdBanco').value;
    if (!banco) return toast('Elija el banco de donde salió la transferencia', true);
    if (!archivo) return toast('Elija el comprobante de la transferencia', true);
    const c = await dsSubir({ id:p.solicitud_id }, archivo);
    await rpc('desembolso_comprobante_completar', { p_sid:p.solicitud_id, p_banco:banco, p_comprobante_path:c.path, p_comprobante_mime:c.mime });
    await cerrarDialogo(w); toast('Comprobante del desembolso guardado'); await clRefrescar(st);
  });
}
// Detalle de un pago: cuotas que cubre y cómo se repartió, quién lo posteó y cuándo
function dlgDetalleAbono(st, id){
  const p = st.f.prestamos[st.sel], a = (p?.abonos || []).find(x => x.id === id); if (!a) return;
  const ex = (st.ex && st.ex.abonos && st.ex.abonos[String(id)]) || {}, det = ex.detalle || [];
  const fila = (l, x) => `<div><div class="cl-lbl">${l}</div><div class="cl-val">${x}</div></div>`;
  const aud = [
    ['Posteado por', `${esc(clAbonoYit(a) ? 'Reporte de YIT' : ex.por || 'Carga inicial del sistema')} · ${clFH(ex.creado_en)}`],
    a.editado_en && !clAbonoYit(a) ? ['Editado por', `${esc(ex.editado_por || '—')} · ${clFH(a.editado_en)}`] : null,
    a.conciliado && !clAbonoYit(a) ? ['Conciliado por', `${esc(ex.conciliado_por || '—')} · ${clFH(ex.conciliado_en)}`] : null,
    a.anulado ? ['Anulado por', `${esc(ex.anulado_por || '—')} · ${clFH(a.anulado_en)}${a.motivo_anulacion ? ' · ' + esc(a.motivo_anulacion) : ''}`] : null,
    st.ubic?.['pago:' + a.id] ? ['Ubicación al registrarlo', ubicMomentoHTML(st.ubic['pago:' + a.id])] : null
  ].filter(Boolean);
  const yit = clAbonoYit(a);
  const est = a.anulado ? '<span class="cl-chip ro">Anulado</span>' : yit ? `<span class="cl-chip az">Desde YIT</span>${ii(CL_YIT_INFO, 'Pago desde YIT')}` : a.conciliado ? '<span class="cl-chip ve">Conciliado</span>' : '<span class="cl-chip gr">Sin conciliar</span>';
  const w = dialogo(`<h3>Detalle del pago · ${clCodigo(p)}</h3>
    <div class="cl-dp-tot"><b>${clL2(a.monto)}</b>${est}</div>
    <div class="cl-2" style="margin-top:10px">${fila('Fecha del pago', clF(a.fecha))}${fila('Banco o caja', esc(a.banco || '—'))}</div>
    ${a.descripcion ? `<div style="margin-top:10px">${fila('Descripción', esc(a.descripcion))}</div>` : ''}
    <div class="cl-lbl" style="margin:14px 0 4px">Cuotas que cubre y cómo se aplicó</div>
    ${det.length ? `<div class="cl-dp-ls">${det.map(g => {
        const atr = g.cuota == null ? `<span class="small muted">${p.modalidad !== 'solo_interes' ? 'Reduce el plazo' : 'Baja el interés'}</span>`
          : +g.dias_tarde > 0 ? `<span class="cl-chip ${+g.dias_tarde > 3 ? 'am' : 'gr'}">${g.dias_tarde} ${+g.dias_tarde === 1 ? 'día' : 'días'} tarde</span>` : '<span class="cl-chip ve">A tiempo</span>';
        return `<div class="cl-dp-it">
          <div class="hd"><b>${g.cuota == null ? 'Abono a capital' : `Cuota #${g.cuota}`}</b>${g.cuota != null ? `<span class="small muted">vencía ${clF(g.fecha_cuota)}</span>` : ''}<span class="tot">${clL2(g.total ?? g.capital)}</span></div>
          <div class="rp"><span><i>Mora</i>${+g.mora ? clL2(g.mora) : '—'}</span><span><i>Interés</i>${+g.interes ? clL2(g.interes) : '—'}</span><span><i>Capital</i>${+g.capital ? clL2(g.capital) : '—'}</span></div>
          <div>${atr}</div></div>`; }).join('')}</div>` : '<div class="small muted">Sin detalle de cuotas.</div>'}
    ${+a.excedente ? `<div class="cl-aviso am" style="margin-top:8px">${CL_SVG.alerta}<span>Quedó a favor del cliente: <b>${clL2(a.excedente)}</b></span></div>` : ''}
    <div class="cl-lbl" style="margin:14px 0 4px">Registro</div>
    <div class="cl-datos">${aud.map(([l, x]) => fila(l, x)).join('')}</div>
    <div class="btns">${a.comprobante_path ? '<button class="btn" id="dpComp">Ver comprobante</button>' : ''}<button class="btn pri" data-close>Cerrar</button></div>`);
  const bc = w.querySelector('#dpComp'); if (bc) bc.onclick = () => clVerAbono(st, id);
}
async function clCompletar(st){
  const r = await rpc('cliente_completar_desde_solicitud', { p_cliente_id:st.id });
  if (!r || !r.encontrada) return toast('No se encontró una solicitud de este cliente en VerifyCredit ni en los históricos', true);
  toast(`Se completó lo que estaba vacío con ${[r.solicitudes ? 'sus solicitudes' : '', r.historicos ? 'los históricos de otros sistemas' : ''].filter(Boolean).join(' y ')}`);
  await clRefrescar(st);
}

// ---------------------------------------------------------------- descargar plan de pago y pagos (PDF / imagen, sin totales)
async function clExportar(st, kind, fmt){
  const p = st.f.prestamos[st.sel], c = st.f.cliente; if (!p) return;
  const plan = clPlan(p);
  let titulo, cab, filas;
  if (kind === 'plan'){
    titulo = 'Plan de pago';
    if (plan.completo){ cab = ['#', 'Fecha', 'Días de atraso', plan.solo ? 'Saldo de capital' : 'Capital', 'Interés', 'Mora', ...(plan.solo ? [] : ['Total']), 'Balance'];
      filas = plan.filas.map(f => [f.n, clF(f.fecha), f.dias, clL2(f.cap), clL2(f.int), f.mora ? clL2(f.mora) : '—', ...(plan.solo ? [] : [clL2(f.total)]), clL2(f.bal)]); }
    else if (plan.yit){ cab = ['#', 'Fecha', 'Capital pend.', 'Interés pend.', 'Mora', 'Días vencida'];
      filas = plan.filas.map((f, i) => [i + 1, clF(f.fecha), clL2(f.cap), clL2(f.int), f.mora ? clL2(f.mora) : '—', f.dias]); }
    else { cab = ['#', 'Fecha', 'Capital', 'Interés', 'Mora', 'Cuota', 'Pendiente', 'Saldo capital', 'Estado'];
      filas = plan.filas.map(f => [f.n, clF(f.fecha), clL2(f.cap), clL2(f.int), f.mora ? clL2(f.mora) : '—', clL2(f.cuota), f.pend <= 0.005 ? 'Sin saldo' : clL2(f.pend), clL2(f.saldo), f.est]); }
  } else {
    titulo = 'Pagos realizados';
    if (p.yit_plan_completo){ cab = ['#', 'Documento', 'Fecha', 'Tipo', 'Valor'];
      filas = (p.yit_pagos || []).map(g => [g.yit_id, g.documento || '—', clF(g.fecha), g.es_desembolso ? 'Desembolso' : 'Pago', clL2(g.valor)]); }
    else {
    cab = ['Fecha', 'Cuotas', 'Descripción', 'Capital', 'Interés', 'Mora', 'Total', 'Días tarde', 'Banco'];
    filas = (p.abonos || []).filter(a => !a.anulado).map(a => [clFc(a.fecha), clCuotasTxt(a), a.descripcion || '—', clL2(a.capital), clL2(a.interes), +a.mora ? clL2(a.mora) : '—', clL2(a.monto), +a.dias_tarde > 0 ? a.dias_tarde : 'A tiempo', a.banco || '—']);
    }
  }
  if (!filas.length) return toast('No hay filas para descargar', true);
  const num = h => /Capital|Interés|Mora|Cuota|Saldo|Total|Pendiente|Balance|Valor/.test(h);
  const hoja = document.createElement('div'); hoja.className = 'cl-hoja';
  hoja.innerHTML = `<div class="enc"><div><h1>${titulo}</h1><div style="color:#5B6B82;margin-top:2px">${clCodigo(p)} · ${esc(clTipoPr(p))}</div></div>
      ${typeof LOGO_MP !== 'undefined' ? `<img src="${LOGO_MP}" alt="">` : ''}</div>
    <div class="meta">
      <div><span>Cliente</span>${esc(c.nombre)}</div><div><span>DNI</span>${esc(c.dni || '—')}</div><div><span>Teléfono</span>${esc(c.telefono || '—')}</div>
      <div><span>Monto</span>${L(p.monto)}</div><div><span>Desembolso</span>${clF(p.fecha_desembolso)}</div>
      <div><span>${plan.yit ? 'Saldo capital' : 'Tasa / plazo'}</span>${plan.yit ? clL2(p.saldo_capital) : `${(+p.tasa).toLocaleString('es-HN')}% · ${p.plazo} cuotas`}</div>
    </div>
    <table><thead><tr>${cab.map(h => `<th${num(h) ? ' class="n"' : ''}>${h}</th>`).join('')}</tr></thead>
      <tbody>${filas.map(r => `<tr>${r.map((x, i) => `<td${num(cab[i]) ? ' class="n"' : ''}>${esc(x)}</td>`).join('')}</tr>`).join('')}</tbody></table>
    <div class="pie">${plan.completo ? `Copiado de YIT (${esc(p.yit_tipo || '')}). ` : plan.yit && kind === 'plan' ? 'Préstamo importado de YIT: se listan las cuotas vencidas a la fecha de importación. ' : ''}Generado el ${clF(hoyHN())} desde VerifyCredit.</div>`;
  document.body.appendChild(hoja);
  try {
    await cargarScript('https://cdnjs.cloudflare.com/ajax/libs/html2canvas/1.4.1/html2canvas.min.js');
    const canvas = await html2canvas(hoja, { scale:2, backgroundColor:'#ffffff', useCORS:true });
    const nombre = `${titulo} ${clCodigo(p)} - ${c.nombre}`.replace(/[^\p{L}\p{N} ._-]/gu, '').trim();
    if (fmt === 'img'){
      const blob = await new Promise(r => canvas.toBlob(r, 'image/png'));
      clBajar(blob, nombre + '.png'); toast('Imagen descargada');
    } else {
      await cargarScript('https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js');
      const pdf = new jspdf.jsPDF({ unit:'pt', format:'letter', orientation:'portrait' });
      const W = 612, H = 792, k = W / canvas.width, altoPag = Math.floor(H / k);
      for (let y = 0, n = 0; y < canvas.height; y += altoPag, n++){
        const h = Math.min(altoPag, canvas.height - y), pc = document.createElement('canvas');
        pc.width = canvas.width; pc.height = h; pc.getContext('2d').drawImage(canvas, 0, y, canvas.width, h, 0, 0, canvas.width, h);
        if (n) pdf.addPage();
        pdf.addImage(pc.toDataURL('image/jpeg', 0.92), 'JPEG', 0, 0, W, h * k);
      }
      clBajar(pdf.output('blob'), nombre + '.pdf'); toast('PDF descargado');
    }
  } finally { hoja.remove(); }
}
function clBajar(blob, nombre){
  const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = nombre;
  document.body.appendChild(a); a.click(); setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 3000);
}
