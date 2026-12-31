// =====================================================================================================
// VerifyCredit · WhatsApp de crédito · Avisos (pedido de Somar 19-dic-2026, comentarios en el informe de quejas)
//  1) Amenazas y quejas: la base marca el chat cuando el cliente escribe palabras de amenaza o de queja y avisa SOLO al
//     administrador. Aquí: etiqueta en la lista, vista «Alertas» y franja en el chat para marcarla revisada (solo admin).
//  2) Sin respuesta: la base guarda desde cuándo espera el cliente (wa_conversaciones.sin_resp_desde) y a los 30 minutos
//     en horario avisa a quien lo atiende (o a la asistente) y al administrador. Aquí: etiqueta roja y vista «Sin respuesta».
//  3) Aviso al gestor: botón en el chat de un cliente existente. Va al gestor de la cartera de su préstamo; si no tiene
//     o es tema de servicio, a atención al cliente. El gestor lo ve arriba en Cobro y lo marca atendido.
// Usa funciones comunes del index: S, sb, rpc, $, esc, ico, dialogo, cerrarDialogo, run, toast, fDT, rol, WA, waTel8,
// waTelFmt, waCliDe, waEspera, waDur, pintarWhatsapp, pintarCobro, cbDetalle, cbCargar, CB, tel8.
// =====================================================================================================

const WAV = { lista:[], mios:[], miosAt:0, miosCargando:false, gest:{} };
const WAV_SR = 1800;   // 30 minutos en horario laboral
const WAV_MOTIVOS = ['Quiere pagar', 'Pide su saldo o la cuenta para pagar', 'Mandó un comprobante de pago', 'No le contesta su gestor', 'Queja del servicio', 'Otro'];

// Avisos de los últimos 30 días que este usuario puede ver (la base filtra: amenazas y quejas solo el administrador)
async function wavCargar(){
  try {
    const { data, error } = await sb.from('wa_avisos').select('*').gte('creado_en', new Date(Date.now() - 30 * 864e5).toISOString()).order('creado_en', { ascending:false }).limit(500);
    if (!error) WAV.lista = data || [];
  } catch(e){}
}
const wavEsAlerta = a => a.tipo === 'amenaza' || a.tipo === 'queja';
const wavAlertaDe = tel => rol() === 'admin' ? WAV.lista.find(a => a.telefono === tel && wavEsAlerta(a) && !a.atendido_en) || null : null;
const wavAvisosDe = tel => WAV.lista.filter(a => a.telefono === tel && !wavEsAlerta(a));
const wavSinResp = c => waEspera(c) >= WAV_SR;

// ---------- Lista de chats ----------
function wavChips(c){
  const a = wavAlertaDe(c.telefono);
  return a ? (a.tipo === 'amenaza' ? `<span class="chip c-red wav-urg" title="Solo usted ve esta alerta">🚨 Posible amenaza</span>` : `<span class="chip c-amber" title="Solo usted ve esta alerta">Queja</span>`) : '';
}
// Etiqueta de espera: desde el primer mensaje sin respuesta; a los 30 minutos en horario dice «Sin respuesta»
function wavEsperaChip(c){
  const e = waEspera(c); if (e < 300) return '';
  if (e >= WAV_SR) return `<span class="chip c-red wav-sr" title="Tiempo en horario laboral desde su primer mensaje sin respuesta">Sin respuesta · ${waDur(e)}</span>`;
  return `<span class="chip ${e >= 900 ? 'c-red' : 'c-amber'}" title="Tiempo en horario laboral desde su primer mensaje sin respuesta">Espera ${waDur(e)}</span>`;
}
// Vistas extra de la lista
function wavFiltros(){
  const f = [['sinresp', 'Sin respuesta 30 min', c => wavSinResp(c)]];
  if (rol() === 'admin') f.unshift(['alertas', 'Alertas', c => !!wavAlertaDe(c.telefono)]);
  return f;
}

