// Mapa por sectores para cobro y créditos
// - Nivel de cada zona (normal, precaución, roja) con motivo, nota y fecha para revisarla. Solo el administrador lo cambia.
// - Zonas marcadas: un área libre, aparte de ciudades y sectores, para marcar riesgo.
// - Vista Créditos en Zonas: solicitudes, desembolsos, mora 30+ y rechazos en la visita por sector.
// - Aviso en la solicitud cuando el domicilio cae en una zona con riesgo; un cliente nuevo en zona roja no se aprueba sin excepción.
// - Mi ruta: sectores asignados a cada gestor, plan sugerido del día y clientes de zona roja fuera de la ruta.
// Criterio: una zona se marca por seguridad del personal, cobro o acceso, nunca por quiénes viven ahí.

const ZR_NIV = { normal:['Normal', 'c-gray'], precaucion:['Precaución', 'c-amber'], roja:['Zona roja', 'c-red'] };
const ZR_MOT = { inseguridad:'Inseguridad para el personal', cobro:'Cobro difícil', acceso:'Acceso difícil', otro:'Otro motivo' };
const ZR_EST = { borrador:'Borrador', en_analisis:'En análisis', aprobada:'Aprobada', por_verificar:'Por verificar', desembolso_pendiente:'Por desembolsar',
  desembolsada:'Desembolsada', denegada:'Denegada', rechazada_verificacion:'Rechazada en la visita', desistida:'Desistida' };
const ZR = { cred:null, credAt:0, sol:new Map(), solAt:0, plan:false };
const zrNivel = z => z?.nivel || 'normal';
const zrS = (n, uno, varios) => `${n} ${n === 1 ? uno : varios}`;
const zrPct = (a, b) => b ? Math.round(a / b * 100) : 0;

// ----------------------------------------------------------------- nivel de una zona
function zrChip(z){
  const n = zrNivel(z); if (n === 'normal') return '';
  return ` <span class="chip ${ZR_NIV[n][1]} zr-ch">${ZR_NIV[n][0]}</span>${z.revisar && z.revisar <= hoyHN() ? ' <span class="chip c-gray zr-ch">Toca revisar</span>' : ''}`;
}
// La zona con riesgo que cubre un punto: roja antes que precaución, y la más pequeña primero (zona marcada, sector, ciudad)
function zrRiesgoDe(pt){
  if (!pt) return null;
  const ord = { area:0, sector:1, ciudad:2 };
  return rtZonas().filter(z => zrNivel(z) !== 'normal' && rtDentro(pt, z.pol))
    .sort((a, b) => (b.nivel === 'roja') - (a.nivel === 'roja') || ord[a.tipo] - ord[b.tipo] || a.id - b.id)[0] || null;
}
const zrEsRoja = pt => zrRiesgoDe(pt)?.nivel === 'roja';
const zrChipPt = pt => { const z = zrRiesgoDe(pt); return z ? `<span class="chip ${ZR_NIV[z.nivel][1]}" title="${esc(ZR_MOT[z.motivo] || '')}">${ZR_NIV[z.nivel][0]}</span>` : ''; };

