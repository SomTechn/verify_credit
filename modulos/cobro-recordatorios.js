// Recordatorios por grupo y envío automático (27-dic-2026, pedido de Somar)
// Fila en Cobro > Cartera y clientes con 3 botones: «Pagan hoy» (cuota de hoy o promesa para hoy), «En gracia» (1 a 3 días de
// atraso, por sumar mora) y «En mora» (4 días o más). Cada uno abre la lista de quiénes recibirían la plantilla de WhatsApp y
// quiénes no (y por qué); al confirmar, se ponen en la cola de la base y salen poco a poco desde el número de cobro del gestor
// de cada cliente (función cobro-recordatorios), aunque se cierre la app. El admin enciende o apaga el envío automático y
// cambia horas, frecuencias y topes (config_app 'cobro_rec'). Reglas en supabase/migrations/20261227150000_cobro_recordatorios_grupo.sql.
// La misma regla de grupos está copiada en supabase/functions/cobro-recordatorios/index.ts (grupos): si cambia aquí, cambiarla allá.

const CRG = { est:null, t:null, at:0 };
const CRG_G = { hoy:['Pagan hoy', 'Cuota que vence hoy o promesa de pago para hoy'], gracia:['En gracia', `De 1 a ${typeof CBW_GRACIA !== 'undefined' ? CBW_GRACIA : 3} días de atraso: por sumar mora`], mora:['En mora', `Más de ${typeof CBW_GRACIA !== 'undefined' ? CBW_GRACIA : 3} días de atraso`] };
const CRG_CFG0 = { auto:false, grupos:{ hoy:{ on:true, hora:'08:30' }, gracia:{ on:true, hora:'09:30' }, mora:{ on:true, hora:'10:30' } }, gracia_cada:2, mora_cada:3, max_dia:200, por_min:6, desde:'08:00', hasta:'18:00', domingo:false };
const crgCfg = () => { const c = CRG.est?.cfg || {}; return { ...CRG_CFG0, ...c, grupos:{ ...CRG_CFG0.grupos, ...(c.grupos || {}) } }; };

// Grupo de un cliente ya preparado por cbPrep (null = no le toca recordatorio por grupo)
function crgGrupo(c){
  const hoy = cbHoy();
  if (!c.tel || !c.vieja || c.vieja > hoy) return null;
  if (c.deHoy) return 'hoy';
  if (c.residual || c.prFut) return null;
  return c.dias >= 1 && c.dias <= CBW_GRACIA ? 'gracia' : c.dias > CBW_GRACIA ? 'mora' : null;
}
function crgListas(){
  const ids = cbAlcance(), L = { hoy:[], gracia:[], mora:[] };
  for (const c of CB.d?.clientes || []){ if (ids && !ids.includes(c.cartera_id)) continue; const g = crgGrupo(c); if (g) L[g].push(c); }
  for (const g in L) L[g].sort((a, b) => (b.dias ?? 0) - (a.dias ?? 0) || a.nombre.localeCompare(b.nombre));
  return L;
}
// Lo que va a la cola (las mismas variables que el botón Recordatorio; el apodo lo pone la base con el dueño del número)
const crgItem = c => ({ k:c.k, nombre:c.nombre, cartera_id:c.cartera_id, tel:c.tel, plantilla:cbwPlantilla(c), vars:(({ nombre, fecha_cuota, saldo, atraso, fecha_limite }) => ({ nombre, fecha_cuota, saldo, atraso, fecha_limite }))(cbwVars(c)) });

async function crgEstado(forzar){
  if (!forzar && CRG.est && Date.now() - CRG.at < 30000) return CRG.est;
  try { CRG.est = await rpc('cobro_rec_estado', {}); CRG.at = Date.now(); } catch(e){ CRG.est = CRG.est || null; }
  return CRG.est;
}
const crgHoyItems = g => (CRG.est?.items || []).filter(x => !g || x.grupo === g);
const crgCuenta = ls => ({ tot:ls.length, env:ls.filter(x => x.estado === 'enviado').length, pend:ls.filter(x => x.estado === 'pendiente' || x.estado === 'enviando').length,
  err:ls.filter(x => x.estado === 'error').length, omi:ls.filter(x => x.estado === 'omitido' || x.estado === 'cancelado').length });

