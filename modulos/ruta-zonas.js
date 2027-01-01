// =====================================================================================================
// VerifyCredit · Cobro · Mi ruta: agregar clientes por zona y ordenar por cercanía (6-dic-2026)
// Archivo propio. Pedido de Somar: que sea fácil armar la ruta del día según las zonas y en orden de cercanía;
// que el gestor pueda elegir un sector y agregar todos sus clientes a la ruta del día.
//   - rtZonaAgregarDlg(ids): pantalla "Agregar por zona". Se eligen uno o varios sectores (o una ciudad entera, o la parte
//     de una ciudad fuera de los sectores); todos los clientes que cumplen el filtro quedan marcados y se pueden desmarcar
//     en la lista o tocando su punto en el mapa. Incluye a los clientes sin coordenadas cuyo sector escrito coincide con
//     el nombre de la zona (se agregan al final de la ruta y se les puede agregar la ubicación ahí mismo).
//   - Al agregar se ordena por cercanía: "después de la última parada" (respeta el orden que ya tenía la ruta) o
//     "reordenar toda la ruta desde mi ubicación".
//   - rtAutoInsertar(antes): al agregar desde la ficha o desde "Sugerir paradas", cada parada nueva entra en el lugar
//     de la ruta donde menos alarga el recorrido (sin mover las demás).
// Usa las funciones de Rutas de cobro del index (RT, rtCargar, rtPunto, rtPuntoCli, rtZonas, rtZonaDe, rtZonaColor,
// rtSector, rtLugar, rtOptimizar, rtLargo, rtLeaflet, rtUbicDlg, rtZonasCargar, pintarRuta) y comunes (CB, cbCargar,
// cbTitulo, cbL, cbSum, cbDias, cbHoy, rfL0, rfFd, distKm, fKm, miUbicacion, norm, dialogo, cerrarDialogo, run, rpc,
// toast, esc, ico, S).
// =====================================================================================================

const RZ = { sel: new Set(), excl: new Set(), f: 'mora', sinVis: false, desde: 'ult', o: null, q: '', w: null, map: null, capa: null, zcapa: null, encuadre: '' };
const RZ_FILTROS = [['mora', 'En mora'], ['30', '30+ días'], ['60', '60+ días'], ['90', '90+ días'], ['todos', 'Toda la cartera']];

const rzAbierta = p => p.estado === 'pendiente' || p.estado === 'llegue';
const rzPt = p => rtPunto(p.k, p.tipo);

// ----------------------------------------------------------------- orden por cercanía al agregar
// Arma el orden final y lo guarda: cerradas primero, luego las que están "en el lugar", luego las pendientes con
// coordenadas en el orden calculado y al final las que no tienen coordenadas.
async function rzGuardarOrden(cerr, llegue, conOrden, sin){
  const ids = [...cerr, ...llegue, ...conOrden, ...sin].map(p => p.id);
  await rpc('cobro_ruta_ordenar', { p_ids: ids });
}
function rzPartes(){
  const ps = RT.d?.ruta?.paradas || [];
  return { ps, cerr: ps.filter(p => !rzAbierta(p)), llegue: ps.filter(p => p.estado === 'llegue'), pend: ps.filter(p => p.estado === 'pendiente') };
}
// Lugar donde una parada nueva alarga menos el recorrido
function rzMejorLugar(seq, o, x){
  let bi = seq.length, bd = Infinity;
  for (let i = 0; i <= seq.length; i++){
    const a = i ? seq[i - 1] : o, b = seq[i];
    const extra = (a ? distKm(a, x) : 0) + (b ? distKm(x, b) : 0) - (a && b ? distKm(a, b) : 0);
    if (extra < bd - 1e-9){ bd = extra; bi = i; }
  }
  return bi;
}
// Después de agregar desde la ficha o desde "Sugerir paradas": inserta cada parada nueva donde menos alarga la ruta.
// Si la ruta no tenía paradas pendientes con coordenadas, ordena todas por cercanía desde la ubicación del gestor.
async function rtAutoInsertar(antes){
  try {
    await rtCargar(null);
    const { cerr, llegue, pend } = rzPartes();
    const nuevas = pend.filter(p => !antes.has(p.id)); if (!nuevas.length) return;
    const viejas = pend.filter(p => antes.has(p.id));
    const o0 = [...llegue].reverse().map(rzPt).find(Boolean) || rcOrigenYa(true);
    const vCon = viejas.filter(rzPt), nCon = nuevas.filter(rzPt), sin = pend.filter(p => !rzPt(p));
    if (!nCon.length) return;
    let orden;
    if (!vCon.length) orden = (await rtOrdenarCalles(o0, nCon.map(p => ({ p, ...rzPt(p) })))).map(x => x.p);
    else {
      orden = vCon.slice();
      for (const p of nCon){ const seq = orden.map(rzPt); orden.splice(rzMejorLugar(seq, o0, rzPt(p)), 0, p); }
    }
    await rzGuardarOrden(cerr, llegue, orden, sin);
    await rtCargar(null);
  } catch(e){ /* el orden es una ayuda: si falla, la parada ya quedó agregada al final */ }
}

