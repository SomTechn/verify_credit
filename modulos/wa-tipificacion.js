// =====================================================================================================
// VerifyCredit · WhatsApp · Tipificación de cada caso (pedido de Somar 14-dic-2026, fase 1 del centro de atención)
// Cada conversación es un caso con motivo (Crédito, Cobros, Atención al cliente), tipo de gestión (nuevo ingreso,
// refinanciamiento, reingreso…) y resultado. El sistema propone el tipo cruzando el teléfono con clientes, préstamos
// y solicitudes (función wa_tip_sugerida); la asistente lo confirma. Ningún caso se cierra sin resultado.
// Base: tabla wa_tipificaciones (catálogo que edita el admin), columnas tip_* de wa_casos y funciones wa_tip_info,
// wa_tipificar y wa_cerrar_caso. Usa funciones comunes del index: S, sb, rpc, $, esc, ico, dialogo, cerrarDialogo,
// run, toast, rol, WA, waNomV, pintarWhatsapp, waCargar, errMsg, calPct.
// =====================================================================================================

const TIP = { cat:null, cargando:false, info:{}, pidiendo:{}, lista:{} };

// Tipo de gestión guardado de todos los chats (para la lista y los requisitos sin abrir cada chat)
async function tipCargarLista(){
  try { const r = await rpc('wa_tip_lista', {}); TIP.lista = r || {}; } catch(e){}
}

async function tipCargarCat(forzar){
  if ((TIP.cat && !forzar) || TIP.cargando) return TIP.cat;
  TIP.cargando = true;
  try { const { data, error } = await sb.from('wa_tipificaciones').select('*').order('orden').order('nombre'); if (error) throw error; TIP.cat = data || []; }
  catch(e){ TIP.cat = TIP.cat || null; }
  finally { TIP.cargando = false; }
  return TIP.cat;
}
const tipLista = (tipo, padre, todos) => (TIP.cat || []).filter(x => x.tipo === tipo && (todos || x.activo) && (padre === undefined || x.padre === padre));
const tipNom = (tipo, clave) => (TIP.cat || []).find(x => x.tipo === tipo && x.clave === clave)?.nombre || clave || '';

async function tipInfo(tel, forzar){
  if (!tel || (TIP.info[tel] && !forzar) || TIP.pidiendo[tel]) return TIP.info[tel];
  TIP.pidiendo[tel] = true;
  try { await tipCargarCat(); TIP.info[tel] = await rpc('wa_tip_info', { p_tel: tel }) || {}; }
  catch(e){ TIP.info[tel] = { error: errMsg(e) }; }
  finally { delete TIP.pidiendo[tel]; }
  const sub = TIP.info[tel]?.submotivo || '';
  if (sub !== (TIP.lista[tel] || '')){ if (sub) TIP.lista[tel] = sub; else delete TIP.lista[tel]; if (WA.sel === tel && S.tab === 'whatsapp'){ waRepintar(); return TIP.info[tel]; } }
  const box = $('#main .wa-perfil #tipBox');
  if (box && WA.sel === tel){ box.outerHTML = tipBloque(tel, box.dataset.solo === '1'); tipEnlazar($('#main .wa-perfil'), tel); }
  return TIP.info[tel];
}

// Lo que está elegido (guardado o propuesto)
function tipActual(tel){
  const i = TIP.info[tel] || {}, s = i.sugerida || {};
  return { motivo: i.motivo || s.motivo || '', submotivo: i.submotivo || s.submotivo || '', guardado: !!i.submotivo && !i.auto, razon: s.razon || '', i };
}

