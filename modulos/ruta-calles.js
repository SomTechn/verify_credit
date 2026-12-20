// =====================================================================================================
// VerifyCredit · Cobro · Mi ruta: distancias por calle, punto de salida y agregar desde el mapa (6-dic-2026)
// Archivo propio. Completa lo pendiente de "Agregar por zona" (modulos/ruta-zonas.js):
//   - Distancia y tiempo por calle con OSRM (router.project-osrm.org): kilómetros y minutos de manejo de las paradas
//     pendientes, tiempo estimado total (manejo + minutos por visita, parámetro cobro_ruta_min_visita) y hora en que
//     terminaría; el mapa dibuja el camino por las calles. El orden por cercanía usa la matriz de distancias por calle
//     (OSRM table) cuando hay 2 a 80 puntos; si OSRM no responde, usa la línea recta como antes.
//   - Punto de salida: "Mi ubicación" (GPS) u "Oficina" (parámetros cobro_ruta_oficina_lat/lng, 0 = sin fijar).
//     El administrador fija la oficina desde Mi ruta (GPS o tocando el mapa). La elección se guarda en el teléfono.
//   - Agregar desde el mapa de Mi ruta: casilla "Clientes cercanos" muestra los clientes en mora con ubicación que no
//     están en la ruta; al tocar uno, "Agregar a mi ruta" lo mete en el lugar más cercano del recorrido.
// Usa del index: RT, S, rpc, toast, esc, ico, run, dialogo, cerrarDialogo, distKm, fKm, miUbicacion, rtPunto, rtOptimizar,
// rtLargo, rtLeaflet, rtColor, rtMia, cbTitulo, cbL, CB, pintarRuta, cargarParams, rol, errMsg; de ruta-zonas.js: rtAutoInsertar.
// =====================================================================================================

const RCA = { cache: new Map(), seq: 0, linea: null, cli: false, desde: 'yo' };
try { RCA.cli = localStorage.getItem('vc_rt_cli') === '1'; RCA.desde = localStorage.getItem('vc_rt_desde') || 'yo'; } catch(e){}
const RCA_OSRM = 'https://router.project-osrm.org';
const RCA_MAX_TABLA = 80;

// ----------------------------------------------------------------- punto de salida
function rcOficina(){
  const P = S.params || {}, lat = +P.cobro_ruta_oficina_lat, lng = +P.cobro_ruta_oficina_lng;
  return lat && lng ? { lat, lng, oficina: true } : null;
}
const rcMinVisita = () => { const v = +(S.params || {}).cobro_ruta_min_visita; return v >= 0 && !isNaN(v) && (S.params || {}).cobro_ruta_min_visita != null ? v : 10; };
// Origen sin esperar al GPS (para pintar): la oficina si se eligió; si no, la última ubicación conocida
function rcOrigenYa(mia){
  if (!mia) return null;
  if (RCA.desde === 'oficina' && rcOficina()) return rcOficina();
  return RT.rec?.ult || S.miPos || null;
}
// Origen para ordenar: la oficina si se eligió; si no, pide el GPS
async function rcOrigen(){
  if (RCA.desde === 'oficina' && rcOficina()) return rcOficina();
  try { return await miUbicacion(); } catch(e){ return RT.rec?.ult || S.miPos || null; }
}
function rcDesde(v){ RCA.desde = v; try { localStorage.setItem('vc_rt_desde', v); } catch(e){} }

