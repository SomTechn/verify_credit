// =====================================================================================================
// VerifyCredit · WhatsApp · Revisión del bot (pedido de Somar 30-dic-2026)
// Lo que el bot de crédito negó o pasó a la asesora (fuera de horario), para que la asistente lo revise al día siguiente
// y marque «Correcto» o «Reabrir» (el chat vuelve a Por filtrar). Con las marcas se ve qué tanto se equivoca el bot y en qué regla.
// Los datos salen de la función wa_bot_revision de la base: una sola consulta al abrir la pantalla o cambiar el período.
// No se actualiza sola, para no sumar carga a la base en hora pico (caída del 29-dic-2026).
// Usa del index: S, WA, rpc, esc, ico, ii, dialogo, cerrarDialogo, cbFilaFlechas, toast, errMsg, TZ, waTelFmt, waNom1,
// waAbrir, pintarTabs, pintar; de comun/fechas.js: fechaDM, fechaDMY, fechaDiaDMY, horaHN.
// =====================================================================================================

const WBR = { per:'7d', ver:'pend', datos:null, cargando:false, err:null, w:null, seq:0, ocup:{} };
const WBR_PER = [['hoy','Hoy'], ['ayer','Ayer'], ['7d','Últimos 7 días'], ['30d','Últimos 30 días']];
// Reglas del bot: [nombre, ¿negó?] — el nombre de cada flujo de BuilderBot
const WBR_REGLA = {
  ingreso:['No aplica · ingresos', 1], zona:['No aplica · zona', 1], rubro:['No aplica · rubro', 1],
  comerciante:['No aplica · comerciante', 1], efectivo:['No aplica · efectivo o edad', 1],
  asesor:['Pasó a asesora', 0], expediente:['Pasó · expediente completo', 0], refi:['Pasó · refinanciamiento', 0], cobro:['Pasó a cobro', 0]
};
const WBR_VER = [['pend','Sin revisar', d => !d.m], ['nego','Negó', d => wbrNego(d)], ['paso','Pasó', d => !wbrNego(d)],
  ['reab','Reabiertos', d => d.m === 'reabrir'], ['ok','Correctos', d => d.m === 'correcto'], ['todos','Todos', () => true]];
const wbrNego = d => !!(WBR_REGLA[d.r] || [])[1];
const wbrNom = r => (WBR_REGLA[r] || [r])[0];
const wbrN = n => Number(n || 0).toLocaleString('es-HN');
const wbrPct = (a, b) => b ? Math.round(a * 100 / b) + '%' : '—';

function wbrRango(){
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone:TZ }), d = new Date(hoy + 'T12:00'), f = x => x.toLocaleDateString('en-CA');
  const menos = n => { const a = new Date(d); a.setDate(a.getDate() - n); return f(a); };
  if (WBR.per === 'hoy') return [hoy, hoy];
  if (WBR.per === 'ayer') return [menos(1), menos(1)];
  if (WBR.per === '30d') return [menos(29), hoy];
  return [menos(6), hoy];
}

function wbrAbrir(){
  WBR.datos = null; WBR.err = null; WBR.ocup = {};
  WBR.w = dialogo('<div id="wbrC" class="wbr"></div>', { pantalla:'Revisión del bot' });
  WBR.w.querySelector('.dlg-in')?.classList.add('wbr-in');   // a todo el ancho de la pantalla
  WBR.w.addEventListener('click', e => {
    const p = e.target.closest('[data-wbrper]'); if (p){ if (WBR.per !== p.dataset.wbrper){ WBR.per = p.dataset.wbrper; wbrCargar(); } return; }
    const v = e.target.closest('[data-wbrver]'); if (v){ WBR.ver = v.dataset.wbrver; wbrPintar(); return; }
    const m = e.target.closest('[data-wbrm]'); if (m){ wbrMarcar(+m.dataset.id, m.dataset.wbrm || null); return; }
    const c = e.target.closest('[data-wbrchat]'); if (c) wbrVerChat(c.dataset.wbrchat);
  });
  wbrCargar();
}
async function wbrCargar(){
  const seq = ++WBR.seq; WBR.cargando = true; wbrPintar();
  try {
    const [a, b] = wbrRango();
    const d = await rpc('wa_bot_revision', { p_desde:a, p_hasta:b });
    if (seq !== WBR.seq) return;
    WBR.datos = { l:d?.l || [], desde:a, hasta:b }; WBR.err = null;
  } catch(e){ if (seq !== WBR.seq) return; WBR.err = errMsg(e); }
  WBR.cargando = false; wbrPintar();
}
async function wbrMarcar(id, marca){
  const d = (WBR.datos?.l || []).find(x => x.id === id); if (!d || WBR.ocup[id]) return;
  WBR.ocup[id] = true; wbrPintar();
  try {
    const r = await rpc('wa_bot_marcar', { p_id:id, p_marca:marca });
    Object.assign(d, { m:r?.m || null, mp:r?.mp || null, me:r?.me || null });
    if (r?.et !== undefined) d.et = r.et;
    if (marca === 'reabrir') toast('El chat volvió a Por filtrar');
  } catch(e){ toast(errMsg(e), true); }
  delete WBR.ocup[id]; wbrPintar();
}
// Cierra la pantalla y abre el chat en la bandeja
async function wbrVerChat(tel){
  if (WBR.w) await cerrarDialogo(WBR.w);
  S.tab = 'whatsapp'; WA.filtro = 'todos'; WA.q = ''; pintarTabs(); pintar(); window.scrollTo(0, 0);
  waAbrir(tel);
}
// Cómo está el chat ahora
function wbrAhora(d){
  if (d.et === 'asesora') return ['Con ' + waNom1(d.at), 'c-violet'];
  if (d.et === 'no_aplica') return ['No aplica' + (d.mot ? ': ' + d.mot.split(':')[0] : ''), 'c-gray'];
  if (d.et === 'cerrado') return ['Cerrado' + (d.mot ? ': ' + d.mot.split(':')[0] : ''), 'c-gray'];
  if (d.et === 'empleado') return ['Empleado', 'c-gray'];
  return [d.at ? 'Por filtrar · ' + waNom1(d.at) : 'Por filtrar', 'c-amber'];
}