// Bloque «Tipo de gestión» del panel del cliente. solo = de lectura (chat ya pasado o cerrado)
function tipBloque(tel, solo){
  const i = TIP.info[tel];
  if (!i){ tipInfo(tel); return `<div class="tip-box" id="tipBox" data-solo="${solo ? 1 : 0}"><div class="tip-h"><b>Tipo de gestión</b></div><div class="small muted">Cargando…</div></div>`; }
  if (i.error) return `<div class="tip-box" id="tipBox" data-solo="${solo ? 1 : 0}"><div class="tip-h"><b>Tipo de gestión</b></div><div class="small muted">${esc(i.error)}</div></div>`;
  const a = tipActual(tel), s = i.sugerida || {};
  const aviso = s.razon ? `<div class="tip-sug${s.prestamo === 'atraso' ? ' w' : ''}">${ico('alert','sm')}<span>${esc(s.razon)}${s.cliente ? ' · ' + esc(s.cliente) : ''}</span></div>` : '';
  if (solo){
    return `<div class="tip-box" id="tipBox" data-solo="1"><div class="tip-h"><b>Tipo de gestión</b></div>
      <div class="tip-ro">${a.guardado ? `${esc(tipNom('motivo', a.motivo))} · <b>${esc(tipNom('submotivo', a.submotivo))}</b>` : a.submotivo ? `${esc(tipNom('submotivo', a.submotivo))} <span class="muted">(propuesto, sin confirmar)</span>` : '<span class="muted">Sin tipificar</span>'}</div>
      ${i.resultado ? `<div class="small">Resultado: <b>${esc(tipNom('resultado', i.resultado))}</b>${(i.perdidas?.length ? i.perdidas : i.perdida ? [i.perdida] : []).length ? ' · ' + esc((i.perdidas?.length ? i.perdidas : [i.perdida]).map(x => tipNom('perdida', x)).join(', ')) : ''}</div>` : ''}
      ${!a.guardado && aviso ? aviso : ''}</div>`;
  }
  const opM = tipLista('motivo').map(x => `<option value="${x.clave}"${x.clave === a.motivo ? ' selected' : ''}>${esc(x.nombre)}</option>`).join('');
  const opS = tipLista('submotivo', a.motivo).map(x => `<option value="${x.clave}"${x.clave === a.submotivo ? ' selected' : ''}>${esc(x.nombre)}</option>`).join('');
  return `<div class="tip-box" id="tipBox" data-solo="0">
    <div class="tip-h"><b>Tipo de gestión</b>${a.guardado ? `<span class="chip c-green">${ico('check','sm')}Confirmado</span>` : '<span class="chip c-amber">Propuesto · confirme</span>'}</div>
    ${aviso}
    <div class="grid2"><div><label class="f" for="tipM">Motivo</label><select id="tipM">${opM}</select></div>
      <div><label class="f" for="tipS">Tipo</label><select id="tipS"><option value="">Elija…</option>${opS}</select></div></div>
    ${a.guardado ? '' : `<button type="button" class="btn sm ghost" id="tipOk">${ico('check','sm')}Confirmar tipo de gestión</button>`}
  </div>`;
}

function tipEnlazar(box, tel){
  if (!box) return;
  const m = box.querySelector('#tipM'), s = box.querySelector('#tipS'); if (!m || !s) return;
  const guardar = async () => {
    if (!m.value || !s.value) return;
    await rpc('wa_tipificar', { p_tel: tel, p_motivo: m.value, p_submotivo: s.value });
    Object.assign(TIP.info[tel] ||= {}, { motivo: m.value, submotivo: s.value, auto: false, en: new Date().toISOString(), por: S.me?.id });
    TIP.lista[tel] = s.value;
  };
  // Los requisitos cambian según el tipo (refinanciamiento pide menos): se repinta todo el panel
  const repintar = () => { if (document.activeElement && box.contains(document.activeElement)) document.activeElement.blur(); pintarWhatsapp(); };
  m.onchange = () => {
    s.innerHTML = '<option value="">Elija…</option>' + tipLista('submotivo', m.value).map(x => `<option value="${x.clave}">${esc(x.nombre)}</option>`).join('');
  };
  s.onchange = () => { if (!s.value) return; guardar().then(() => { toast('Tipo de gestión guardado: ' + tipNom('submotivo', s.value)); repintar(); }).catch(e => toast(errMsg(e), true)); };
  const ok = box.querySelector('#tipOk');
  if (ok) ok.onclick = e => run(e.currentTarget, async () => { if (!s.value) throw new Error('Elija el tipo de gestión'); await guardar(); toast('Tipo de gestión confirmado: ' + tipNom('submotivo', s.value)); repintar(); });
}