// Estilo del polígono según el nivel: roja con rayas rojas, precaución con rayas naranja y borde punteado
function zrEstilo(z, o){
  const n = zrNivel(z);
  if (n === 'roja') return { ...o, color:'#B42318', weight:(o.weight || 2) + 1, fillColor:'url(#zrHR)', fillOpacity:1, dashArray:null };
  if (n === 'precaucion') return { ...o, color:'#DC6803', weight:(o.weight || 2) + 1, fillColor:'url(#zrHA)', fillOpacity:1, dashArray:'7 5' };
  if (z.tipo === 'area') return { ...o, dashArray:'3 4' };
  return o;
}
// Las tramas se ponen en el SVG del mapa cuando ya existe (Leaflet lo crea al tener vista)
function zrPatrones(map){
  const poner = () => zrPatronesPoner(map);
  poner(); map.whenReady(() => setTimeout(poner, 0)); map.on('zoomend moveend layeradd', poner);
}
function zrPatronesPoner(map){
  const svg = map.getPanes?.().overlayPane?.querySelector('svg'); if (!svg || svg.querySelector('#zrHR')) return;
  const ns = 'http://www.w3.org/2000/svg', defs = document.createElementNS(ns, 'defs');
  const pat = (id, c, a, b) => `<pattern id="${id}" patternUnits="userSpaceOnUse" width="9" height="9" patternTransform="rotate(45)"><rect width="9" height="9" fill="${c}" fill-opacity="${a}"/><line x1="0" y1="0" x2="0" y2="9" stroke="${c}" stroke-width="3.5" stroke-opacity="${b}"/></pattern>`;
  defs.innerHTML = pat('zrHR', '#B42318', .08, .42) + pat('zrHA', '#DC6803', .05, .3);
  svg.insertBefore(defs, svg.firstChild);
}
const zrNomGestor = id => (RT.zn?.gestores || []).find(g => g.id === id)?.nombre || S.perfiles?.[id]?.nombre || '';

