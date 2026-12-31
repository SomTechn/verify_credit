// Bandeja de WhatsApp de cobro (23-dic-2026, pedido de Somar: "Armar la bandeja")
// Pestaña Cobro → WhatsApp: todos los chats que llegan al número de cobro del gestor, sean o no clientes de su lista de Cobro.
// El gestor ve los de su número; admin, gerencia y supervisor de cobros ven los de todos los números de cobro (con filtro por número).
// Contestar: texto libre dentro de las 24 h desde el último mensaje del cliente (wa-enviar con proyecto). Pasadas las 24 h,
// el recordatorio se manda desde la gestión del cliente (plantilla de Meta). Datos: rpc cobro_wa_bandeja y cobro_wa_hilo.
// Reglas en supabase/migrations/20261224100000_cobro_bandeja.sql.

const CBB = { ls:null, err:null, sel:null, q:'', f:'todos', num:'', hilo:{}, bor:{}, urls:FIRMA.wa, t:null, at:0, gest:[] };
// (25-dic-2026, Somar) admin, gerencia y supervisor de cobros ven las bandejas de todos los gestores
const cbbSup = () => rol() === 'admin' || esGerente() || esSupCob();
const cbbVe = () => cbbSup() || (typeof CBW !== 'undefined' && !!CBW.num);
const cbbKey = x => x.proyecto + '|' + x.tel;
const cbbTel8 = t => String(t || '').replace(/\D/g, '').slice(-8);
const cbbNoLeidos = () => (CBB.ls || []).reduce((s, x) => s + (x.no_leidos ? 1 : 0), 0);
// (29-dic-2026, Somar) Números de empleados (los mismos del WhatsApp de créditos): salen con su nombre y el maletín
const cbbNombre = x => x.empleado ? x.empleado : x.nombre ? cbTitulo(x.nombre) : x.nombre_wa || telFmt(cbbTel8(x.tel));
// Sin nombre (solo el teléfono): ícono de teléfono en vez de iniciales
const cbbAvatar = (x, cls = '') => x.empleado ? `<span class="cbw-av emp ${cls}" title="Empleado">${ico('briefcase', 'sm')}</span>` : `<span class="cbw-av ${cls}" style="background:${x.nombre || x.nombre_wa ? avColor(x.clave || x.tel) : '#98a2b3'}">${x.nombre || x.nombre_wa ? esc(iniciales(cbbNombre(x))) : ico('phone', 'sm')}</span>`;
const cbbAbierta = en => en && Date.now() - new Date(en) < 24 * 3600e3;

async function cbbCargar(){
  try { CBB.ls = await rpc('cobro_wa_bandeja', {}) || []; CBB.err = null; CBB.at = Date.now(); }
  catch(e){ CBB.err = errMsg(e); if (!CBB.ls) CBB.ls = []; }
  // Supervisión (25-dic-2026): selector de gestor con todos los números de cobro, tengan o no chats
  if (cbbSup()) { try { CBB.gest = await rpc('cobro_wa_gestores', {}) || []; } catch(e){ CBB.gest = []; } }
  if (typeof pintarTabs === 'function') pintarTabs();
}
async function cbbCargarHilo(x){
  const d = await rpc('cobro_wa_hilo', { p_tel:x.tel, p_proyecto:x.proyecto });
  await firmarWa((d.msjs || []).map(m => m.media_path));
  CBB.hilo[cbbKey(x)] = d;
  const l = (CBB.ls || []).find(y => cbbKey(y) === cbbKey(x)); if (l && l.no_leidos){ l.no_leidos = 0; pintarTabs(); }
  return d;
}

