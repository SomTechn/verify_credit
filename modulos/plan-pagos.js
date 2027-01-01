// Plan de pagos para el cliente (1-ene-2027, pedido de Somar: "integrelos en verify el plan de pagos, que pueda generarse
// desde que en el chat se registran los ingresos o también en la solicitud, solo que vamos a omitir la tasa de interés y no
// debe llevar totales. Que se pueda descargar en imagen o pdf").
// - Mismo formato que el plan de pagos del sistema anterior (logo, servicio al cliente, datos del cliente y tabla verde),
//   sin la tasa, sin la columna de mora (un préstamo nuevo no tiene) y sin fila de totales.
// - Cuotas: insoluto (sistema francés) con insoluto() de modulos/comun/insoluto.js.
// - Fechas: las mismas reglas de la base al crear el préstamo (_presta_primera_ins, _presta_sig_pago, _presta_dia, _d360,
//   _presta_dias_norm): meses de 30 días, el día 30 en febrero es 28 (o 29), y si del último día de pago al préstamo
//   pasaron 7 días o más (15 si es mensual) la primera cuota se corre a la siguiente fecha.
// - Se abre desde el perfil del chat (cuando los ingresos anotados dicen que aplica) y desde el análisis de la solicitud.
const PP_TEL = '9498-8081';
const PP_DIR = 'San Pedro Sula, Cortés, Honduras';
const PP_FILAS_1 = 15, PP_FILAS_N = 22;   // cuotas por página en el PDF (la primera lleva los datos del cliente)

// ---------- Fechas (copia de las funciones de la base) ----------
const ppFin = (y, m) => new Date(Date.UTC(y, m, 0)).getUTCDate();                    // último día del mes (m 1-12)
const ppP = iso => { const [y, m, d] = String(iso).slice(0, 10).split('-').map(Number); return { y, m, d }; };
const ppK = x => x.y * 10000 + x.m * 100 + x.d;
const ppIso = x => `${x.y}-${String(x.m).padStart(2, '0')}-${String(x.d).padStart(2, '0')}`;
const ppMes = (y, m, k) => { const t = y * 12 + (m - 1) + k; return { y: Math.floor(t / 12), m: (t % 12 + 12) % 12 + 1 }; };
const ppDia = (y, m, d) => ({ y, m, d: Math.min(Math.max(Math.min(d, 30), 1), ppFin(y, m)) });
const ppD30 = x => x.d === ppFin(x.y, x.m) ? 30 : Math.min(x.d, 30);
const ppD360 = (a, b) => (b.y - a.y) * 360 + (b.m - a.m) * 30 + ppD30(b) - ppD30(a);
function ppSig(p, dias){
  let r = null;
  for (let k = 0; k <= 2; k++){ const mm = ppMes(p.y, p.m, k);
    for (const d of dias){ const x = ppDia(mm.y, mm.m, d); if (ppK(x) > ppK(p) && (!r || ppK(x) < ppK(r))) r = x; } }
  return r;
}
function ppAnt(p, dias){
  let r = null;
  for (let k = -2; k <= 0; k++){ const mm = ppMes(p.y, p.m, k);
    for (const d of dias){ const x = ppDia(mm.y, mm.m, d); if (ppK(x) <= ppK(p) && (!r || ppK(x) > ppK(r))) r = x; } }
  return r;
}
function ppPrimera(f, frec, dias){
  const a = ppAnt(f, dias);
  return a && ppD360(a, f) >= (frec === 'Mensual' ? 15 : 7) ? ppSig(ppSig(f, dias), dias) : ppSig(f, dias);
}
function ppDiasNorm(v, frec){
  const d = [...new Set((v || []).map(Number).filter(x => x > 0).map(x => Math.min(Math.max(Math.round(x), 1), 30)))].sort((a, b) => a - b);
  if (!d.length) return frec === 'Mensual' ? [30] : [15, 30];
  if (frec === 'Mensual') return [d[d.length - 1]];
  if (d.length === 1){ const a = d[0]; return [a, a + 15 <= 30 ? a + 15 : a - 15].sort((x, y) => x - y); }
  return [d[0], d[d.length - 1]];
}
function ppFechas(fecha, frec, dias, n){
  const out = []; let p = ppP(fecha);
  for (let i = 1; i <= n; i++){ p = i === 1 ? ppPrimera(p, frec, dias) : ppSig(p, dias); if (!p) break; out.push(ppIso(p)); }
  return out;
}