// Bloque de nivel y gestores en la tarjeta de la zona elegida
function zrDetExtraHTML(z){
  if (!z) return '';
  const n = zrNivel(z), ed = !!RT.zn?.nivel_editar, edG = !!RT.zn?.editar && z.tipo !== 'area';
  const que = n === 'roja' ? 'No se aprueban créditos a clientes nuevos con domicilio aquí; refinanciamientos y aumentos solo muestran el aviso. En cobro, sus clientes no se sugieren para visita: se llaman o se visitan acompañados.'
    : n === 'precaucion' ? 'Se trabaja con cuidado: visitas de día y, si se puede, en pareja. Las solicitudes de aquí muestran un aviso.' : '';
  const btn = ed ? `<button class="mt-b gh" id="zrNiv">${ico('alert', 'sm')}${n === 'normal' ? 'Marcar riesgo' : 'Cambiar nivel'}</button>` : '';
  const nv = `<div class="zr-niv ${n}"><div class="zr-nh"><div class="zr-nt"><b>${n === 'normal' ? 'Sin riesgo marcado' : ZR_NIV[n][0]}</b>${n !== 'normal' && z.motivo ? ` · ${esc(ZR_MOT[z.motivo] || '')}` : ''}</div>${btn}</div>
      ${que ? `<div class="small">${que}</div>` : ''}${z.nota && n !== 'normal' ? `<div class="small zr-nota">${esc(z.nota)}</div>` : ''}
      ${n !== 'normal' ? `<div class="small muted">Marcada por ${esc(z.nivel_por || '—')}${z.nivel_en ? ' · ' + hace(z.nivel_en) : ''}${z.revisar ? ` · revisar el ${rfFd(z.revisar)}${z.revisar <= hoyHN() ? ' (ya toca)' : ''}` : ''}</div>` : ''}</div>`;
  if (z.tipo === 'area') return nv;
  const gs = (z.gestores || []).map(zrNomGestor).filter(Boolean);
  return nv + `<div class="zr-gs"><span class="small muted">Gestores de calle:</span> ${gs.length ? gs.map(x => `<span class="chip c-blue">${esc(x)}</span>`).join(' ') : '<span class="small muted">sin asignar</span>'}
    ${edG ? `<button class="mt-b gh" id="zrGes">${ico('users', 'sm')}Asignar</button>` : ''}</div>`;
}
function zrNivelDlg(z){
  const hoy = hoyHN(), mas90 = new Date(Date.parse(hoy + 'T12:00') + 90 * 864e5).toISOString().slice(0, 10);
  let n = zrNivel(z);
  const w = dialogo(`<h3>Nivel de ${esc(z.nombre)}</h3>
    <div class="seg zr-seg">${['normal', 'precaucion', 'roja'].map(k => `<button data-zrn="${k}" class="${n === k ? 'on' : ''}">${ZR_NIV[k][0]}</button>`).join('')}</div>
    <div id="zrMas"><label class="f">Motivo${ii(`Marque una zona por la seguridad del personal, por lo difícil que es cobrar ahí o por el acceso, nunca por quiénes viven ahí. La regla aplica igual a todas las solicitudes nuevas de la zona y cada excepción queda anotada con su motivo.`, 'Cuándo marcar una zona')}</label><select id="zrMot"><option value="">Elija el motivo</option>${Object.entries(ZR_MOT).map(([k, t]) => `<option value="${k}" ${z.motivo === k ? 'selected' : ''}>${t}</option>`).join('')}</select>
      <label class="f">Nota</label><textarea id="zrNota" rows="2" placeholder="Qué pasó, desde cuándo y quién lo informó">${esc(z.nota || '')}</textarea>
      <label class="f">Revisar el</label><input type="date" id="zrRev" value="${z.revisar || mas90}"></div>
    <div class="alert info small" style="margin-top:10px">Nunca marque una zona por quiénes viven ahí.</div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="zrOk">${ico('check', 'sm')} Guardar</button></div>`);
  const mas = () => { w.querySelector('#zrMas').style.display = n === 'normal' ? 'none' : ''; };
  w.querySelectorAll('[data-zrn]').forEach(b => b.onclick = () => { n = b.dataset.zrn; w.querySelectorAll('[data-zrn]').forEach(x => x.classList.toggle('on', x === b)); mas(); });
  mas();
  w.querySelector('#zrOk').onclick = e => run(e.target.closest('button'), async () => {
    const mot = w.querySelector('#zrMot').value, nota = w.querySelector('#zrNota').value.trim();
    if (n !== 'normal' && !mot) throw new Error('Elija el motivo');
    if (n !== 'normal' && mot === 'otro' && !nota) throw new Error('Escriba el motivo en la nota');
    await rpc('cobro_zona_nivel', { p_id:z.id, p_nivel:n, p_motivo:n === 'normal' ? null : mot, p_nota:n === 'normal' ? null : nota || null, p_revisar:n === 'normal' ? null : w.querySelector('#zrRev').value || null });
    await rtZonasCargar(); await cerrarDialogo(w);
    toast(n === 'normal' ? `${z.nombre} queda sin riesgo marcado` : `${z.nombre} queda como ${ZR_NIV[n][0].toLowerCase()}`);
    rtZonasPintar();
  });
}
function zrGestoresDlg(z){
  const gs = RT.zn?.gestores || [], sel = new Set(z.gestores || []);
  const w = dialogo(`<h3>Gestores de calle en ${esc(z.nombre)}${ii(`Su "Plan sugerido para hoy" en Mi ruta toma los clientes de los sectores que tenga asignados. Un sector puede tener más de un gestor.`, 'Gestores de calle')}</h3>
    <div class="zr-gl">${gs.length ? gs.map(g => `<label class="zr-gi"><input type="checkbox" value="${g.id}" ${sel.has(g.id) ? 'checked' : ''}> ${esc(g.nombre)}</label>`).join('') : '<div class="empty">No hay gestores de calle activos.</div>'}</div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="zrGok">${ico('check', 'sm')} Guardar</button></div>`);
  w.querySelector('#zrGok').onclick = e => run(e.target.closest('button'), async () => {
    const ids = [...w.querySelectorAll('.zr-gi input:checked')].map(i => i.value);
    await rpc('cobro_zona_gestores_guardar', { p_zona:z.id, p_gestores:ids });
    await rtZonasCargar(); await cerrarDialogo(w); toast('Gestores guardados'); rtZonasPintar();
  });
}