// Fila de botones (va arriba de la lista de clientes)
function crgFilaHTML(fila){
  if (typeof cbwOn !== 'function' || !cbwOn() || !CB.d) return '';
  if (!CRG.est && !CRG.cargando){ CRG.cargando = 1; crgEstado(true).then(() => { CRG.cargando = 0; if (S.tab === 'cobro' && CB.pest === 'cartera' && !(S.dlgs || []).some(w => w.isConnected)) pintarCobro(); }); }
  const L = crgListas(), cfg = crgCfg(), q = crgCuenta(crgHoyItems()), adm = !!CB.d.admin;
  const auto = cfg.auto ? `Automático ${['hoy', 'gracia', 'mora'].filter(g => cfg.grupos[g]?.on).map(g => cfg.grupos[g].hora).join(' · ') || 'sin grupos'}` : 'Automático apagado';
  return `<div class="crg-w"><span class="crg-t">${ico('send', 'sm')}Recordatorios${ii(`<p>Manda la plantilla de WhatsApp a todo un grupo desde el número de cobro del gestor de cada cliente. Antes de enviar se ve la lista.</p>
      <p><b>Para cuidar el número:</b> un recordatorio por cliente al día; en gracia cada ${cfg.gracia_cada} días y en mora cada ${cfg.mora_cada}; no se manda a quien ya pagó o prometió hoy ni a quien tiene promesa a futuro; salen ${cfg.por_min} por minuto, de ${cfg.desde} a ${cfg.hasta}, máximo ${cfg.max_dia} por número al día.</p><p>Si un cliente escribe que no le escriban ("no me escriban", "dejen de molestar", "stop", "baja"), ya no recibe recordatorios hasta que lo vuelvan a incluir.</p><p>Meta cobra cada mensaje entregado.</p>`, 'Recordatorios por grupo')}</span>
    ${fila('cbRec', ['hoy', 'gracia', 'mora'].map(g => `<button type="button" data-crgg="${g}" title="${esc(CRG_G[g][1])}">${CRG_G[g][0]} <b>${L[g].length}</b></button>`).join('')
      + (q.tot ? `<button type="button" class="crg-av${q.pend ? ' vivo' : ''}" data-crgav>${q.pend ? ico('loader', 'sm') : ico('check', 'sm')}Hoy: ${q.env} enviados${q.pend ? ` · ${q.pend} en cola` : ''}${q.err ? ` · ${q.err} con error` : ''}</button>` : '')
      + `<button type="button" class="crg-au${cfg.auto ? ' on' : ''}" ${adm ? 'data-crgcfg' : 'disabled'} title="${adm ? 'Configurar el envío automático' : 'Lo enciende o apaga el administrador'}">${ico(adm ? 'gear' : 'clock', 'sm')}${esc(auto)}</button>`, 'crg-fw')}</div>`;
}
function crgEnlazar(m){
  m.querySelectorAll('[data-crgg]').forEach(b => b.onclick = () => crgDlg(b.dataset.crgg));
  m.querySelectorAll('[data-crgav]').forEach(b => b.onclick = () => crgAvanceDlg());
  m.querySelectorAll('[data-crgcfg]').forEach(b => b.onclick = () => crgCfgDlg());
  // Mientras haya cola, la fila se actualiza sola
  clearTimeout(CRG.t);
  if (crgCuenta(crgHoyItems()).pend) CRG.t = setTimeout(async () => { if (S.tab !== 'cobro' || CB.pest !== 'cartera') return; await crgEstado(true);
    const w = document.getElementById('cbRecW'); if (w && !(S.dlgs || []).some(x => x.isConnected)) pintarCobro(); }, 15000);
}