// ---------- Cálculo ----------
const ppFrec = tp => /mensual/i.test(String(tp || '')) ? 'Mensual' : 'Quincenal';   // semanal paga quincenal (15 y 30)
function ppCalcular(st){
  const c = insoluto(+st.monto, +st.tasa, +st.meses, st.frec);
  if (!c) return null;
  const f = ppFechas(st.fecha, st.frec, st.dias, c.n);
  return { ...c, filas: c.plan.map((q, i) => ({ ...q, fecha: f[i] })) };
}

// ---------- Documento ----------
const pp2 = n => Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const ppMonto = n => 'L. ' + Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: 0, maximumFractionDigits: 2 });
const ppCab = () => `<div class="pp-cab"><img src="${LOGO_MP}" alt="Más Pisto"><div>SERVICIO AL CLIENTE - ${PP_TEL}</div><div>${PP_DIR}</div></div>`;
function ppInfo(st){
  return `<div class="pp-info"><div class="pp-it">INFORMACIÓN DEL CLIENTE</div>
    <div class="pp-ig"><div>Cliente: ${esc(st.nombre || '—')}</div><div>Fecha del préstamo: ${fechaDMY(st.fecha)}</div>
      <div>Modalidad: INSOLUTO. ${st.frec.toUpperCase()}</div><div>Monto solicitado: ${ppMonto(st.monto)}</div>
      <div></div><div>Documento generado: ${fechaDMY(hoyHN())}</div></div></div>`;
}
const ppTabla = filas => `<table class="pp-t no-orden"><thead><tr><th>#</th><th>Fecha</th><th>Capital</th><th>Intereses</th><th>Cuota</th></tr></thead><tbody>
  ${filas.map(q => `<tr><td>${q.n}</td><td>${fechaDMY(q.fecha)}</td><td>${pp2(q.capital)}</td><td>${pp2(q.interes)}</td><td>${pp2(q.cuota)}</td></tr>`).join('')}</tbody></table>`;
const ppPie = (pg, tot) => `<div class="pp-pie"><span>© ${hoyHN().slice(0, 4)} - Todos los derechos reservados</span>${pg ? `<span>Página ${pg} de ${tot}</span>` : ''}<span></span></div>`;
// Una sola hoja larga (vista previa e imagen)
const ppDocHTML = (st, c) => `<div class="pp-doc">${ppCab()}${ppInfo(st)}${ppTabla(c.filas)}${ppPie()}</div>`;
// Páginas tamaño A4 para el PDF
function ppPaginas(st, c){
  const grupos = [c.filas.slice(0, PP_FILAS_1)];
  for (let i = PP_FILAS_1; i < c.filas.length; i += PP_FILAS_N) grupos.push(c.filas.slice(i, i + PP_FILAS_N));
  return grupos.map((g, i) => `<div class="pp-doc pp-pag">${i ? '' : ppCab() + ppInfo(st)}${ppTabla(g)}${ppPie(i + 1, grupos.length)}</div>`);
}
const ppArchivo = (st, ext) => `Plan_Pagos_${String(st.nombre || 'cliente').trim().replace(/[\\/:*?"<>|]+/g, '').replace(/\s+/g, '_')}_${fechaDMY(hoyHN()).replace(/\//g, '-')}.${ext}`;

// html2canvas dibuja fuera de pantalla, a tamaño fijo (no depende del zoom ni del tema oscuro)
async function ppCanvas(html){
  await cargarScript('https://cdnjs.cloudflare.com/ajax/libs/html2canvas/1.4.1/html2canvas.min.js');
  const box = document.createElement('div'); box.className = 'pp-render'; box.innerHTML = html;
  document.body.appendChild(box);
  try { await Promise.all([...box.querySelectorAll('img')].map(im => im.complete ? 0 : new Promise(r => { im.onload = im.onerror = r; })));
    return await html2canvas(box.firstElementChild, { scale: 2, backgroundColor: '#ffffff', useCORS: true }); }
  finally { box.remove(); }
}
async function ppImagen(st, c){
  const cv = await ppCanvas(ppDocHTML(st, c));
  const blob = await new Promise((ok, ko) => cv.toBlob(b => b ? ok(b) : ko(new Error('No se pudo crear la imagen')), 'image/png'));
  descargarBlob(blob, ppArchivo(st, 'png'));
}
async function ppPdf(st, c){
  await cargarScript('https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js');
  const pdf = new jspdf.jsPDF({ unit: 'pt', format: 'a4', orientation: 'portrait' });
  const W = pdf.internal.pageSize.getWidth(), H = pdf.internal.pageSize.getHeight(), pags = ppPaginas(st, c);
  for (let i = 0; i < pags.length; i++){
    const cv = await ppCanvas(pags[i]);
    if (i) pdf.addPage();
    pdf.addImage(cv.toDataURL('image/jpeg', 0.92), 'JPEG', 0, 0, W, H);
  }
  descargarBlob(pdf.output('blob'), ppArchivo(st, 'pdf'));
}