// ----------------------------------------------------------------- vista Créditos en Zonas
const zrPuedeCred = () => !!(RT.zn?.editar || RT.zn?.nivel_editar);
async function zrCredCargar(forzar){
  if (!forzar && ZR.cred && Date.now() - ZR.credAt < 300000) return ZR.cred;
  ZR.cred = await rpc('zonas_creditos', { p_dias:180 }); ZR.credAt = Date.now(); return ZR.cred;
}
// Días de atraso por cliente (de la cartera de cobro cargada), por clave y por nombre
function zrMoraMap(){
  const m = new Map();
  for (const c of (CB.d?.clientes || []).filter(c => !c.residual)){ m.set(c.k, c.dias); m.set(rfKey(c.nombre), c.dias); }
  return m;
}
const zrEnMora = (s, mora) => s.e === 'desembolsada' && (mora.get(s.k) || 0) >= 30;
function zrCredStats(){
  const st = new Map(), mora = zrMoraMap(), areas = rtZonas().filter(z => z.tipo === 'area');
  const nuevo = () => ({ n:0, des:0, mon:0, m30:0, rech:0, den:0, proc:0 });
  const get = id => st.get(id) || (st.set(id, nuevo()), st.get(id));
  const add = (o, s) => { o.n++;
    if (s.e === 'desembolsada'){ o.des++; o.mon += +s.m || 0; if (zrEnMora(s, mora)) o.m30++; }
    else if (s.e === 'rechazada_verificacion') o.rech++; else if (s.e === 'denegada') o.den++; else if (s.e !== 'desistida') o.proc++; };
  const tot = nuevo(); let fuera = 0;
  for (const s of ZR.cred || []){
    const pt = { lat:+s.lat, lng:+s.lng }; add(tot, s);
    for (const a of areas) if (rtDentro(pt, a.pol)) add(get(a.id), s);
    const z = rtZonaDe(pt);
    if (!z.c && !z.s){ fuera++; continue; }
    for (const x of [z.c, z.s].filter(Boolean)) add(get(x.id), s);
    if (z.c && !z.s) add(get('f' + z.c.id), s);
  }
  return { st, tot, fuera };
}
function zrLineaCred(id){
  const s = (ZR.cs || zrCredStats()).st.get(id);
  if (!s?.n) return 'Sin solicitudes con ubicación en los últimos 6 meses';
  return [zrS(s.n, 'solicitud', 'solicitudes'), s.des && `${s.des} desembolsada${s.des === 1 ? '' : 's'} (${rfL0(s.mon)})`,
    s.des && `${zrPct(s.m30, s.des)}% con 30+ días de atraso`, s.rech && `${s.rech} rechazada${s.rech === 1 ? '' : 's'} en la visita`].filter(Boolean).join(' · ');
}
function zrKpisCred(){
  const { tot, fuera } = ZR.cs || zrCredStats();
  const k = (t, v, s, cls = '') => `<div class="mt-kpi ${cls}"><span>${t}</span><b>${v}</b><span class="small">${s}</span></div>`;
  return `<div class="mt-kpis zn-k">${k('Solicitudes con ubicación', tot.n, 'últimos 6 meses')}
    ${k('Desembolsadas', tot.des, rfL0(tot.mon) + ' colocados')}
    ${k('Con 30+ días de atraso', `${zrPct(tot.m30, tot.des)}%`, `${tot.m30} de ${tot.des} desembolsadas`, tot.m30 ? 'cb-alerta' : '')}
    ${k('Rechazadas en la visita', tot.rech, `${tot.den} denegada${tot.den === 1 ? '' : 's'} en análisis`)}
    ${k('Fuera de las zonas', fuera, 'con coordenadas que no caen en ninguna', fuera ? 'cb-alerta' : '')}</div>`;
}
function zrDetCredHTML(z){
  const s = (ZR.cs || zrCredStats()).st.get(z.id) || { n:0, des:0, mon:0, m30:0, rech:0, den:0, proc:0 };
  const f = (t, v, cls = '') => `<div class="zr-cf ${cls}"><span>${t}</span><b>${v}</b></div>`;
  return `<div class="card zn-det"><div class="mt-sec" style="margin:0 0 8px">${esc(z.nombre)} <small>solicitudes de los últimos 6 meses con el domicilio dentro de la zona</small></div>
    ${s.n ? `<div class="zr-cg">${f('Solicitudes', s.n)}${f('En proceso', s.proc)}${f('Desembolsadas', `${s.des} · ${rfL0(s.mon)}`)}
      ${f('Con 30+ días de atraso', s.des ? `${zrPct(s.m30, s.des)}% (${s.m30})` : '—', s.des && zrPct(s.m30, s.des) >= 20 ? 'mal' : '')}
      ${f('Rechazadas en la visita', s.rech, s.rech >= 3 ? 'mal' : '')}${f('Denegadas en análisis', s.den)}</div>` : '<div class="small muted">No hay solicitudes con ubicación dentro de esta zona en los últimos 6 meses.</div>'}
    ${zrDetExtraHTML(z)}</div>`;
}
function zrPuntosCred(LF, map, E){
  const mora = zrMoraMap();
  for (const s of ZR.cred || []){
    const des = s.e === 'desembolsada', col = zrEnMora(s, mora) ? '#B42318' : des ? '#1F9D57' : ['denegada', 'rechazada_verificacion', 'desistida'].includes(s.e) ? '#98A2B3' : '#1877F2';
    LF.circleMarker([+s.lat, +s.lng], { radius:4, weight:1, color:'#fff', fillColor:col, fillOpacity:.95, interactive:!E }).addTo(map)
      .bindTooltip(`${ZR_EST[s.e] || s.e}${s.m ? ' · ' + rfL0(s.m) : ''}${zrEnMora(s, mora) ? ' · 30+ días de atraso' : ''}`);
  }
}
const zrLeyendaCred = () => `<div class="rt-ley small muted zr-ley"><span><i style="background:#1F9D57"></i>desembolsada al día</span><span><i style="background:#B42318"></i>desembolsada con 30+ días</span><span><i style="background:#1877F2"></i>en proceso</span><span><i style="background:#98A2B3"></i>denegada o rechazada</span><span><i class="zr-lr"></i>zona roja</span><span><i class="zr-la"></i>precaución</span></div>`;
const zrVistaSeg = () => zrPuedeCred() ? `<div class="seg zr-vista"><button data-zrv="cobro" class="${ZN.vista !== 'creditos' ? 'on' : ''}">${ico('cash', 'sm')} Cobro</button><button data-zrv="creditos" class="${ZN.vista === 'creditos' ? 'on' : ''}">${ico('file', 'sm')} Créditos</button></div>` : '';
// Zonas marcadas (áreas libres), al final de la lista
function zrAreasHTML(fila){
  const as = rtZonas().filter(z => z.tipo === 'area').sort((a, b) => a.nombre.localeCompare(b.nombre, 'es'));
  return as.length ? `<div class="zr-ah small muted">Zonas marcadas</div>${as.map(z => fila(z, true)).join('')}` : '';
}
function zrBindZonas(box){
  box.querySelectorAll('[data-zrv]').forEach(b => b.onclick = () => run(b, async () => {
    ZN.vista = b.dataset.zrv;
    if (ZN.vista === 'creditos'){ await zrCredCargar(); ZR.cs = zrCredStats(); }
    rtZonasPintar();
  }));
  const sel = rtZonas().find(z => z.id === ZN.sel);
  const n = box.querySelector('#zrNiv'); if (n && sel) n.onclick = () => zrNivelDlg(sel);
  const g = box.querySelector('#zrGes'); if (g && sel) g.onclick = () => zrGestoresDlg(sel);
}
// Antes de pintar la vista Créditos se recalculan los conteos una sola vez
function zrAntesDePintar(){ ZR.cs = ZN.vista === 'creditos' && ZR.cred ? zrCredStats() : null; }

