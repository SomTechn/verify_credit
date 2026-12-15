// =====================================================================================================
// VerifyCredit · WhatsApp · Seguimientos (pedido de Somar 15-dic-2026, fase 3 del centro de atención)
// Si el cliente no contesta: seguimiento 1 a las 2 horas hábiles de nuestro último mensaje, seguimiento 2 al día hábil
// siguiente a las 9:00 a. m. y, si tampoco contesta, el caso se cierra solo como «Sin respuesta» 1 día hábil después.
// Todo lo calcula la base (trigger de wa_mensajes y cron wa_seguimientos); aquí se muestra y se programa a mano.
// Funciones: wa_seg_lista() y wa_programar_seguimiento(tel, en, nota). Respuestas rápidas /seguimiento y /seguimiento2.
// Usa funciones comunes del index: S, rpc, $, esc, ico, dialogo, cerrarDialogo, run, toast, WA, waEtapa, waNomV,
// waRrUsar, waVentana, pintarWhatsapp, waCargar, errMsg.
// =====================================================================================================

// Los automáticos se pueden apagar (bot_config.seg_auto): desde el 15-dic-2026 están apagados y solo queda programar a mano
const SEG = { lista:{}, auto:false };
async function segCargar(){
  try { const [l, a] = await Promise.all([rpc('wa_seg_lista', {}), rpc('wa_seg_auto_activo', {}).catch(() => false)]); SEG.lista = l || {}; SEG.auto = a === true; } catch(e){}
}

const segDe = tel => SEG.lista[tel] || null;
const segFecha = d => { const x = new Date(d), hoy = new Date(), man = new Date(); man.setDate(hoy.getDate() + 1);
  const h = x.toLocaleTimeString('es-HN', { hour:'numeric', minute:'2-digit' });
  if (x.toDateString() === hoy.toDateString()) return 'hoy ' + h;
  if (x.toDateString() === man.toDateString()) return 'mañana ' + h;
  return x.toLocaleDateString('es-HN', { weekday:'short', day:'numeric', month:'short' }) + ' ' + h; };
const segActivo = c => waEtapa(c) === 'filtro' && !!segDe(c.telefono);
const segVencido = c => { const s = segActivo(c) && segDe(c.telefono); return !!(s && s.en && new Date(s.en) <= new Date()); };
const segHoy = c => { const s = segActivo(c) && segDe(c.telefono); if (!s || !s.en) return false;
  const fin = new Date(); fin.setHours(23, 59, 59, 999); return new Date(s.en) <= fin; };
const segNum = s => Math.min((s?.n || 0) + 1, 2);
const segNom = s => s.manual || !SEG.auto ? 'Seguimiento programado' : `Seguimiento ${segNum(s)} de 2`;

// Etiqueta en la lista de chats
function segChip(c){
  if (!segActivo(c)) return '';
  const s = segDe(c.telefono);
  if (s.en){
    const v = new Date(s.en) <= new Date(), t = segNom(s);
    return `<span class="chip ${v ? 'c-red' : 'c-amber'}" title="${esc(t + (s.nota ? ': ' + s.nota : ''))}">Seguimiento · ${v ? 'ya toca' : esc(segFecha(s.en))}</span>`;
  }
  if (s.cierre_en) return `<span class="chip c-gray">Se cierra solo ${esc(segFecha(s.cierre_en))}</span>`;
  return '';
}

// Bloque del panel del cliente (solo chats en revisión)
function segBloque(tel){
  const c = WA.convs.find(x => x.telefono === tel); if (!c || waEtapa(c) !== 'filtro') return '';
  const s = segDe(tel), v = s?.en && new Date(s.en) <= new Date();
  let txt;
  if (!s) txt = SEG.auto ? 'Si el cliente no contesta, el primer seguimiento se programa solo 2 horas hábiles después de su último mensaje.'
    : 'Si el cliente dice cuándo manda lo que falta, programe un seguimiento para que el chat le aparezca en «Seguimientos de hoy».';
  else if (s.en) txt = `${segNom(s)}: <b>${v ? 'ya toca' : esc(segFecha(s.en))}</b>.${s.nota ? ' ' + esc(s.nota) : ''}`;
  else if (s.cierre_en) txt = `Ya se hicieron los 2 seguimientos. Si no contesta, el caso se cierra solo <b>${esc(segFecha(s.cierre_en))}</b> como «Sin respuesta».`;
  else txt = '';
  return `<div class="seg-box${v ? ' v' : ''}" id="segBox"><div class="tip-h"><b>Seguimiento</b>${s?.n && SEG.auto ? `<span class="chip c-gray">${s.n} de 2 hechos</span>` : ''}</div>
    <div class="small">${txt}</div>
    <div class="row" style="gap:8px;flex-wrap:wrap">${v ? `<button type="button" class="btn sm pri" data-segesc>${ico('send','sm')}Escribir seguimiento</button>` : ''}
      <button type="button" class="btn sm ghost" data-segprog>${ico('cal','sm')}Programar seguimiento</button></div>
    ${v ? '<div class="small muted">Al enviarlo queda marcado como hecho.</div>' : ''}</div>`;
}

