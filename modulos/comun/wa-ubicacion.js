// Ubicación que manda el cliente por WhatsApp (29-dic-2026, Somar: "no se ven las ubicaciones que envia el cliente en la bandeja de whatsapp").
// Antes el webhook la descartaba (no trae texto ni archivo). Ahora la guarda como mensaje tipo 'location' con el texto
// "Ubicación: lat, lng · nombre del lugar · dirección" (lo legible sirve para la lista, la búsqueda y la calidad de atención).
// En los chats se dibuja como un mapa pequeño (mosaicos de OpenStreetMap, los mismos de los mapas de la app) con un botón
// para abrirla en Google Maps. Lo usan la bandeja de créditos (index.html) y las de cobro (cobro-wa.js, cobro-bandeja.js).
(function () {
  const css = `
.wu{display:block;width:min(300px,68vw);border-radius:8px;overflow:hidden;background:#E8EEF5;color:inherit;text-decoration:none;margin-bottom:4px}
.wu-m{position:relative;height:140px;overflow:hidden;background:#DDE5EE}
.wu-m img{position:absolute;width:256px;height:256px;max-width:none;user-select:none;-webkit-user-drag:none}
.wu-p{position:absolute;left:50%;top:70px;width:26px;height:26px;margin:-26px 0 0 -13px;color:#E5372B;filter:drop-shadow(0 1px 2px rgba(0,0,0,.45))}
.wu-c{position:absolute;right:4px;bottom:3px;font:500 9px/1.2 Inter,system-ui,sans-serif;color:#333;background:rgba(255,255,255,.75);padding:1px 4px;border-radius:3px}
.wu-t{display:flex;align-items:center;gap:8px;padding:8px 10px;background:rgba(255,255,255,.55)}
.wu-t>div{flex:1;min-width:0}
.wu-t b{display:block;font-size:calc(14px + var(--fs,0px))}
.wu-t small{display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:2;font-size:calc(12px + var(--fs,0px));opacity:.75;overflow:hidden;overflow-wrap:anywhere}
.wu-v{flex:none;text-decoration:none;font-size:calc(12.5px + var(--fs,0px));font-weight:600;color:#1877F2}
a.wu-v:hover{text-decoration:underline}
.wu-m{display:block}
.wu-t1{display:flex;align-items:center;gap:6px;flex-wrap:wrap}
.wu-t1 .chip{font-size:calc(11px + var(--fs,0px));padding:1px 7px}
.wu-t small.wu-z{opacity:.9;font-weight:500}
.wu-t small.wu-lejos{color:#B42318;opacity:1;font-weight:600}
.wu-t .ii{margin-left:2px}`;
  const st = document.createElement('style'); st.textContent = css; document.head.appendChild(st);
})();