// ----------------------------------------------------------------- zonas y clientes candidatos
// Clave de zona: id de la zona (ciudad o sector) o 'f<id de ciudad>' para la parte de la ciudad fuera de sus sectores
function rzZonaInfo(key){
  const zs = rtZonas();
  if (String(key).startsWith('f')){ const c = zs.find(z => z.id === +String(key).slice(1)); return c ? { key, tipo: 'fuera', nombre: 'Fuera de los sectores', ciudad: c, z: c } : null; }
  const z = zs.find(x => x.id === +key); if (!z) return null;
  return { key: String(z.id), tipo: z.tipo, nombre: z.nombre, ciudad: z.tipo === 'ciudad' ? z : zs.find(x => x.id === z.padre) || null, z };
}
// ¿El cliente cae en la zona? Con coordenadas: por el mapa. Sin coordenadas: por el sector (o la ciudad) escrito.
function rzEnZona(x, info){
  if (x.pt){
    if (info.tipo === 'sector') return x.zs?.id === info.z.id;
    if (info.tipo === 'ciudad') return x.zc?.id === info.z.id;
    return x.zc?.id === info.ciudad.id && !x.zs;
  }
  const sec = norm(x.secTxt), ciu = norm(x.ciuTxt);
  if (info.tipo === 'sector') return !!sec && sec === norm(info.nombre) && (!ciu || !info.ciudad || ciu === norm(info.ciudad.nombre));
  if (info.tipo === 'ciudad') return !!ciu && ciu === norm(info.nombre);
  return false;
}
function rzBase(){
  const P = RT.d?.params || {}, sinV = +(P.dias_sin_visita ?? 7), hoy = cbHoy();
  const enRuta = new Set((RT.d?.ruta?.paradas || []).map(p => p.k));
  return (CB.d?.clientes || []).map(c => {
    const t = rtPunto(c.k, 'dom') ? 'dom' : rtPunto(c.k, 'trab') ? 'trab' : 'dom', pt = rtPunto(c.k, t);
    const z = pt ? rtZonaDe(pt) : { c: null, s: null };
    const u = RT.ubi.get(c.k + '|' + t), lx = u?.u?.sector || u?.u?.ciudad ? u.u : u?.s;
    const uv = RT.ubi.get(c.k + '|dom')?.uv || RT.ubi.get(c.k + '|trab')?.uv || null;
    return { c, t, pt, zc: z.c, zs: z.s, secTxt: lx?.sector || '', ciuTxt: lx?.ciudad || '', uv,
      reciente: !!(uv && cbDias(String(uv).slice(0, 10), hoy) < sinV), enRuta: enRuta.has(c.k),
      roja: !!(pt && typeof zrEsRoja === 'function' && zrEsRoja(pt)) };
  });
}
function rzPasaFiltro(x){
  const c = x.c;
  if (x.roja) return false;   // zona roja: se llama o se visita acompañado, no entra a la ruta
  if (RZ.sinVis && x.reciente) return false;
  if (RZ.f === 'todos') return true;
  if (c.aldia || c.residual) return false;
  return RZ.f === 'mora' ? true : c.dias >= +RZ.f;
}
const rzSinVisDias = () => +(RT.d?.params?.dias_sin_visita ?? 7);