// Lista del grupo antes de enviar
async function crgDlg(g){
  const ls = crgListas()[g];
  const w = dialogo(`<h3 style="margin-top:0">${esc(CRG_G[g][0])} · recordatorio por WhatsApp${ii(`${esc(CRG_G[g][1])}. Sale del número de cobro del gestor de cada cliente, con la plantilla que toca según sus días de atraso.`, CRG_G[g][0])}</h3>
    <div class="crg-dl"><div class="empty">Revisando a quién se le puede mandar…</div></div>`);
  w.querySelector('.dlg').classList.add('crg-dlg');
  let mot = {};
  try { mot = ls.length ? await rpc('cobro_rec_previa', { p_grupo:g, p_items:ls.map(c => ({ k:c.k })) }) || {} : {}; }
  catch(e){ w.querySelector('.crg-dl').innerHTML = `<div class="alert err">${esc(errMsg(e))}</div>`; return; }
  const si = ls.filter(c => !mot[c.k] && cbwPlantilla(c)), no = ls.filter(c => mot[c.k] || !cbwPlantilla(c));
  const fila = c => `<tr><td><b>${esc(cbTitulo(c.nombre))}</b>${cpyBtn(cbTitulo(c.nombre))}<div class="small muted">${esc(c.tel || '')}${!cbSoyGestor() && cbCN(c.cartera_id) ? ' · ' + esc(cbCN(c.cartera_id)) : ''}</div></td>
    <td>${c.dias ? `<span class="chip ${c.dias > CBW_GRACIA ? 'c-red' : 'c-amber'}">${c.dias} d</span>` : '<span class="chip c-blue">Hoy</span>'}</td><td class="num">${rfL0(c.bt || c.res)}</td>
    <td class="small">${mot[c.k] ? esc(mot[c.k]) : CBW_PLANT_TXT[cbwPlantilla(c)] || 'Sin plantilla'}${mot[c.k] === 'Pidió que no le escriban' ? ` <button type="button" class="crg-lk" data-crginc="${esc(c.k)}">Volver a incluir</button>` : ''}</td></tr>`;
  const t = (rows, cab) => `<table class="t crg-tb"><thead><tr><th>Cliente</th><th>Atraso</th><th class="num">Monto</th><th>${cab}</th></tr></thead><tbody>${rows.map(fila).join('')}</tbody></table>`;
  w.querySelector('.crg-dl').innerHTML = `
    <div class="mt-kpis crg-k"><div class="mt-kpi g"><span>Se enviarán</span><b>${si.length}</b></div><div class="mt-kpi"><span>No se envían</span><b>${no.length}</b></div>
      <div class="mt-kpi"><span>Tiempo aprox.</span><b>${si.length ? Math.max(1, Math.ceil(si.length / crgCfg().por_min)) + ' min' : '—'}</b></div></div>
    ${si.length ? `<div class="crg-sc">${t(si, 'Plantilla')}</div>` : '<div class="small muted">No hay clientes a quienes mandar en este grupo.</div>'}
    ${no.length ? `<details class="crg-no"><summary>No se envían (${no.length})</summary><div class="crg-sc">${t(no, 'Motivo')}</div></details>` : ''}
    <div class="row crg-bt"><button class="btn ghost" data-close>Cancelar</button>${si.length ? `<button class="btn pri" id="crgOk">${ico('send', 'sm')}Enviar ${si.length}</button>` : ''}</div>`;
  w.querySelectorAll('[data-crginc]').forEach(b => b.onclick = async () => {
    const c = ls.find(x => x.k === b.dataset.crginc); if (!c) return;
    if (!confirm(`¿Volver a mandarle recordatorios a ${cbTitulo(c.nombre)}? Había pedido que no le escribieran.`)) return;
    b.disabled = true;
    try { await rpc('cobro_rec_incluir', { p_clave:c.k }); toast(`${cbPrimerNombre(c.nombre) || 'El cliente'} vuelve a recibir recordatorios`); await cerrarDialogo(w); crgDlg(g); }
    catch(e){ b.disabled = false; toast(errMsg(e), true); }
  });
  const ok = w.querySelector('#crgOk');
  if (ok) ok.onclick = async () => {
    ok.disabled = true; ok.innerHTML = `${ico('loader', 'sm')}Poniendo en la cola…`;
    try {
      const r = await rpc('cobro_rec_encolar', { p_grupo:g, p_items:si.map(crgItem) });
      toast(`${r.encolados} recordatorio${r.encolados === 1 ? '' : 's'} en la cola${r.omitidos?.length ? ` · ${r.omitidos.length} no` : ''}: salen poco a poco`);
      await cerrarDialogo(w); await crgEstado(true); pintarCobro(); crgAvanceDlg(g);
    } catch(e){ ok.disabled = false; ok.innerHTML = `${ico('send', 'sm')}Enviar ${si.length}`; toast(errMsg(e), true); }
  };
}