// ---------- Dentro del chat ----------
// Franjas arriba de los mensajes: alerta de amenaza/queja (admin) y avisos enviados al gestor o a atención al cliente
function wavFranjas(tel){
  let h = '';
  const a = wavAlertaDe(tel);
  if (a) h += `<div class="wav-al ${a.tipo}"><div class="wav-al-t"><b>${a.tipo === 'amenaza' ? '🚨 Posible amenaza' : 'Queja del cliente'}</b><span>${esc(fDT(a.creado_en))} · solo usted ve esta alerta</span></div>
      ${a.texto ? `<div class="wav-cita">«${esc(a.texto.length > 220 ? a.texto.slice(0, 220) + '…' : a.texto)}»</div>` : ''}
      <div class="wav-al-b">${a.mensaje_id ? `<button type="button" class="wav-lk" data-wavmsg="${esc(String(a.mensaje_id))}">Ver el mensaje</button>` : ''}<button type="button" class="wav-ok" data-wavrev="${a.id}">${ico('check','sm')}Marcar revisada</button></div></div>`;
  const av = wavAvisosDe(tel).slice(0, 2);
  av.forEach(x => {
    const para = (x.para || []).map(id => (S.perfiles[id]?.nombre || '').split(' ')[0]).filter(Boolean).join(', ') || (x.tipo === 'gestor' ? 'su gestor' : 'atención al cliente');
    h += `<div class="wav-env ${x.atendido_en ? 'ok' : ''}">${ico(x.atendido_en ? 'check' : 'bell', 'sm')}<span><b>${x.tipo === 'gestor' ? 'Aviso al gestor' : 'Aviso a atención al cliente'}</b> (${esc(para)}) · ${esc(x.motivo || '')} · ${esc(fDT(x.creado_en))}${x.atendido_en ? ` · <b>atendido</b> ${esc(fDT(x.atendido_en))}${x.atendido_nota ? ': ' + esc(x.atendido_nota) : ''}` : ' · pendiente'}</span></div>`;
  });
  return h;
}
// Botón del encabezado: solo en chats de números registrados en un cliente
const wavPuedeAvisar = tel => !!waCliDe(tel) && (S.me?.ver_whatsapp || rol() === 'admin');
const wavBoton = tel => wavPuedeAvisar(tel) ? `<button class="wa-albot wav-gb" data-wavav title="Avisar a su gestor (o a atención al cliente) dentro de VerifyCredit">${ico('bell','sm')}<span>Avisar al gestor</span></button>` : '';

function wavEnlazar(tel){
  const m = $('#main'); if (!m) return;
  m.querySelectorAll('[data-wavrev]').forEach(b => b.onclick = e => run(e.currentTarget, async () => {
    await rpc('wa_aviso_atender', { p_id:+b.dataset.wavrev, p_nota:null });
    const a = WAV.lista.find(x => x.id === +b.dataset.wavrev); if (a){ a.atendido_en = new Date().toISOString(); a.atendido_por = S.me.id; }
    toast('Alerta marcada como revisada'); pintarWhatsapp();
  }));
  m.querySelectorAll('[data-wavmsg]').forEach(b => b.onclick = () => {
    const el = document.querySelector(`#waMsjs [data-mid="${CSS.escape(b.dataset.wavmsg)}"]`);
    if (!el) return toast('El mensaje es más antiguo que lo que se ve en el chat', true);
    el.scrollIntoView({ block:'center', behavior:'smooth' }); el.classList.add('wav-brillo'); setTimeout(() => el.classList.remove('wav-brillo'), 2400);
  });
  m.querySelectorAll('[data-wavav]').forEach(g => g.onclick = () => wavAvisarDlg(tel));   // sale dos veces: encabezado (PC) y fila de abajo (celular)
}