// ----------------------------------------------------------------- pantalla "Agregar por zona"
async function rtZonaAgregarDlg(ids){
  if (!CB.cargado) await cbCargar(true);
  if (!RT.d || RT.gestor) { RT.gestor = null; await rtCargar(null); }
  if (!RT.zn) await rtZonasCargar();
  RZ.sel = new Set((ids || []).map(String)); RZ.excl = new Set(); RZ.q = ''; RZ.encuadre = '';
  RZ.o = rcOrigenYa(true);
  const { pend } = rzPartes();
  RZ.desde = pend.some(rzPt) ? 'ult' : 'yo';
  const w = dialogo(`<div id="rzTop"></div><div class="rz-mapc"><div id="rzMap" class="rz-mapa"></div><div class="rz-ley small muted"><span><i style="background:#1877F2"></i>marcado</span><span><i style="background:#98A2B3"></i>sin marcar</span><span><i style="background:#7C3AED"></i>ya en su ruta</span><span>toque un punto para marcarlo o desmarcarlo</span></div></div><div id="rzList"></div>`, { pantalla: 'Agregar por zona' });
  w.querySelector('.dlg-in').classList.add('rz-in');
  RZ.w = w; RZ.map = null;
  RZ.base = rzBase();
  rzPintar();
}
function rzPintar(){
  const w = RZ.w; if (!w?.isConnected) return;
  const zs = rtZonas(), base = RZ.base, filtrados = base.filter(rzPasaFiltro);
  // Conteo por zona con el filtro actual (sin contar los que ya están en la ruta)
  const cuenta = info => { let n = 0, ip = 0; for (const x of filtrados) if (!x.enRuta && rzEnZona(x, info)){ n++; ip += x.c.ip || 0; } return { n, ip }; };
  const ciud = zs.filter(z => z.tipo === 'ciudad').map(c => ({ c, info: rzZonaInfo(c.id), k: cuenta(rzZonaInfo(c.id)),
      secs: zs.filter(z => z.tipo === 'sector' && z.padre === c.id).map(s => ({ s, info: rzZonaInfo(s.id), k: cuenta(rzZonaInfo(s.id)) })) }))
    .map(x => ({ ...x, fuera: x.secs.length ? { info: rzZonaInfo('f' + x.c.id), k: cuenta(rzZonaInfo('f' + x.c.id)) } : null }))
    .sort((a, b) => b.k.n - a.k.n || a.c.nombre.localeCompare(b.c.nombre, 'es'));
  const q = norm(RZ.q);
  const chip = (key, nombre, k, cls = '') => `<button class="rz-z ${cls} ${RZ.sel.has(String(key)) ? 'on' : ''} ${k.n ? '' : 'vacia'}" data-rzz="${key}"><b>${esc(nombre)}</b><span>${k.n} cliente${k.n === 1 ? '' : 's'}${k.n ? ' · ' + rfL0(k.ip) : ''}</span></button>`;
  const bloques = ciud.map(x => {
    const secs = x.secs.filter(s => !q || norm(s.s.nombre).includes(q)).sort((a, b) => b.k.n - a.k.n || a.s.nombre.localeCompare(b.s.nombre, 'es'));
    if (q && !secs.length && !norm(x.c.nombre).includes(q)) return '';
    return `<div class="rz-ciu"><div class="rz-ciuh"><span class="rz-dot" style="background:${rtZonaColor(x.c)}"></span><b>${esc(x.c.nombre)}</b>
        <button class="mt-b gh rz-todo ${RZ.sel.has(String(x.c.id)) ? 'on' : ''}" data-rzz="${x.c.id}">${RZ.sel.has(String(x.c.id)) ? ico('check', 'sm') : ''}Toda la ciudad · ${x.k.n}</button></div>
      <div class="rz-zs">${secs.map(s => chip(s.s.id, s.s.nombre, s.k)).join('')}${x.fuera && (!q || 'fuera de los sectores'.includes(q)) ? chip('f' + x.c.id, 'Fuera de los sectores', x.fuera.k, 'fuera') : ''}${!x.secs.length ? '<span class="small muted">Esta ciudad aún no tiene sectores dibujados.</span>' : ''}</div></div>`;
  }).join('');

  // Clientes de las zonas elegidas
  const infos = [...RZ.sel].map(rzZonaInfo).filter(Boolean);
  const o = RZ.desde === 'ult' ? ([...(RT.d?.ruta?.paradas || [])].filter(rzAbierta).reverse().map(rzPt).find(Boolean) || RZ.o) : RZ.o;
  const lista = filtrados.filter(x => infos.some(i => rzEnZona(x, i)))
    .map(x => ({ ...x, dist: o && x.pt ? distKm(o, x.pt) : null }))
    .sort((a, b) => (a.enRuta - b.enRuta) || (!a.pt - !b.pt) || (a.dist != null && b.dist != null ? a.dist - b.dist : (b.c.dias || 0) - (a.c.dias || 0)));
  const elegibles = lista.filter(x => !x.enRuta), marcados = elegibles.filter(x => !RZ.excl.has(x.c.k));
  const sinCoord = marcados.filter(x => !x.pt).length, yaRuta = lista.length - elegibles.length;
  RZ.lista = lista; RZ.marcados = marcados;

  const top = w.querySelector('#rzTop');
  top.innerHTML = `${zs.length ? '' : '<div class="card empty">Aún no hay zonas dibujadas. El administrador o un analista las dibuja desde el botón Zonas.</div>'}
    <div class="small muted" style="margin-bottom:8px">Elija uno o varios sectores${ii('Todos sus clientes quedan marcados; desmarque los que no va a visitar hoy.', 'Agregar por zona')}</div>
    <div class="rz-fil"><div class="seg rz-seg">${RZ_FILTROS.map(([k, t]) => `<button data-rzf="${k}" class="${RZ.f === k ? 'on' : ''}">${t}</button>`).join('')}</div>
      <label class="rz-chk small"><input type="checkbox" id="rzSv" ${RZ.sinVis ? 'checked' : ''}> Sin visita en los últimos ${rzSinVisDias()} días</label></div>
    <div class="rz-busca">${ico('search', 'sm')}<input id="rzQ" type="search" placeholder="Buscar sector" value="${esc(RZ.q)}" autocomplete="off"></div>
    <div class="rz-zonas">${bloques || (zs.length ? '<div class="small muted">Ningún sector coincide con la búsqueda.</div>' : '')}</div>`;

  const body = w.querySelector('#rzList');
  const fila = x => {
    const c = x.c, on = !x.enRuta && !RZ.excl.has(c.k), lugar = rtLugar(c.k, x.t);
    const sit = c.aldia ? '<span class="chip c-teal">Al día</span>' : c.residual ? '<span class="chip c-gray">Saldo residual</span>' : `<span class="chip ${c.dias > 60 ? 'c-red' : c.dias > 30 ? 'c-amber' : 'c-blue'}">${c.dias} días</span>`;
    return `<label class="rt-sgi ${x.enRuta ? 'rz-en' : ''}">${x.enRuta ? `<span class="rz-enr">${ico('check', 'sm')}</span>` : `<input type="checkbox" data-rzk="${esc(c.k)}" ${on ? 'checked' : ''}>`}
      <div class="rt-pb"><div class="rt-pt"><b>${esc(cbTitulo(c.nombre))}</b>${cpyBtn(cbTitulo(c.nombre))}${sit}${x.pt ? `<span class="chip c-gray">${RT_TIPO[x.t][0]}</span>` : '<span class="chip c-red">Sin coordenadas</span>'}${x.dist != null ? `<span class="chip c-blue">${fKm(x.dist)}</span>` : ''}${x.enRuta ? '<span class="chip c-violet">Ya en su ruta</span>' : ''}</div>
        <div class="small muted">${esc(lugar || 'Sin ciudad ni sector')}${x.zs ? ' · zona ' + esc(x.zs.nombre) : ''} · ${c.aldia ? 'sin cuotas pendientes' : 'interés pendiente ' + cbL(c.ip)}${x.uv ? ` · última visita ${rfFd(String(x.uv).slice(0, 10))}` : ' · nunca visitado'}</div></div>
      ${!x.pt ? `<button type="button" class="mt-b gh" data-rzub="${esc(c.k)}">${ico('pin', 'sm')}Agregar ubicación</button>` : ''}</label>`;
  };
  const tieneUlt = (RT.d?.ruta?.paradas || []).some(p => rzAbierta(p) && rzPt(p));
  body.innerHTML = !infos.length ? '<div class="card empty" style="margin-top:10px">Toque un sector para ver sus clientes.</div>' : `
    <div class="rz-cab"><div><b>${infos.map(i => esc(i.tipo === 'fuera' ? i.ciudad.nombre + ' (fuera de los sectores)' : i.nombre)).join(', ')}</b>
        <div class="small muted">${lista.length} cliente${lista.length === 1 ? '' : 's'} con el filtro${yaRuta ? ` · ${yaRuta} ya en su ruta` : ''}</div></div>
      ${elegibles.length ? `<div class="row" style="gap:6px;flex-wrap:wrap"><button class="mt-b gh" id="rzTodos">Marcar todos</button><button class="mt-b gh" id="rzNing">Desmarcar todos</button></div>` : ''}</div>
    <div class="rt-sgl">${lista.length ? lista.slice(0, 300).map(fila).join('') : '<div class="empty">No hay clientes en estas zonas con el filtro elegido.</div>'}${lista.length > 300 ? `<div class="small muted">Se muestran 300 de ${lista.length}. Los marcados se agregan todos.</div>` : ''}</div>
    <div class="rt-sgf rz-pie"><div class="rz-pi"><div><b>${marcados.length}</b> marcado${marcados.length === 1 ? '' : 's'} · interés pendiente ${rfL0(cbSum(marcados, x => x.c.ip || 0))}${sinCoord ? ` · <span class="cb-err">${sinCoord} sin coordenadas (van al final)</span>` : ''}</div>
        <div class="seg rz-seg rz-desde"><button data-rzd="ult" class="${RZ.desde === 'ult' ? 'on' : ''}" ${tieneUlt ? '' : 'disabled'}>Después de la última parada</button><button data-rzd="yo" class="${RZ.desde === 'yo' ? 'on' : ''}">Reordenar todo desde ${RZ.o?.oficina ? 'la oficina' : 'mi ubicación'}</button></div></div>
      <button class="btn pri" id="rzOk" ${marcados.length ? '' : 'disabled'}>${ico('route', 'sm')} Agregar ${marcados.length || ''} y ordenar</button></div>`;

  // Eventos
  const $w = s => w.querySelector(s);
  w.querySelectorAll('[data-rzz]').forEach(b => b.onclick = () => { const k = b.dataset.rzz; RZ.sel.has(k) ? RZ.sel.delete(k) : RZ.sel.add(k); RZ.encuadre = ''; rzPintar(); });
  w.querySelectorAll('[data-rzf]').forEach(b => b.onclick = () => { RZ.f = b.dataset.rzf; rzPintar(); });
  $w('#rzSv').onchange = e => { RZ.sinVis = e.target.checked; rzPintar(); };
  const qi = $w('#rzQ'); qi.oninput = () => { RZ.q = qi.value; const pos = qi.selectionStart; rzPintar(); const n = RZ.w.querySelector('#rzQ'); n.focus(); try { n.setSelectionRange(pos, pos); } catch(e){} };
  w.querySelectorAll('[data-rzk]').forEach(b => b.onchange = () => { b.checked ? RZ.excl.delete(b.dataset.rzk) : RZ.excl.add(b.dataset.rzk); rzPintar(); });
  if ($w('#rzTodos')) $w('#rzTodos').onclick = () => { elegibles.forEach(x => RZ.excl.delete(x.c.k)); rzPintar(); };
  if ($w('#rzNing')) $w('#rzNing').onclick = () => { elegibles.forEach(x => RZ.excl.add(x.c.k)); rzPintar(); };
  w.querySelectorAll('[data-rzd]').forEach(b => b.onclick = () => run(b, async () => {
    RZ.desde = b.dataset.rzd;
    if (RZ.desde === 'yo' && !RZ.o){ RZ.o = await rcOrigen(); if (!RZ.o) toast('No se pudo obtener su ubicación. Se ordenará desde la primera parada.', true); }
    rzPintar();
  }));
  w.querySelectorAll('[data-rzub]').forEach(b => b.onclick = e => { e.preventDefault(); e.stopPropagation();
    const x = RZ.base.find(y => y.c.k === b.dataset.rzub);
    rtUbicDlg(x.c.k, 'dom', x.c.nombre, () => { RZ.base = rzBase(); rzPintar(); }); });
  if ($w('#rzOk')) $w('#rzOk').onclick = e => run(e.target.closest('button'), () => rzAgregar());
  rzMapa(infos, lista, o);
}
async function rzAgregar(){
  const marc = RZ.marcados || []; if (!marc.length) return;
  if (RZ.desde === 'yo' && !RZ.o) RZ.o = await rcOrigen();
  const antes = new Set((RT.d?.ruta?.paradas || []).map(p => p.id));
  const n = await rpc('cobro_ruta_agregar', { p_paradas: marc.map(x => ({ k: x.c.k, tipo: x.t })) });
  await rtCargar(null);
  const { cerr, llegue, pend } = rzPartes();
  const o0 = [...llegue].reverse().map(rzPt).find(Boolean) || null;
  const viejas = pend.filter(p => antes.has(p.id) && rzPt(p)), nuevas = pend.filter(p => !antes.has(p.id) && rzPt(p)), sin = pend.filter(p => !rzPt(p));
  const aPts = arr => arr.map(p => ({ p, ...rzPt(p) }));
  let orden, km;
  if (RZ.desde === 'ult' && viejas.length){
    // Se respeta el orden que ya tenía la ruta; las nuevas se ordenan desde la última parada pendiente
    const ult = rzPt(viejas[viejas.length - 1]);
    orden = [...viejas, ...(await rtOrdenarCalles(ult, aPts(nuevas))).map(x => x.p)];
  } else {
    orden = (await rtOrdenarCalles(o0 || RZ.o, aPts([...viejas, ...nuevas]))).map(x => x.p);
  }
  km = rtLargo(o0 || RZ.o, orden.map(rzPt));
  await rzGuardarOrden(cerr, llegue, orden, sin);
  toast(n ? `${n} parada${n === 1 ? '' : 's'} agregada${n === 1 ? '' : 's'} y ordenada${n === 1 ? '' : 's'} por cercanía${orden.length ? ` · ${fKm(km)} en línea recta` : ''}` : 'Esos clientes ya estaban en su ruta');
  cerrarDialogo(RZ.w); RT.gestor = null;
  if (typeof S !== 'undefined' && S.tab === 'ruta') pintarRuta(true);
}
async function rzMapa(infos, lista, o){
  const el = RZ.w?.querySelector('#rzMap'); if (!el) return;
  // Una sola carga de Leaflet aunque la pantalla se repinte mientras carga
  let LF; try { LF = window.L || await (RZ.lf = RZ.lf || rtLeaflet().then(x => { if (!x) throw new Error('No se pudo cargar el mapa'); return x; }).finally(() => { RZ.lf = null; })); }
  catch(e){ el.innerHTML = `<div class="empty">${esc(errMsg(e))}</div>`; return; }
  if (!RZ.w?.isConnected || el !== RZ.w.querySelector('#rzMap')) return;
  if (!RZ.map || RZ.map.getContainer() !== el){
    RZ.map = LF.map(el, { preferCanvas: true }).setView([15.505, -88.025], 12);
    LF.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', { maxZoom: 19, attribution: '© OpenStreetMap' }).addTo(RZ.map);
    RZ.zcapa = LF.layerGroup().addTo(RZ.map); RZ.capa = LF.layerGroup().addTo(RZ.map);
    setTimeout(() => RZ.map && RZ.map.invalidateSize(), 150);
  }
  RZ.zcapa.clearLayers(); RZ.capa.clearLayers();
  const b = [];
  for (const i of infos){
    const pols = i.tipo === 'fuera' ? [i.ciudad] : [i.z];
    for (const z of pols){ LF.polygon(z.pol, { color: rtZonaColor(z), weight: 2, opacity: .8, fillOpacity: .07, interactive: false }).addTo(RZ.zcapa); b.push(...z.pol); }
  }
  // Paradas actuales de la ruta (referencia)
  for (const p of (RT.d?.ruta?.paradas || []).filter(rzAbierta)){ const pt = rzPt(p); if (pt) LF.circleMarker([pt.lat, pt.lng], { radius: 6, color: '#fff', weight: 2, fillColor: '#7C3AED', fillOpacity: 1, interactive: false }).addTo(RZ.capa); }
  for (const x of lista){
    if (!x.pt) continue;
    const on = !x.enRuta && !RZ.excl.has(x.c.k), col = x.enRuta ? '#7C3AED' : on ? '#1877F2' : '#98A2B3';
    const m = LF.circleMarker([x.pt.lat, x.pt.lng], { radius: on ? 8 : 7, color: '#fff', weight: 2, fillColor: col, fillOpacity: on ? 1 : .75 }).addTo(RZ.capa);
    m.bindTooltip(`${esc(cbTitulo(x.c.nombre))}${x.c.aldia ? ' · al día' : x.c.residual ? '' : ` · ${x.c.dias} días`}`, { direction: 'top' });
    if (!x.enRuta) m.on('click', () => { RZ.excl.has(x.c.k) ? RZ.excl.delete(x.c.k) : RZ.excl.add(x.c.k); rzPintar(); });
    b.push([x.pt.lat, x.pt.lng]);
  }
  if (o) LF.circleMarker([o.lat, o.lng], { radius: 8, color: '#0A2A66', weight: 3, fillColor: '#FFD400', fillOpacity: 1, interactive: false }).addTo(RZ.capa);
  const clave = [...RZ.sel].sort().join(',');
  if (b.length && RZ.encuadre !== clave){ RZ.map.fitBounds(b, { padding: [24, 24], maxZoom: 16 }); RZ.encuadre = clave; }
}