// Avance de hoy (se actualiza solo mientras está abierto)
async function crgAvanceDlg(g0){
  let g = g0 || '';
  const w = dialogo(`<h3 style="margin-top:0">Recordatorios de hoy${ii('Salen poco a poco desde el servidor, aunque se cierre la app. «Detener» cancela los que aún no salen.', 'Recordatorios de hoy')}</h3><div class="crg-dl"></div>`);
  w.querySelector('.dlg').classList.add('crg-dlg');
  const EST = { pendiente:['En cola', 'c-gray'], enviando:['Enviando', 'c-blue'], enviado:['Enviado', 'c-green'], omitido:['No se envió', 'c-amber'], error:['Error', 'c-red'], cancelado:['Cancelado', 'c-gray'] };
  const pinta = () => {
    const ls = crgHoyItems(g), q = crgCuenta(ls);
    w.querySelector('.crg-dl').innerHTML = `
      <div class="cb-fila crg-gs">${[['', 'Todos'], ...Object.entries(CRG_G).map(([k, v]) => [k, v[0]])].map(([k, t]) => `<button type="button" data-g="${k}" class="${g === k ? 'on' : ''}">${t} <b>${crgHoyItems(k).length}</b></button>`).join('')}</div>
      <div class="crg-bar"><i style="width:${q.tot ? (q.env + q.err + q.omi) / q.tot * 100 : 0}%"></i></div>
      <div class="small">${q.env} enviados · ${q.pend} en cola · ${q.omi} no se enviaron${q.err ? ` · <b class="cb-err">${q.err} con error</b>` : ''}</div>
      ${ls.length ? `<div class="crg-sc"><table class="t crg-tb"><thead><tr><th>Cliente</th><th>Grupo</th><th>Estado</th></tr></thead><tbody>${ls.slice().reverse().map(x => `<tr><td><b>${esc(cbTitulo(x.nombre || x.k))}</b>${x.nombre ? cpyBtn(cbTitulo(x.nombre)) : ''}${x.modo === 'auto' ? ' <span class="chip c-teal">Automático</span>' : ''}</td><td class="small">${esc(CRG_G[x.grupo]?.[0] || x.grupo)}</td>
        <td><span class="chip ${EST[x.estado]?.[1] || ''}">${EST[x.estado]?.[0] || x.estado}</span>${x.motivo ? `<div class="small muted">${esc(x.motivo)}</div>` : ''}</td></tr>`).join('')}</tbody></table></div>` : '<div class="small muted">Hoy no se han puesto recordatorios en la cola.</div>'}
      <div class="row crg-bt">${q.pend ? `<button class="btn ghost crg-stop" id="crgStop">${ico('pause', 'sm')}Detener ${q.pend}</button>` : ''}<button class="btn pri" data-close>Cerrar</button></div>`;
    w.querySelectorAll('[data-g]').forEach(b => b.onclick = () => { g = b.dataset.g; pinta(); });
    const st = w.querySelector('#crgStop');
    if (st) st.onclick = async () => { st.disabled = true; try { const n = await rpc('cobro_rec_cancelar', { p_grupo:g || null }); toast(`${n} recordatorio${n === 1 ? '' : 's'} detenido${n === 1 ? '' : 's'}: no se enviarán`); await crgEstado(true); pinta(); } catch(e){ st.disabled = false; toast(errMsg(e), true); } };
  };
  await crgEstado(true); pinta();
  const iv = setInterval(async () => { if (!w.isConnected){ clearInterval(iv); if (S.tab === 'cobro') pintarCobro(); return; } if (!crgCuenta(crgHoyItems()).pend) return; await crgEstado(true); if (w.isConnected) pinta(); }, 5000);
}

