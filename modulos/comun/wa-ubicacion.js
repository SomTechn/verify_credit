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
.wu-t u{flex:none;text-decoration:none;font-size:calc(12.5px + var(--fs,0px));font-weight:600;color:#1877F2}
a.wu:hover .wu-t u{text-decoration:underline}`;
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
// Tarjeta con el mapa; toda la tarjeta abre Google Maps en otra pestaña
function waUbiHTML(u){
  const z = 16, n = 256 * 2 ** z, r = u.lat * Math.PI / 180;
  const px = (u.lng + 180) / 360 * n, py = (1 - Math.log(Math.tan(r) + 1 / Math.cos(r)) / Math.PI) / 2 * n;
  let tiles = '';
  for (let tx = Math.floor((px - 200) / 256); tx <= Math.floor((px + 200) / 256); tx++)
    for (let ty = Math.floor((py - 70) / 256); ty <= Math.floor((py + 70) / 256); ty++){
      const s = 'abc'[(tx + ty) % 3 < 0 ? 0 : (tx + ty) % 3];
      tiles += `<img src="https://${s}.tile.openstreetmap.org/${z}/${tx}/${ty}.png" alt="" loading="lazy" style="left:calc(50% + ${Math.round(tx * 256 - px)}px);top:${Math.round(70 + ty * 256 - py)}px">`;
    }
  const ll = `${u.lat.toFixed(6)},${u.lng.toFixed(6)}`;
  const href = 'https://www.google.com/maps?q=' + ll;
  return `<a class="wu" href="${href}" target="_blank" rel="noopener" title="Abrir en Google Maps">
    <div class="wu-m">${tiles}<svg class="wu-p" viewBox="0 0 24 24" aria-hidden="true"><path fill="currentColor" d="M12 2a7 7 0 0 0-7 7c0 5.2 7 13 7 13s7-7.8 7-13a7 7 0 0 0-7-7Zm0 9.5A2.5 2.5 0 1 1 12 6.5a2.5 2.5 0 0 1 0 5Z"/></svg><span class="wu-c">© OpenStreetMap</span></div>
    <div class="wu-t"><div><b>Ubicación</b><small>${esc(u.det || ll.replace(',', ', '))}</small></div><u>Ver en el mapa ›</u></div></a>`;
}