// ---------- Diálogo «Avisar al gestor» ----------
async function wavAvisarDlg(tel){
  const w = dialogo(`<h3>Avisar al gestor</h3><div id="wavIn"><div class="empty">Buscando el gestor del cliente…</div></div>`);
  let info;
  try { info = await rpc('wa_gestor_de', { p_tel:tel }); } catch(e){ w.querySelector('#wavIn').innerHTML = `<div class="alert err small">${esc(errMsg(e))}</div><div class="btns"><button class="btn ghost" data-close>Cerrar</button></div>`; return; }
  if (!w.isConnected) return;
  const gs = info?.gestores || [], at = info?.atencion || [], nomL = l => l.map(x => x.nombre).join(', ');
  const hayG = gs.length > 0;
  const pinta = () => {
    const aten = !hayG || w.querySelector('#wavAt')?.checked;
    w.querySelector('#wavPara').innerHTML = aten
      ? `${ico('user','sm')} Le llegará a <b>atención al cliente</b>: ${esc(nomL(at) || 'el administrador')}${!info.atencion_config ? ' <span class="muted">(todavía nadie está elegido como atención al cliente, por eso va al administrador)</span>' : ''}`
      : `${ico('user','sm')} Le llegará a <b>${esc(nomL(gs))}</b>, ${gs.length > 1 ? 'que llevan' : 'que lleva'} la cartera ${esc(info.cartera || '')}`;
  };
  w.querySelector('#wavIn').innerHTML = `
    <div class="small"><b>${esc(info?.cliente || waTelFmt(tel))}</b> · ${esc(waTelFmt(tel))}${info?.cartera ? ` · cartera ${esc(info.cartera)}` : ''}</div>
    ${hayG ? '' : `<div class="small muted" style="margin-top:8px">El aviso va a atención al cliente.${ii('No encontré la cartera de su préstamo en VerifyCredit (puede ser un préstamo que sigue solo en YIT).')}</div>`}
    <label class="f">Motivo</label>
    <div class="esp-ops">${WAV_MOTIVOS.map(x => `<button type="button" class="esp-op" data-wavm="${esc(x)}">${esc(x)}</button>`).join('')}</div>
    <label class="f" for="wavNota">Nota para el gestor (opcional)</label>
    <textarea id="wavNota" rows="2" maxlength="400" placeholder="Ej. quiere pagar L 1,500 hoy en la tarde"></textarea>
    ${hayG ? `<label class="chk" style="margin-top:10px"><input type="checkbox" id="wavAt"> Es tema de atención al cliente (no del gestor)</label>` : ''}
    <div class="wav-para" id="wavPara"></div>
    ${rol() === 'admin' ? `<button type="button" class="wav-lk" id="wavCfg" style="margin-top:6px">Elegir quién es atención al cliente</button>` : ''}
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="wavOk">${ico('send','sm')}Enviar aviso</button></div>`;
  let mot = null;
  w.querySelectorAll('[data-wavm]').forEach(b => b.onclick = () => { mot = b.dataset.wavm; w.querySelectorAll('[data-wavm]').forEach(x => x.classList.toggle('on', x === b));
    const at2 = w.querySelector('#wavAt'); if (at2 && mot === 'Queja del servicio') { at2.checked = true; pinta(); }
    if (mot === 'Otro') w.querySelector('#wavNota').focus(); });
  const atc = w.querySelector('#wavAt'); if (atc) atc.onchange = pinta;
  const cfg = w.querySelector('#wavCfg'); if (cfg) cfg.onclick = () => wavAtencionDlg(async () => { info = await rpc('wa_gestor_de', { p_tel:tel }); at.length = 0; at.push(...(info.atencion || [])); pinta(); });
  pinta();
  w.querySelector('#wavOk').onclick = e => run(e.currentTarget, async () => {
    const nota = w.querySelector('#wavNota').value.trim();
    if (!mot) throw new Error('Elija el motivo del aviso');
    if (mot === 'Otro' && !nota) throw new Error('Escriba en la nota de qué se trata');
    const r = await rpc('wa_avisar_gestor', { p_tel:tel, p_motivo:mot === 'Otro' ? nota.slice(0, 80) : mot, p_nota:nota || null, p_atencion:!!w.querySelector('#wavAt')?.checked });
    await cerrarDialogo(w);
    toast(`Aviso enviado a ${(r?.para || []).join(', ') || (r?.tipo === 'gestor' ? 'su gestor' : 'atención al cliente')}`);
    await wavCargar(); pintarWhatsapp();
  });
}

// Quién recibe los avisos de atención al cliente (solo el administrador)
function wavAtencionDlg(despues){
  const ps = Object.values(S.perfiles || {}).filter(p => p.activo !== false).sort((a, b) => (a.nombre || '').localeCompare(b.nombre || ''));
  const w = dialogo(`<h3>Atención al cliente${ii(`Estas personas reciben los avisos de clientes sin gestor o con temas de servicio. Si no elige a nadie, le llegan al administrador.`, 'Atención al cliente')}</h3>
    <div class="wav-ps">${ps.map(p => `<label class="chk"><input type="checkbox" value="${esc(p.id)}"> ${esc(p.nombre || '')} <span class="muted small">${esc(p.rol || '')}</span></label>`).join('')}</div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="wavAtOk">Guardar</button></div>`);
  sb.from('config_app').select('valor').eq('clave', 'wa_atencion_ids').maybeSingle().then(r => {
    const ids = String(r.data?.valor || '').split(',').filter(Boolean); w.querySelectorAll('.wav-ps input').forEach(i => i.checked = ids.includes(i.value)); }, () => {});
  w.querySelector('#wavAtOk').onclick = e => run(e.currentTarget, async () => {
    await rpc('wa_atencion_guardar', { p_ids:[...w.querySelectorAll('.wav-ps input:checked')].map(i => i.value) });
    await cerrarDialogo(w); toast('Atención al cliente guardada'); if (despues) await despues();
  });
}