function wbrPintar(){
  const box = WBR.w?.querySelector('#wbrC'); if (!box) return;
  const fila = (id, html) => `<div class="bd-navw cb-fw wbr-fw" id="${id}W"><button type="button" class="bd-f izq" data-f="-1" aria-label="Anterior" hidden>${ico('chevL')}</button><div class="cb-fila" id="${id}">${html}</div><button type="button" class="bd-f der" data-f="1" aria-label="Siguiente" hidden>${ico('chevR')}</button></div>`;
  const chip = (attr, k, t, on) => `<button type="button" class="wbr-ch${on ? ' on' : ''}" ${attr}="${k}" aria-pressed="${on}">${t}</button>`;
  const L = WBR.datos?.l || [];
  const top = `<div class="wbr-top">
      <div class="wbr-top2">${fila('wbrPer', WBR_PER.map(([k, t]) => chip('data-wbrper', k, t, WBR.per === k)).join(''))}
        <span class="wbr-rango small muted">${WBR.datos ? (WBR.datos.desde === WBR.datos.hasta ? esc(fechaDiaDMY(WBR.datos.desde)) : `${esc(fechaDMY(WBR.datos.desde))} al ${esc(fechaDMY(WBR.datos.hasta))}`) : ''}${WBR.cargando && WBR.datos ? ' · actualizando…' : ''}</span>
        ${ii('Cada fila es una decisión del bot de crédito: cuando le dijo al cliente que no aplica (por ingresos, zona, rubro, comerciante, o efectivo o edad) o cuando pasó el chat a la asesora. Sale lo último que escribió el cliente antes de esa respuesta.<br><br><b>Correcto</b>: el bot decidió bien.<br><b>Reabrir</b>: el bot se equivocó; el chat vuelve a Por filtrar para atenderlo.<br><br>Con las marcas se ve en qué regla se equivoca más. Los mensajes que manda una persona desde el CRM no cuentan. Se calcula al abrir esta pantalla o al cambiar el período; no se actualiza solo.', 'Revisión del bot')}</div>
      ${WBR.datos ? fila('wbrVer', WBR_VER.map(([k, t, f]) => { const n = L.filter(f).length; return chip('data-wbrver', k, t + (n ? ' · ' + wbrN(n) : ''), WBR.ver === k); }).join('')) : ''}
    </div>`;
  const enlazar = () => box.querySelectorAll('.wbr-fw').forEach(w => cbFilaFlechas(w));
  if (WBR.err){ box.innerHTML = top + `<div class="alert warn">${esc(WBR.err)}</div>`; enlazar(); return; }
  if (!WBR.datos){ box.innerHTML = top + '<div class="empty">Cargando…</div>'; enlazar(); return; }
  if (!L.length){ box.innerHTML = top + '<div class="empty">El bot no negó ni pasó chats en este período.</div>'; enlazar(); return; }
  const neg = L.filter(wbrNego).length, rev = L.filter(d => d.m), reab = rev.filter(d => d.m === 'reabrir').length;
  const kpi = (l, v, s, cls) => `<div class="kpi${cls ? ' ' + cls : ''}"><div class="l">${l}</div><div class="v">${v}</div><div class="s small muted">${s || ''}</div></div>`;
  const kpis = `<div class="kpis wbr-kpis">
    ${kpi('Decisiones del bot', wbrN(L.length), `${wbrN(neg)} negó · ${wbrN(L.length - neg)} pasó`)}
    ${kpi('Sin revisar', wbrN(L.length - rev.length), rev.length ? `${wbrN(rev.length)} revisada${rev.length === 1 ? '' : 's'}` : 'ninguna revisada', L.length - rev.length ? 'wbr-pend' : '')}
    ${kpi('Se equivocó', rev.length ? wbrPct(reab, rev.length) : '—', rev.length ? `${wbrN(reab)} de ${wbrN(rev.length)} revisadas` : 'falta revisar')}
  </div>`;
  // Por regla: decisiones, revisadas y reabiertas
  const pr = {}; L.forEach(d => { const x = pr[d.r] ||= { n:0, rv:0, ra:0 }; x.n++; if (d.m) x.rv++; if (d.m === 'reabrir') x.ra++; });
  const reglas = Object.keys(WBR_REGLA).filter(k => pr[k]);
  const tabla = `<div class="card wbr-card wbr-reglas"><div class="wbr-h"><b>Por regla</b>${ii('<b>Se equivocó</b> = reabiertas entre revisadas de esa regla. Las que faltan por revisar no cuentan.', 'Por regla')}</div>
    <div class="tbl-wrap"><table class="t wbr-t"><thead><tr><th>Regla</th><th class="num">Decisiones</th><th class="num wbr-ocm">Revisadas</th><th class="num wbr-ocm">Reabiertas</th><th class="num">Se equivocó</th></tr></thead><tbody>
      ${reglas.map(k => { const x = pr[k]; return `<tr><td><span class="chip ${WBR_REGLA[k][1] ? 'c-red' : 'c-green'}">${esc(wbrNom(k))}</span></td><td class="num">${wbrN(x.n)}</td><td class="num wbr-ocm">${wbrN(x.rv)}</td><td class="num wbr-ocm">${wbrN(x.ra)}</td><td class="num"><b${x.ra ? ' class="wbr-mal"' : ''}>${x.rv ? wbrPct(x.ra, x.rv) : '—'}</b></td></tr>`; }).join('')}
    </tbody></table></div></div>`;
  const f = (WBR_VER.find(v => v[0] === WBR.ver) || WBR_VER[0])[2], ls = L.filter(f);
  const lista = ls.length ? `<div class="wbr-lista">${ls.map(wbrFila).join('')}</div>`
    : `<div class="empty wbr-lista">${WBR.ver === 'pend' ? 'Todo revisado en este período. ✓' : 'Nada en esta vista.'}</div>`;
  box.innerHTML = top + `<div class="wbr-cont"><div class="wbr-res">${kpis}${tabla}</div>${lista}</div>`;
  enlazar();
}