// ----------------------------------------------------------------- solicitudes con el domicilio en zona con riesgo
async function zrSolCargar(forzar){
  if (typeof esGestor === 'function' && esGestor()) return;
  if (!navigator.onLine || (!forzar && Date.now() - ZR.solAt < 60000)) return;
  ZR.solAt = Date.now();
  try { const r = await rpc('solicitudes_zona_riesgo', {}); ZR.sol = new Map((r || []).map(x => [x.id, x])); }
  catch(e){ ZR.solAt = 0; }
}
const zrExc = s => s.zona_excepcion || ZR.sol.get(s.id)?.exc || null;
function zrSolChip(s){
  const x = ZR.sol.get(s.id); if (!x || CERRADAS.includes(s.estado)) return '';
  const n = x.zona?.nivel; if (!ZR_NIV[n]) return '';
  return `<span class="chip ${zrExc(s) ? 'c-gray' : ZR_NIV[n][1]}" title="${esc(x.zona.nombre)}">${ZR_NIV[n][0]}${zrExc(s) ? ' · con excepción' : ''}</span>`;
}
function zrSolAvisoHTML(s){
  const x = ZR.sol.get(s.id); if (!x || !x.zona || s.id < 0 || CERRADAS.includes(s.estado)) return '';
  const z = x.zona, roja = z.nivel === 'roja', nuevo = s.tipo === 'nuevo', exc = zrExc(s), bloquea = roja && nuevo && !exc;
  const donde = x.fuente === 'verificacion' ? 'según el punto que tomó el verificador en el domicilio' : 'según la ubicación del domicilio en la solicitud';
  const mot = ZR_MOT[z.motivo] ? ` (${ZR_MOT[z.motivo].toLowerCase()})` : '';
  let t;
  if (bloquea) t = `<b>Domicilio en zona roja: ${esc(z.nombre)}</b>${mot}, ${donde}. Por ahora no se dan créditos a clientes nuevos ahí, así que no se puede aprobar sin una excepción del administrador.
    <div style="margin-top:4px">Si se deniega, al cliente se le dice: «Por ahora no tenemos cobertura en su sector».</div>`;
  else if (roja && exc) t = `<b>Domicilio en zona roja: ${esc(z.nombre)}</b>, ${donde}. Tiene excepción de ${esc(exc.por_nombre || 'el administrador')}${exc.en ? ' (' + fDate(exc.en) + ')' : ''}: ${esc(exc.nota || '')}`;
  else if (roja) t = `<b>Domicilio en zona roja: ${esc(z.nombre)}</b>${mot}, ${donde}. Como no es cliente nuevo, se puede seguir; tómelo en cuenta para el monto y para la visita.`;
  else t = `<b>Domicilio en zona de precaución: ${esc(z.nombre)}</b>${mot}, ${donde}. La visita, de día y si se puede en pareja.`;
  const btns = [];
  if (bloquea && s.estado === 'en_analisis' && es('analista')) btns.push(`<button class="btn sm bad" data-zrden="${s.id}">Denegar: zona sin cobertura</button>`);
  if (bloquea && rol() === 'admin') btns.push(`<button class="btn sm ghost" data-zrexc="${s.id}">Dar excepción</button>`);
  else if (bloquea) btns.push('<span class="small muted">Si hay una razón para seguir, pida la excepción al administrador.</span>');
  return `<div class="alert ${bloquea ? 'err' : 'warn'} small zr-sol" style="margin-top:8px">${ico('pin', 'sm')} <div>${t}${btns.length ? `<div class="zr-sb">${btns.join('')}</div>` : ''}</div></div>`;
}
function zrBloqueaAprobar(s){
  const x = ZR.sol.get(s.id);
  if (x?.zona?.nivel === 'roja' && s.tipo === 'nuevo' && !zrExc(s))
    throw new Error(`El domicilio está en ${x.zona.nombre}, una zona roja: no se aprueban créditos nuevos ahí sin excepción del administrador.`);
}
function zrExcepcionDlg(id){
  const x = ZR.sol.get(id);
  const w = dialogo(`<h3>Excepción de zona roja</h3>
    <p class="small">El domicilio está en <b>${esc(x?.zona?.nombre || 'una zona roja')}</b>. Con la excepción, esta solicitud puede seguir como cualquier otra. La nota queda en el historial.</p>
    <label class="f">Por qué se hace la excepción</label><textarea id="zrEx" rows="3" placeholder="Ej.: vive en la entrada del sector, junto a la posta policial; el gestor confirmó acceso seguro"></textarea>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="zrExOk">${ico('check', 'sm')} Dar excepción</button></div>`);
  w.querySelector('#zrExOk').onclick = e => run(e.target.closest('button'), async () => {
    const nota = w.querySelector('#zrEx').value.trim(); if (!nota) throw new Error('Escriba por qué se hace la excepción');
    await rpc('solicitud_zona_excepcion', { p_id:id, p_nota:nota });
    const exc = { nota, por_nombre:S.me?.nombre, en:new Date().toISOString() };
    const s = (S.sols || []).find(y => y.id === id); if (s) s.zona_excepcion = exc;
    if (S.detData?.s?.id === id) S.detData.s.zona_excepcion = exc;
    if (x) x.exc = exc;
    await cerrarDialogo(w); toast('Excepción guardada'); if (S.det === id) await abrirDetalle(id, true);
  });
}
document.addEventListener('click', e => {
  const d = e.target.closest('[data-zrden]');
  if (d){
    const x = ZR.sol.get(+d.dataset.zrden), n = document.querySelector('#dNota');
    if (n){ n.value = `Zona sin cobertura para créditos nuevos (${x?.zona?.nombre || 'zona roja'})`; S.dirty = true; n.scrollIntoView({ block:'center', behavior:'smooth' }); n.focus(); toast('Motivo escrito. Revíselo y toque Denegar.'); }
    return;
  }
  const x = e.target.closest('[data-zrexc]'); if (x) zrExcepcionDlg(+x.dataset.zrexc);
});