// ---------- Lado del gestor (Cobro) ----------
async function wavMiosCargar(forzar){
  if (!S.me || WAV.miosCargando || (!forzar && Date.now() - WAV.miosAt < 60000)) return;
  WAV.miosCargando = true;
  try { WAV.mios = await rpc('wa_avisos_mios', {}) || []; WAV.miosAt = Date.now(); } catch(e){} finally { WAV.miosCargando = false; }
}
// Franja arriba de Cobro con los avisos que no ha atendido
function wavBanner(){
  const n = WAV.mios.length; if (!n) return '';
  const a = WAV.mios[0];
  return `<div class="alert warn small wav-ban">${ico('msg','sm')} <b>${n === 1 ? '1 aviso' : n + ' avisos'} del WhatsApp de crédito sin atender.</b> ${n === 1 ? `${esc(a.motivo || '')}: ${esc(wavNom(a.cliente))}.` : `El más reciente: ${esc(a.motivo || '')}, ${esc(wavNom(a.cliente))}.`} <button class="cb-lk" data-wavmios>Ver ${n === 1 ? 'aviso' : 'avisos'}</button></div>`;
}
const wavNom = n => String(n || '').toLowerCase().replace(/(^|\s)\S/g, x => x.toUpperCase());
function wavBannerEnlazar(){ const b = document.querySelector('#main [data-wavmios]'); if (b) b.onclick = () => wavMiosDlg(); }
// Cliente de Cobro con ese teléfono (para abrir su ficha)
function wavCliCobro(tel){
  const t = waTel8(tel);
  return (CB.d?.clientes || []).find(c => tel8(c.tel) === t || (c.tl || []).some(x => x[0] === t)) || null;
}
function wavMiosDlg(){
  const pinta = w => {
    const box = w.querySelector('#wavMl'); if (!box) return;
    box.innerHTML = WAV.mios.length ? WAV.mios.map(a => { const c = wavCliCobro(a.telefono);
      return `<div class="wav-it"><div class="wav-it-t"><b>${esc(wavNom(a.cliente))}</b><span class="muted small">${esc(fDT(a.creado_en))}</span></div>
        <div class="small"><span class="chip c-amber">${esc(a.motivo || 'Aviso')}</span> ${esc(waTelFmt(a.telefono))}${a.por ? ` · avisó ${esc(a.por.split(' ')[0])}` : ''}</div>
        ${a.nota ? `<div class="small wav-nota">${esc(a.nota)}</div>` : ''}
        <div class="btns" style="justify-content:flex-start">${c ? `<button class="btn ghost sm" data-wavcli="${esc(c.k)}">${ico('user','sm')}Ver cliente</button>` : ''}<a class="btn ghost sm" href="https://wa.me/504${esc(waTel8(a.telefono))}" target="_blank" rel="noopener">${ico('msg','sm')}WhatsApp</a><a class="btn ghost sm" href="tel:${esc(waTel8(a.telefono))}">${ico('phone','sm')}Llamar</a>
          <button class="btn pri sm" data-wavat="${a.id}">${ico('check','sm')}Ya lo atendí</button></div></div>`; }).join('')
      : '<div class="empty">No tiene avisos pendientes.</div>';
    box.querySelectorAll('[data-wavcli]').forEach(b => b.onclick = async () => { await cerrarDialogo(w); cbDetalle(b.dataset.wavcli); });
    box.querySelectorAll('[data-wavat]').forEach(b => b.onclick = e => run(e.currentTarget, async () => {
      const nota = await pedirTexto('¿Qué se hizo con el cliente?', 'Ej. ya pagó, le di la cuenta, lo llamo mañana', 'Marcar atendido');
      if (!nota) return;
      await rpc('wa_aviso_atender', { p_id:+b.dataset.wavat, p_nota:nota });
      WAV.mios = WAV.mios.filter(x => x.id !== +b.dataset.wavat); toast('Aviso marcado como atendido'); pinta(w);
      if (S.tab === 'cobro') pintarCobro();
    }));
  };
  const w = dialogo(`<h3>Avisos del WhatsApp de crédito${ii(`Clientes que escribieron al número de anuncios y la oficina le pasó a usted. Escríbales o llámelos y márquelos como atendidos.`, 'Avisos del WhatsApp de crédito')}</h3><div id="wavMl" class="wav-ml"></div>
    <div class="btns"><button class="btn ghost" data-close>Cerrar</button></div>`);
  pinta(w);
}
// Toque en el aviso: «wag-…» abre la lista en Cobro; «waal-tel» abre el chat (admin); «wasr-…» la vista Sin respuesta
async function wavAbrirDesdeAviso(k){
  if (k.startsWith('wag-')){
    if (tabsRol().some(x => x[0] === 'cobro')) cbIrTab('cobro');
    await wavMiosCargar(true); wavMiosDlg(); return true;
  }
  if (k.startsWith('waal-') || k.startsWith('wasr-')){
    if (!waVe()) return true;
    S.tab = 'whatsapp'; pintarTabs();
    if (k.startsWith('wasr-')){ WA.filtro = 'sinresp'; pintar(); return true; }
    if (rol() === 'admin') WA.filtro = 'alertas';
    pintar(); await waCargar(); waAbrir(k.slice(5)); return true;
  }
  return false;
}
