// Cobro por WhatsApp (13-dic-2026, pedido de Somar)
// - Botón Recordatorio dentro del chat de la vista del cliente (14-dic: se quitó de las tarjetas de la lista): manda la plantilla de cobro aprobada por Meta desde el número del gestor
//   (función wa-enviar, acción "recordatorio"). Hay 5 segundos para deshacer. Queda la gestión "Recordatorio enviado".
// - En la vista del cliente: el chat de WhatsApp a la par de "Registrar gestión" (en PC, con la lista de clientes a la izquierda).
//   Una foto del cliente se puede marcar como comprobante y abre "Ya pagó" con la foto adjunta.
// - Si el cliente contesta el día del recordatorio, la base registra "Contactado" a nombre del gestor.
// Solo para quien tiene un número de WhatsApp asignado (tabla wa_numeros; el de pruebas 9243-1739 es de los admin).
// Datos: rpc cobro_wa_chat (solo clientes de su cartera). Reglas en supabase/migrations/20261213080000_cobro_whatsapp.sql.

const CBW = { chat:{}, urls:FIRMA.wa, fotos:{}, bor:{}, envio:{}, t:null, num:null };
// Número de WhatsApp del usuario (el suyo o, si es admin, el de admin). Sin número no se muestra nada de esto.
const cbwOn = () => !!CBW.num;
async function cbwNumero(){
  const antes = CBW.num;
  try { CBW.num = await rpc('cobro_wa_numero', {}) || null; } catch(e){ CBW.num = null; }
  // Con número de cobro aparece la pestaña WhatsApp de cobro (modulos/cobro-bandeja.js) con sus chats sin leer
  if (!!antes !== !!CBW.num && typeof pintarTabs === 'function') pintarTabs();
  if (CBW.num && typeof cbbCargar === 'function' && !CBB.ls) cbbCargar();
}
// Plantillas de Meta (25-dic-2026, Somar): el día que vence, en los 3 días de gracia y en mora (desde el día 4).
// Cuota que aún no vence: no hay plantilla, no sale el botón.
const CBW_GRACIA = 3;
const cbwPlantilla = c => { if (!c.vieja || c.vieja > hoyHN()) return null; const d = c.dias || 0;
  return d === 0 ? 'recordatorio_vence_hoy' : d <= CBW_GRACIA ? 'recordatorio_dias_gracia' : 'recordatorio_en_mora'; };
const CBW_PLANT_TXT = { recordatorio_vence_hoy:'Vence hoy', recordatorio_dias_gracia:'Días de gracia', recordatorio_en_mora:'En mora' };
const cbwTel8 = t => String(t || '').replace(/\D/g, '').slice(-8);
// Estado de WhatsApp del día para la tarjeta: recordatorio enviado, respondió
function cbwEstado(c){
  if (CBW.envio[c.k] === 'esperando') return 'esperando';
  if (CBW.envio[c.k] === 'enviando') return 'enviando';
  const g = c.g; if (!g?.hoy) return CBW.envio[c.k] === 'ok' ? 'enviado' : null;
  if (g.r === 'recordatorio') return 'enviado';
  if (g.r === 'contactado' && /^Respondió al recordatorio/.test(g.com || '')) return 'respondio';
  return CBW.envio[c.k] === 'ok' ? 'enviado' : null;
}
function cbwChip(c){
  if (!cbwOn()) return '';
  const e = cbwEstado(c);
  return e === 'respondio' ? `<span class="chip c-green">${ico('msg', 'sm')}Respondió</span>`
    : e === 'enviado' ? `<span class="chip c-teal">${ico('check', 'sm')}Recordatorio enviado</span>` : '';
}
function cbwBoton(c){
  if (!cbwOn()) return '';
  if (!c.tel || c.aldia || !cbwPlantilla(c)) return '';
  const e = cbwEstado(c);
  if (e === 'esperando') return `<button class="mt-b cbw-rec des" data-cbwundo="${esc(c.k)}" data-stop title="Cancelar el envío">${ico('undo', 'sm')}Deshacer <b data-cbwseg>5</b></button>`;
  if (e === 'enviando') return `<button class="mt-b cbw-rec" disabled data-stop>${ico('loader', 'sm')}Enviando…</button>`;
  return `<button class="mt-b cbw-rec${e ? ' gh' : ''}" data-cbwrec="${esc(c.k)}" data-stop title="Manda por WhatsApp la plantilla «${CBW_PLANT_TXT[cbwPlantilla(c)]}»">${ico('msg', 'sm')}${e ? 'Otra vez' : 'Recordatorio'}</button>`;
}
// Variables de la plantilla (las mismas de las plantillas de cobro)
function cbwVars(c){
  const v = cbVars(c, null);
  return { nombre:v.nombre || cbTitulo(c.nombre), gestor:v.gestor, fecha_cuota:v.fecha_cuota, saldo:v.saldo, atraso:v.atraso || '0',
    fecha_limite:c.vieja ? fechaDMY(cbMas(c.vieja, CBW_GRACIA)) : '' };
}
// Enviar recordatorio: 5 segundos para deshacer y luego se manda
function cbwRecordatorio(k, repintar){
  const c = (CB.d?.clientes || []).find(x => x.k === k); if (!c) return;
  if (!navigator.onLine){ toast('Sin conexión: el recordatorio necesita señal', true); return; }
  CBW.envio[k] = 'esperando'; repintar();
  let n = 5;
  const tic = setInterval(() => {
    n--; document.querySelectorAll(`[data-cbwundo="${CSS.escape(k)}"] [data-cbwseg]`).forEach(b => b.textContent = n);
    if (n > 0) return;
    clearInterval(tic); if (CBW.envio[k] !== 'esperando') return;
    CBW.envio[k] = 'enviando'; repintar();
    waFn({ accion:'recordatorio', telefono:c.tel, clave:k, plantilla:cbwPlantilla(c), vars:cbwVars(c) }).then(r => {
      CBW.envio[k] = 'ok'; S._mut = (S._mut || 0) + 1;
      c.g = { n:(c.g?.n || 0) + 1, hoy:true, en:new Date().toISOString(), r:'recordatorio', canal:'whatsapp', com:'Recordatorio por WhatsApp', autor:S.me?.nombre };
      c.gHoy = true; c.nunca = false;
      delete CBW.chat[k];
      toast(`Recordatorio enviado a ${cbPrimerNombre(c.nombre) || c.nombre}`);
      repintar(); cbCargar(true);
    }, e => { CBW.envio[k] = null; toast(errMsg(e), true); repintar(); });
  }, 1000);
  CBW['t' + k] = tic;
}
function cbwDeshacer(k, repintar){ clearInterval(CBW['t' + k]); CBW.envio[k] = null; toast('Recordatorio cancelado: no se envió'); repintar(); }
// Enlaza los botones de una lista de tarjetas
function cbwEnlazar(root, repintar){
  root.querySelectorAll('[data-cbwrec]').forEach(b => b.onclick = e => { e.stopPropagation(); cbwRecordatorio(b.dataset.cbwrec, repintar); });
  root.querySelectorAll('[data-cbwundo]').forEach(b => b.onclick = e => { e.stopPropagation(); cbwDeshacer(b.dataset.cbwundo, repintar); });
}