const WA_UBI_RE = /^Ubicación: (-?\d{1,2}(?:\.\d+)?), (-?\d{1,3}(?:\.\d+)?)(?: · ([\s\S]*))?$/;
// Datos de la ubicación de un mensaje, o null si no es una ubicación
function waUbi(m){
  if (!m || m.tipo !== 'location') return null;
  const x = WA_UBI_RE.exec(String(m.texto || '').trim()); if (!x) return null;
  const lat = +x[1], lng = +x[2];
  if (!isFinite(lat) || !isFinite(lng) || Math.abs(lat) > 85 || Math.abs(lng) > 180) return null;
  return { lat, lng, det: (x[3] || '').trim() };
}
// Para la lista de chats: "Ubicación · nombre del lugar" en vez de las coordenadas
const waUbiCorto = t => { const x = WA_UBI_RE.exec(String(t || '').trim()); return x ? 'Ubicación' + (x[3] ? ' · ' + x[3].trim() : '') : (t || ''); };
// ----- Zonas de crédito (29-dic-2026, Somar: "que identifique ciudad, zona y colonia en la medida que se pueda") -----
// La base (wa_ubicacion_zonas) dice ciudad y sector según los polígonos de Zonas, si cae en zona roja o precaución, y la
// colonia aproximada: la del domicilio o trabajo registrado más cercano (hasta 400 m). Se pide por tandas y se guarda en
// memoria; al llegar se rellena la tarjeta sin volver a dibujar el chat.
const WU = { cache: new Map(), cola: new Set(), t: 0 };
const wuKey = u => u.lat.toFixed(5) + ',' + u.lng.toFixed(5);
// Cabeceras de las ciudades con cobertura (aprox.), solo para avisar cuando el punto queda lejos de todas
const WU_CIU = [['San Pedro Sula', 15.5056, -88.025], ['Choloma', 15.6144, -87.953], ['La Lima', 15.4333, -87.9167], ['Villanueva', 15.3167, -88.0]];
const wuKm = (a, b, c, d) => 6371 * 2 * Math.asin(Math.sqrt(Math.sin((c - a) * Math.PI / 360) ** 2 + Math.cos(a * Math.PI / 180) * Math.cos(c * Math.PI / 180) * Math.sin((d - b) * Math.PI / 360) ** 2));
function wuLejos(u){
  const [n, km] = WU_CIU.map(([n, a, b]) => [n, wuKm(u.lat, u.lng, a, b)]).sort((x, y) => x[1] - y[1])[0];
  return km > 15 ? { n, km: Math.round(km) } : null;
}
const wuCiu = n => /^sps$/i.test(String(n || '').trim()) ? 'San Pedro Sula' : n;
function wuPedir(){
  clearTimeout(WU.t);
  WU.t = setTimeout(async () => {
    const ks = [...WU.cola].slice(0, 60); ks.forEach(k => WU.cola.delete(k));
    if (!ks.length || typeof rpc !== 'function') return;
    try {
      const r = await rpc('wa_ubicacion_zonas', { p_puntos: ks.map(k => { const [lat, lng] = k.split(','); return { lat, lng }; }) });
      ks.forEach((k, i) => WU.cache.set(k, (r || [])[i] || {}));
    } catch (e) { ks.forEach(k => WU.cache.set(k, { error: true })); }
    for (const k of ks) document.querySelectorAll(`.wu-t[data-wuz="${k}"]`).forEach(el => { const u = JSON.parse(el.dataset.wu); el.innerHTML = wuInfoHTML(u, WU.cache.get(k)); });
    if (WU.cola.size) wuPedir();
  }, 60);
}
function wuInfoHTML(u, z){
  const ll = `${u.lat.toFixed(6)}, ${u.lng.toFixed(6)}`, lejos = wuLejos(u);
  const r = z && z.riesgo, chip = r && r.nivel && r.nivel !== 'normal' ? `<span class="chip ${r.nivel === 'roja' ? 'c-red' : 'c-amber'}">${r.nivel === 'roja' ? 'Zona roja' : 'Precaución'}</span>` : '';
  const ciudad = z && (wuCiu(z.ciudad) || z.ciudad_aprox);
  const partes = z ? [z.colonia && 'Col. ' + z.colonia, z.sector, ciudad].filter(Boolean) : [];
  const exp = [];
  if (z && (z.ciudad || z.sector)) exp.push(`<b>Ciudad y zona:</b> según los polígonos de Zonas${z.sector ? '' : ' (no cae dentro de ningún sector)'}.`);
  if (z && z.ciudad_aprox) exp.push(`<b>Ciudad aproximada:</b> la del cliente registrado más cercano, a ${z.ciudad_aprox_m} m. No cae dentro de las ciudades dibujadas en Zonas.`);
  if (z && z.colonia) exp.push(`<b>Colonia aproximada:</b> la del domicilio o trabajo registrado más cercano, a ${z.colonia_m} m. Confírmela con el cliente.`);
  if (r && r.nivel && r.nivel !== 'normal') exp.push(`<b>${r.nivel === 'roja' ? 'Zona roja' : 'Precaución'}:</b> ${esc(r.nombre || '')}${r.nota ? ' · ' + esc(r.nota) : ''}`);
  if (lejos) exp.push(`Queda a unos ${lejos.km} km de ${lejos.n}, la ciudad con cobertura más cercana.`);
  exp.push(`Coordenadas: ${ll}`);
  const linea = lejos ? `<small class="wu-lejos">Lejos de la cobertura · a ${lejos.km} km de ${esc(lejos.n)}</small>`
    : partes.length ? `<small class="wu-z">${esc(partes.join(' · '))}</small>`
    : `<small>${z ? 'Zona sin identificar' : 'Buscando la zona…'}</small>`;
  const ii = typeof window.ii === 'function' && (z || lejos) ? window.ii(exp.join('<br>'), 'Ubicación') : '';
  return `<div><div class="wu-t1"><b>Ubicación</b>${chip}${ii}</div>${linea}${u.det ? `<small>${esc(u.det)}</small>` : ''}</div>
    <a class="wu-v" href="https://www.google.com/maps?q=${u.lat.toFixed(6)},${u.lng.toFixed(6)}" target="_blank" rel="noopener">Ver en el mapa ›</a>`;
}
// Tarjeta con el mapa; el mapa y "Ver en el mapa" abren Google Maps en otra pestaña
function waUbiHTML(u){
  const z = 16, n = 256 * 2 ** z, r = u.lat * Math.PI / 180;
  const px = (u.lng + 180) / 360 * n, py = (1 - Math.log(Math.tan(r) + 1 / Math.cos(r)) / Math.PI) / 2 * n;
  let tiles = '';
  for (let tx = Math.floor((px - 200) / 256); tx <= Math.floor((px + 200) / 256); tx++)
    for (let ty = Math.floor((py - 70) / 256); ty <= Math.floor((py + 70) / 256); ty++){
      const s = 'abc'[Math.abs(tx + ty) % 3];
      tiles += `<img src="https://${s}.tile.openstreetmap.org/${z}/${tx}/${ty}.png" alt="" loading="lazy" style="left:calc(50% + ${Math.round(tx * 256 - px)}px);top:${Math.round(70 + ty * 256 - py)}px">`;
    }
  const ll = `${u.lat.toFixed(6)},${u.lng.toFixed(6)}`, k = wuKey(u), zc = WU.cache.get(k);
  if (!zc && !wuLejos(u)) { WU.cola.add(k); wuPedir(); }
  return `<div class="wu">
    <a class="wu-m" href="https://www.google.com/maps?q=${ll}" target="_blank" rel="noopener" title="Abrir en Google Maps">${tiles}<svg class="wu-p" viewBox="0 0 24 24" aria-hidden="true"><path fill="currentColor" d="M12 2a7 7 0 0 0-7 7c0 5.2 7 13 7 13s7-7.8 7-13a7 7 0 0 0-7-7Zm0 9.5A2.5 2.5 0 1 1 12 6.5a2.5 2.5 0 0 1 0 5Z"/></svg><span class="wu-c">© OpenStreetMap</span></a>
    <div class="wu-t" data-wuz="${k}" data-wu='${esc(JSON.stringify(u))}'>${wuInfoHTML(u, zc || (wuLejos(u) ? {} : null))}</div></div>`;
}