// ----------------------------------------------------------------- Mi ruta: plan sugerido para hoy
function zrPlanDatos(){
  const P = RT.d?.params || {}, minD = +(P.dias_atraso ?? 30), sinV = +(P.dias_sin_visita ?? 7), hoy = cbHoy(), yo = RT.d?.quien || S.me?.id;
  const mis = rtZonas().filter(z => z.tipo !== 'area' && (z.gestores || []).includes(yo));
  const en = new Set((RT.d?.ruta?.paradas || []).map(p => p.k));
  const enMis = pt => !mis.length || mis.some(z => rtDentro(pt, z.pol));
  const prom = [], atr = [], rojas = [];
  for (const c of (CB.d?.clientes || []).filter(c => !c.residual && !en.has(c.k))){
    const t = rtPunto(c.k, 'dom') ? 'dom' : rtPunto(c.k, 'trab') ? 'trab' : null, pt = t && rtPunto(c.k, t);
    if (!pt || !enMis(pt)) continue;
    const promHoy = !!(c.pr && c.pr.fecha <= hoy && !c.gHoy);
    const uv = RT.ubi.get(c.k + '|dom')?.uv || RT.ubi.get(c.k + '|trab')?.uv, reciente = !!(uv && cbDias(String(uv).slice(0, 10), hoy) < sinV);
    if (!promHoy && !(c.dias >= minD && !reciente)) continue;
    const z = zrRiesgoDe(pt);
    if (z?.nivel === 'roja'){ rojas.push({ c, z }); continue; }
    (promHoy ? prom : atr).push({ c, t, pt, z });
  }
  atr.sort((a, b) => b.c.dias - a.c.dias || b.c.ip - a.c.ip);
  const max = Math.max(0, 15 - prom.length);
  return { mis, prom, atr:atr.slice(0, max), atrTot:atr.length, rojas, minD, sinV };
}
function zrPlanHTML(mia){
  if (!mia || !RT.zn) return '';
  const D = zrPlanDatos(), lista = [...D.prom, ...D.atr];
  if (!lista.length && !D.rojas.length) return '';
  const k = (t, v, s, cls = '') => `<div class="zr-pki ${cls}"><b>${v}</b><span>${t}</span>${s ? `<small>${s}</small>` : ''}</div>`;
  const it = x => `<div class="zr-pl"><b data-rtficha="${esc(x.c.k)}">${esc(cbTitulo(x.c.nombre))}</b>${cpyBtn(cbTitulo(x.c.nombre))}
      ${x.c.pr && D.prom.includes(x) ? `<span class="chip c-blue">Promesa ${rfL0(x.c.pr.monto)}</span>` : `<span class="chip ${x.c.dias > 60 ? 'c-red' : 'c-amber'}">${x.c.dias} días</span>`}
      ${x.z ? zrChipPt(x.pt) : ''}<span class="small muted">${esc(rtZonaNombre(x.pt) || rtSector(x.c.k, x.t) || '')}</span></div>`;
  return `<div class="card zr-plan"><div class="zr-ph"><div><div class="mt-sec" style="margin:0">Plan sugerido para hoy</div>
      <div class="small muted">${D.mis.length ? 'En sus sectores: ' + D.mis.map(z => esc(z.nombre)).join(', ') : 'En toda la cartera: aún no tiene sectores asignados'}</div></div>
      ${lista.length ? `<div class="row" style="gap:8px;flex-wrap:wrap"><button class="mt-b gh" id="zrPlanVer">${ico(ZR.plan ? 'chevU' : 'chevD', 'sm')}${ZR.plan ? 'Ocultar' : 'Ver'} la lista</button><button class="mt-b" id="zrPlanOk">${ico('route', 'sm')}Agregar ${zrS(lista.length, 'parada', 'paradas')} a mi ruta</button></div>` : ''}</div>
    <div class="zr-pk">${k('Promesas de pago de hoy', D.prom.length, 'o vencidas sin gestión')}
      ${k(`Con ${D.minD}+ días sin visita`, D.atr.length, D.atrTot > D.atr.length ? `los ${D.atr.length} con más atraso de ${D.atrTot}` : `sin visita en ${D.sinV} días`)}
      ${k('En zona roja', D.rojas.length, 'fuera de la ruta', D.rojas.length ? 'roja' : '')}</div>
    ${ZR.plan && lista.length ? `<div class="zr-pls">${lista.map(it).join('')}</div>` : ''}
    ${D.rojas.length ? `<div class="alert warn small" style="margin:10px 0 0">${zrS(D.rojas.length, 'cliente', 'clientes')} en zona roja no se agregan: llámelos o visítelos acompañado. ${D.rojas.slice(0, 4).map(x => `<b data-rtficha="${esc(x.c.k)}" class="zr-lk">${esc(cbTitulo(x.c.nombre))}</b>`).join(', ')}${D.rojas.length > 4 ? ` y ${D.rojas.length - 4} más` : ''}.</div>` : ''}</div>`;
}
function zrPlanBind(m){
  const v = m.querySelector('#zrPlanVer'); if (v) v.onclick = () => { ZR.plan = !ZR.plan; pintarRuta(); };
  const ok = m.querySelector('#zrPlanOk');
  if (ok) ok.onclick = () => run(ok, async () => {
    const D = zrPlanDatos(), lista = [...D.prom, ...D.atr], antes = new Set((RT.d?.ruta?.paradas || []).map(p => p.id));
    const n = await rpc('cobro_ruta_agregar', { p_paradas:lista.map(x => ({ k:x.c.k, tipo:x.t })) });
    await rtAutoInsertar(antes);
    toast(n ? `${zrS(n, 'parada agregada', 'paradas agregadas')} a su ruta de hoy, ordenadas por cercanía` : 'Ya estaban en su ruta');
    pintarRuta();
  });
}