function cbbFiltrar(){
  const q = cbwSinTilde(CBB.q).trim(), dq = CBB.q.replace(/\D/g, '');
  return (CBB.ls || []).filter(x => {
    if (CBB.num && x.proyecto !== CBB.num) return false;
    if (CBB.f === 'sinleer' && !x.no_leidos) return false;
    if (CBB.f === 'mios' && (!x.clave || x.empleado)) return false;
    if (CBB.f === 'otros' && (x.clave || x.empleado)) return false;
    if (CBB.f === 'emp' && !x.empleado) return false;
    if (CBB.f === 'comp' && !x.comprobantes) return false;
    if (CBB.f === 'espera' && x.autor !== 'cliente') return false;
    if (!q) return true;
    return cbwSinTilde(`${x.empleado || ''} ${x.nombre || ''} ${x.nombre_wa || ''} ${x.texto || ''}`).includes(q) || (dq.length >= 3 && x.tel.includes(dq));
  });
}
function cbbHora(en){
  const d = new Date(en), hoy = new Date().toDateString();
  if (d.toDateString() === hoy) return d.toLocaleTimeString('es-HN', { hour:'numeric', minute:'2-digit' });
  const ay = new Date(Date.now() - 864e5).toDateString();
  return d.toDateString() === ay ? 'Ayer' : fechaDMY(d);
}
function cbbItem(x){
  const k = cbbKey(x), on = CBB.sel === k;
  const res = x.tipo !== 'text' && !x.texto ? ({ image:'Foto', document:'Documento', audio:'Audio', video:'Video', sticker:'Sticker' }[x.tipo] || 'Mensaje') : waUbiCorto(x.texto);
  const av = cbbAvatar(x, 'sm');
  return `<button class="cbw-li cbb-li${on ? ' on' : ''}${x.no_leidos ? ' nl' : ''}" data-cbb="${esc(k)}" data-v="${esc(x.en || '')}">${av}
    <span class="cbw-lt"><span class="cbb-l1"><b>${esc(cbbNombre(x))}${x.nombre || x.empleado ? cpyIn(cbbNombre(x)) : ''}</b><small>${esc(cbbHora(x.en))}</small></span>
      <span class="cbb-l2">${x.autor !== 'cliente' ? ico('check', 'sm') : ''}${esc(res.length > 70 ? res.slice(0, 70) + '…' : res)}</span>
      <span class="cbb-l3">${x.empleado ? `<i class="cbb-t e">${ico('briefcase', 'sm')}Empleado</i>` : x.clave ? '<i class="cbb-t m">En su lista</i>' : '<i class="cbb-t">No está en su lista</i>'}${x.comprobantes ? `<i class="cbb-t c">${ico('receipt', 'sm')}Comprobante</i>` : ''}${cbbSup() && !CBB.num && x.gestor ? `<i class="cbb-t">${esc(x.gestor.split(' ')[0])}</i>` : CBB.nums > 1 && x.numero ? `<i class="cbb-t">${esc(x.numero)}</i>` : ''}</span></span>
    ${x.no_leidos ? `<span class="cbb-n">${x.no_leidos}</span>` : ''}</button>`;
}
function cbbBurbuja(m, g){
  const sale = m.autor !== 'cliente';
  const quien = g && sale ? (m.autor === 'bot' ? 'Bot' : m.enviado_por ? (S.perfiles?.[m.enviado_por]?.nombre || 'Gestor') : 'Desde el teléfono') : '';
  const u = m.media_path && CBB.urls[m.media_path];
  let media = '';
  const ubi = waUbi(m), tx = ubi ? '' : m.texto;   // (29-dic-2026) ubicación del cliente: mapa
  if (ubi) media = waUbiHTML(ubi);
  else if (m.tipo === 'image') media = u ? `<a href="${esc(u)}" data-wa="${esc(m.media_path)}" data-visor="${esc(u)}" data-visor-tipo="img" data-visor-grupo="cbb" data-visor-nombre="Foto"><img class="cbw-img" data-wa="${esc(m.media_path)}" src="${esc(u)}" alt="Foto del chat" loading="lazy"></a>` : `<div class="cbw-file">Foto · ${m.media_estado === 'error' ? 'no disponible' : 'cargando…'}</div>`;
  else if (m.tipo !== 'text' && m.tipo !== 'location'){
    const nom = { document:'Documento', audio:'Audio', video:'Video', sticker:'Sticker' }[m.tipo] || 'Archivo';
    media = u ? `<a class="cbw-file" href="${esc(u)}" data-wa="${esc(m.media_path)}" data-visor="${esc(u)}" data-visor-grupo="cbb" data-visor-tipo="${m.tipo === 'audio' ? 'audio' : m.tipo === 'video' ? 'video' : m.tipo === 'sticker' ? 'img' : /pdf/i.test(m.media_mime || m.media_path || '') ? 'pdf' : ''}" data-visor-nombre="${nom}">${ico('file', 'sm')}${nom} · abrir</a>` : `<div class="cbw-file">${nom}</div>`;
  }
  const hora = new Date(m.enviado_en).toLocaleTimeString('es-HN', { hour:'numeric', minute:'2-digit' });
  return `<div class="cbw-b ${sale ? 'sale' : 'entra'}${g ? ' g' : ''}">${quien ? `<div class="cbw-q">${esc(quien)}</div>` : ''}${media}${tx ? `<div class="cbw-tx">${waFmt(tx)}</div>` : ''}<span class="cbw-h">${hora}</span></div>`;
}
function cbbChatHTML(){
  const x = (CBB.ls || []).find(y => cbbKey(y) === CBB.sel);
  if (!x) return `<div class="cbb-nada">${ico('msg')}<b>Elija un chat</b><span class="small muted">Aquí salen los mensajes que le llegan a su número de cobro.</span></div>`;
  const d = CBB.hilo[CBB.sel];
  const cab = `<div class="cbw-h1"><button class="cbb-atras" id="cbbAtras" aria-label="Volver a la lista">${ico('chevL')}</button>
    ${cbbAvatar(x)}
    <div class="cbw-ht"><b>${esc(cbbNombre(x))}${x.nombre || x.empleado ? cpyBtn(cbbNombre(x)) : ''}</b><small>${esc(telFmt(cbbTel8(x.tel)))}${x.empleado ? ' · empleado de la financiera' + ii('Es un número registrado como empleado en el WhatsApp de créditos. Si reenvía un comprobante, en Pagos por postear sale quién lo reenvió y el cliente se elige en «Ver pago».', 'Número de empleado') : ''}${x.nombre && x.nombre_wa && !x.empleado ? ' · en WhatsApp: ' + esc(x.nombre_wa) : ''}${x.numero ? ' · a su número ' + esc(x.numero) : ''}${CBB.nums > 1 && x.gestor ? ' · ' + esc(x.gestor.split(' ')[0]) : ''}</small></div>
    ${x.empleado ? '' : x.clave ? `<button class="mt-b" id="cbbGestion">${ico('hand', 'sm')}Abrir gestión</button>` : `<button class="mt-b gh" id="cbbAsignar" title="Guardar este número como teléfono de un cliente de su lista">${ico('user', 'sm')}Es de un cliente</button>`}</div>`;
  if (!d) return `<div class="card cbw cbb-chat">${cab}<div class="cbw-ms"><div class="cbw-vacio">Cargando el chat…</div></div></div>`;
  if (d.error) return `<div class="card cbw cbb-chat">${cab}<div class="cbw-ms"><div class="cbw-vacio cb-err">${esc(d.error)}</div></div></div>`;
  let dia = '', prev = '', cuerpo = '';
  for (const m of d.msjs || []){
    const kd = new Date(m.enviado_en).toDateString();
    if (kd !== dia){ dia = kd; cuerpo += `<div class="cbw-dia">${esc(waDiaTxt(m.enviado_en))}</div>`; prev = ''; }
    if (m.autor === 'sistema'){ cuerpo += `<div class="cbw-dia cbw-nota">${esc(m.texto || '')}</div>`; prev = ''; continue; }
    const q = m.autor + '|' + (m.enviado_por || ''); cuerpo += cbbBurbuja(m, q !== prev); prev = q;
  }
  const ult = (d.msjs || []).filter(m => m.autor === 'cliente').slice(-1)[0];
  const abierta = ult && cbbAbierta(ult.enviado_en);
  let ventana = '';
  if (abierta){ const r = 24 * 3600e3 - (Date.now() - new Date(ult.enviado_en)), h = Math.floor(r / 3600e3), mi = Math.floor(r % 3600e3 / 60e3); ventana = `Quedan ${h ? h + ' h ' : ''}${mi} min para escribirle libremente`; }
  const comp = x.comprobantes ? `<div class="cbb-aviso">${ico('receipt', 'sm')}<span>Mandó ${x.comprobantes === 1 ? 'un comprobante' : x.comprobantes + ' comprobantes'} que está${x.comprobantes === 1 ? '' : 'n'} en Pagos por postear.</span><button class="cb-lk" id="cbbPP">Ver en Cobro</button></div>` : '';
  const pie = abierta
    ? `<div class="cbw-pie"><div class="cbw-v">${esc(ventana)}${ii('WhatsApp solo deja escribir libremente dentro de las 24 h desde el último mensaje del cliente. Después, solo con el recordatorio (plantilla aprobada por Meta), que se manda desde la gestión del cliente.', 'Ventana de 24 h')}</div>
        <div class="cbw-comp-w"><label for="cbbTx" class="sr">Mensaje</label><textarea id="cbbTx" rows="1" maxlength="4000" placeholder="Escriba un mensaje">${esc(CBB.bor[CBB.sel] || '')}</textarea><button class="cbw-env" id="cbbEnv" aria-label="Enviar">${ico('send')}</button></div></div>`
    : `<div class="cbw-pie"><div class="cbw-v no">Pasaron más de 24 h desde su último mensaje${x.clave ? ': mándele el recordatorio desde la gestión' : ''}.${ii('WhatsApp solo deja escribir libremente dentro de las 24 h desde el último mensaje del cliente. Después, solo con el recordatorio (plantilla aprobada por Meta), que se manda desde la gestión del cliente. Si no es cliente de su lista, hay que esperar a que vuelva a escribir.', 'Ventana de 24 h')}</div></div>`;
  return `<div class="card cbw cbb-chat">${cab}${comp}<div class="cbw-ms" id="cbbMs">${cuerpo || '<div class="cbw-vacio">Todavía no hay mensajes.</div>'}</div>${pie}</div>`;
}
function cbbListaHTML(){
  const ls = cbbFiltrar(), all = CBB.ls || [];
  const n = f => { const p = CBB.f; CBB.f = f; const q = CBB.q; CBB.q = ''; const c = cbbFiltrar().length; CBB.f = p; CBB.q = q; return c; };
  const chips = [['todos','Todos'], ['sinleer','Sin leer'], ['espera','Esperan respuesta'], ['mios','En su lista'], ['otros','No están en su lista'], ['comp','Con comprobante'], ...(all.some(x => x.empleado) ? [['emp','Empleados']] : [])];
  return `<div class="cbb-lh"><div class="search"><input id="cbbQ" type="search" placeholder="Buscar nombre, teléfono o mensaje…" value="${esc(CBB.q)}" autocomplete="off" aria-label="Buscar chat"></div>
      ${cbbSup() && CBB.gest.length ? `<label class="sr" for="cbbNum">Gestor</label><select id="cbbNum" aria-label="Gestor"><option value="">Todos los gestores</option>${CBB.gest.map(g => `<option value="${esc(g.proyecto)}"${CBB.num === g.proyecto ? ' selected' : ''}>${esc(g.gestor || 'Sin gestor')} · ${esc(g.numero || 'sin número')}</option>`).join('')}</select>`
        : CBB.nums > 1 ? `<select id="cbbNum" aria-label="Número"><option value="">Todos los números</option>${[...new Map(all.map(x => [x.proyecto, x])).values()].map(x => `<option value="${esc(x.proyecto)}"${CBB.num === x.proyecto ? ' selected' : ''}>${esc(x.numero || 'Sin número')}${x.gestor ? ' · ' + esc(x.gestor.split(' ')[0]) : ''}</option>`).join('')}</select>` : ''}
      <div class="cbb-chw"><button type="button" class="cbb-chf izq" data-cbbf="-1" aria-label="Ver filtros anteriores" hidden>${ico('chevL')}</button>
        <div class="cbb-chs" role="toolbar" aria-label="Filtros">${chips.map(([k, t]) => { const c = k === 'todos' ? 0 : n(k); return `<button type="button" class="cbb-ch${CBB.f === k ? ' on' : ''}" data-cbbv="${k}">${t}${c ? ` <b>${c}</b>` : ''}</button>`; }).join('')}</div>
        <button type="button" class="cbb-chf der" data-cbbf="1" aria-label="Ver más filtros" hidden>${ico('chevR')}</button></div></div>
    <div class="cbb-ls" id="cbbLs" data-lq="cbb">${ls.length ? ListaQuieta.avisoHtml() + ls.map(cbbItem).join('') : `<div class="empty small">${all.length ? (CBB.num && cbbSup() ? 'Este gestor no tiene chats con ese filtro.' : 'No hay chats con ese filtro.') : cbbSup() ? 'Aún no le han escrito a ningún número de cobro.' : 'Aún no le han escrito a su número de cobro.'}</div>`}</div>`;
}
async function pintarCobroWa(){
  const m = $('#main');
  if (typeof CBW !== 'undefined' && !CBW.num) await cbwNumero();
  if (!CBB.ls){ m.innerHTML = '<div class="empty">Cargando los chats de WhatsApp…</div>'; await cbbCargar(); if (S.tab !== 'cobrowa') return; }
  CBB.nums = new Set((CBB.ls || []).map(x => x.proyecto)).size;
  m.innerHTML = `<div class="mt-hdr"><div><h2>WhatsApp de cobro</h2><div class="muted small">${cbbSup() ? (CBB.num ? 'Bandeja de ' + esc((CBB.gest.find(g => g.proyecto === CBB.num)?.gestor || 'gestor').split(' ')[0]) : 'Todos los gestores') : CBW?.num ? 'Su número ' + esc(CBW.num) : 'Números de cobro'} · ${(CBB.ls || []).length} chat${(CBB.ls || []).length === 1 ? '' : 's'}${cbbNoLeidos() ? ` · ${cbbNoLeidos()} sin leer` : ''}${ii('Todos los chats que llegan a su número de cobro, sean o no clientes de su lista de Cobro. Los mensajes de créditos no salen aquí.', 'WhatsApp de cobro')}</div></div>
      ${cbbSup() && typeof wflAbrir === 'function' ? `<button class="mt-b gh" data-cbbflujo>${ico('bars')}Mensajes por hora</button>` : ''}</div>
    ${CBB.err ? `<div class="alert err small">${esc(CBB.err)}</div>` : ''}
    <div class="cbb${CBB.sel ? ' con-chat' : ''}"><div class="cbb-izq card" id="cbbIzq">${cbbListaHTML()}</div><div class="cbb-der" id="cbbDer">${cbbChatHTML()}</div></div>`;
  cbbEnlazarLista(); cbbEnlazarChat();
  const bfl = m.querySelector('[data-cbbflujo]'); if (bfl) bfl.onclick = () => wflAbrir('cobro');
  clearInterval(CBB.t);
  CBB.t = setInterval(() => {
    if (S.tab !== 'cobrowa' || !$('#cbbIzq')){ clearInterval(CBB.t); return; }
    if (document.hidden) return;
    cbbCargar().then(() => { if (S.tab === 'cobrowa') cbbRepintarLista(); });
    const x = (CBB.ls || []).find(y => cbbKey(y) === CBB.sel); if (x) cbbCargarHilo(x).then(cbbRepintarChat, () => {});
  }, 30000);   // 29-dic-2026: cada 30 s (antes 12 s) para no saturar la base
}
// 31-dic-2026 (Somar: la lista de chats se corría al entrar chats nuevos y se abría otro): el chat que se estaba viendo
// se queda en su lugar, los que suben se cuentan en «N chats nuevos», y si está tocando o desplazando la lista se espera.
// nuevo = true al cambiar de filtro: vuelve arriba.
function cbbRepintarLista(nuevo){
  const izq = $('#cbbIzq'); if (!izq) return;
  if (!nuevo && ListaQuieta.ocupada('cbb')){ clearTimeout(CBB.lqT); CBB.lqT = setTimeout(() => { if (S.tab === 'cobrowa') cbbRepintarLista(); }, 500); return; }
  if (!CBB.lqNuevos) CBB.lqNuevos = new Set();
  const l0 = $('#cbbLs'), f = nuevo ? null : ListaQuieta.foto(l0, 'data-cbb'), sc = nuevo ? 0 : l0?.scrollTop || 0;
  if (nuevo) CBB.lqNuevos.clear();
  const q = $('#cbbQ'), foco = document.activeElement === q, pos = q?.selectionStart, chs = izq.querySelector('.cbb-chs')?.scrollLeft || 0;
  izq.innerHTML = cbbListaHTML(); cbbEnlazarLista();
  const l = $('#cbbLs'); if (l){ const nv = ListaQuieta.poner(l, f, 'data-cbb'); if (nv) nv.forEach(k => CBB.lqNuevos.add(k)); else l.scrollTop = sc; cbbAvisoNuevos(); }
  const c = izq.querySelector('.cbb-chs'); if (c) c.scrollLeft = chs;
  if (foco){ const n = $('#cbbQ'); n.focus(); try { n.setSelectionRange(pos, pos); } catch(e){} }
}
function cbbRepintarChat(){
  const der = $('#cbbDer'); if (!der) return;
  const tx = $('#cbbTx'), foco = document.activeElement === tx; if (tx) CBB.bor[CBB.sel] = tx.value;
  const ms0 = $('#cbbMs'), abajo = !ms0 || ms0.scrollHeight - ms0.scrollTop - ms0.clientHeight < 40;
  der.innerHTML = cbbChatHTML();
  document.querySelector('.cbb')?.classList.toggle('con-chat', !!CBB.sel);
  const ms = $('#cbbMs');
  if (ms && abajo){ ms.scrollTop = ms.scrollHeight; ms.querySelectorAll('img').forEach(i => i.complete || i.addEventListener('load', () => { ms.scrollTop = ms.scrollHeight; }, { once:true })); }
  cbbEnlazarChat();
  const t = $('#cbbTx'); if (t && foco){ t.focus(); t.setSelectionRange(t.value.length, t.value.length); }
}
function cbbEnlazarLista(){
  const q = $('#cbbQ'); if (q) q.oninput = () => { CBB.q = q.value; const l = $('#cbbLs'); const ls = cbbFiltrar(); l.innerHTML = ls.length ? ls.map(cbbItem).join('') : '<div class="empty small">No hay chats con esa búsqueda.</div>'; cbbEnlazarItems(); };
  const nu = $('#cbbNum'); if (nu) nu.onchange = () => { CBB.num = nu.value;
    if (CBB.num && CBB.sel && !CBB.sel.startsWith(CBB.num + '|')) CBB.sel = null;   // el chat abierto era de otro gestor
    pintarCobroWa(); };
  document.querySelectorAll('[data-cbbv]').forEach(b => b.onclick = () => { CBB.f = b.dataset.cbbv; cbbRepintarLista(true); });
  const ls = $('#cbbLs'); if (ls){ ls.onscroll = () => { if (CBB.lqNuevos?.size) cbbAvisoNuevos(); };
    const bn = ls.querySelector('[data-lqn]'); if (bn) bn.onclick = () => { CBB.lqNuevos?.clear(); ListaQuieta.aviso(ls, 0); ls.scrollTo({ top:0, behavior:'smooth' }); }; }
  // Fila de filtros: en PC flechas cuando no caben; en el celular se desliza
  const chs = document.querySelector('.cbb-chs');
  if (chs){
    const fl = () => { const max = chs.scrollWidth - chs.clientWidth, w = chs.parentElement;
      w.querySelector('.izq').hidden = chs.scrollLeft <= 2; w.querySelector('.der').hidden = chs.scrollLeft >= max - 2; };
    chs.onscroll = fl; requestAnimationFrame(fl);
    document.querySelectorAll('[data-cbbf]').forEach(b => b.onclick = () => chs.scrollBy({ left:+b.dataset.cbbf * chs.clientWidth * 0.7, behavior:'smooth' }));
  }
  cbbEnlazarItems();
}
function cbbAvisoNuevos(){ const l = $('#cbbLs'); if (l && CBB.lqNuevos) ListaQuieta.aviso(l, ListaQuieta.arriba(l, CBB.lqNuevos, 'data-cbb')); }
function cbbEnlazarItems(){
  document.querySelectorAll('[data-cbb]').forEach(b => b.onclick = () => cbbAbrir(b.dataset.cbb));
}
function cbbAbrir(k){
  const x = (CBB.ls || []).find(y => cbbKey(y) === k); if (!x) return;
  CBB.sel = k;
  document.querySelectorAll('[data-cbb]').forEach(b => b.classList.toggle('on', b.dataset.cbb === k));
  cbbRepintarChat();
  cbbCargarHilo(x).then(() => { if (CBB.sel === k){ cbbRepintarChat(); const it = document.querySelector(`[data-cbb="${CSS.escape(k)}"]`); if (it){ it.classList.remove('nl'); it.querySelector('.cbb-n')?.remove(); } } },
    e => { CBB.hilo[k] = { error:errMsg(e) }; cbbRepintarChat(); });
}
function cbbEnlazarChat(){
  const x = (CBB.ls || []).find(y => cbbKey(y) === CBB.sel);
  const at = $('#cbbAtras'); if (at) at.onclick = () => { CBB.sel = null; cbbRepintarChat(); document.querySelectorAll('[data-cbb]').forEach(b => b.classList.remove('on')); };
  const g = $('#cbbGestion'); if (g && x) g.onclick = () => run(g, async () => { if (!CB.cargado) await cbCargar(); cbDetalle(x.clave); });
  const pp = $('#cbbPP'); if (pp) pp.onclick = () => cbIrTab('cobro');
  const as = $('#cbbAsignar'); if (as && x) as.onclick = () => run(as, () => cbbAsignarDlg(x));
  const tx = $('#cbbTx'); if (!tx || !x) return;
  const alto = () => { tx.style.height = 'auto'; tx.style.height = Math.min(120, tx.scrollHeight) + 'px'; }; alto();
  tx.oninput = () => { CBB.bor[CBB.sel] = tx.value; alto(); };
  const enviar = () => run($('#cbbEnv'), async () => {
    const t = tx.value.trim(); if (!t) return;
    await waFn({ accion:'enviar', telefono:x.tel, proyecto:x.proyecto, texto:t });
    CBB.bor[CBB.sel] = ''; S._mut = (S._mut || 0) + 1; toast('Mensaje enviado');
    Object.assign(x, { autor:'asesor', tipo:'text', texto:t, en:new Date().toISOString() });
    await cbbCargarHilo(x); cbbRepintarChat(); cbbRepintarLista();
  });
  $('#cbbEnv').onclick = enviar;
  tx.onkeydown = e => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing && (matchMedia('(any-pointer:fine)').matches || !matchMedia('(hover:none)').matches)){ e.preventDefault(); enviar(); } };
  const ms = $('#cbbMs'); if (ms && !ms.dataset.ini){ ms.dataset.ini = 1; ms.scrollTop = ms.scrollHeight; }
}
// Número nuevo → teléfono de un cliente de su lista (pedido de Somar 23-dic-2026). Se guarda en los teléfonos del cliente (hist_telefonos).
async function cbbAsignarDlg(x){
  if (!CB.cargado) await cbCargar();
  const ids = cbAlcance(), cls = (CB.d?.clientes || []).filter(c => !ids || ids.includes(c.cartera_id));
  const w = dialogo(`<h3 style="margin-top:0">¿De qué cliente es este número?${ii('El número queda guardado como teléfono del cliente: el chat sale con su nombre y se puede abrir su gestión desde aquí.', 'Guardar número')}</h3>
    <div class="small muted">${esc(telFmt(cbbTel8(x.tel)))}${x.nombre_wa ? ' · en WhatsApp: ' + esc(x.nombre_wa) : ''}</div>
    <div class="search" style="margin-top:10px"><input id="cbbAq" type="search" placeholder="Buscar cliente de su lista…" autocomplete="off" aria-label="Buscar cliente"></div>
    <div id="cbbAl" class="cbb-al"></div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button></div>`);
  const lista = () => {
    const q = cbwSinTilde(w.querySelector('#cbbAq').value).trim(), dq = w.querySelector('#cbbAq').value.replace(/\D/g, '');
    const ls = cls.filter(c => !q || cbwSinTilde(c.nombre).includes(q) || (dq.length >= 3 && String(c.tel || '').replace(/\D/g, '').includes(dq))).slice(0, 30);
    w.querySelector('#cbbAl').innerHTML = ls.length ? ls.map(c => `<button class="cbw-li" data-cbba="${esc(c.k)}"><span class="cbw-av sm" style="background:${avColor(c.k)}">${esc(iniciales(cbTitulo(c.nombre)))}</span>
        <span class="cbw-lt"><b>${esc(cbTitulo(c.nombre))}${cpyIn(cbTitulo(c.nombre))}</b><span>${c.tel ? esc(c.tel) + ' · ' : ''}${esc(cbCN(c.cartera_id) || '')}</span></span></button>`).join('')
      : `<div class="small muted" style="padding:10px 4px">${cls.length ? 'No hay clientes con esa búsqueda.' : 'No tiene clientes en su lista de Cobro.'}</div>`;
    w.querySelectorAll('[data-cbba]').forEach(b => b.onclick = () => run(b, async () => {
      const c = cls.find(y => y.k === b.dataset.cbba);
      await rpc('cobro_wa_tel_asignar', { p_tel:x.tel, p_proyecto:x.proyecto, p_clave:c.k });
      Object.assign(x, { clave:c.k, nombre:c.nombre });
      await cerrarDialogo(w);
      toast(`Número guardado como teléfono de ${cbTitulo(c.nombre)}`);
      cbbRepintarLista(); cbbRepintarChat();
      cbbCargar().then(() => { if (S.tab === 'cobrowa') cbbRepintarLista(); });
    }));
  };
  w.querySelector('#cbbAq').oninput = lista; lista();
  setTimeout(() => w.querySelector('#cbbAq')?.focus(), 50);
}
// Contador de chats sin leer en la pestaña: se revisa cada 2 min mientras la app esté abierta (solo quien tiene número de cobro).
// 29-dic-2026: antes cada 60 s; la base se saturó.
setInterval(() => { if (S?.me && cbbVe() && !document.hidden && S.tab !== 'cobrowa') cbbCargar(); }, 120000);