// ----- Chat en la vista del cliente -----
async function cbwCargar(k, tel){
  const d = await rpc('cobro_wa_chat', { p_clave:k, p_tel:tel || null });
  await firmarWa((d.msjs || []).map(m => m.media_path));
  if (d.foto && !CBW.fotos[k]){
    const { data:f } = await sb.storage.from('clientes').createSignedUrl(d.foto, 3600);
    if (f?.signedUrl) CBW.fotos[k] = f.signedUrl;
  }
  CBW.chat[k] = d; return d;
}
const cbwAvatar = (c, cls = '') => CBW.fotos[c.k]
  ? `<span class="cbw-av ${cls}"><img src="${esc(CBW.fotos[c.k])}" alt="Foto de ${esc(c.nombre)}"></span>`
  : `<span class="cbw-av ${cls}" style="background:${avColor(c.k)}">${esc(iniciales(cbTitulo(c.nombre)))}</span>`;
function cbwVentana(d){
  const ult = (d.msjs || []).filter(m => m.autor === 'cliente').slice(-1)[0];
  if (!ult) return { abierta:false, txt:'El cliente no ha escrito: solo se le puede escribir con el recordatorio (plantilla aprobada por Meta).' };
  const resta = 24 * 3600e3 - (Date.now() - new Date(ult.enviado_en));
  if (resta <= 0) return { abierta:false, txt:'Pasaron más de 24 h desde su último mensaje: solo se le puede escribir con el recordatorio.' };
  const h = Math.floor(resta / 3600e3), mi = Math.floor(resta % 3600e3 / 60e3);
  return { abierta:true, txt:`Puede escribirle libremente · quedan ${h ? h + ' h ' : ''}${mi} min de las 24 h` };
}
function cbwBurbuja(m, g){
  const sale = m.autor !== 'cliente';
  const quien = g && sale ? (m.autor === 'bot' ? 'Bot' : m.enviado_por ? (S.perfiles?.[m.enviado_por]?.nombre || 'Gestor') : 'Desde el teléfono') : '';
  let media = '';
  const u = m.media_path && CBW.urls[m.media_path];
  const ubi = waUbi(m), tx = ubi ? '' : m.texto;   // (29-dic-2026) ubicación del cliente: mapa
  if (ubi) media = waUbiHTML(ubi);
  else if (m.tipo === 'image'){
    media = u ? `<a href="${esc(u)}" data-wa="${esc(m.media_path)}" data-visor="${esc(u)}" data-visor-tipo="img" data-visor-grupo="cbw" data-visor-nombre="Foto"><img class="cbw-img" data-wa="${esc(m.media_path)}" src="${esc(u)}" alt="Foto del chat" loading="lazy"></a>` : `<div class="cbw-file">Foto · ${m.media_estado === 'error' ? 'no disponible' : 'cargando…'}</div>`;
    if (u && m.autor === 'cliente') media += `<button class="cbw-comp" data-cbwcomp="${m.id}">${ico('receipt', 'sm')}Es comprobante de pago</button>`;
  } else if (m.tipo !== 'text' && m.tipo !== 'location'){
    const nom = { document:'Documento', audio:'Audio', video:'Video', sticker:'Sticker' }[m.tipo] || 'Archivo';
    media = u ? `<a class="cbw-file" href="${esc(u)}" data-wa="${esc(m.media_path)}" data-visor="${esc(u)}" data-visor-grupo="cbw" data-visor-tipo="${m.tipo === 'audio' ? 'audio' : m.tipo === 'video' ? 'video' : m.tipo === 'sticker' ? 'img' : /pdf/i.test(m.media_mime || m.media_path || '') ? 'pdf' : ''}" data-visor-nombre="${nom}">${ico('file', 'sm')}${nom} · abrir</a>` : `<div class="cbw-file">${nom}</div>`;
    if (u && m.autor === 'cliente' && m.tipo === 'document') media += `<button class="cbw-comp" data-cbwcomp="${m.id}">${ico('receipt', 'sm')}Es comprobante de pago</button>`;
  }
  const hora = new Date(m.enviado_en).toLocaleTimeString('es-HN', { hour:'numeric', minute:'2-digit' });
  return `<div class="cbw-b ${sale ? 'sale' : 'entra'}${g ? ' g' : ''}">${quien ? `<div class="cbw-q">${esc(quien)}</div>` : ''}${media}${tx ? `<div class="cbw-tx">${waFmt(tx)}</div>` : ''}<span class="cbw-h">${hora}</span></div>`;
}
function cbwChatHTML(c){
  const d = CBW.chat[c.k];
  const tels = d?.tels || [];
  const cab = `<div class="cbw-h1">${cbwAvatar(c)}<div class="cbw-ht"><b>${esc(cbTitulo(c.nombre))}${cpyBtn(cbTitulo(c.nombre))}</b>
      <small>${d?.tel ? esc(telFmt(d.tel)) : c.tel ? esc(c.tel) : 'Sin teléfono'} · ${d ? d.propio ? 'desde su número de cobro ' + esc(d.numero || '') : d.atendido_por ? (d.atendido_por === S.me?.id ? 'a su cargo' : 'lo atiende ' + esc((d.atendido_nombre || '').split(' ')[0] || 'otro usuario')) : 'lo atiende el bot' : 'cargando…'}</small></div>
      ${tels.length > 1 ? `<label class="sr" for="cbwTel">Teléfono del chat</label><select id="cbwTel" class="cbw-tel">${tels.map(t => `<option value="${t}"${t === d.tel ? ' selected' : ''}>${esc(telFmt(t))}</option>`).join('')}</select>` : ''}</div>`;
  if (!d) return `<div class="card cbw">${cab}<div class="cbw-ms"><div class="cbw-vacio">Cargando el chat…</div></div></div>`;
  if (d.error) return `<div class="card cbw">${cab}<div class="cbw-ms"><div class="cbw-vacio cb-err">${esc(d.error)}</div></div></div>`;
  let dia = '', prev = '', cuerpo = '';
  for (const m of d.msjs || []){
    const kd = new Date(m.enviado_en).toDateString();
    if (kd !== dia){ dia = kd; cuerpo += `<div class="cbw-dia">${esc(waDiaTxt(m.enviado_en))}</div>`; prev = ''; }
    if (m.autor === 'sistema'){ cuerpo += `<div class="cbw-dia cbw-nota">${esc(m.texto || '')}</div>`; prev = ''; continue; }   // aviso de WhatsApp (álbum, tipo no soportado)
    const q = m.autor + '|' + (m.enviado_por || ''); cuerpo += cbwBurbuja(m, q !== prev); prev = q;
  }
  const v = cbwVentana(d), e = cbwEstado(c);
  const pie = !d.tel ? '<div class="cbw-pie"><div class="cbw-v no">El cliente no tiene teléfono en VerifiCrédito ni en YIT.</div></div>'
    : v.abierta ? `<div class="cbw-pie"><div class="cbw-v">${esc(v.txt)}</div><div class="cbw-comp-w"><label for="cbwTx" class="sr">Mensaje</label>
        <textarea id="cbwTx" rows="1" maxlength="4000" placeholder="Escriba un mensaje">${esc(CBW.bor[c.k] || '')}</textarea><button class="cbw-env" id="cbwEnv" aria-label="Enviar">${ico('send')}</button></div>${cbwBoton(c) ? `<div class="row" style="gap:8px;margin-top:6px">${cbwBoton(c)}<span class="small muted">Plantilla «${CBW_PLANT_TXT[cbwPlantilla(c)]}»${e === 'enviado' ? ' · ya se envió hoy' : ''}</span></div>` : ''}</div>`
    : `<div class="cbw-pie"><div class="cbw-v no">${esc(v.txt)}</div>${cbwBoton(c) ? `<div class="row" style="gap:8px;margin-top:6px">${cbwBoton(c)}<span class="small muted">Plantilla «${CBW_PLANT_TXT[cbwPlantilla(c)]}»${e === 'enviado' ? ' · ya se envió hoy' : ''}</span></div>` : ''}</div>`;
  return `<div class="card cbw">${cab}<div class="cbw-ms" id="cbwMs">${cuerpo || '<div class="cbw-vacio">Todavía no hay mensajes con este cliente.</div>'}</div>${pie}</div>`;
}
// Pinta el chat dentro de la vista y lo recarga cada 10 s mientras siga abierta
function cbwPintar(w, c, recargar){
  const box = w.querySelector('#cbwBox'); if (!box) return;
  if (!cbwOn()){ box.innerHTML = ''; clearInterval(w._cbwT); return; }
  const pintar = () => {
    if (!w.isConnected || w._k !== c.k) return;
    const b = w.querySelector('#cbwBox'); if (!b) return;
    const tx = b.querySelector('#cbwTx'), foco = document.activeElement === tx;
    if (tx) CBW.bor[c.k] = tx.value;
    const ms0 = b.querySelector('#cbwMs'), abajo = !ms0 || ms0.scrollHeight - ms0.scrollTop - ms0.clientHeight < 40;
    b.innerHTML = cbwChatHTML(c);
    const ms = b.querySelector('#cbwMs');
    if (ms && abajo){ ms.scrollTop = ms.scrollHeight; ms.querySelectorAll('img').forEach(i => i.complete || i.addEventListener('load', () => { ms.scrollTop = ms.scrollHeight; }, { once:true })); }
    const t = b.querySelector('#cbwTx'); if (t && foco){ t.focus(); t.setSelectionRange(t.value.length, t.value.length); }
    cbwEnlazarChat(w, c, pintar);
    const li = w.querySelector(`[data-cbwli="${CSS.escape(c.k)}"] .cbw-av`); if (li && CBW.fotos[c.k]) li.outerHTML = cbwAvatar(c, 'sm');
  };
  pintar();
  if (recargar || !CBW.chat[c.k]) cbwCargar(c.k, CBW.chat[c.k]?.tel).then(pintar, e => { CBW.chat[c.k] = { error:errMsg(e), tels:[] }; pintar(); });
  clearInterval(w._cbwT);
  w._cbwT = setInterval(() => {
    if (!w.isConnected){ clearInterval(w._cbwT); return; }
    if (document.hidden || w._k !== c.k) return;
    cbwCargar(c.k, CBW.chat[c.k]?.tel).then(pintar, () => {});
  }, 10000);
}
function cbwEnlazarChat(w, c, pintar){
  const b = w.querySelector('#cbwBox'), q = s => b.querySelector(s);
  b.querySelectorAll('[data-cbwrec]').forEach(x => x.onclick = () => cbwRecordatorio(c.k, pintar));
  b.querySelectorAll('[data-cbwundo]').forEach(x => x.onclick = () => cbwDeshacer(c.k, pintar));
  if (q('#cbwTel')) q('#cbwTel').onchange = e => { CBW.chat[c.k].tel = e.target.value; CBW.chat[c.k].msjs = []; cbwCargar(c.k, e.target.value).then(pintar, er => toast(errMsg(er), true)); };
  const tx = q('#cbwTx');
  if (tx){
    const alto = () => { tx.style.height = 'auto'; tx.style.height = Math.min(120, tx.scrollHeight) + 'px'; }; alto();
    tx.oninput = () => { CBW.bor[c.k] = tx.value; alto(); };
    const enviar = () => run(q('#cbwEnv'), async () => {
      const t = tx.value.trim(); if (!t) return;
      await waFn({ accion:'enviar', telefono:CBW.chat[c.k].telefono, clave:c.k, texto:t });
      CBW.bor[c.k] = ''; S._mut = (S._mut || 0) + 1; toast('Mensaje enviado');
      await cbwCargar(c.k, CBW.chat[c.k].tel); pintar();
      // Escribirle por aquí es gestión por WhatsApp
      const st = CB.det[c.k]; if (st && st.canal !== 'whatsapp'){ st.canal = 'whatsapp'; w.querySelectorAll('[data-cbc]').forEach(x => x.classList.toggle('on', x.dataset.cbc === 'whatsapp')); }
    });
    q('#cbwEnv').onclick = enviar;
    tx.onkeydown = e => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing && (matchMedia('(any-pointer:fine)').matches || !matchMedia('(hover:none)').matches)){ e.preventDefault(); enviar(); } };
  }
  // Foto del cliente → comprobante: abre "Ya pagó" con la foto adjunta
  b.querySelectorAll('[data-cbwcomp]').forEach(x => x.onclick = () => run(x, async () => {
    const m = (CBW.chat[c.k].msjs || []).find(y => String(y.id) === x.dataset.cbwcomp);
    if (m) await firmarWa([m.media_path]);
    const u = m && CBW.urls[m.media_path];
    if (!u) throw new Error('La foto ya no está disponible');
    const r = await fetch(u); if (!r.ok) throw new Error('No se pudo descargar la foto del chat');
    const bl = await r.blob(), ext = (m.media_path.split('.').pop() || 'jpg').toLowerCase();
    const st = CB.det[c.k] = CB.det[c.k] || {};
    st.pagoC = new File([bl], `comprobante-whatsapp-${m.id}.${ext}`, { type:bl.type || m.media_mime || 'image/jpeg' });
    st.res = 'ya_pago'; st.canal = 'whatsapp';
    const cp = cbwCompDeMensaje(m.id);   // si la IA ya lo leyó, se llenan sus datos y al guardar sale de Pagos por postear
    if (cp){ st.compId = cp.id; if (cp.monto && !st.pago) st.pago = String(cp.monto); const bb = cbwBancoLista(cp.banco); if (bb && !st.pagoB) st.pagoB = bb; }
    if (w._guardarSt) w._guardarSt();
    cbVistaPintar(w, c.k);
    setTimeout(() => w.querySelector('#cbYm')?.focus(), 50);
    toast('Comprobante adjunto: ponga el monto, el banco y guarde');
  }));
}
// Lista de clientes a la izquierda de la vista (en PC): los mismos de la lista de donde se abrió
function cbwListaHTML(kAct){
  // (23-dic-2026) la lista de la izquierda sale para todos en PC, tengan o no número de WhatsApp
  const ls = CB.ls || [], pag = cbPagina(ls, CB.pag || 1);
  if (!pag.length) return '';
  if (!pag.some(x => x.k === kAct)){ const c = (CB.d?.clientes || []).find(x => x.k === kAct); if (c) pag.unshift(c); }
  return `<div class="cbw-lh"><b>Clientes</b><span class="small muted">${ls.length} en la vista</span></div>` + pag.map(c => {
    const e = cbwEstado(c), atr = c.aldia ? 'Al día' : c.residual ? 'Residual' : c.dias === 0 ? 'Vence hoy' : `${c.dias} d`;
    const rojo = !c.aldia && !c.residual && c.dias > 25;   // (23-dic-2026, Somar) en rojo con más de 25 días de atraso
    return `<button class="cbw-li${c.k === kAct ? ' on' : ''}${c.gHoy ? ' hecho' : ''}${rojo ? ' rojo' : ''}" data-cbwli="${esc(c.k)}">${cbwAvatar(c, 'sm')}
      <span class="cbw-lt"><b>${esc(cbTitulo(c.nombre))}${cpyIn(cbTitulo(c.nombre))}</b><span><em class="cbw-atr">${esc(atr)}</em> · ${rfL0(c.residual ? c.res : c.ip)}${c.pr ? ' · promesa' : ''}${typeof famChip === 'function' ? famChip(c, true) : ''}</span></span>
      ${e === 'respondio' ? '<i class="cbw-ld g" title="Respondió"></i>' : e === 'enviado' ? '<i class="cbw-ld t" title="Recordatorio enviado"></i>' : c.gHoy ? '<i class="cbw-ld" title="Gestionado hoy"></i>' : ''}</button>`;
  }).join('');
}
// "Ya pagó" con promesa por lo que falta (monto sugerido = total en mora − lo pagado)
function cbwRestoMonto(c, st){ const pm = cbMonto(st.pago) || 0, r = Math.round(((c.bt || c.ip || 0) - pm) * 100) / 100; return r > 0 ? String(r) : ''; }
function cbwEnlazarResto(w, c, st){
  const ym = w.querySelector('#cbYm'), rm = w.querySelector('#cbYrm'); if (!rm) return;
  rm.addEventListener('input', () => { st.restoEd = true; });
  if (ym) ym.addEventListener('input', () => { if (!st.restoEd) rm.value = cbwRestoMonto(c, { pago:ym.value }); });
}
function cbwRestoHTML(c, st){
  if (!cbwOn()) return '';
  const mo = st.restoEd ? (st.restoM ?? '') : cbwRestoMonto(c, st);
  return `<div class="cbw-resto"><label class="cbw-chk"><input type="checkbox" id="cbYrp"${st.resto ? ' checked' : ''}> Agregar promesa por el resto</label>
    ${st.resto ? `<div class="cb-prf"><div><label class="f">Fecha de la promesa</label><input type="date" id="cbYrf" min="${hoyHN()}" max="${cbMas(hoyHN(), 45)}" value="${esc(st.restoF || cbMas(hoyHN(), 7))}"></div>
      <div><label class="f">Monto que falta</label><input id="cbYrm" inputmode="decimal" value="${esc(mo)}"><div class="small muted">Total en mora ${cbL(c.bt)} menos lo pagado</div></div></div>` : ''}</div>`;
}

