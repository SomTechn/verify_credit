// Ver el chat de WhatsApp del cliente desde la solicitud (31-dic-2026, pedido de Somar:
// "que desde la solicitud se pueda ver el chat del cliente").
// - Solo lectura, en un panel a la derecha (en el celular, pantalla completa). «Ir al chat» abre el chat completo para responder.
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
function schPintar(w){
  const n = SCH.msjs.filter(schEsArch).length;
  w.querySelector('.sch-chips').innerHTML = [['todo', 'Todo'], ['arch', `Fotos y documentos${n ? ' · ' + n : ''}`]]
    .map(([k, t]) => `<button type="button" class="${SCH.ver === k ? 'on' : ''}" aria-pressed="${SCH.ver === k}" data-schv="${k}">${t}</button>`).join('');
  const b = w.querySelector('.sch-msjs'); b.innerHTML = schCuerpo(); b.scrollTop = b.scrollHeight;
  w.querySelectorAll('[data-schv]').forEach(x => x.onclick = () => { SCH.ver = x.dataset.schv; schPintar(w); });
}
async function solChatVer(s){
  const tel = schTel(s); if (!tel) return toast('La solicitud no tiene teléfono', true);
  SCH.tel = tel; SCH.msjs = []; SCH.ver = 'todo';
  const w = dialogo(`<div class="sch-h"><div class="av" style="background:${avColor(tel)}">${esc(iniciales(s.nombre_cliente || ''))}</div>
      <div class="sch-t"><b>${esc(s.nombre_cliente || '')}</b><small>${esc(telFmt ? telFmt(tel.slice(-8)) : tel)} · ${esc(s.codigo || '')}</small></div>
      <button type="button" class="btn sm wa-ir" id="schIr">${ico('msg', 'sm')}Ir al chat</button>${ii('Vista de solo lectura con los últimos ' + SCH_LIM + ' mensajes. Para responder al cliente toque «Ir al chat».', 'Chat del cliente')}
      <button type="button" class="wa-ib" data-close aria-label="Cerrar el chat">${ico('x')}</button></div>
    <div class="wa-fil sch-chips"></div>
    <div class="wa-msjs sch-msjs"><div class="empty">Cargando conversación…</div></div>`);
  w.classList.add('sch-wrap');
  w.querySelector('#schIr').onclick = async () => { await cerrarDialogo(w); cerrarDetalle(); setTimeout(() => { S.tab = 'whatsapp'; pintarTabs(); pintar(); waAbrir(tel); }, 450); };
  try {
    if (!navigator.onLine) throw new Error('Sin señal: el chat se ve con conexión');
    const { data, error } = await sb.from('wa_mensajes').select(SCH_COLS).eq('telefono', tel).eq('canal', 'creditos')
      .order('enviado_en', { ascending:false }).order('id', { ascending:false }).limit(SCH_LIM);
    if (error) throw error;
    SCH.msjs = (data || []).reverse();
    await firmarWa(SCH.msjs.map(m => m.media_path));
  } catch(e){ if (w.isConnected) w.querySelector('.sch-msjs').innerHTML = `<div class="empty">${esc(esRed(e) ? 'Sin señal para cargar el chat' : errMsg(e))}</div>`; return; }
  if (w.isConnected && SCH.tel === tel) schPintar(w);
}