// ----------------------------------------------------------------- OSRM
const rcCoords = pts => pts.map(p => `${(+p.lng).toFixed(6)},${(+p.lat).toFixed(6)}`).join(';');
async function rcFetch(url, ms = 9000){
  if (RCA.cache.has(url)) return RCA.cache.get(url);
  const ctl = new AbortController(), t = setTimeout(() => ctl.abort(), ms);
  try {
    const r = await fetch(url, { signal: ctl.signal }); if (!r.ok) throw new Error('OSRM ' + r.status);
    const j = await r.json(); if (j.code !== 'Ok') throw new Error('OSRM ' + j.code);
    if (RCA.cache.size > 60) RCA.cache.clear();
    RCA.cache.set(url, j); return j;
  } finally { clearTimeout(t); }
}
// Camino por calle que pasa por los puntos en orden: { km, min, geom:[[lat,lng],...] } o null
async function rcRuta(pts){
  if (pts.length < 2) return null;
  try {
    const out = { km: 0, min: 0, geom: [] };
    // OSRM público acepta pocas coordenadas por consulta: se parte en tramos de 25 que se tocan en las puntas
    for (let i = 0; i < pts.length - 1; i += 24){
      const tramo = pts.slice(i, i + 25);
      const j = await rcFetch(`${RCA_OSRM}/route/v1/driving/${rcCoords(tramo)}?overview=full&geometries=geojson&steps=false`);
      const r = j.routes[0]; out.km += r.distance / 1000; out.min += r.duration / 60;
      out.geom.push(...r.geometry.coordinates.map(c => [c[1], c[0]]));
    }
    return out;
  } catch(e){ return null; }
}
// Matriz de distancias por calle (km) entre todos los puntos, o null
async function rcTabla(pts){
  if (pts.length < 2 || pts.length > RCA_MAX_TABLA) return null;
  try {
    const j = await rcFetch(`${RCA_OSRM}/table/v1/driving/${rcCoords(pts)}?annotations=distance`, 12000);
    if (!j.distances) return null;
    return j.distances.map(f => f.map(d => d == null ? Infinity : d / 1000));
  } catch(e){ return null; }
}
// Orden por cercanía por calle: vecino más cercano + 2-opt sobre la matriz. origen opcional. Devuelve los puntos ordenados.
async function rtOrdenarCalles(origen, pts){
  if (pts.length < 2) return pts.slice();
  const todos = origen ? [origen, ...pts] : pts.slice(), M = await rcTabla(todos);
  if (!M) return rtOptimizar(origen, pts);
  const n = todos.length, rest = new Set([...Array(n).keys()].filter(i => !(origen && i === 0)));
  let cur = origen ? 0 : null; const camino = origen ? [0] : [];
  if (!origen){ cur = [...rest][0]; rest.delete(cur); camino.push(cur); }
  while (rest.size){ let bi = -1, bd = Infinity; for (const i of rest){ const d = M[cur][i]; if (d < bd){ bd = d; bi = i; } } if (bi < 0) bi = [...rest][0]; rest.delete(bi); camino.push(bi); cur = bi; }
  const d = (a, b) => M[camino[a]][camino[b]], desde = origen ? 1 : 0;
  let mejora = true, vueltas = 0;
  while (mejora && vueltas++ < 60){ mejora = false;
    for (let i = desde; i < camino.length - 1; i++) for (let j = i + 1; j < camino.length; j++){
      // invertir camino[i..j]; con matriz casi simétrica se compara el costo del tramo completo
      const antes = (i > 0 ? d(i - 1, i) : 0) + (j < camino.length - 1 ? d(j, j + 1) : 0) + rcTramo(camino, M, i, j);
      const inv = camino.slice(i, j + 1).reverse(), c2 = camino.slice(0, i).concat(inv, camino.slice(j + 1));
      const despues = (i > 0 ? M[c2[i - 1]][c2[i]] : 0) + (j < c2.length - 1 ? M[c2[j]][c2[j + 1]] : 0) + rcTramo(c2, M, i, j);
      if (despues < antes - 1e-6){ camino.splice(0, camino.length, ...c2); mejora = true; }
    }
  }
  return camino.filter(i => !(origen && i === 0)).map(i => todos[i]);
}
function rcTramo(c, M, i, j){ let t = 0; for (let k = i; k < j; k++) t += M[c[k]][c[k + 1]]; return t; }