// Antes de pasar al asesor: el caso debe quedar tipificado (si solo está propuesto, se guarda lo que está en pantalla)
async function tipAsegurar(tel){
  const box = $('#main .wa-perfil'), m = box?.querySelector('#tipM')?.value, s = box?.querySelector('#tipS')?.value;
  const i = TIP.info[tel];
  if (i?.submotivo && !i.auto && (!m || (m === i.motivo && s === i.submotivo))) return;
  if (!m || !s) throw new Error('Elija el tipo de gestión antes de pasarlo');
  await rpc('wa_tipificar', { p_tel: tel, p_motivo: m, p_submotivo: s });
  Object.assign(TIP.info[tel] ||= {}, { motivo: m, submotivo: s, auto: false }); TIP.lista[tel] = s;
}

// Cerrar el caso: motivo, tipo y resultado obligatorios; «No califica» y «No le interesó» piden el porqué.
// Los resultados y los porqués salen según el tipo de gestión (columna aplica: claves de tipo o de motivo; vacía = todos).
const tipAplica = (x, m, s) => !x.aplica || !x.aplica.length || (!!s && x.aplica.includes(s)) || (!!m && x.aplica.includes(m));
async function tipCerrarDlg(tel, perfil){
  await tipCargarCat(); if (!TIP.info[tel]) await tipInfo(tel);
  if (!TIP.cat) return toast('No se pudo cargar el catálogo. Revise la señal.', true);
  const c = WA.convs.find(x => x.telefono === tel), box = $('#main .wa-perfil');
  const a = tipActual(tel), m0 = box?.querySelector('#tipM')?.value || a.motivo, s0 = box?.querySelector('#tipS')?.value || a.submotivo;
  const op = (n, v, t, on, ck) => `<label class="tip-op${on ? ' on' : ''}"><input type="${ck ? 'checkbox' : 'radio'}" name="${n}" value="${v}"${on ? ' checked' : ''}><span>${esc(t)}</span></label>`;
  const w = dialogo(`<h3>Cerrar caso · ${esc(waNomV(c || { telefono: tel }))}${ii(`Elija el resultado. Es obligatorio y alimenta las estadísticas. El cliente no recibe ningún mensaje. Los resultados y los motivos cambian según el tipo de gestión.`, 'Cerrar caso')}</h3>
    <div class="small muted">Elija el resultado (obligatorio).</div>
    <div class="grid2" style="margin-top:10px"><div><label class="f" for="tcM">Motivo <span class="tip-req">*</span></label><select id="tcM">${tipLista('motivo').map(x => `<option value="${x.clave}"${x.clave === m0 ? ' selected' : ''}>${esc(x.nombre)}</option>`).join('')}</select></div>
      <div><label class="f" for="tcS">Tipo de gestión <span class="tip-req">*</span></label><select id="tcS"></select></div></div>
    <label class="f">Resultado <span class="tip-req">*</span></label><div class="tip-ops" id="tcR"></div>
    <div id="tcPW" hidden><label class="f" id="tcPL">Motivo <span class="tip-req">*</span> <span class="muted" style="font-weight:400">(puede marcar varios)</span></label><div class="tip-ops" id="tcP"></div></div>
    <label class="f" for="tcN">Nota (opcional)</label><textarea id="tcN" rows="2" maxlength="300" placeholder="Lo que conviene saber si el cliente vuelve a escribir"></textarea>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="tcOk">Cerrar caso</button></div>`);
  const mS = w.querySelector('#tcM'), sS = w.querySelector('#tcS');
  const rv = () => w.querySelector('input[name="tcR"]:checked')?.value || '';
  const pv = () => [...w.querySelectorAll('input[name="tcP"]:checked')].map(i => i.value);
  const marcar = id => w.querySelectorAll(id + ' .tip-op').forEach(l => l.classList.toggle('on', l.querySelector('input').checked));
  // Porqués del resultado elegido que aplican al tipo de gestión; se pueden marcar varios (se conservan los marcados que sigan en la lista)
  const perdidas = () => {
    const r = rv(), antes = pv(), pide = ['no_califica','no_interesa'].includes(r);
    const ps = pide ? tipLista('perdida', r).filter(x => tipAplica(x, mS.value, sS.value)).sort((a, b) => (a.nombre === 'Otro') - (b.nombre === 'Otro')) : [];
    w.querySelector('#tcPW').hidden = !pide;
    w.querySelector('#tcPL').firstChild.textContent = r === 'no_califica' ? 'Por qué no califica ' : 'Por qué no le interesó ';
    w.querySelector('#tcP').innerHTML = !sS.value ? '<div class="small muted">Elija primero el tipo de gestión.</div>' : ps.map(x => op('tcP', x.clave, x.nombre, antes.includes(x.clave), true)).join('');
  };
  const resultados = () => {
    const antes = rv(), rs = tipLista('resultado').filter(x => x.clave !== 'asesor' && tipAplica(x, mS.value, sS.value));
    w.querySelector('#tcR').innerHTML = rs.map(x => op('tcR', x.clave, x.nombre, x.clave === antes)).join('');
    perdidas();
  };
  const subs = sel => { sS.innerHTML = '<option value="">Elija…</option>' + tipLista('submotivo', mS.value).map(x => `<option value="${x.clave}"${x.clave === sel ? ' selected' : ''}>${esc(x.nombre)}</option>`).join(''); };
  subs(s0); resultados();
  mS.onchange = () => { subs(''); resultados(); };
  sS.onchange = resultados;
  w.querySelector('#tcR').onchange = () => { marcar('#tcR'); perdidas(); };
  w.querySelector('#tcP').onchange = () => marcar('#tcP');
  w.querySelector('#tcOk').onclick = e => run(e.currentTarget, async () => {
    const r = rv(), ps = pv(), p = ps[0] || null;
    if (!mS.value || !sS.value) throw new Error('Elija el motivo y el tipo de gestión');
    if (!r) throw new Error('Elija el resultado');
    if (['no_califica','no_interesa'].includes(r) && !ps.length) throw new Error(r === 'no_califica' ? 'Elija por qué no califica' : 'Elija por qué no le interesó');
    await rpc('wa_cerrar_caso', { p_tel: tel, p_motivo: mS.value, p_submotivo: sS.value, p_resultado: r, p_perdida: p, p_perdidas: ps.length ? ps : null, p_nota: w.querySelector('#tcN').value.trim() || null, p_perfil: perfil || null });
    Object.assign(TIP.info[tel] ||= {}, { motivo: mS.value, submotivo: sS.value, resultado: r, perdida: p, perdidas: ps });
    if (c){ c.etapa = r === 'no_califica' ? 'no_aplica' : 'cerrado'; c.no_aplica_motivo = tipNom('resultado', r) + (ps.length ? ': ' + ps.map(x => tipNom('perdida', x)).join(', ') : ''); c.pasado_por = S.me.id; c.pasado_en = new Date().toISOString(); }
    await cerrarDialogo(w);
    toast('Caso cerrado: ' + tipNom('resultado', r)); pintarWhatsapp(); waCargar();
  });
}