// ---------- Ventana ----------
// ctx: { nombre, monto, meses, frec, tasa, dias, fecha, origen }
function ppAbrir(ctx){
  const st = { nombre: ctx.nombre || '', monto: +ctx.monto || 0, frec: ppFrec(ctx.frec), tasa: +ctx.tasa || tasasSol(null, false, null).si,
    fecha: ctx.fecha || hoyHN() };
  st.meses = +ctx.meses || nvPlazoSug(st.monto) || 8;
  st.dias = ppDiasNorm(ctx.dias, st.frec);
  const plazos = typeof PLAZOS_CUOTA !== 'undefined' ? PLAZOS_CUOTA : [3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
  const w = dialogo(`<div class="pp-w">
    <div class="pp-f">
      <label class="f" for="ppNom">Cliente</label><div class="pp-nom"><input id="ppNom" value="${esc(st.nombre)}" autocomplete="off">${cpyIn(st.nombre)}</div>
      <label class="f" for="ppMonto">Monto</label><input id="ppMonto" inputmode="decimal" value="${st.monto || ''}" autocomplete="off">
      <div class="grid2"><div><label class="f" for="ppPlazo">Plazo</label><select id="ppPlazo">${plazos.map(n => `<option value="${n}"${n === st.meses ? ' selected' : ''}>${n} meses</option>`).join('')}</select></div>
        <div><label class="f" for="ppFecha">Fecha del préstamo</label><input type="date" id="ppFecha" value="${st.fecha}"></div></div>
      <label class="f">Pago${ii('Quincenal también para los clientes a los que les pagan semanal: cuotas los días 15 y 30.', 'Pago')}</label>
      <div class="pp-seg" role="group" aria-label="Cada cuánto paga">${['Quincenal', 'Mensual'].map(t => `<button type="button" data-ppf="${t}" class="${st.frec === t ? 'on' : ''}" aria-pressed="${st.frec === t}">${t}</button>`).join('')}</div>
      <label class="f">Días de pago${ii('Los días del mes en que le pagan el salario al cliente. El día 30 en febrero es el último día del mes. Si del último día de pago a la fecha del préstamo pasan 7 días o más (15 si es mensual), la primera cuota pasa a la fecha siguiente, igual que al desembolsar.', 'Días de pago')}</label>
      <div class="pp-dias"><input id="ppD1" inputmode="numeric" aria-label="Primer día de pago" value="${st.dias[0]}"><input id="ppD2" inputmode="numeric" aria-label="Segundo día de pago" value="${st.dias[1] ?? ''}"${st.frec === 'Mensual' ? ' hidden' : ''}></div>
      <div class="pp-res" id="ppRes"></div>
    </div>
    <div class="pp-prev" id="ppPrev"></div>
  </div>
  <div class="btns pp-acc"><button class="btn ghost" data-close>Cerrar</button><span class="spacer"></span>
    <button class="btn ghost" id="ppImg">${ico('download', 'sm')}Imagen</button><button class="btn pri" id="ppPdfB">${ico('download', 'sm')}PDF</button></div>`, { pantalla: 'Plan de pagos' });
  w.classList.add('pp-dlg');
  const q = s => w.querySelector(s);
  let c = null;
  const pintar = () => {
    c = ppCalcular(st);
    q('#ppRes').innerHTML = c ? `${c.n} cuotas ${st.frec === 'Mensual' ? 'mensuales' : 'quincenales'} de <b>${insL(c.cuota)}</b>` : '<span class="muted">Escriba el monto</span>';
    q('#ppPrev').innerHTML = c ? ppDocHTML(st, c) : '';
    q('#ppImg').disabled = q('#ppPdfB').disabled = !c || !st.nombre.trim();
  };
  const leerDias = () => { st.dias = ppDiasNorm([num(q('#ppD1').value), st.frec === 'Mensual' ? null : num(q('#ppD2').value)], st.frec); };
  q('#ppNom').oninput = e => { st.nombre = e.target.value; pintar(); };
  q('#ppMonto').oninput = e => { st.monto = num(e.target.value) || 0; pintar(); };
  q('#ppPlazo').onchange = e => { st.meses = +e.target.value; pintar(); };
  q('#ppFecha').onchange = e => { if (e.target.value){ st.fecha = e.target.value; pintar(); } };
  ['#ppD1', '#ppD2'].forEach(s => { q(s).oninput = () => { leerDias(); pintar(); };
    q(s).onchange = () => { q('#ppD1').value = st.dias[0]; if (st.dias[1] != null) q('#ppD2').value = st.dias[1]; }; });
  w.querySelectorAll('[data-ppf]').forEach(b => b.onclick = () => {
    st.frec = b.dataset.ppf; w.querySelectorAll('[data-ppf]').forEach(x => { x.classList.toggle('on', x === b); x.setAttribute('aria-pressed', x === b); });
    q('#ppD2').hidden = st.frec === 'Mensual'; leerDias(); q('#ppD1').value = st.dias[0]; q('#ppD2').value = st.dias[1] ?? ''; pintar(); });
  const bajar = (btn, fn) => async () => {
    if (!c) return; btn.disabled = true; const t = btn.innerHTML; btn.innerHTML = ico('loader', 'sm') + 'Preparando…';
    try { await fn({ ...st, dias: [...st.dias] }, c); } catch(e){ toast(errMsg(e), true); }
    finally { btn.innerHTML = t; btn.disabled = false; }
  };
  q('#ppImg').onclick = bajar(q('#ppImg'), ppImagen);
  q('#ppPdfB').onclick = bajar(q('#ppPdfB'), ppPdf);
  pintar();
  return w;
}

// ---------- Desde el chat y desde la solicitud ----------
// Días de pago según las fechas de los pagos de planilla anotados en el chat (fin de mes = 30). Semanal: 15 y 30.
function ppDiasDeIngresos(ing){
  if (!ing?.p?.length || /semanal/i.test(ing.tp || '')) return [];
  return ing.p.map(x => ppD30(ppP(x.f)));
}
function ppBotonChat(tel){ return `<button type="button" class="btn sm ghost pp-btn" data-pptel="${esc(tel)}">${ico('file', 'sm')}Plan de pagos</button>`; }
function ppDesdeChat(tel){
  const c = WA.convs.find(x => x.telefono === tel), pf = WA.pf[tel] || {}, ing = pf.ing, r = typeof wingCalc === 'function' ? wingCalc(ing) : null;
  ppAbrir({ nombre: (c?.nombre_cliente || pf.cliente_nombre || '').trim(), monto: r?.limite || 0, frec: ing?.tp, dias: ppDiasDeIngresos(ing), origen: 'chat' });
}
function ppBotonSol(sid, monto, tasa, meses, tp){
  return `<button type="button" class="btn sm ghost pp-btn" data-ppsid="${sid}" data-ppm="${+monto || 0}" data-ppt="${+tasa || 0}" data-ppl="${+meses || 0}" data-pptp="${esc(tp || '')}">${ico('file', 'sm')}Plan de pagos</button>`;
}
async function ppDesdeSolicitud(b){
  const s = (S.sols || []).find(x => x.id === +b.dataset.ppsid);
  const frec = ppFrec(b.dataset.pptp || s?.tipo_pago);
  const fecha = s?.estado === 'desembolsada' ? (typeof diaColoc === 'function' && diaColoc(s)) || String(s.desembolsado_en || '').slice(0, 10) || hoyHN() : hoyHN();
  // Días de pago: los que usa la base al desembolsar (hoja, préstamo anterior o ficha); si no se pueden leer, los de la hoja
  let dias = null;
  if (s && s.id > 0 && !/semanal/i.test(s.tipo_pago || '')){
    try { const r = await rpc('desembolso_previa', { p_sid: s.id, p_fecha: fecha }); if (r?.plan?.dias_pago?.length) dias = r.plan.dias_pago; } catch(e){}
    if (!dias){ const h = s.datos_cliente?.hoja?.cobro; if (h && !['semanal', 'bisemanal', 'diario'].includes(h.mod)) dias = [h.d1, h.d2].map(Number).filter(x => x > 0); }
  }
  ppAbrir({ nombre: s?.nombre_cliente || '', monto: +b.dataset.ppm, tasa: +b.dataset.ppt, meses: +b.dataset.ppl, frec, dias: dias || [], fecha, origen: 'solicitud' });
}
document.addEventListener('click', e => {
  const b = e.target.closest('[data-pptel],[data-ppsid]'); if (!b) return;
  e.preventDefault(); e.stopPropagation();
  if (b.dataset.pptel) ppDesdeChat(b.dataset.pptel); else ppDesdeSolicitud(b);
});