function wbrFila(d){
  const [ah, ac] = wbrAhora(d), nom = (d.nom || '').trim(), dijo = (d.dijo || []).map(t => String(t).replace(/\s+/g, ' ').trim()).filter(Boolean);
  const ocup = WBR.ocup[d.id];
  const marca = d.m ? `<span class="chip ${d.m === 'correcto' ? 'c-green' : 'c-amber'}">${d.m === 'correcto' ? '✓ Correcto' : '↺ Reabierto'}</span>
      <span class="small muted">${esc(d.mp ? (S.perfiles[d.mp]?.nombre || '').split(' ')[0] : '')}${d.me ? ' · ' + esc(fechaDM(d.me)) + ' ' + esc(horaHN(d.me)) : ''}</span>
      <button type="button" class="wbr-lnk" data-wbrm="" data-id="${d.id}"${ocup ? ' disabled' : ''}>Deshacer</button>`
    : `<button type="button" class="btn sm ok" data-wbrm="correcto" data-id="${d.id}"${ocup ? ' disabled' : ''}>${ico('check','sm')}Correcto</button>
       <button type="button" class="btn sm ghost wbr-reab" data-wbrm="reabrir" data-id="${d.id}"${ocup ? ' disabled' : ''}>${ico('undo','sm')}Reabrir</button>`;
  return `<div class="wbr-it${d.m ? ' hecho' : ''}">
    <div class="wbr-c2"><b class="wbr-nom">${esc(nom || waTelFmt(d.tel))}</b>${cpyBtn(nom)}<span class="small muted">${nom ? esc(waTelFmt(d.tel)) + ' · ' : ''}${esc(fechaDM(d.en))} ${esc(horaHN(d.en))}</span></div>
    <div class="wbr-c3"><span class="chip ${wbrNego(d) ? 'c-red' : 'c-green'}">${esc(wbrNom(d.r))}</span></div>
    <div class="wbr-c4" title="${esc(dijo.join(' · '))}">${dijo.length ? `<span class="muted">Dijo:</span> ${dijo.map(t => '«' + esc(t.length > 120 ? t.slice(0, 117) + '…' : t) + '»').join(' ')}` : '<span class="muted">No escribió texto</span>'}${d.fotos ? `<span class="wbr-fotos small muted">${ico('camera','sm')}${d.fotos}</span>` : ''}</div>
    <div class="wbr-c5"><span class="chip ${ac}">${esc(ah)}</span></div>
    <div class="wbr-c6">${marca}<button type="button" class="btn sm ghost" data-wbrchat="${esc(d.tel)}">${ico('msg','sm')}Ver chat</button></div>
  </div>`;
}