// ----- Prueba de recordatorios (solo admin, 14-dic-2026) -----
// Manda la plantilla de cobro a un número de prueba con datos de ejemplo. No registra gestión ni toma la conversación.
const CBW_PLANT_DEF = {
  recordatorio_vence_hoy:{ vars:[['nombre','Primer nombre del cliente'],['gestor','Gestor (apodo)'],['fecha_cuota','Fecha de la cuota'],['saldo','Monto (L)']],
    texto:'Hola {{1}}, le saluda {{2}} de Más Pisto. Le recordamos que hoy {{3}} vence su cuota por L {{4}}. Si ya realizó su pago, puede enviarnos el comprobante por este medio. ¡Muchas gracias!' },
  recordatorio_dias_gracia:{ vars:[['nombre','Primer nombre del cliente'],['gestor','Gestor (apodo)'],['fecha_cuota','Fecha de la cuota'],['saldo','Monto (L)'],['fecha_limite','Pagar a más tardar']],
    texto:'Hola {{1}}, le saluda {{2}} de Más Pisto. Su cuota del {{3}} por L {{4}} aún está pendiente. Todavía está dentro de sus días de gracia: le recomendamos pagar a más tardar el {{5}} para evitar cargos moratorios. Si ya pagó, envíenos el comprobante por aquí.' },
  recordatorio_en_mora:{ vars:[['nombre','Primer nombre del cliente'],['gestor','Gestor (apodo)'],['atraso','Días de atraso'],['saldo','Saldo (L)']],
    texto:'Buen día {{1}}, le saluda {{2}} de Más Pisto. Le informamos que su préstamo se encuentra en mora, con {{3}} días de atraso y un saldo pendiente de L {{4}}. Queremos ayudarle a ponerse al día: ¿podemos acordar una fecha de pago?' },
};
function cbwPruebaDlg(){
  let telG = ''; try { telG = localStorage.getItem('cbwTelPrueba') || ''; } catch(e){}
  const ej = { nombre:'María', gestor:(S.me?.nombre_wa || '').trim() || cbPrimerNombre(S.me?.nombre || '') || 'Gestor', fecha_cuota:fechaDMY(new Date()), saldo:'1,250.00', atraso:'5', fecha_limite:fechaDMY(cbMas(hoyHN(), CBW_GRACIA)) };
  const w = dialogo(`<h3 style="margin-top:0">Probar recordatorio de pago${ii(`Manda la plantilla de WhatsApp aprobada por Meta a un número de prueba, con los datos que escriba abajo. No se registra como gestión de ningún cliente.${CBW.num ? ` Sale del número <b>${esc(CBW.num)}</b>.` : ''}`, 'Probar recordatorio')}</h3>
    <div class="small muted">No se registra como gestión de ningún cliente.</div>
    <div class="grid2" style="margin-top:12px">
      <div><label class="f" for="cwpTel">Número de prueba</label><input id="cwpTel" inputmode="tel" maxlength="16" placeholder="9999-9999" value="${esc(telG)}"></div>
      <div><label class="f" for="cwpPl">Plantilla</label><select id="cwpPl">${Object.keys(CBW_PLANT_DEF).map(k => `<option value="${k}">${esc(CBW_PLANT_TXT[k])}</option>`).join('')}</select></div>
    </div>
    <div class="grid2" id="cwpVars"></div>
    <div class="small muted" style="margin-top:10px">Así le llega:</div>
    <div id="cwpPrev" style="margin:6px 0 0;background:#E7F6EC;border:1px solid #CDEBD6;border-radius:8px;padding:10px 12px;font-size:calc(14px + var(--fs,0px));line-height:1.45"></div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="cwpEnv">${ico('send', 'sm')} Enviar prueba</button></div>`);
  const vals = { ...ej };
  const pl = () => w.querySelector('#cwpPl').value;
  const prev = () => { const d = CBW_PLANT_DEF[pl()]; w.querySelector('#cwpPrev').textContent = d.vars.reduce((t, [k], i) => t.replace(`{{${i + 1}}}`, vals[k] || `{{${i + 1}}}`), d.texto); };
  const pintarVars = () => {
    w.querySelector('#cwpVars').innerHTML = CBW_PLANT_DEF[pl()].vars.map(([k, t]) => `<div><label class="f">${esc(t)}</label><input data-v="${k}" maxlength="60" value="${esc(vals[k] || '')}"></div>`).join('');
    w.querySelectorAll('[data-v]').forEach(i => i.oninput = () => { vals[i.dataset.v] = i.value; prev(); });
    prev();
  };
  w.querySelector('#cwpPl').onchange = pintarVars; pintarVars();
  w.querySelector('#cwpEnv').onclick = e => run(e.currentTarget, async () => {
    const tel = w.querySelector('#cwpTel').value.replace(/\D/g, '');
    if (tel.length < 8) throw new Error('Escriba el número de prueba (8 dígitos)');
    const d = CBW_PLANT_DEF[pl()];
    if (d.vars.some(([k]) => !String(vals[k] || '').trim())) throw new Error('Llene todos los datos de la plantilla');
    const r = await waFn({ accion:'recordatorio_prueba', telefono:tel, plantilla:pl(), vars:Object.fromEntries(d.vars.map(([k]) => [k, vals[k]])) });
    try { localStorage.setItem('cbwTelPrueba', tel); } catch(e){}
    await cerrarDialogo(w);
    toast(`Mensaje de prueba enviado al ${telFmt(tel.slice(-8))}${r?.numero ? ` desde el ${r.numero}` : ''}`);
  });
}

