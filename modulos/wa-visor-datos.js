// Datos del documento a la par de la foto o PDF (31-dic-2026, pedido de Somar: "una vez identificadas las imagenes o pdf al abrir
// el archivo ahi salga a la par para poner los datos de fecha y monto, lo mismo con la cedula desde ahi poder poner el nombre y
// numero de identidad").
// - Solo en el chat de crédito que se está filtrando, para quien filtra (asistente/admin...), y solo en fotos y archivos del cliente.
// - Comprobante o estado de cuenta: fecha y monto → se anota el pago en «Ingresos» del perfil (modulos/wa-ingresos.js), con el
//   veredicto aplica / no aplica. Identidad: nombre completo y número → perfil.cliente_nombre / perfil.dni, que llenan solos
//   el diálogo de «Pasar a la asesora» (modulos/wa-pasar-solicitud.js).
// - Si el archivo aún no está marcado, el panel deja marcarlo (mismo selector que hay debajo de cada foto en el chat).
// - Todo se guarda con wa_guardar_perfil (sin consultas nuevas).
const WVD_ID = ['id_frente', 'id_reverso', 'id_ambos'], WVD_PAGO = ['comprobante', 'estado'];
function wvdMsj(mid){ const tel = WA.sel; return tel ? (WA.msjs[tel] || []).find(m => String(m.id) === String(mid)) : null; }
function wvdPuede(tel){ const c = WA.convs.find(x => x.telefono === tel); return !!c && waPuedeFiltrar() && waEtapa(c) === 'filtro' && !waEmpDe(tel); }
// Marca el documento con el selector del chat (el mismo cambio que hacer la elección debajo de la foto)
function wvdMarcar(mid, v){
  const se = document.querySelector(`#main select[data-wadoc="${CSS.escape(String(mid))}"]`);
  if (!se) return false;
  se.value = v; se.dispatchEvent(new Event('change', { bubbles:true })); return true;
}
function wvdPintar(it, el){
  const m = wvdMsj(it.mid), tel = m?.telefono; if (!m || !tel) return false;
  const pf = WA.pf[tel] || (WA.pf[tel] = waPerfil(WA.convs.find(x => x.telefono === tel))), v = waDocDe(m);
  const marcar = `<div class="wvd-l">¿Qué es este archivo?</div><div class="wa-fil wvd-tp">${[['id_ambos', 'Identidad'], ['comprobante', 'Comprobante'], ['estado', 'Estado de cuenta']]
    .map(([k, t]) => `<button type="button" data-wvdm="${k}" class="${(k === 'id_ambos' ? WVD_ID.includes(v) : v === k) ? 'on' : ''}">${t}</button>`).join('')}</div>`;
  let h = `<div class="wvd-h">${ico('idcard', 'sm')} Datos del documento${ii('Lo que anote aquí queda en el perfil del chat. Los pagos suman en Ingresos. El nombre de la identidad queda como nombre del chat y, con el número, llena solo el pase a la asesora.', 'Datos del documento')}</div>${marcar}`;
  if (WVD_PAGO.includes(v)){
    const ing = wingDe(pf) || { tp:wingTpLead(tel), p:[] }, de = ing.p.filter(x => String(x.d || '') === String(m.id));
    h += `<div class="wvd-l">Cada cuánto le pagan</div><div class="wa-fil wvd-tp">${WING_TP.map(t => `<button type="button" data-wvdtp="${t}" class="${ing.tp === t ? 'on' : ''}">${t}</button>`).join('')}</div>
      ${de.length ? `<div class="wvd-ok">${ico('check', 'sm')}Anotado de este archivo: ${de.map(x => `${esc(fechaDMY(x.f + 'T12:00'))} · ${L(x.m)}`).join(', ')}</div>` : ''}
      <div class="wvd-g"><div><label class="f" for="wvdF">Fecha del pago</label><input type="date" id="wvdF" max="${hoyHN()}" value="${hoyHN()}"></div>
        <div><label class="f" for="wvdM">Monto</label><input id="wvdM" inputmode="decimal" placeholder="Monto L" autocomplete="off"></div></div>
      <button type="button" class="btn pri wvd-b" id="wvdAdd"${ing.p.length >= WING_MAX ? ' disabled' : ''}>${ico('plus', 'sm')}Anotar pago</button>
      ${ing.p.length ? `<div class="wvd-l">Pagos anotados · ${ing.p.length}</div><div class="wing-l">${wingLista(ing, false)}</div>` : ''}
      ${wingVeredicto(ing)}`;
  } else if (WVD_ID.includes(v)){
    h += `<label class="f" for="wvdN">Nombre completo</label><input id="wvdN" autocomplete="off" value="${esc(pf.cliente_nombre || '')}" placeholder="Como sale en la identidad">
      <label class="f" for="wvdD">Número de identidad</label><input id="wvdD" inputmode="numeric" maxlength="15" autocomplete="off" placeholder="0501-1990-12345" value="${esc(pf.dni ? RD.fmtId(String(pf.dni)) : '')}">
      <button type="button" class="btn pri wvd-b" id="wvdGid">${ico('check', 'sm')}Guardar</button>
      ${pf.cliente_nombre || pf.dni ? `<div class="wvd-ok">${ico('check', 'sm')}Guardado: el chat sale con este nombre</div>` : ''}`;
  } else h += `<div class="small muted wvd-l">Marque qué es para anotar sus datos.</div>`;
  el.innerHTML = h;
  const otra = () => wvdPintar(it, el);
  el.querySelectorAll('[data-wvdm]').forEach(b => b.onclick = () => {
    const k = b.dataset.wvdm, nv = k === 'id_ambos' && WVD_ID.includes(v) ? v : k;   // si ya era frente o reverso, se respeta
    if (nv !== v && !wvdMarcar(m.id, nv)) return toast('Abra el chat para marcar el archivo', true);
    otra();
  });
  el.querySelectorAll('[data-wvdtp]').forEach(b => b.onclick = () => { const ing = (WA.pf[tel].ing = wingDe(WA.pf[tel]) || { tp:'', p:[] }); ing.tp = b.dataset.wvdtp; wingAplicar(tel); otra(); });
  const add = el.querySelector('#wvdAdd');
  if (add){
    const go = () => {
      const mo = num(el.querySelector('#wvdM').value), f = el.querySelector('#wvdF').value;
      if (!mo || mo <= 0) return toast('Escriba el monto del pago', true);
      if (!f) return toast('Escriba la fecha del pago', true);
      const ing = (WA.pf[tel].ing = wingDe(WA.pf[tel]) || { tp:wingTpLead(tel), p:[] });
      if (ing.p.length >= WING_MAX) return toast(`Se anotan hasta ${WING_MAX} pagos`, true);
      ing.p.push({ f, m:Math.round(mo * 100) / 100, d:m.id }); ing.p.sort((a, b) => a.f.localeCompare(b.f));
      wingAplicar(tel); otra(); setTimeout(() => el.querySelector('#wvdM')?.focus(), 30);
    };
    add.onclick = go; el.querySelector('#wvdM').onkeydown = e => { if (e.key === 'Enter'){ e.preventDefault(); go(); } };
  }
  const dn = el.querySelector('#wvdD'); if (dn) dn.oninput = () => { dn.value = RD.fmtId(dn.value); };
  const gid = el.querySelector('#wvdGid');
  if (gid) gid.onclick = () => {
    const n = el.querySelector('#wvdN').value.trim().replace(/\s+/g, ' '), d = el.querySelector('#wvdD').value.replace(/\D/g, '');
    if (n && n.length < 3) return toast('Escriba el nombre completo', true);
    if (d && d.length !== 13) return toast('La identidad debe tener 13 dígitos', true);
    const p = WA.pf[tel]; if (n) p.cliente_nombre = n; else delete p.cliente_nombre; if (d) p.dni = d; else delete p.dni;
    wingAplicar(tel);
    // 31-dic-2026 (Somar: "el nombre que se ponga de la cedula con ese automaticamente se guarde ahi para etiquetar el numero"):
    // el nombre también queda como nombre del chat (el mismo de «Poner nombre»), para todos
    const c = WA.convs.find(x => x.telefono === tel);
    if (n && c && norm(c.nombre_cliente || '') !== norm(n)) run(gid, async () => {
      const r = await rpc('wa_nombrar', { p_tel: tel, p_nombre: n }); c.nombre_cliente = r || n;
      toast('Datos guardados: el chat ya sale con el nombre de la identidad'); otra(); pintarWhatsapp();
    });
    else { toast('Datos de la identidad guardados'); otra(); }
  };
  return true;
}
window.visorPanel = (it, el) => {
  if (!it?.mid || typeof WA !== 'object' || !WA.sel || !wvdPuede(WA.sel)) return false;
  return wvdPintar(it, el);
};
