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
function wingLista(ing, editable){
  return (ing?.p || []).map((x, i) => `<div class="wing-r"><span>${esc(fechaDMY(x.f + 'T12:00'))}</span><b>${L(x.m)}</b>${editable ? `<button type="button" class="wa-ib" data-wingdel="${i}" aria-label="Quitar este pago">${ico('x', 'sm')}</button>` : ''}</div>`).join('');
}
// Bloque editable (asistente, chat por filtrar)
function wingBloque(tel, pf){
  const ing = wingDe(pf) || { tp:wingTpLead(tel), p:[] };
  return `<div id="wing">
    <div class="wa-pf-sec">${ico('cash', 'sm')} Ingresos${ii('Anote los pagos de planilla que ve en los comprobantes del cliente. Se calcula con la misma regla del análisis de ingresos. Al crear la solicitud, los pagos pasan solos.', 'Ingresos')}</div>
    <div class="wa-fil wing-tp" role="group" aria-label="Cada cuánto le pagan">${WING_TP.map(t => `<button type="button" data-wingtp="${t}" class="${ing.tp === t ? 'on' : ''}" aria-pressed="${ing.tp === t}">${t}</button>`).join('')}</div>
    <div class="wing-l">${wingLista(ing, true)}</div>
    ${ing.p.length < WING_MAX ? `<div class="wing-add"><label class="sr" for="wingF">Fecha del pago</label><input type="date" id="wingF" max="${hoyHN()}" value="${hoyHN()}">
      <label class="sr" for="wingM">Monto del pago</label><input id="wingM" inputmode="decimal" placeholder="Monto L" autocomplete="off">
      <button type="button" class="btn sm pri" id="wingAdd">${ico('plus', 'sm')}Agregar</button></div>` : ''}
    <div id="wingV">${wingVeredicto(ing, tel)}</div></div>`;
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
    const ing = ingAct(); ing.p.push({ f, m:Math.round(m * 100) / 100 }); ing.p.sort((a, b) => a.f.localeCompare(b.f));
    repintar(); setTimeout(() => box.querySelector('#wingM')?.focus(), 30);
  };
  add.onclick = go;
  root.querySelector('#wingM').onkeydown = e => { if (e.key === 'Enter'){ e.preventDefault(); go(); } };
  // Lo que se escribe en fecha y monto no es parte del perfil hasta tocar «Agregar»
  root.querySelectorAll('#wingF,#wingM').forEach(i => ['input', 'change'].forEach(t => i.addEventListener(t, e => e.stopPropagation())));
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
  for (const x of ing.p) await dbw({ t:'ins', tabla:'ingresos', row:{ solicitud_id:id, fecha:x.f, monto:+x.m, categoria:'salario' } });
  return ing.p.length;
}
