// Ingresos en el perfil del chat de WhatsApp (31-dic-2026, pedido de Somar: "que el asistente agregue los ingresos del cliente
// para que de un solo pueda ver si aplica o no por los ingresos").
// - La asistente anota los pagos de planilla que ve en los comprobantes y el tipo de pago. Se calcula con calcular(), la misma
//   regla del análisis de ingresos de la solicitud (promedio redondeado, ingreso mínimo, límite).
// - Se guarda en el perfil del chat (perfil.ing = { tp, p:[{ f, m }] }) con wa_guardar_perfil: sin tablas ni consultas nuevas.
// - Al crear la solicitud desde el chat, los pagos pasan solos a «Análisis de ingresos» y el tipo de pago a la solicitud.
const WING_TP = ['Semanal', 'Quincenal', 'Mensual'];
const WING_MAX = 12;
function wingTpLead(tel){ const t = String(waLead(tel)?.tipo_pago || '').toLowerCase(); return WING_TP.find(x => x.toLowerCase() === t) || ''; }
const wingDe = pf => pf?.ing && Array.isArray(pf.ing.p) ? pf.ing : null;
function wingCalc(ing){
  if (!ing?.p?.length || !ing.tp) return null;
  try { return calcular(ing.p.map(x => ({ categoria:'salario', monto:+x.m })), ing.tp, false); } catch(e){ return null; }
}
// Veredicto en una línea; el detalle (promedio por pago, factor, regla) en el ícono (i)
function wingVeredicto(ing, tel){
  if (!ing?.p?.length) return '';
  if (!ing.tp) return `<div class="wing-v">Elija cada cuánto le pagan para calcular</div>`;
  const c = wingCalc(ing); if (!c || !c.promedio) return '';
  const det = `Promedio por pago ${L(c.promPago.toFixed(2))} × ${c.factor} (${ing.tp.toLowerCase()}) → ${L(c.promedio)} al mes, redondeado a ${S.params.redondeo || 1000}. Ingreso mínimo: ${L(S.params.ingreso_minimo)}. ${c.motivo} Es una estimación con los pagos anotados: el analista confirma con los comprobantes.`;
  if (c.limite == null || c.insuficiente) return `<div class="wing-v no">${ico('x', 'sm')}No aplica por ingresos · ${L(c.promedio)} al mes${ii(det, 'Ingresos')}</div>`;
  // 1-ene-2027: con los ingresos que aplican ya se puede sacar el plan de pagos para el cliente (modulos/plan-pagos.js)
  return `<div class="wing-v si">${ico('check', 'sm')}Aplica · ${L(c.promedio)} al mes · límite ${L(c.limite)}${ii(det, 'Ingresos')}</div>${tel && typeof ppBotonChat === 'function' ? ppBotonChat(tel) : ''}`;
}
// 1-ene-2027 (Somar: "Me gustaría que en cada comprobante quede amarrado el monto de ingreso y fecha"): cada pago guarda de qué
// archivo del chat salió (d = id del mensaje). Se ve debajo del archivo en el chat, en la lista de Ingresos (ícono para abrirlo)
// y en la solicitud («Pagos de planilla», ícono para ver el comprobante).
const WING_DOCS = ['comprobante', 'estado'], WING_DOC_T = { comprobante:'Comprobante', estado:'Estado de cuenta' };
const wingDeArch = (pf, mid) => (wingDe(pf)?.p || []).filter(x => String(x.d || '') === String(mid));
// Archivos del chat marcados como comprobante o estado de cuenta (para elegir de cuál es el pago)
function wingArchivos(tel){
  return (WA.msjs?.[tel] || []).filter(m => m.autor === 'cliente' && m.id != null && !m._pend && WING_DOCS.includes(waDocDe(m)))
    .map((m, i) => ({ id:m.id, t:`${WING_DOC_T[waDocDe(m)]} ${i + 1} · ${fechaHoraDMY(m.enviado_en)}` }));
}
function wingLista(ing, editable){
  return (ing?.p || []).map((x, i) => `<div class="wing-r"><span>${esc(fechaDMY(x.f + 'T12:00'))}</span><b>${L(x.m)}</b>${x.d ? `<button type="button" class="wa-ib" data-wingdoc="${esc(String(x.d))}" aria-label="Ver el comprobante de este pago" title="Ver el comprobante">${ico('file', 'sm')}</button>` : '<i class="wing-sd">sin comprobante</i>'}${editable ? `<button type="button" class="wa-ib" data-wingdel="${i}" aria-label="Quitar este pago">${ico('x', 'sm')}</button>` : ''}</div>`).join('');
}
// Abre el archivo del chat de donde salió el pago (el mismo enlace que la foto o el PDF en el chat)
document.addEventListener('click', e => {
  const b = e.target.closest('[data-wingdoc]'); if (!b) return;
  e.preventDefault(); e.stopPropagation();
  const a = document.querySelector(`#main [data-visor-mid="${CSS.escape(b.dataset.wingdoc)}"]`);
  if (a) a.click(); else toast('Ese comprobante no está entre los mensajes cargados del chat', true);
}, true);
// Debajo del archivo en el chat: los pagos anotados de ese comprobante, o que faltan
function wingBajoArch(m, pf, puede){
  if (!WING_DOCS.includes(waDocDe(m))) return '';
  const ps = wingDeArch(pf, m.id);
  if (ps.length) return `<div class="wa-doc-pg">${ps.map(x => `<span>${esc(fechaDMY(x.f + 'T12:00'))} · <b>${L(x.m)}</b></span>`).join('')}</div>`;
  return puede ? `<div class="wa-doc-pg falta">${ico('clock', 'sm')}Falta anotar fecha y monto</div>` : '';
}
// Bloque editable (asistente, chat por filtrar)
function wingBloque(tel, pf){
  const ing = wingDe(pf) || { tp:wingTpLead(tel), p:[] };
  return `<div id="wing">
    <div class="wa-pf-sec">${ico('cash', 'sm')} Ingresos${ii('Anote los pagos de planilla que ve en los comprobantes del cliente. Se calcula con la misma regla del análisis de ingresos. Al crear la solicitud, los pagos pasan solos.', 'Ingresos')}</div>
    <div class="wa-fil wing-tp" role="group" aria-label="Cada cuánto le pagan">${WING_TP.map(t => `<button type="button" data-wingtp="${t}" class="${ing.tp === t ? 'on' : ''}" aria-pressed="${ing.tp === t}">${t}</button>`).join('')}</div>
    <div class="wing-l">${wingLista(ing, true)}</div>
    ${ing.p.length < WING_MAX ? wingAddHTML(tel, ing) : ''}
    <div id="wingV">${wingVeredicto(ing, tel)}</div></div>`;
}
// Cada pago se anota de un comprobante: sin comprobantes marcados en el chat no se puede anotar
function wingAddHTML(tel, ing){
  const ar = wingArchivos(tel);
  if (!ar.length) return `<div class="small muted wing-sin">Marque el comprobante en el chat («¿Qué es?») para anotar sus pagos.</div>`;
  const uso = new Set(ing.p.map(x => String(x.d || ''))), def = (ar.find(a => !uso.has(String(a.id))) || ar[ar.length - 1]).id;
  return `<div class="wing-add"><label class="sr" for="wingD">De qué comprobante es el pago</label><select id="wingD">${ar.map(a => `<option value="${a.id}"${a.id === def ? ' selected' : ''}>${esc(a.t)}</option>`).join('')}</select>
      <label class="sr" for="wingF">Fecha del pago</label><input type="date" id="wingF" max="${hoyHN()}" value="${hoyHN()}">
      <label class="sr" for="wingM">Monto del pago</label><input id="wingM" inputmode="decimal" placeholder="Monto L" autocomplete="off">
      <button type="button" class="btn sm pri" id="wingAdd">${ico('plus', 'sm')}Agregar</button></div>`;
}
// Resumen de solo lectura (asesora, chat ya pasado)
function wingResumen(pf, tel){
  const ing = wingDe(pf); if (!ing?.p?.length) return '';
  return `<div class="wing-ro"><div class="wa-pf-sec">${ico('cash', 'sm')} Ingresos · ${esc(ing.tp || 'sin tipo de pago')}</div><div class="wing-l">${wingLista(ing, false)}</div>${wingVeredicto(ing, tel)}</div>`;
}
// Enlaza el bloque; alCambiar() guarda el perfil y actualiza la lista de chats
const WING_CB = {};   // tel → { box, alCambiar }: para que el visor de fotos actualice el bloque y guarde el perfil
function wingEnlazar(box, tel, alCambiar){
  const root = box.querySelector('#wing'); if (!root) return;
  WING_CB[tel] = { box, alCambiar };
  const ingAct = () => { const pf = WA.pf[tel] || (WA.pf[tel] = {}); return pf.ing = wingDe(pf) || { tp:wingTpLead(tel), p:[] }; };
  const repintar = () => { root.outerHTML = wingBloque(tel, WA.pf[tel]); wingEnlazar(box, tel, alCambiar); alCambiar(); };
  root.querySelectorAll('[data-wingtp]').forEach(b => b.onclick = () => { ingAct().tp = b.dataset.wingtp; repintar(); });
  root.querySelectorAll('[data-wingdel]').forEach(b => b.onclick = () => { ingAct().p.splice(+b.dataset.wingdel, 1); repintar(); });
  const add = root.querySelector('#wingAdd'); if (!add) return;
  const go = () => {
    const m = num(root.querySelector('#wingM').value), f = root.querySelector('#wingF').value;
    if (!m || m <= 0) return toast('Escriba el monto del pago', true);
    if (!f) return toast('Escriba la fecha del pago', true);
    const d = root.querySelector('#wingD')?.value; if (!d) return toast('Elija de qué comprobante es el pago', true);
    const ing = ingAct(); ing.p.push({ f, m:Math.round(m * 100) / 100, d:+d || d }); ing.p.sort((a, b) => a.f.localeCompare(b.f));
    repintar(); setTimeout(() => box.querySelector('#wingM')?.focus(), 30);
  };
  add.onclick = go;
  root.querySelector('#wingM').onkeydown = e => { if (e.key === 'Enter'){ e.preventDefault(); go(); } };
  // Lo que se escribe en fecha y monto no es parte del perfil hasta tocar «Agregar»
  root.querySelectorAll('#wingF,#wingM,#wingD').forEach(i => ['input', 'change'].forEach(t => i.addEventListener(t, e => e.stopPropagation())));
}
// Cambio hecho fuera del perfil (desde el visor de fotos): repinta el bloque y guarda el perfil como si se hubiera escrito ahí.
// Si el perfil no está en pantalla (celular con el perfil cerrado), guarda de una vez.
function wingAplicar(tel){
  const r = WING_CB[tel];
  if (r && r.box.isConnected && r.box.querySelector('#wing')){ r.box.querySelector('#wing').outerHTML = wingBloque(tel, WA.pf[tel]); wingEnlazar(r.box, tel, r.alCambiar); r.alCambiar(); return; }
  if (typeof waAutoGuardar === 'function') waAutoGuardar(tel, true);
}
// Al crear la solicitud desde el chat: los pagos van a «Análisis de ingresos» y el tipo de pago a la solicitud
async function wingPasarASolicitud(id, ing){
  if (!(id > 0) || !ing?.p?.length) return 0;
  if (ing.tp) await rpc('actualizar_datos_analisis', { p_id:id, p_tipo_pago:ing.tp, p_rubro_especial:false });
  for (const x of ing.p) await dbw({ t:'ins', tabla:'ingresos', row:{ solicitud_id:id, fecha:x.f, monto:+x.m, categoria:'salario', ...(+x.d > 0 ? { wa_msj_id:+x.d } : {}) } });
  return ing.p.length;
}
// En la solicitud: ver el comprobante de un pago (sol_comprobantes deja ver solo los archivos de los pagos de esa solicitud,
// también a quien no ve los chats, como el analista). Se abren todos en el visor, empezando por el del pago tocado.
async function wingSolDoc(s, mid, ing){
  if (!navigator.onLine) return toast('Se necesita conexión para ver el comprobante', true);
  const ls = await rpc('sol_comprobantes', { p_sol:s.id }) || [];
  if (!ls.length) return toast('No se encontró el archivo de ese comprobante', true);
  await firmarWa(ls.map(m => m.media_path));
  const pg = id => (ing || []).filter(i => String(i.wa_msj_id) === String(id)).map(i => `${fechaDMY(i.fecha + 'T12:00')} ${L(i.monto)}`).join(' · ');
  const it = ls.filter(m => FIRMA.wa[m.media_path]).map(m => ({ url:FIRMA.wa[m.media_path], tipo: m.tipo === 'image' ? 'img' : /pdf/i.test(m.media_mime || m.media_path) ? 'pdf' : 'otro', nombre:`Comprobante · ${pg(m.id) || fechaHoraDMY(m.enviado_en)}`, id:m.id }));
  if (!it.length) return toast('No se pudo abrir el comprobante', true);
  visorAbrir(it, Math.max(it.findIndex(x => String(x.id) === String(mid)), 0));
}