function segEnlazar(box, tel){
  if (!box) return;
  const p = box.querySelector('[data-segprog]'); if (p) p.onclick = () => segProgramarDlg(tel);
  const e = box.querySelector('[data-segesc]'); if (e) e.onclick = () => {
    const tx = $('#waTx'); if (!tx) return toast('No se puede escribir: pasaron más de 24 h desde el último mensaje del cliente. WhatsApp solo deja mandar una plantilla aprobada.', true);
    const s = segDe(tel), at = (s?.n || 0) >= 1 ? 'seguimiento2' : 'seguimiento', r = (WA.rr || []).find(x => x.atajo === at); if (!r) return toast('Falta la respuesta rápida /' + at, true);
    const pf = $('#main .wa-perfil'); if (pf && getComputedStyle(pf).position === 'absolute') waPfAbrir(false);
    tx.setSelectionRange(tx.value.length, tx.value.length); WA.rrUI = { abierto:false, modo:'pedir' }; waRrUsar(r);
  };
}

function segProgramarDlg(tel){
  const c = WA.convs.find(x => x.telefono === tel) || { telefono:tel };
  const ahora = new Date(), en2 = new Date(ahora.getTime() + 2 * 3600e3), man = new Date(ahora); man.setDate(ahora.getDate() + 1); man.setHours(9, 0, 0, 0);
  if (man.getDay() === 0) man.setDate(man.getDate() + 1);   // domingo → lunes
  const loc = d => new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 16);
  const op = (v, t, on) => `<label class="tip-op${on ? ' on' : ''}"><input type="radio" name="spO" value="${v}"${on ? ' checked' : ''}><span>${t}</span></label>`;
  const w = dialogo(`<h3>Programar seguimiento · ${esc(waNomV(c))}</h3>
    <div class="small muted">El chat sube a la lista «Seguimientos de hoy» cuando toque. Úselo cuando el cliente diga cuándo manda lo que falta.</div>
    <label class="f">Cuándo</label><div class="tip-ops" id="spOs">${op('2h', 'En 2 horas (' + esc(en2.toLocaleTimeString('es-HN', { hour:'numeric', minute:'2-digit' })) + ')', true)}${op('man', esc(segFecha(man).replace(/^./, x => x.toUpperCase())))}${op('otra', 'Otra fecha y hora')}</div>
    <div id="spOtra" hidden><input type="datetime-local" id="spF" value="${loc(man)}" min="${loc(ahora)}"></div>
    <label class="f" for="spN">Nota (opcional)</label><input id="spN" maxlength="300" placeholder="Ej. dijo que manda los comprobantes el viernes">
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="spOk">Programar</button></div>`);
  const sel = () => w.querySelector('input[name="spO"]:checked')?.value;
  w.querySelector('#spOs').onchange = () => { w.querySelectorAll('#spOs .tip-op').forEach(l => l.classList.toggle('on', l.querySelector('input').checked)); w.querySelector('#spOtra').hidden = sel() !== 'otra'; };
  w.querySelector('#spOk').onclick = e => run(e.currentTarget, async () => {
    const o = sel(); let d = o === '2h' ? en2 : o === 'man' ? man : new Date(w.querySelector('#spF').value);
    if (!d || isNaN(d)) throw new Error('Elija la fecha y la hora');
    if (d < new Date(Date.now() - 60000)) throw new Error('Elija una fecha y hora que no haya pasado');
    await rpc('wa_programar_seguimiento', { p_tel: tel, p_en: d.toISOString(), p_nota: w.querySelector('#spN').value.trim() || null });
    SEG.lista[tel] = { ...(SEG.lista[tel] || { n:0 }), en: d.toISOString(), manual: true, nota: w.querySelector('#spN').value.trim() || null, cierre_en: null };
    await cerrarDialogo(w); toast('Seguimiento programado: ' + segFecha(d)); pintarWhatsapp();
  });
}