// ----------------------------------------------------------------- Mi ruta: indicadores y camino por calle
const rcHora = d => d.toLocaleTimeString('es-HN', { hour: 'numeric', minute: '2-digit' });
const rcDur = m => { m = Math.round(m); return m < 60 ? `${m} min` : `${Math.floor(m / 60)} h${m % 60 ? ' ' + (m % 60) + ' min' : ''}`; };
// Se llama al final de pintarRuta: calcula por calle y actualiza los indicadores y el mapa
async function rcCalles(origen, pend){
  const seq = ++RCA.seq, kmEl = document.getElementById('rtKmV'), kmSub = document.getElementById('rtKmS'), tEl = document.getElementById('rtTpo');
  const pts = pend.map(p => rtPunto(p.k, p.tipo)).filter(Boolean), camino = origen ? [origen, ...pts] : pts;
  const visitas = pend.length * rcMinVisita();
  if (tEl) tEl.innerHTML = rcTiempoHTML(null, visitas, pend.length, pts.length);
  if (camino.length < 2) return;
  if (kmSub) kmSub.textContent = 'calculando por calle…';
  const r = await rcRuta(camino);
  if (seq !== RCA.seq || !document.getElementById('rtKmV')) return;
  if (!r){ if (kmSub) kmSub.textContent = `línea recta entre ${pts.length} parada${pts.length === 1 ? '' : 's'}${origen ? (origen.oficina ? ', desde la oficina' : ', desde su ubicación') : ''} · no se pudo calcular por calle`; return; }
  document.getElementById('rtKmV').textContent = fKm(r.km);
  if (kmSub) kmSub.textContent = `por calle, ${rcDur(r.min)} de manejo${origen ? (origen.oficina ? ' desde la oficina' : ' desde su ubicación') : ''}`;
  const t2 = document.getElementById('rtTpo'); if (t2) t2.innerHTML = rcTiempoHTML(r.min, visitas, pend.length, pts.length);
  // El camino por calle reemplaza la línea punteada cuando el mapa termine de cargar
  Promise.resolve(RT.mapaListo).then(() => {
    if (seq !== RCA.seq || !RT.map || !window.L || !document.getElementById('rtMap')) return;
    if (RT.lineaRecta){ try { RT.map.removeLayer(RT.lineaRecta); } catch(e){} }
    RCA.linea = window.L.polyline(r.geom, { color: '#1877F2', weight: 4, opacity: .7 }).addTo(RT.map);
  });
}
function rcTiempoHTML(manejo, visitas, n, nPts){
  const tot = (manejo || 0) + visitas, fin = new Date(Date.now() + tot * 60000);
  return `<span>Tiempo estimado</span><b>${n ? rcDur(tot) : '—'}</b><span class="small">${n ? `${manejo != null ? rcDur(manejo) + ' de manejo + ' : ''}${rcMinVisita()} min por visita · terminaría ${rcHora(fin)}` : 'sin paradas pendientes'}${manejo == null && nPts > 1 ? ' (sin manejo aún)' : ''}</span>`;
}
// Fila "Salir desde" debajo de los indicadores
function rcSalidaHTML(){
  const of = rcOficina(), adm = rol() === 'admin';
  return `<div class="rc-sal"><span class="small muted">Salir desde</span><div class="seg rc-seg"><button data-rcd="yo" class="${RCA.desde !== 'oficina' || !of ? 'on' : ''}">${ico('pin', 'sm')}Mi ubicación</button><button data-rcd="oficina" class="${RCA.desde === 'oficina' && of ? 'on' : ''}" ${of ? '' : 'disabled title="El administrador aún no ha fijado la oficina"'}>${ico('building', 'sm')}Oficina</button></div>
    ${adm ? `<button class="mt-b gh" id="rcOf">${ico('building', 'sm')}${of ? 'Cambiar la oficina' : 'Fijar la oficina'}</button>` : ''}
    <label class="rc-chk small"><input type="checkbox" id="rcCli" ${RCA.cli ? 'checked' : ''}> Mostrar clientes cercanos en el mapa</label></div>`;
}
function rcSalidaEnlazar(m){
  m.querySelectorAll('[data-rcd]').forEach(b => b.onclick = () => { rcDesde(b.dataset.rcd); pintarRuta(); });
  const cb = m.querySelector('#rcCli'); if (cb) cb.onchange = () => { RCA.cli = cb.checked; try { localStorage.setItem('vc_rt_cli', RCA.cli ? '1' : '0'); } catch(e){} pintarRuta(); };
  const of = m.querySelector('#rcOf'); if (of) of.onclick = () => rcOficinaDlg();
}