// Configuración del envío automático (solo admin)
async function crgCfgDlg(){
  await crgEstado(true);
  const c = crgCfg(), cor = CRG.est?.corridas || [];
  const fg = g => { const x = c.grupos[g] || {}, r = cor.find(y => y.grupo === g);
    return `<div class="crg-cg"><label class="crg-ck"><input type="checkbox" data-gon="${g}" ${x.on ? 'checked' : ''}> ${esc(CRG_G[g][0])}</label>
      <input type="time" data-gh="${g}" value="${esc(x.hora || '08:30')}" aria-label="Hora de ${esc(CRG_G[g][0])}">
      <span class="small muted">${r ? `Hoy salió a las ${new Date(r.en).toLocaleTimeString('es-HN', { hour:'numeric', minute:'2-digit' })}` : ''}</span></div>`; };
  const n = (id, v, t, min, max, info) => `<label class="crg-n"><span>${t}${info ? ii(info, t) : ''}</span><input type="number" id="${id}" value="${v}" min="${min}" max="${max}" inputmode="numeric"></label>`;
  const w = dialogo(`<h3 style="margin-top:0">Envío automático de recordatorios${ii('<p>Encendido, cada día a la hora de cada grupo se arma la lista de cada gestor con número de cobro (la misma que ven con los botones) y sale sola desde su número, sin que el gestor toque nada.</p><p>Apagado, solo salen los que el gestor manda con los botones.</p>', 'Envío automático')}</h3>
    <label class="crg-sw"><input type="checkbox" id="crgAuto" ${c.auto ? 'checked' : ''}><span><b>Encendido</b><small>${c.auto ? 'Sale solo todos los días' : 'Apagado: solo con los botones'}</small></span></label>
    <div class="crg-sec">Grupos y hora${ii('A esa hora se arma la lista del grupo. Los mensajes salen poco a poco a partir de esa hora.', 'Grupos y hora')}</div>
    ${['hoy', 'gracia', 'mora'].map(fg).join('')}
    <div class="crg-sec">Cuidado del número</div>
    <div class="crg-ns">${n('crgGc', c.gracia_cada, 'En gracia, cada (días)', 1, 7, 'Días mínimos entre dos recordatorios al mismo cliente en sus días de gracia.')}
      ${n('crgMc', c.mora_cada, 'En mora, cada (días)', 1, 15, 'Días mínimos entre dos recordatorios al mismo cliente en mora. Mandar todos los días a quien no paga hace que lo bloqueen o lo reporten.')}
      ${n('crgMax', c.max_dia, 'Máximo por número al día', 10, 1000, 'Tope de recordatorios por número de gestor al día, contando botones y automático. Meta también tiene su propio límite por cuenta.')}
      ${n('crgPm', c.por_min, 'Mensajes por minuto', 1, 20, 'Salen de a poco, con pausas al azar entre uno y otro, para no parecer envío masivo.')}</div>
    <div class="crg-ns"><label class="crg-n"><span>Desde</span><input type="time" id="crgDe" value="${esc(c.desde)}"></label><label class="crg-n"><span>Hasta</span><input type="time" id="crgHa" value="${esc(c.hasta)}"></label>
      <label class="crg-ck crg-dom"><input type="checkbox" id="crgDom" ${c.domingo ? 'checked' : ''}> También domingos</label></div>
    <div class="row crg-bt"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="crgGuardar">Guardar</button></div>`);
  w.querySelector('.dlg').classList.add('crg-dlg');
  const ent = (id, a, b, d) => { const v = Math.round(+w.querySelector(id).value); return v >= a && v <= b ? v : d; };
  w.querySelector('#crgAuto').onchange = e => { e.target.nextElementSibling.querySelector('small').textContent = e.target.checked ? 'Sale solo todos los días' : 'Apagado: solo con los botones'; };
  w.querySelector('#crgGuardar').onclick = async ev => {
    const b = ev.currentTarget, de = w.querySelector('#crgDe').value || '08:00', ha = w.querySelector('#crgHa').value || '18:00';
    if (ha <= de){ toast('La hora «Hasta» debe ser después de «Desde»', true); return; }
    const nv = { auto:w.querySelector('#crgAuto').checked,
      grupos:Object.fromEntries(['hoy', 'gracia', 'mora'].map(g => [g, { on:w.querySelector(`[data-gon="${g}"]`).checked, hora:w.querySelector(`[data-gh="${g}"]`).value || CRG_CFG0.grupos[g].hora }])),
      gracia_cada:ent('#crgGc', 1, 7, 2), mora_cada:ent('#crgMc', 1, 15, 3), max_dia:ent('#crgMax', 10, 1000, 200), por_min:ent('#crgPm', 1, 20, 6), desde:de, hasta:ha, domingo:w.querySelector('#crgDom').checked };
    b.disabled = true;
    try {
      const { error } = await sb.from('config_app').upsert({ clave:'cobro_rec', valor:JSON.stringify(nv) }); if (error) throw error;
      CRG.est = { ...(CRG.est || {}), cfg:nv };
      toast(nv.auto ? 'Envío automático encendido' : 'Envío automático apagado');
      await cerrarDialogo(w); pintarCobro();
    } catch(e){ b.disabled = false; toast(errMsg(e), true); }
  };
}