// ---------- Estadísticas (diálogo de Calidad de la atención, solo admin y gerencia) ----------
function tipEstadisticas(L){
  if (!TIP.cat){ tipCargarCat().then(() => typeof calPintar === 'function' && calPintar()); return ''; }
  const n = L.length, cnt = f => L.filter(f).length;
  const cred = L.filter(k => k.tip_motivo === 'credito' || !k.tip_motivo);
  const pasos = [
    ['Escribieron (crédito o sin tipificar)', cred.length],
    ['Pasados al asesor', cred.filter(k => k.resultado === 'asesora').length],
    ['Con solicitud', cred.filter(k => k.solicitud_id).length],
    ['Desembolsados', cred.filter(k => k.sol_estado === 'desembolsada').length],
  ];
  const max = pasos[0][1] || 1;
  const embudo = `<div class="tip-emb">${pasos.map(([t, v], i) => `<div class="tip-er"><span>${t}</span><div class="tip-et"><i style="width:${Math.max(v ? 2 : 0, v * 100 / max)}%"></i></div>
    <b>${v}</b><span class="small muted">${i ? calPct(v, pasos[i - 1][1]) + ' de la anterior' : ''}</span></div>`).join('')}</div>`;
  const sinTip = cnt(k => !k.tip_submotivo);
  const porSub = tipLista('submotivo', undefined, true).map(x => {
    const ls = L.filter(k => k.tip_submotivo === x.clave); if (!ls.length) return '';
    return `<tr><td>${esc(tipNom('motivo', x.padre))}</td><td><b>${esc(x.nombre)}</b></td><td class="num">${ls.length}</td>
      <td class="num">${ls.filter(k => k.resultado === 'asesora').length}</td><td class="num">${ls.filter(k => k.solicitud_id).length}</td>
      <td class="num">${ls.filter(k => k.sol_estado === 'desembolsada').length}</td><td class="num">${calPct(ls.filter(k => k.sol_estado === 'desembolsada').length, ls.length)}</td></tr>`;
  }).join('');
  const perd = tipLista('perdida', undefined, true).map(x => [x, cnt(k => k.tip_perdidas?.length ? k.tip_perdidas.includes(x.clave) : k.tip_perdida === x.clave)]).filter(([, v]) => v).sort((a, b) => b[1] - a[1]);
  const sr = cnt(k => k.tip_resultado === 'sin_respuesta' || (k.cierre === 'sin_respuesta' && !k.tip_resultado));
  const perdidas = [...perd.map(([x, v]) => [`${tipNom('resultado', x.padre)}: ${x.nombre}`, v]), ...(sr ? [['Sin respuesta', sr]] : [])].sort((a, b) => b[1] - a[1]);
  const pmax = perdidas[0]?.[1] || 1;
  return `<h3 style="margin:14px 0 6px">Tipo de gestión y embudo</h3>
    <div class="small muted">Casos de crédito desde que el cliente escribe hasta el desembolso.${sinTip ? ` ${sinTip} de ${n} casos todavía no tienen tipo de gestión.` : ''}</div>
    ${embudo}
    <div class="tbl-wrap"><table class="t"><thead><tr><th>Motivo</th><th>Tipo de gestión</th><th class="num">Casos</th><th class="num">Al asesor</th><th class="num">Con solicitud</th><th class="num">Desembolsados</th><th class="num">Conversión</th></tr></thead>
      <tbody>${porSub || '<tr><td colspan="7" class="muted">Todavía no hay casos tipificados en este período.</td></tr>'}</tbody></table></div>
    <h3 style="margin:14px 0 6px">Por qué se pierden</h3>
    ${perdidas.length ? `<div class="tip-emb">${perdidas.map(([t, v]) => `<div class="tip-er"><span>${esc(t)}</span><div class="tip-et p"><i style="width:${v * 100 / pmax}%"></i></div><b>${v}</b><span></span></div>`).join('')}</div>`
      : '<div class="small muted">Sin casos cerrados como «No califica», «No le interesó» o «Sin respuesta» en este período.</div>'}
    ${rol() === 'admin' ? `<div style="margin-top:10px"><button class="btn sm ghost" data-tipadm>${ico('edit','sm')}Editar tipos de gestión y resultados</button></div>` : ''}`;
}
document.addEventListener('click', e => { if (e.target.closest('[data-tipadm]')) tipAdmin(); });