// ----------------------------------------------------------------- Mapa de Mi ruta: clientes cercanos para agregar
function rcMapaExtra(LF, map, ps){
  RT.map = map;
  if (!RCA.cli || !rtMia()) return;
  const en = new Set(ps.map(p => p.k));
  const lista = (CB.d?.clientes || []).filter(c => !c.residual && !en.has(c.k)).map(c => {
    const t = rtPunto(c.k, 'dom') ? 'dom' : rtPunto(c.k, 'trab') ? 'trab' : null; return t ? { c, t, pt: rtPunto(c.k, t) } : null; }).filter(Boolean);
  const grupo = LF.layerGroup().addTo(map);
  for (const x of lista){
    const col = rtColor(x.c, 'pendiente');
    LF.circleMarker([x.pt.lat, x.pt.lng], { radius: 6, color: col, weight: 2, fillColor: '#fff', fillOpacity: 1 }).addTo(grupo)
      .bindPopup(`<div style="min-width:190px"><b>${esc(cbTitulo(x.c.nombre))}</b><br>${x.c.dias} días de atraso · interés ${cbL(x.c.ip)}<br><span class="small">${x.t === 'dom' ? 'Domicilio' : 'Trabajo'}${x.pt.ok ? '' : ' (coordenadas sugeridas)'}</span>
        <div style="margin-top:7px"><button class="mt-b" data-rcadd="${esc(x.c.k)}" data-rct="${x.t}">Agregar a mi ruta</button></div></div>`);
  }
  if (!map._rcClick){
    map._rcClick = true;
    map.getContainer().addEventListener('click', e => {
      const b = e.target.closest('[data-rcadd]'); if (!b) return; e.preventDefault();
      run(b, async () => {
        const antes = new Set((RT.d?.ruta?.paradas || []).map(p => p.id));
        const n = await rpc('cobro_ruta_agregar', { p_paradas: [{ k: b.dataset.rcadd, tipo: b.dataset.rct }] });
        await rtAutoInsertar(antes);
        toast(n ? 'Agregado a su ruta, en el lugar más cercano del recorrido' : 'Ya estaba en su ruta');
        pintarRuta();
      });
    });
  }
}

// ----------------------------------------------------------------- Fijar la oficina (solo administrador)
async function rcOficinaDlg(){
  let pt = rcOficina() ? { ...rcOficina() } : null;
  const w = dialogo(`<h3>Oficina${ii(`Es el punto de salida que pueden elegir los gestores para ordenar su ruta. Toque el mapa donde está la oficina o use su ubicación si está ahí.`, 'Oficina')}</h3><p class="small muted">Toque el mapa donde está la oficina o use su ubicación.</p>
    <div id="rcOm" class="rc-om"></div><div class="small" id="rcOt" style="margin-top:6px"></div>
    <div class="btns"><button class="btn ghost" id="rcOg">${ico('pin', 'sm')} Usar mi ubicación</button><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="rcOk">${ico('check', 'sm')} Guardar</button></div>`);
  const txt = () => { w.querySelector('#rcOt').textContent = pt ? `Coordenadas: ${pt.lat.toFixed(6)}, ${pt.lng.toFixed(6)}` : 'Aún no hay punto elegido.'; w.querySelector('#rcOk').disabled = !pt; };
  txt();
  let LF, map, mk;
  try { LF = await rtLeaflet(); } catch(e){ w.querySelector('#rcOm').innerHTML = `<div class="empty">${esc(errMsg(e))}</div>`; }
  const poner = () => { if (!map || !pt) return; if (mk) mk.setLatLng([pt.lat, pt.lng]); else mk = LF.marker([pt.lat, pt.lng], { draggable: true }).addTo(map).on('dragend', e => { const l = e.target.getLatLng(); pt = { lat: l.lat, lng: l.lng }; txt(); }); map.setView([pt.lat, pt.lng], Math.max(map.getZoom(), 16)); };
  if (LF && w.isConnected){
    map = LF.map(w.querySelector('#rcOm')).setView(pt ? [pt.lat, pt.lng] : [15.505, -88.025], pt ? 16 : 12);
    LF.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', { maxZoom: 19, attribution: '© OpenStreetMap' }).addTo(map);
    map.on('click', e => { pt = { lat: e.latlng.lat, lng: e.latlng.lng }; poner(); txt(); });
    poner(); setTimeout(() => map.invalidateSize(), 150);
  }
  w.querySelector('#rcOg').onclick = e => run(e.target.closest('button'), async () => { const p = await miUbicacion(); pt = { lat: p.lat, lng: p.lng }; poner(); txt(); });
  w.querySelector('#rcOk').onclick = e => run(e.target.closest('button'), async () => {
    if (!pt) return;
    if (pt.lat < 12.9 || pt.lat > 16.6 || pt.lng < -89.5 || pt.lng > -83) throw new Error('El punto debe estar dentro de Honduras');
    await rpc('actualizar_parametro', { p_clave: 'cobro_ruta_oficina_lat', p_valor: +pt.lat.toFixed(6) });
    await rpc('actualizar_parametro', { p_clave: 'cobro_ruta_oficina_lng', p_valor: +pt.lng.toFixed(6) });
    await cargarParams();
    toast('Oficina guardada'); cerrarDialogo(w); pintarRuta();
  });
}