// ----- Pagos por postear (19-dic-2026, pedido de Somar) -----
// En los números de cobro, BuilderBot lee con su IA cada foto o PDF que manda el cliente y manda los datos a wa-webhook. Si es un comprobante de pago,
// queda aquí con cliente, fecha, banco, monto, depositante y referencia. "Postear" abre "Ya pagó" con todo lleno y la foto adjunta;
// al guardar el pago queda como posteado. "No es pago" lo descarta. Reglas: supabase/migrations/20261219100000_cobro_comprobantes.sql.
CBW.comp = []; CBW.compVer = false;
async function cbwComprobantes(){
  if (!cbwOn()) { CBW.comp = []; return; }
  try {
    CBW.comp = await rpc('cobro_comprobantes_lista', {}) || [];
    await firmarWa(CBW.comp.map(x => x.media_path));
  } catch(e){ CBW.comp = []; }
}
const cbwSinTilde = s => String(s || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
// Banco leído del comprobante → el nombre de la lista de bancos de VerifyCredit (el más largo que coincida)
function cbwBancoLista(b){
  const t = cbwSinTilde(b); if (!t) return '';
  return CB_BANCOS().filter(x => x !== 'Caja' && t.includes(cbwSinTilde(x))).sort((a, z) => z.length - a.length)[0] || '';
}
// (29-dic-2026, Somar) Quién mandó el comprobante. Lo manda un cliente desde su número: es de ese cliente, aunque la cuenta
// que pagó sea de otro. Lo reenvía un empleado (los mismos números de empleados del WhatsApp de créditos) o un número que no es
// de ningún cliente: queda sin cliente y el nombre de quien depositó solo sirve para sugerirlo; el gestor lo elige en Ver pago.
const cbwCompTitulo = x => x.nombre ? cbTitulo(x.nombre) : x.remitente === 'cliente' && x.remitente_nombre ? cbTitulo(x.remitente_nombre) : x.empleado || x.remitente === 'otro' ? 'Sin cliente' : 'Teléfono ' + telFmt(x.tel);
const cbwCompCliente = x => x.clave && (CB.d?.clientes || []).find(y => y.k === x.clave);
function cbwRemitente(x, c){
  const n1 = t => cbTitulo(t || '').split(' ').slice(0, 2).join(' ');
  if (x.empleado) return `${ico('briefcase', 'sm')}Lo reenvió ${esc(x.empleado)}`;
  if (x.remitente === 'cliente' && !c) return x.remitente_nombre && !x.nombre ? 'No está en su lista de mora' : `El número es de ${x.remitente_nombre ? esc(n1(x.remitente_nombre)) : 'un cliente'}, que no está en su lista de mora`;
  if (x.remitente === 'otro') return 'El número no es de ningún cliente';
  return '';
}
// Clientes de la lista de Cobro cuyo nombre tiene todas las palabras de quien depositó (solo si no lo mandó un cliente desde su número)
function cbwSugeridos(x){
  if (!x.depositante || x.remitente === 'cliente') return [];
  const pal = t => cbwSinTilde(t).replace(/[^a-zñ ]/g, ' ').split(/\s+/).filter(w => w.length > 1 && !['de','del','la','las','los','y'].includes(w));
  const dp = pal(x.depositante); if (!dp.length) return [];
  const ids = typeof cbAlcance === 'function' ? cbAlcance() : null;
  return (CB.d?.clientes || []).filter(c => (!ids || ids.includes(c.cartera_id)) && c.k !== x.clave)
    .map(c => { const cp = pal(c.nombre); return { c, ok:dp.every(w => cp.includes(w)), ex:cp.join(' ') === dp.join(' ') }; })
    .filter(r => r.ok).sort((a, b) => b.ex - a.ex).slice(0, 3).map(r => r.c);
}
async function cbwCompAsignar(x, c){
  const r = await rpc('cobro_comprobante_cliente', { p_id:x.id, p_clave:c ? c.k : null });
  Object.assign(x, { clave:r?.clave || null, nombre:r?.nombre || null, cartera_id:r?.cartera_id || null, asignado_en:new Date().toISOString(), asignado_nombre:S.me?.nombre });
}
function cbwElegirDlg(id){
  const x = CBW.comp.find(y => y.id === id); if (!x) return;
  const ids = cbAlcance(), cls = (CB.d?.clientes || []).filter(c => !ids || ids.includes(c.cartera_id));
  const sug = cbwSugeridos(x);
  const li = c => `<button class="cbw-li" data-cbwe="${esc(c.k)}"><span class="cbw-av sm" style="background:${avColor(c.k)}">${esc(iniciales(cbTitulo(c.nombre)))}</span>
      <span class="cbw-lt"><b>${esc(cbTitulo(c.nombre))}${cpyIn(cbTitulo(c.nombre))}</b><span>${c.tel ? esc(c.tel) + ' · ' : ''}${esc(cbCN(c.cartera_id) || '')}${c.ip ? ' · ' + rfL0(c.ip) : ''}</span></span></button>`;
  const w = dialogo(`<h3 style="margin-top:0">¿De qué cliente es este pago?${ii(`Elija el cliente de su lista de Cobro al que se le va a postear. Sirve cuando lo reenvía un empleado o cuando el cliente escribe desde otro número. Si lo mandó un cliente desde su propio número, el pago es de ese cliente aunque la cuenta que pagó sea de otra persona.${x.depositante ? ' Arriba salen los clientes que coinciden con quien depositó.' : ''}`, 'Elegir cliente')}</h3>
    <div class="small muted">${x.monto ? cbL(x.monto) + ' · ' : ''}${x.depositante ? 'Depositó ' + esc(x.depositante) : 'Sin nombre de quien depositó'}</div>
    ${sug.length ? `<div class="mt-sec" style="margin:12px 0 4px">Coinciden con quien depositó</div><div class="cbb-al">${sug.map(li).join('')}</div>` : x.depositante && x.remitente !== 'cliente' ? `<div class="small muted" style="margin-top:8px">Nadie de su lista coincide con quien depositó.</div>` : ''}
    <div class="search" style="margin-top:12px"><input id="cbwEq" type="search" placeholder="Buscar cliente de su lista…" autocomplete="off" aria-label="Buscar cliente"></div>
    <div id="cbwEl" class="cbb-al"></div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button></div>`);
  const enl = () => w.querySelectorAll('[data-cbwe]').forEach(b => b.onclick = () => run(b, async () => {
    const c = cls.find(y => y.k === b.dataset.cbwe); if (!c) return;
    await cbwCompAsignar(x, c);
    await cerrarDialogo(w);
    toast(`Pago de ${cbTitulo(c.nombre)}: ya lo puede postear`);
    pintarCobro(); cbwVerPago(id);
  }));
  const lista = () => {
    const v = w.querySelector('#cbwEq').value, q = cbwSinTilde(v).trim(), dq = v.replace(/\D/g, '');
    const ls = cls.filter(c => q ? true : !sug.includes(c)).filter(c => !q || cbwSinTilde(c.nombre).includes(q) || (dq.length >= 3 && String(c.tel || '').replace(/\D/g, '').includes(dq))).slice(0, 30);
    w.querySelector('#cbwEl').innerHTML = ls.length ? ls.map(li).join('') : `<div class="small muted" style="padding:10px 4px">${cls.length ? 'No hay clientes con esa búsqueda.' : 'No tiene clientes en su lista de Cobro.'}</div>`;
    enl();
  };
  w.querySelector('#cbwEq').oninput = lista; lista();
  setTimeout(() => w.querySelector('#cbwEq')?.focus(), 50);
}
function cbwPorPostearHTML(){
  if (!cbwOn() || !CBW.comp.length) return '';
  const pend = CBW.comp.filter(x => x.estado === 'pendiente'), cerr = CBW.comp.filter(x => x.estado !== 'pendiente');
  const fila = x => {
    const u = x.media_path && CBW.urls[x.media_path], pdf = /pdf/i.test(x.media_mime || x.media_path || '');
    const c = cbwCompCliente(x), rem = cbwRemitente(x, c), sug = !c && x.estado === 'pendiente' ? cbwSugeridos(x) : [];
    const dup = x.duplicado_de && CBW.comp.find(y => y.id === x.duplicado_de);
    const datos = [x.fecha ? rfFd(x.fecha) : 'Sin fecha', x.banco || 'Banco sin leer', x.cuenta ? 'Cta. …' + String(x.cuenta).slice(-4) : '', x.depositante ? 'Depositó ' + x.depositante : '', x.referencia ? 'Ref. ' + x.referencia : ''].filter(Boolean);
    return `<div class="cbw-pp-f${x.estado !== 'pendiente' ? ' cerr' : ''}">
      ${u ? `<a class="cbw-pp-img" href="${esc(u)}" data-wa="${esc(x.media_path)}" data-visor="${esc(u)}" data-visor-tipo="${pdf ? 'pdf' : 'img'}" data-visor-nombre="Comprobante">${pdf ? `${ico('file')}<span>PDF</span>` : `<img src="${esc(u)}" data-wa="${esc(x.media_path)}" alt="" loading="lazy">`}</a>` : `<span class="cbw-pp-img">${ico('file')}</span>`}
      <div class="cbw-pp-t"><b>${esc(cbwCompTitulo(x))}</b>${x.monto ? ` <b class="cbw-pp-m">${cbL(x.monto)}</b>` : ' <span class="chip c-amber">Monto sin leer</span>'}
        <div class="small">${esc(datos.join(' · '))}</div>
        <div class="small muted">Recibido ${esc(waDiaTxt(x.recibido).toLowerCase())}, ${new Date(x.recibido).toLocaleTimeString('es-HN', { hour:'numeric', minute:'2-digit' })}${!rem && !c && x.clave ? ' · no está en su lista de mora' : ''}</div>
        ${rem ? `<div class="small muted cbw-pp-r">${rem}</div>` : ''}
        ${sug.length ? `<div class="small cbw-pp-s">${ico('user', 'sm')}Sugerido: <b>${esc(sug.map(y => cbTitulo(y.nombre)).join(', '))}</b></div>` : ''}
        ${dup ? `<div class="small cb-err">Parece repetido: misma referencia y monto que otro comprobante${dup.estado === 'posteado' ? ' ya posteado' : ''}.</div>` : ''}
        ${x.notas ? `<div class="small muted">${esc(x.notas)}</div>` : ''}
        ${x.estado !== 'pendiente' ? `<div class="small muted">${x.estado === 'posteado' ? 'Posteado' : 'Descartado'}${x.cerrado_nombre ? ' por ' + esc(x.cerrado_nombre.split(' ')[0]) : ''}${x.motivo ? ' · ' + esc(x.motivo) : ''}</div>` : ''}</div>
      <div class="cbw-pp-b">${x.estado === 'pendiente'
        ? `<button class="mt-b" data-cbwver1="${x.id}">${ico('eye', 'sm')}Ver pago</button>`
        : `<button class="mt-b gh" data-cbwreab="${x.id}">Volver a pendiente</button>`}</div></div>`;
  };
  return `<div class="card cbw-pp"><div class="cbw-pp-h"><div class="mt-sec" style="margin:0">Pagos por postear <small>comprobantes que mandaron los clientes a su WhatsApp de cobro</small></div>
      <span class="chip ${pend.length ? 'c-amber' : 'c-green'}">${pend.length ? pend.length + ' por postear' : 'Al día'}</span></div>
    ${pend.length ? pend.map(fila).join('') : '<div class="small muted">No hay comprobantes pendientes.</div>'}
    ${cerr.length ? `<button class="cb-lk" data-cbwver>${CBW.compVer ? 'Ocultar' : 'Ver'} los cerrados en los últimos 7 días (${cerr.length})</button>${CBW.compVer ? cerr.map(fila).join('') : ''}` : ''}</div>`;
}
async function cbwCompCerrar(id, estado, motivo){
  await rpc('cobro_comprobante_cerrar', { p_id:id, p_estado:estado, p_motivo:motivo || null });
  const x = CBW.comp.find(y => y.id === id);
  if (x) Object.assign(x, { estado, motivo:motivo || null, cerrado_en:estado === 'pendiente' ? null : new Date().toISOString(), cerrado_nombre:estado === 'pendiente' ? null : S.me?.nombre });
}
// Después de guardar "Ya pagó" con un comprobante de la lista
async function cbwCompPosteado(id){
  try { await cbwCompCerrar(id, 'posteado'); } catch(e){ toast('El pago quedó guardado, pero el comprobante sigue en Pagos por postear: ' + errMsg(e), true); }
}
// Comprobante del chat (botón "Es comprobante de pago") que también está en la lista
const cbwCompDeMensaje = mid => CBW.comp.find(x => String(x.mensaje_id) === String(mid) && x.estado === 'pendiente');
async function cbwPostear(id){
  const x = CBW.comp.find(y => y.id === id); if (!x) return;
  const st = CB.det[x.clave] = CB.det[x.clave] || {};
  Object.assign(st, { res:'ya_pago', canal:'whatsapp', compId:x.id });
  // La foto del chat se adjunta sola; si no se encontró, el gestor la sube
  await firmarWa([x.media_path]);
  const u = x.media_path && CBW.urls[x.media_path];
  if (u){
    const r = await fetch(u); if (!r.ok) throw new Error('No se pudo descargar el comprobante');
    const bl = await r.blob(), ext = (x.media_path.split('.').pop() || 'jpg').toLowerCase();
    st.pagoC = new File([bl], `comprobante-whatsapp-${x.mensaje_id}.${ext}`, { type:bl.type || x.media_mime || 'image/jpeg' });
  }
  if (x.monto) st.pago = String(x.monto);
  const b = cbwBancoLista(x.banco); if (b) st.pagoB = b;
  if (x.fecha && x.fecha <= hoyHN() && x.fecha >= cbMas(hoyHN(), -15)) st.pagoF = x.fecha;
  const com = ['Comprobante por WhatsApp', x.depositante ? 'depositó ' + x.depositante : '', x.referencia ? 'ref. ' + x.referencia : ''].filter(Boolean).join(' · ');
  if (!st.com) st.com = com;
  cbDetalle(x.clave);
  toast(!u ? 'Suba la foto del comprobante y guarde' : b && x.monto ? 'Revise los datos del comprobante y guarde' : 'Complete lo que falta del comprobante y guarde');
}
// (27-dic-2026, Somar) Primero se ve el pago (foto grande y los datos leídos) y desde ahí se postea o se descarta
async function cbwVerPago(id){
  const x = CBW.comp.find(y => y.id === id); if (!x) return;
  await firmarWa([x.media_path]);
  const u = x.media_path && CBW.urls[x.media_path], pdf = /pdf/i.test(x.media_mime || x.media_path || '');
  const c = cbwCompCliente(x), rem = cbwRemitente(x, c), sug = c ? [] : cbwSugeridos(x);
  const dup = x.duplicado_de && CBW.comp.find(y => y.id === x.duplicado_de);
  const dato = (t, v) => `<div class="cbw-vp-d"><span>${t}</span><b>${v ? esc(v) : '<span class="muted">Sin leer</span>'}</b></div>`;
  const w = dialogo(`<div class="cbw-vp">
      <div class="cbw-vp-img">${u ? pdf ? `<a class="mt-b gh" href="${esc(u)}" data-wa="${esc(x.media_path)}" data-visor="${esc(u)}" data-visor-tipo="pdf" data-visor-nombre="Comprobante">${ico('file')}Abrir PDF</a>`
        : `<img src="${esc(u)}" alt="" data-wa="${esc(x.media_path)}" data-visor="${esc(u)}" data-visor-tipo="img" data-visor-nombre="Comprobante" title="Toque para acercar">` : '<div class="small muted">No se encontró la foto del comprobante.</div>'}</div>
      <div class="cbw-vp-t"><div class="cbw-vp-n">${esc(cbwCompTitulo(x))}</div>
        <div class="cbw-vp-m">${x.monto ? cbL(x.monto) : '<span class="chip c-amber">Monto sin leer</span>'}</div>
        ${dato('Fecha', x.fecha ? rfFd(x.fecha) : '')}${dato('Banco', x.banco)}${dato('Cuenta', x.cuenta ? '…' + String(x.cuenta).slice(-4) : '')}${dato('Depositó', x.depositante)}${dato('Referencia', x.referencia)}
        <div class="small muted cbw-pp-r" style="margin-top:8px">Recibido ${esc(waDiaTxt(x.recibido).toLowerCase())}, ${new Date(x.recibido).toLocaleTimeString('es-HN', { hour:'numeric', minute:'2-digit' })}${rem ? ' · ' + rem : !c && x.clave ? ' · no está en su lista de mora' : ''}</div>
        ${x.asignado_en && c ? `<div class="small muted" style="margin-top:4px">Cliente elegido${x.asignado_nombre ? ' por ' + esc(x.asignado_nombre.split(' ')[0]) : ''}</div>` : ''}
        ${sug.length ? `<div class="cbw-vp-s"><div class="small muted">Coincide${sug.length > 1 ? 'n' : ''} con quien depositó${ii('Es solo una sugerencia por el nombre de quien depositó. Confirme con el cliente o con quien reenvió el comprobante antes de postear.', 'Cliente sugerido')}</div>${sug.map(y => `<button class="mt-b gh" data-vsug="${esc(y.k)}">${ico('user', 'sm')}Es de ${esc(cbTitulo(y.nombre))}</button>`).join('')}</div>` : ''}
        ${dup ? `<div class="small cb-err" style="margin-top:6px">Parece repetido: misma referencia y monto que otro comprobante${dup.estado === 'posteado' ? ' ya posteado' : ''}.</div>` : ''}
        ${x.notas ? `<div class="small muted" style="margin-top:6px">${esc(x.notas)}</div>` : ''}
        <div class="cbw-vp-b">${c ? `<button class="mt-b" data-vpost>${ico('check', 'sm')}Postear</button><button class="mt-b gh" data-velegir>${ico('user', 'sm')}Cambiar cliente</button>` : `<button class="mt-b" data-velegir>${ico('user', 'sm')}Elegir cliente</button>`}<button class="mt-b gh" data-vdesc>No es pago</button></div></div></div>`, { pantalla:'Ver pago' });
  w.querySelector('.dlg-in').classList.add('cbw-vp-in');
  const bp = w.querySelector('[data-vpost]'); if (bp) bp.onclick = () => run(bp, async () => { await cerrarDialogo(w); await cbwPostear(id); });
  const be = w.querySelector('[data-velegir]'); if (be) be.onclick = () => run(be, async () => { await cerrarDialogo(w); cbwElegirDlg(id); });
  w.querySelectorAll('[data-vsug]').forEach(b => b.onclick = () => run(b, async () => {
    const y = (CB.d?.clientes || []).find(z => z.k === b.dataset.vsug); if (!y) return;
    await cbwCompAsignar(x, y); await cerrarDialogo(w);
    toast(`Pago de ${cbTitulo(y.nombre)}: ya lo puede postear`); pintarCobro(); cbwVerPago(id);
  }));
  const bd = w.querySelector('[data-vdesc]'); bd.onclick = () => run(bd, async () => {
    const mo = prompt('¿Por qué no es un pago? (opcional)', ''); if (mo === null) return;
    await cbwCompCerrar(id, 'descartado', mo); await cerrarDialogo(w); pintarCobro(); toast('Comprobante descartado');
  });
}
function cbwPorPostearEnlazar(m){
  m.querySelectorAll('[data-cbwver1]').forEach(b => b.onclick = () => cbwVerPago(+b.dataset.cbwver1));
  m.querySelectorAll('[data-cbwpost]').forEach(b => b.onclick = () => run(b, () => cbwPostear(+b.dataset.cbwpost)));
  m.querySelectorAll('[data-cbwdesc]').forEach(b => b.onclick = () => run(b, async () => {
    const mo = prompt('¿Por qué no es un pago? (opcional)', ''); if (mo === null) return;
    await cbwCompCerrar(+b.dataset.cbwdesc, 'descartado', mo); pintarCobro(); toast('Comprobante descartado');
  }));
  m.querySelectorAll('[data-cbwreab]').forEach(b => b.onclick = () => run(b, async () => { await cbwCompCerrar(+b.dataset.cbwreab, 'pendiente'); pintarCobro(); }));
  m.querySelectorAll('[data-cbwver]').forEach(b => b.onclick = () => { CBW.compVer = !CBW.compVer; pintarCobro(); });
}
