// Ver el chat de WhatsApp del cliente desde la solicitud (31-dic-2026, pedido de Somar:
// "que desde la solicitud se pueda ver el chat del cliente").
// - Panel a la derecha (en el celular, pantalla completa). «Ir al chat» abre el chat completo.
// - 31-dic-2026 (Somar: "que el asesor pueda escribir al cliente también ahí"): caja para escribir abajo, con la misma
//   regla de la ventana de 24 h de WhatsApp y la misma función de envío (wa-enviar) que el chat. Los mensajes nuevos del
//   cliente no llegan solos (sin tiempo real, para cuidar la base): se ven con «Actualizar» o al enviar.
// - Cuidando la base: no consulta nada al abrir la solicitud; solo al tocar «Ver chat», una consulta con los últimos
//   SCH_LIM mensajes (columnas justas) y los enlaces de las fotos en una sola petición. Sin tiempo real.
// - Solo quien tiene el permiso «Ver los chats de WhatsApp» (la base tampoco deja leer los mensajes a los demás).
const SCH_LIM = 300;
const SCH_COLS = 'id,telefono,autor,texto,tipo,media_path,media_mime,media_estado,enviado_en,enviado_por,canal';
const SCH = { tel:null, msjs:[], ver:'todo' };
const schTel = s => { const d = String(s?.telefono || '').replace(/\D/g, '').slice(-8); return d.length === 8 ? '504' + d : null; };
const schPuede = s => !!(S.me?.ver_whatsapp && schTel(s) && !S.verComo);
const schBoton = s => schPuede(s) ? ` · <a href="#" id="dChat" class="sch-a">${ico('msg', 'sm')}Ver chat</a>` : '';
const schEsArch = m => m.tipo && !['text', 'location'].includes(m.tipo);
function schCuerpo(){
  const ms = SCH.ver === 'arch' ? SCH.msjs.filter(schEsArch) : SCH.msjs;
  if (!ms.length) return `<div class="empty">${SCH.ver === 'arch' ? 'El cliente no ha mandado fotos ni documentos.' : 'Este número no tiene chat de WhatsApp de crédito.'}</div>`;
  let dia = '', prev = '', h = '';
  WA.soloVer = true;   // sin el selector «¿Qué es?» de las fotos (eso se marca en el chat)
  try {
    ms.forEach(m => {
      const k = new Date(m.enviado_en).toDateString();
      if (k !== dia){ dia = k; h += `<div class="wa-dia">${esc(waDiaTxt(m.enviado_en))}</div>`; prev = ''; }
      if (m.autor === 'sistema'){ h += `<div class="wa-nota">${esc(m.texto || '')}</div>`; prev = ''; return; }
      const q = m.autor + '|' + (m.autor === 'asesor' ? m.enviado_por || '' : '');
      h += waBurbuja(m, q !== prev); prev = q;
    });
  } finally { WA.soloVer = false; }
  return h;
}
// WhatsApp solo deja escribir texto libre dentro de las 24 h desde el último mensaje del cliente (igual que waVentana)
function schVentana(){
  const ult = SCH.msjs.filter(m => m.autor === 'cliente').slice(-1)[0];
  if (!ult) return { abierta:false, txt:'El cliente no ha escrito: WhatsApp solo permite iniciar con una plantilla aprobada.' };
  const resta = 24 * 3600e3 - (Date.now() - new Date(ult.enviado_en));
  if (resta <= 0) return { abierta:false, txt:'Pasaron más de 24 h desde el último mensaje del cliente: WhatsApp no deja escribirle hasta que vuelva a escribir.' };
  const h = Math.floor(resta / 3600e3), mi = Math.floor(resta % 3600e3 / 60e3);
  return { abierta:true, txt:`Ventana de 24 h abierta · quedan ${h ? h + ' h ' : ''}${mi} min` };
}
function schPie(w){
  const pie = w.querySelector('.sch-pie'); if (!pie) return;
  const v = schVentana(), bor = pie.querySelector('#schTx')?.value || '';
  if (!v.abierta){ pie.innerHTML = `<div class="wa-vent no">${esc(v.txt)}</div>`; return; }
  pie.innerHTML = `<div class="wa-vent">${esc(v.txt)}</div>
    <div class="wa-comp"><label for="schTx" class="sr">Mensaje para el cliente</label><textarea id="schTx" rows="1" maxlength="4000" placeholder="Escriba un mensaje">${esc(bor)}</textarea>
      <button class="wa-env" id="schEnv" type="button" aria-label="Enviar">${ico('send')}</button></div>`;
  const tx = pie.querySelector('#schTx');
  tx.oninput = () => { tx.style.height = 'auto'; tx.style.height = Math.min(tx.scrollHeight, 140) + 'px'; };
  tx.onkeydown = e => { if (e.key === 'Enter' && !e.shiftKey && matchMedia('(hover:hover)').matches){ e.preventDefault(); schEnviar(w); } };
  pie.querySelector('#schEnv').onclick = () => schEnviar(w);
}
async function schEnviar(w){
  const tx = w.querySelector('#schTx'), texto = (tx?.value || '').trim();
  if (!texto) return toast('Escriba un mensaje', true);
  if (!navigator.onLine) return toast('Sin conexión: el mensaje no se envió', true);
  const tel = SCH.tel, m = { id:'s' + Date.now(), telefono:tel, autor:'asesor', tipo:'text', texto, enviado_en:new Date().toISOString(), enviado_por:S.me.id, _pend:true };
  SCH.msjs.push(m); tx.value = ''; tx.style.height = 'auto'; SCH.ver = 'todo'; schPintar(w);
  try { await waFn({ accion:'enviar', telefono:tel, texto }); m._pend = false; }
  catch(e){ SCH.msjs = SCH.msjs.filter(x => x !== m); toast('No se envió el mensaje: ' + errMsg(e), true);
    if (w.isConnected){ schPintar(w); const t = w.querySelector('#schTx'); if (t && !t.value.trim()) t.value = texto; } return; }
  if (w.isConnected && SCH.tel === tel) schPintar(w, true);
}
async function schCargar(w, tel){
  const { data, error } = await sb.from('wa_mensajes').select(SCH_COLS).eq('telefono', tel).eq('canal', 'creditos')
    .order('enviado_en', { ascending:false }).order('id', { ascending:false }).limit(SCH_LIM);
  if (error) throw error;
  const pend = SCH.msjs.filter(m => m._pend);
  SCH.msjs = (data || []).reverse().concat(pend);
  await firmarWa(SCH.msjs.map(m => m.media_path));
}
function schPintar(w){
  const n = SCH.msjs.filter(schEsArch).length;
  w.querySelector('.sch-chips').innerHTML = [['todo', 'Todo'], ['arch', `Fotos y documentos${n ? ' · ' + n : ''}`]]
    .map(([k, t]) => `<button type="button" class="${SCH.ver === k ? 'on' : ''}" aria-pressed="${SCH.ver === k}" data-schv="${k}">${t}</button>`).join('');
  const b = w.querySelector('.sch-msjs'); b.innerHTML = schCuerpo(); b.scrollTop = b.scrollHeight;
  w.querySelectorAll('[data-schv]').forEach(x => x.onclick = () => { SCH.ver = x.dataset.schv; schPintar(w); });
  if (S.me?.ver_whatsapp && !S.verComo) schPie(w);
}
async function solChatVer(s){
  const tel = schTel(s); if (!tel) return toast('La solicitud no tiene teléfono', true);
  SCH.tel = tel; SCH.msjs = []; SCH.ver = 'todo';
  const w = dialogo(`<div class="sch-h"><div class="av" style="background:${avColor(tel)}">${esc(iniciales(s.nombre_cliente || ''))}</div>
      <div class="sch-t"><b>${esc(s.nombre_cliente || '')}${cpyBtn(s.nombre_cliente)}</b><small>${esc(telFmt ? telFmt(tel.slice(-8)) : tel)} · ${esc(s.codigo || '')}</small></div>
      <button type="button" class="wa-ib" id="schAct" aria-label="Actualizar el chat" title="Actualizar">${ico('refresh')}</button>
      <button type="button" class="btn sm wa-ir" id="schIr">${ico('msg', 'sm')}Ir al chat</button>${ii('Los últimos ' + SCH_LIM + ' mensajes. Puede escribirle al cliente desde aquí, dentro de la ventana de 24 h de WhatsApp. Los mensajes nuevos del cliente se ven al tocar Actualizar. Para marcar documentos o cerrar el caso, toque «Ir al chat».', 'Chat del cliente')}
      <button type="button" class="wa-ib" data-close aria-label="Cerrar el chat">${ico('x')}</button></div>
    <div class="wa-fil sch-chips"></div>
    <div class="wa-msjs sch-msjs"><div class="empty">Cargando conversación…</div></div>
    <div class="wa-pie sch-pie"></div>`);
  w.classList.add('sch-wrap');
  w.querySelector('#schIr').onclick = async () => { await cerrarDialogo(w); cerrarDetalle(); setTimeout(() => { S.tab = 'whatsapp'; pintarTabs(); pintar(); waAbrir(tel); }, 450); };
  w.querySelector('#schAct').onclick = e => run(e.currentTarget, async () => { await schCargar(w, tel); if (w.isConnected && SCH.tel === tel) schPintar(w); });
  try {
    if (!navigator.onLine) throw new Error('Sin señal: el chat se ve con conexión');
    await schCargar(w, tel);
  } catch(e){ if (w.isConnected) w.querySelector('.sch-msjs').innerHTML = `<div class="empty">${esc(esRed(e) ? 'Sin señal para cargar el chat' : errMsg(e))}</div>`; return; }
  if (w.isConnected && SCH.tel === tel) schPintar(w);
}