// ---------- Catálogo (solo admin) ----------
async function tipAdmin(){
  if (rol() !== 'admin') return;
  await tipCargarCat(true);
  const grupos = [['motivo','Motivos'], ['submotivo','Tipos de gestión'], ['resultado','Resultados'], ['perdida','Motivos de pérdida']];
  const padreNom = x => x.tipo === 'submotivo' ? tipNom('motivo', x.padre) : x.tipo === 'perdida' ? tipNom('resultado', x.padre) : '';
  const conAplica = t => t === 'resultado' || t === 'perdida';
  const aplicaNom = x => !x.aplica?.length ? 'Todos' : x.aplica.map(k => tipNom('submotivo', k) !== k ? tipNom('submotivo', k) : tipNom('motivo', k)).join(', ');
  const fila = x => `<tr><td>${esc(x.nombre)}</td><td class="muted">${esc(padreNom(x))}</td>
    ${conAplica(x.tipo) ? `<td>${x.clave === 'asesor' ? '' : `<button class="btn sm ghost tip-apl" data-tipapl="${x.id}" title="${esc(aplicaNom(x))}">${esc(aplicaNom(x))}</button>`}</td>` : ''}
    <td class="num">${x.orden}</td>
    <td><label class="chk"><input type="checkbox" data-tipact="${x.id}"${x.activo ? ' checked' : ''}${x.clave === 'asesor' ? ' disabled' : ''}> Activo</label></td>
    <td><button class="btn sm ghost" data-tipren="${x.id}">${ico('edit','sm')}Renombrar</button></td></tr>`;
  const w = dialogo(`<h3>Tipos de gestión y resultados${ii(`Lo que la asistente elige al tipificar y al cerrar un caso. Lo que se desactiva deja de salir en las listas, pero los casos viejos lo conservan.`, 'Tipos de gestión y resultados')}</h3>
    ${grupos.map(([t, nom]) => `<h4 style="margin:14px 0 6px">${nom}</h4><div class="tbl-wrap"><table class="t small"><thead><tr><th>Nombre</th><th>${t === 'submotivo' ? 'Motivo' : t === 'perdida' ? 'Resultado' : ''}</th>${conAplica(t) ? `<th>Sale en${ii('Tipos de gestión donde sale esta opción al cerrar un caso. Todos = sale siempre.', 'Sale en')}</th>` : ''}<th class="num">Orden</th><th></th><th></th></tr></thead>
      <tbody>${tipLista(t, undefined, true).map(fila).join('')}</tbody></table></div>
      ${t === 'resultado' ? '' : `<button class="btn sm ghost" data-tipnuevo="${t}">${ico('plus','sm')}Agregar</button>`}`).join('')}
    <div class="btns"><button class="btn pri" data-close>Listo</button></div>`, { pantalla:'Tipos de gestión' });
  const recargar = async () => { await cerrarDialogo(w); tipAdmin(); };
  w.addEventListener('change', e => { const a = e.target.closest('[data-tipact]'); if (!a) return;
    sb.from('wa_tipificaciones').update({ activo: a.checked, actualizado_en: new Date().toISOString(), actualizado_por: S.me.id }).eq('id', +a.dataset.tipact)
      .then(({ error }) => { if (error) return toast(errMsg(error), true); toast(a.checked ? 'Activado' : 'Desactivado'); tipCargarCat(true); }); });
  w.addEventListener('click', e => {
    const rn = e.target.closest('[data-tipren]');
    if (rn) return run(rn, async () => { const x = TIP.cat.find(y => y.id === +rn.dataset.tipren); const v = prompt('Nuevo nombre', x?.nombre || ''); if (!v || !v.trim() || v.trim() === x.nombre) return;
      const { error } = await sb.from('wa_tipificaciones').update({ nombre: v.trim().slice(0, 80), actualizado_en: new Date().toISOString(), actualizado_por: S.me.id }).eq('id', x.id); if (error) throw error;
      toast('Nombre guardado'); await recargar(); });
    const ap = e.target.closest('[data-tipapl]');
    if (ap) return tipAplicaDlg(TIP.cat.find(y => y.id === +ap.dataset.tipapl), recargar);
    const nv = e.target.closest('[data-tipnuevo]');
    if (nv) return tipNuevoDlg(nv.dataset.tipnuevo, recargar);
  });
}
// Dónde sale un resultado o motivo de pérdida: por motivo completo o por tipo de gestión (nada marcado = todos)
function tipAplicaDlg(x, despues){
  if (!x) return;
  const ap = new Set(x.aplica || []);
  const ck = (k, t, b) => `<label class="tip-op${ap.has(k) ? ' on' : ''}"><input type="checkbox" value="${k}"${ap.has(k) ? ' checked' : ''}><span>${b ? `<b>${esc(t)}</b>` : esc(t)}</span></label>`;
  const w = dialogo(`<h3>Dónde sale · ${esc(x.nombre)}${ii('Marque los tipos de gestión donde sale esta opción al cerrar un caso. Marcar un motivo (en negrita) lo incluye completo. Sin nada marcado, sale en todos.', 'Dónde sale')}</h3>
    ${tipLista('motivo', undefined, true).map(m => `<label class="f">${esc(m.nombre)}</label><div class="tip-ops">${ck(m.clave, 'Todo ' + m.nombre, true)}${tipLista('submotivo', m.clave, true).map(sm => ck(sm.clave, sm.nombre)).join('')}</div>`).join('')}
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="taOk">Guardar</button></div>`);
  w.addEventListener('change', () => w.querySelectorAll('.tip-op').forEach(l => l.classList.toggle('on', l.querySelector('input').checked)));
  w.querySelector('#taOk').onclick = e => run(e.currentTarget, async () => {
    const v = [...w.querySelectorAll('.tip-op input:checked')].map(i => i.value);
    const { error } = await sb.from('wa_tipificaciones').update({ aplica: v.length ? v : null, actualizado_en: new Date().toISOString(), actualizado_por: S.me.id }).eq('id', x.id); if (error) throw error;
    toast('Guardado'); await cerrarDialogo(w); despues && despues();
  });
}
function tipNuevoDlg(tipo, despues){
  const padres = tipo === 'submotivo' ? tipLista('motivo') : tipo === 'perdida' ? tipLista('resultado').filter(x => ['no_califica','no_interesa'].includes(x.clave)) : [];
  const w = dialogo(`<h3>Agregar ${tipo === 'motivo' ? 'motivo' : tipo === 'submotivo' ? 'tipo de gestión' : 'motivo de pérdida'}</h3>
    <label class="f" for="tnN">Nombre</label><input id="tnN" maxlength="80" autocomplete="off">
    ${padres.length ? `<label class="f" for="tnP">${tipo === 'submotivo' ? 'Motivo' : 'Resultado'}</label><select id="tnP">${padres.map(x => `<option value="${x.clave}">${esc(x.nombre)}</option>`).join('')}</select>` : ''}
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="tnOk">Agregar</button></div>`);
  w.querySelector('#tnN').focus();
  w.querySelector('#tnOk').onclick = e => run(e.currentTarget, async () => {
    const nom = w.querySelector('#tnN').value.replace(/\s+/g, ' ').trim(); if (!nom) throw new Error('Escriba el nombre');
    const padre = w.querySelector('#tnP')?.value || null;
    const clave = nom.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, '_').replace(/^_|_$/g, '').slice(0, 40) + '_' + Date.now().toString(36).slice(-4);
    const orden = Math.max(0, ...tipLista(tipo, padre ?? undefined, true).map(x => x.orden)) + 1;
    const { error } = await sb.from('wa_tipificaciones').insert({ tipo, clave, nombre: nom, padre, orden, actualizado_por: S.me.id }); if (error) throw error;
    toast('Agregado: ' + nom); await cerrarDialogo(w); despues && despues();
  });
}
