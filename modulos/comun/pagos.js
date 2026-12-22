// ================== Análisis de comportamiento de pagos (compartido) ==================
// Se usa en el análisis de refinanciamiento/reingreso de una solicitud y en el detalle de Refinanciar.
// El analista pega el reporte de pagos del sistema, los pagos se enlistan y a cada uno se le pone la fecha
// de la cuota a la que corresponde. Mensual: se revisan los últimos 4 pagos; quincenal: los últimos 8.
// Si el cliente tiene menos pagos se analizan los que tenga.
// Pago guardado: { doc, fecha, valor, accion, cuota, auto }  (auto = fecha de cuota llenada en secuencia)

// Semanal paga cuotas los 15 y 30 (regla 8-dic-2026): se analiza como quincenal
function pgFrec(t){ return /mensual/i.test(String(t || '')) ? 'Mensual' : 'Quincenal'; }
function pgN(frec){
  const P = (typeof S !== 'undefined' && S.params) || {};
  return frec === 'Mensual' ? (+P.pagos_revisar_mensual || 4) : (+P.pagos_revisar_quincenal || 8);
}
const pgTxtF = f => fechaDMY(f);
const pgSinT = t => String(t || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();

// Lee el reporte pegado (del sistema o de Excel). Si trae encabezados se usan; la fecha de cuota solo se toma
// si viene una columna de cuota/vencimiento (si no, el analista la pone).
function pgParse(txt){
  const out = [];
  const partir = l => l.includes('\t') ? l.split('\t') : l.trim().split(/\s{2,}|;/);
  let H = null;
  for (const line of String(txt || '').split(/\r?\n/)){
    if (!line.trim()) continue;
    const cells = partir(line);
    const fechas = cells.map((c, i) => [parseFecha(c), i]).filter(x => x[0]);
    if (!fechas.length){
      const h = cells.map(pgSinT);
      if (h.some(c => /fecha/.test(c))){
        const idx = re => h.findIndex(c => re.test(c));
        // Tabla del plan de pagos (capital/interés y sin documento): son cuotas, no pagos; sus filas no se toman (22-dic-2026)
        const plan = h.some(c => /capital|interes/.test(c)) && !h.some(c => /doc|recibo/.test(c));
        H = { plan, cuota: idx(/cuota|venc/), fecha: h.findIndex(c => /fecha/.test(c) && !/cuota|venc/.test(c)),
          valor: idx(/valor|monto|importe|pagado|total|abono/), doc: idx(/doc|recibo/) >= 0 ? idx(/doc|recibo/) : idx(/numero|^no\.?$|^#$/), acc: idx(/accion|concepto|descrip|tipo|detalle/) };
      }
      continue;   // encabezados / líneas sin fecha
    }
    if (H && H.plan) continue;
    const esNum = c => /^\s*L?\s*-?[\d,]+(\.\d+)?\s*$/.test(c || '') && !parseFecha(c);
    const aNum = c => +String(c).replace(/[L,\s]/g, '');
    let fecha, cuota = null, valor = null, doc = '', accion = '';
    if (H && H.fecha >= 0 && parseFecha(cells[H.fecha])){
      fecha = parseFecha(cells[H.fecha]);
      if (H.cuota >= 0) cuota = parseFecha(cells[H.cuota]) || null;
      if (H.valor >= 0 && esNum(cells[H.valor])) valor = aNum(cells[H.valor]);
      if (H.doc >= 0) doc = String(cells[H.doc] || '').trim();
      if (H.acc >= 0) accion = String(cells[H.acc] || '').trim();
    } else {
      const iPago = fechas[0][1];
      fecha = fechas[0][0];
      // Sin encabezados: si la fila trae dos fechas, la última es la de la cuota (formato anterior del Excel)
      if (!H && fechas.length > 1) cuota = fechas[fechas.length - 1][0];
      doc = (cells.find(c => /[A-Za-z]{1,5}-?\d{3,}/.test(c)) || '').trim();
      const vc = cells.slice(iPago + 1).find(esNum);
      valor = vc ? aNum(vc) : null;
      accion = (cells.slice(iPago + 1).find(c => c.trim() && !parseFecha(c) && c !== vc && !/^\s*[\d.,]+\s*$/.test(c)) || '').trim();
    }
    if (valor == null){ const vc = cells.find(esNum); if (vc) valor = aNum(vc); }
    if (!doc){ const dc = cells.find(c => /[A-Za-z]{1,5}-?\d{3,}/.test(c)); if (dc) doc = dc.trim(); }
    out.push({ doc, fecha, valor, accion, cuota, auto:false });
  }
  return out;
}
const pgClave = p => [p.fecha, p.valor == null ? '' : (+p.valor).toFixed(2), pgSinT(p.doc)].join('|');
// Une lo pegado con lo que ya había, sin repetir pagos y sin perder las fechas de cuota ya puestas; queda del más reciente al más antiguo
function pgUnir(prev, nuevos){
  const m = new Map();
  for (const p of prev || []) m.set(pgClave(p), { ...p });
  let agregados = 0;
  for (const p of nuevos || []){
    const k = pgClave(p);
    if (m.has(k)){ const o = m.get(k); if (!o.cuota && p.cuota) Object.assign(o, { cuota:p.cuota, auto:false }); }
    else { m.set(k, { ...p }); agregados++; }
  }
  return { pagos: pgOrdenar([...m.values()]), agregados };
}
const pgOrdenar = arr => [...(arr || [])].sort((a, b) => String(b.fecha || '').localeCompare(String(a.fecha || '')));

// Analiza los últimos N pagos. tard = pagos con más de N días (regla de Parámetros, 3 por defecto)
function pgAnalizar(pagos, frec){
  const tol = reglasCredito().tard, n = pgN(frec);
  const todos = pgOrdenar(pagos).map((p, i) => ({ ...p, i, dif: p.cuota && p.fecha ? diasEntre(p.cuota, p.fecha) : 0 }));
  todos.forEach((p, i) => { p.rev = i < n; });
  const rev = todos.filter(p => p.rev);
  const sinCuota = rev.filter(p => !p.cuota).length;
  const tard = rev.filter(p => p.cuota && p.dif > tol).length, tard7 = rev.filter(p => p.cuota && p.dif >= 7).length;
  const maxDif = rev.reduce((m, p) => Math.max(m, p.cuota ? p.dif : 0), 0);
  return { todos, rev, n, frec, tol, sinCuota, tard, tard7, maxDif, completo: rev.length > 0 && !sinCuota };
}

// ----- Fechas de cuota en secuencia -----
const pgUlt = (y, m) => new Date(y, m + 1, 0).getDate();
const pgIso = (y, m, d) => { const f = new Date(y, m, d); return `${f.getFullYear()}-${String(f.getMonth() + 1).padStart(2, '0')}-${String(f.getDate()).padStart(2, '0')}`; };
// Cuota siguiente (paso = 1) o anterior (paso = −1) a una fecha de cuota
function pgPaso(iso, frec, paso, ancla){
  const [y, m0, d] = iso.split('-').map(Number), m = m0 - 1;
  if (frec === 'Mensual'){
    const a = ancla || d, nm = m + paso, yy = y + Math.floor(nm / 12), mm = ((nm % 12) + 12) % 12;
    return pgIso(yy, mm, Math.min(a, pgUlt(yy, mm)));
  }
  // Quincenal: días a1 (1-15) y a1+15 (o fin de mes). 15 y 30 es lo normal.
  const fin = d >= pgUlt(y, m) && d >= 28;
  const primera = d <= 15, a1 = primera ? d : fin ? 15 : d - 15;
  if (paso < 0) return primera ? pgIso(y, m - 1, Math.min(a1 + 15, pgUlt(y, m - 1))) : pgIso(y, m, a1);
  return primera ? pgIso(y, m, Math.min(a1 + 15, pgUlt(y, m))) : pgIso(y, m + 1, a1);
}
// El analista puso la cuota de la fila i: las filas sin fecha o llenadas en secuencia se llenan hacia arriba y hacia abajo
function pgPonerCuota(pagos, i, cuota, frec){
  const arr = pgOrdenar(pagos).map(p => ({ ...p }));
  if (!arr[i]) return arr;
  arr[i].cuota = cuota || null; arr[i].auto = false;
  if (!cuota) return arr;
  const ancla = +cuota.slice(8, 10);
  let f = cuota;
  for (let j = i + 1; j < arr.length; j++){ if (arr[j].cuota && !arr[j].auto) break; f = pgPaso(f, frec, -1, ancla); arr[j].cuota = f; arr[j].auto = true; }
  f = cuota;
  for (let j = i - 1; j >= 0; j--){ if (arr[j].cuota && !arr[j].auto) break; f = pgPaso(f, frec, 1, ancla); arr[j].cuota = f; arr[j].auto = true; }
  return arr;
}

// ----- Pantalla -----
const pgDifCls = (p, tol) => !p.cuota ? '' : p.dif >= 7 ? 'dif-b' : p.dif > tol ? 'dif-w' : 'dif-ok';
function pgFilaHTML(p, edit, tol){
  const dif = p.cuota ? `${p.dif > 0 ? '+' : ''}${p.dif} d` : '—';
  return `<tr class="${p.rev ? '' : 'apg-fuera'}">
    ${edit ? `<td class="apg-del"><button class="x" data-pgdel="${p.i}" title="Quitar este pago" aria-label="Quitar este pago">×</button></td>` : ''}
    <td class="apg-fp">${pgTxtF(p.fecha)}</td>
    <td class="num">${p.valor != null ? L(p.valor) : ''}</td>
    <td class="small">${esc([p.doc, p.accion].filter(Boolean).join(' · '))}</td>
    <td>${edit ? `<input type="date" class="pg-cuota${!p.cuota && p.rev ? ' apg-falta' : ''}" data-pgc="${p.i}" value="${p.cuota || ''}">${p.auto ? '<span class="apg-auto" title="Llenada en secuencia: revísela">sugerida</span>' : ''}`
      : p.cuota ? pgTxtF(p.cuota) : '<span class="muted">—</span>'}</td>
    <td class="num ${pgDifCls(p, tol)}">${dif}</td></tr>`;
}
// A = pgAnalizar(...); op.edit: el analista puede pegar y poner fechas
function pgTablaHTML(A, op = {}){
  const edit = !!op.edit, tol = A.tol, rev = A.rev.slice().reverse(), fuera = A.todos.filter(p => !p.rev).reverse();   // en pantalla: antiguos arriba, recientes abajo
  const th = `<thead><tr>${edit ? '<th></th>' : ''}<th>Fecha de pago</th><th class="num">Valor</th><th>Documento</th><th>Fecha de la cuota</th><th class="num">Días</th></tr></thead>`;
  const resumen = rev.length ? `<div class="apg-res">
      <span class="chip ${A.tard ? (A.tard >= 2 ? 'c-red' : 'c-amber') : 'c-green'}">${A.tard} tardío${A.tard === 1 ? '' : 's'} (más de ${tol} días)</span>
      <span class="chip ${A.tard7 ? 'c-red' : 'c-gray'}">${A.tard7} con 7 días o más</span>
      ${A.sinCuota ? `<span class="chip c-amber">Falta la fecha de cuota en ${A.sinCuota}</span>` : '<span class="chip c-green">Fechas de cuota completas</span>'}</div>` : '';
  return `<div class="apg-wrap">
    ${edit && A.todos.length ? '<div class="apg-top"><button type="button" class="btn sm ghost pg-borrar">Borrar todos y volver a pegar</button></div>' : ''}
    <div class="small muted" style="margin-bottom:6px">Pagos ${A.frec === 'Mensual' ? 'mensuales' : 'quincenales'}: se revisan los últimos <b>${A.n}</b>. ${A.todos.length ? `Tiene <b>${A.todos.length}</b> pago${A.todos.length === 1 ? '' : 's'}${A.todos.length < A.n ? ': se analizan los que tiene' : ''}.` : ''}</div>
    ${resumen}
    ${fuera.length ? `<details class="apg-det" style="margin:0 0 8px"><summary class="small">${fuera.length} pago${fuera.length === 1 ? '' : 's'} anterior${fuera.length === 1 ? '' : 'es'} (no entran en el análisis)</summary>
      <div style="overflow-x:auto"><table class="t apg-tabla">${th}<tbody>${fuera.map(p => pgFilaHTML(p, edit, tol)).join('')}</tbody></table></div></details>` : ''}
    ${rev.length ? `<div style="overflow-x:auto"><table class="t apg-tabla">${th}<tbody>${rev.map(p => pgFilaHTML(p, edit, tol)).join('')}</tbody></table></div>` : '<div class="small muted">Sin pagos todavía.</div>'}
    ${edit ? `${rev.length ? '<div class="small muted" style="margin-top:6px">Ponga la fecha de cuota de un pago y las demás se llenan en secuencia (marcadas como «sugerida»). Corrija la que no cuadre.</div>' : ''}
      <textarea class="pg-pegar" rows="3" placeholder="Pegue aquí el reporte de pagos del cliente (copiado del sistema o de Excel)" style="margin-top:8px"></textarea>
      <div class="btns" style="margin-top:6px"><button type="button" class="btn sm pri pg-agregar">Agregar pagos pegados</button></div>` : ''}
  </div>`;
}
// Conecta la tabla. op.pagos() = lista actual, op.frec() = frecuencia, op.guardar(lista, msg) = Promise
function pgEnlazar(root, op){
  if (!root) return;
  const pegar = root.querySelector('.pg-pegar'), agregar = root.querySelector('.pg-agregar');
  const procesar = () => {
    const nuevos = pgParse(pegar.value);
    if (!nuevos.length) return toast('No se encontraron pagos con fecha. Copie la tabla completa del reporte.', true);
    const u = pgUnir(op.pagos(), nuevos);
    pegar.value = '';
    op.guardar(u.pagos, u.agregados ? `${u.agregados} pago${u.agregados === 1 ? '' : 's'} agregado${u.agregados === 1 ? '' : 's'}` : 'Esos pagos ya estaban en la lista');
  };
  if (agregar) agregar.onclick = procesar;
  // Al pegar el reporte se procesa solo
  if (pegar) pegar.addEventListener('paste', () => setTimeout(() => { if (pegar.value.trim()) procesar(); }, 30));
  root.querySelectorAll('.pg-borrar').forEach(b => b.onclick = () => { if (confirm('¿Borrar todos los pagos de este análisis? Después puede pegar el reporte otra vez.')) op.guardar([], 'Pagos borrados'); });
  root.querySelectorAll('[data-pgdel]').forEach(b => b.onclick = () => {
    const arr = pgOrdenar(op.pagos()); arr.splice(+b.dataset.pgdel, 1); op.guardar(arr, 'Pago quitado');
  });
  root.querySelectorAll('[data-pgc]').forEach(el => pgFechaInput(el, v => {
    const i = +el.dataset.pgc, act = pgOrdenar(op.pagos())[i];
    if (act && (act.cuota || null) === v && !act.auto) return;
    op.guardar(pgPonerCuota(op.pagos(), i, v, op.frec()), 'Fecha de cuota guardada');
  }));
}

// Campo de fecha que se guarda solo al presionar Enter o al salir del campo, nunca mientras se escribe
// (pedido de Somar 11-dic-2026: al teclear el año el navegador lo completaba con 2 dígitos y se guardaba antes de tiempo).
function pgFechaInput(el, commit){
  let ult = el.value || null;
  const ok = v => !v || (+v.slice(0, 4) >= 2000 && +v.slice(0, 4) <= 2100);
  const hacer = () => {
    const v = el.value || null;
    if (v === ult) return;
    if (!ok(v)){ toast('Revise el año de la fecha (4 dígitos, por ejemplo 2026)', true); return; }
    ult = v; commit(v);
  };
  el.onchange = null;
  el.addEventListener('keydown', e => { if (e.key === 'Enter'){ e.preventDefault(); hacer(); } });
  el.addEventListener('blur', hacer);
}
