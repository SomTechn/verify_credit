// VerifiCrédito · Recortar y girar un documento antes de subirlo (DNI, contrato, comprobantes…)
// docPreparar(file, op) → Promise<File|null>
//   · PDF u otro archivo que no sea imagen: se devuelve igual, sin abrir nada.
//   · Imagen: abre el editor a pantalla completa con las 4 esquinas puestas en el documento (detección automática),
//     botones para girar, y devuelve la imagen ya recortada, enderezada y girada (JPEG).
//   · null si el usuario cancela. «Usar la foto así» devuelve el archivo original sin tocar.
// op.titulo: qué documento es (se ve arriba). op.estado: lo que devolvió la vez anterior (para volver a ajustar).
// Usa SCAN (escáner del contrato firmado, en index.html) para enderezar y para el acabado.

const RC_SVG = {
  izq:'<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7v5h5"/><path d="M3.5 12A8.5 8.5 0 1 0 6 6"/></svg>',
  der:'<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 7v5h-5"/><path d="M20.5 12A8.5 8.5 0 1 1 18 6"/></svg>',
  auto:'<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3"/><path d="M12 8.5l1 2.5 2.5 1-2.5 1-1 2.5-1-2.5-2.5-1 2.5-1z"/></svg>',
  todo:'<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M8 3H5a2 2 0 0 0-2 2v3M16 3h3a2 2 0 0 1 2 2v3M21 16v3a2 2 0 0 1-2 2h-3M3 16v3a2 2 0 0 0 2 2h3"/></svg>',
  x:'<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M6 6l12 12M18 6 6 18"/></svg>',
  ok:'<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>',
};
const RC_TODO = () => [[0, 0], [1, 0], [1, 1], [0, 1]];
const rcEsImagen = f => !!f && (f.type || '').startsWith('image/') && f.type !== 'image/svg+xml';

// Detección pensada para documentos sobre una mesa o una hoja: lo que se distingue del color de las orillas de la foto.
// Sirve para un DNI claro sobre papel blanco (donde «la zona clara más grande» sería la mesa). Devuelve 4 puntos (0–1) o null.
function rcDetectar(im){
  const cv = SCAN.aCanvas(im, 420), W = cv.width, H = cv.height, n = W * H;
  if (W < 40 || H < 40) return null;
  const d = cv.getContext('2d').getImageData(0, 0, W, H).data;
  // suavizado 5×5 (dos pasadas de caja) para que la textura del papel no cuente como borde
  let ch = [0, 1, 2].map(c => { const a = new Float32Array(n); for (let i = 0; i < n; i++) a[i] = d[i * 4 + c]; return a; });
  const caja = (a, r) => { const t = new Float32Array(n), o = new Float32Array(n);
    for (let y = 0; y < H; y++){ let s = 0, c = 0; for (let x = -r; x < W; x++){ if (x + r < W){ s += a[y * W + x + r]; c++; } if (x - r - 1 >= 0){ s -= a[y * W + x - r - 1]; c--; } if (x >= 0) t[y * W + x] = s / c; } }
    for (let x = 0; x < W; x++){ let s = 0, c = 0; for (let y = -r; y < H; y++){ if (y + r < H){ s += t[(y + r) * W + x]; c++; } if (y - r - 1 >= 0){ s -= t[(y - r - 1) * W + x]; c--; } if (y >= 0) o[y * W + x] = s / c; } }
    return o; };
  ch = ch.map(a => caja(caja(a, 1), 1));
  // color del fondo: mediana de una franja en las orillas
  const b = Math.max(2, Math.round(Math.min(W, H) * 0.035)), muestra = [[], [], []];
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++){
    if (x >= b && x < W - b && y >= b && y < H - b) continue;
    if ((x + y) % 2) continue; const i = y * W + x; muestra[0].push(ch[0][i]); muestra[1].push(ch[1][i]); muestra[2].push(ch[2][i]); }
  const med = muestra.map(m => { m.sort((p, q) => p - q); return m[m.length >> 1] || 0; });
  // distancia de cada píxel al color del fondo (más peso a la luminosidad)
  const dist = new Uint8Array(n), hist = new Array(256).fill(0);
  const L = (r, g, bb) => r * 0.3 + g * 0.59 + bb * 0.11, Lm = L(...med);
  for (let i = 0; i < n; i++){
    const r = ch[0][i] - med[0], g = ch[1][i] - med[1], bb = ch[2][i] - med[2], l = L(ch[0][i], ch[1][i], ch[2][i]) - Lm;
    const v = Math.min(255, Math.round(Math.sqrt(r * r + g * g + bb * bb) * 0.7 + Math.abs(l) * 0.6)); dist[i] = v; hist[v]++; }
  // umbral de Otsu sobre la distancia (con un mínimo, para que el ruido del fondo no cuente)
  let sum = 0; for (let i = 0; i < 256; i++) sum += i * hist[i];
  let sB = 0, wB = 0, best = 0, t = 30;
  for (let i = 0; i < 256; i++){ wB += hist[i]; if (!wB) continue; const wF = n - wB; if (!wF) break; sB += i * hist[i];
    const mB = sB / wB, mF = (sum - sB) / wF, v = wB * wF * (mB - mF) ** 2; if (v > best){ best = v; t = i; } }
  // el umbral no pasa de lo que se distingue del ruido de las orillas (un documento claro sobre papel blanco se diferencia poco)
  const bd = []; for (let y = 0; y < H; y++) for (let x = 0; x < W; x++){ if (x >= b && x < W - b && y >= b && y < H - b) continue; bd.push(dist[y * W + x]); }
  bd.sort((p, q) => p - q); const ruido = bd[Math.floor(bd.length * 0.95)] || 0;
  t = Math.max(12, Math.min(t, ruido + 10));
  let m = new Uint8Array(n); for (let i = 0; i < n; i++) m[i] = dist[i] > t ? 1 : 0;
  // cierre (dilatar y erosionar): une las partes del documento que se parecen al fondo
  const morf = (a, r, dil) => { const t2 = new Uint8Array(n), o = new Uint8Array(n);
    for (let y = 0; y < H; y++) for (let x = 0; x < W; x++){ let v = dil ? 0 : 1; for (let k = -r; k <= r && (dil ? !v : v); k++){ const xx = x + k; if (xx < 0 || xx >= W){ if (!dil) v = 0; continue; } v = a[y * W + xx]; } t2[y * W + x] = v; }
    for (let y = 0; y < H; y++) for (let x = 0; x < W; x++){ let v = dil ? 0 : 1; for (let k = -r; k <= r && (dil ? !v : v); k++){ const yy = y + k; if (yy < 0 || yy >= H){ if (!dil) v = 0; continue; } v = t2[yy * W + x]; } o[y * W + x] = v; }
    return o; };
  const r = Math.max(2, Math.round(Math.min(W, H) / 70));
  m = morf(morf(m, r, true), r, false);
  // componente más grande; las esquinas son los extremos de x+y y x−y
  const lab = new Int32Array(n).fill(-1), pila = new Int32Array(n); let mejor = null;
  for (let i = 0; i < n; i++){
    if (!m[i] || lab[i] !== -1) continue;
    let top = 0, area = 0, borde = 0; pila[top++] = i; lab[i] = i;
    let a = [Infinity, 0], bb = [-Infinity, 0], c = [-Infinity, 0], e = [Infinity, 0];
    while (top){ const p = pila[--top], x = p % W, y = (p / W) | 0; area++;
      if (x === 0 || y === 0 || x === W - 1 || y === H - 1) borde++;
      if (x + y < a[0]) a = [x + y, p]; if (x - y > bb[0]) bb = [x - y, p]; if (x + y > c[0]) c = [x + y, p]; if (x - y < e[0]) e = [x - y, p];
      if (x > 0 && m[p - 1] && lab[p - 1] === -1){ lab[p - 1] = i; pila[top++] = p - 1; }
      if (x < W - 1 && m[p + 1] && lab[p + 1] === -1){ lab[p + 1] = i; pila[top++] = p + 1; }
      if (y > 0 && m[p - W] && lab[p - W] === -1){ lab[p - W] = i; pila[top++] = p - W; }
      if (y < H - 1 && m[p + W] && lab[p + W] === -1){ lab[p + W] = i; pila[top++] = p + W; } }
    // lo que toca mucho las orillas es fondo (otra hoja, la mesa), no el documento
    const pen = borde > (W + H) * 0.25 ? 0.3 : 1;
    if (!mejor || area * pen > mejor.peso) mejor = { area, peso:area * pen, pts:[a[1], bb[1], c[1], e[1]] };
  }
  if (!mejor || mejor.area < n * 0.03) return null;
  const q = mejor.pts.map(p => [(p % W) / W, ((p / W) | 0) / H]);
  // que el cuadro de las esquinas se parezca a la figura encontrada (si no, no es un documento)
  const areaQ = Math.abs(q.reduce((s, p, i) => { const o = q[(i + 1) % 4]; return s + p[0] * o[1] - o[0] * p[1]; }, 0)) / 2;
  if (areaQ < 0.03 || areaQ > 0.97 || mejor.area / n / areaQ < 0.6 || mejor.area / n / areaQ > 1.4) return null;
  const cx = q.reduce((s2, p) => s2 + p[0], 0) / 4, cy = q.reduce((s2, p) => s2 + p[1], 0) / 4;
  return q.map(([x, y]) => [x + (cx - x) * 0.008, y + (cy - y) * 0.008]);   // un poco hacia adentro para no dejar orilla de la mesa
}
// Esquinas sugeridas: primero lo que se distingue del fondo; si no, la hoja clara (escáner del contrato); si no, casi toda la foto
function rcSugerir(im){
  try { const p = rcDetectar(im); if (p) return p; } catch(e){}
  try { const p = SCAN.detectar(im), a = Math.abs((p[1][0] - p[0][0]) * (p[3][1] - p[0][1])); if (a < 0.9) return p; } catch(e){}
  return [[0.04, 0.04], [0.96, 0.04], [0.96, 0.96], [0.04, 0.96]];
}
// Gira una imagen (o lienzo) en múltiplos de 90° (sentido del reloj)
function rcGirar(im, rot){
  const w = im.naturalWidth || im.width, h = im.naturalHeight || im.height, t = rot === 90 || rot === 270;
  const cv = document.createElement('canvas'); cv.width = t ? h : w; cv.height = t ? w : h;
  const g = cv.getContext('2d'); g.translate(cv.width / 2, cv.height / 2); g.rotate(rot * Math.PI / 180); g.drawImage(im, -w / 2, -h / 2); return cv;
}
// Mueve las esquinas al girar la foto: siguen en las mismas orillas del documento y en orden (arriba-izq, arriba-der, abajo-der, abajo-izq)
const rcGirarPts = (pts, der) => der ? [pts[3], pts[0], pts[1], pts[2]].map(([x, y]) => [1 - y, x]) : [pts[1], pts[2], pts[3], pts[0]].map(([x, y]) => [y, 1 - x]);

async function docPreparar(file, op = {}){
  if (!rcEsImagen(file)) return file;
  if (typeof SCAN === 'undefined') return file;
  let im; try { im = await cargarImg(file); } catch(e){ return file; }   // formato que el navegador no abre (p. ej. HEIC en PC): se sube tal cual
  const r = await rcEditor(im, op);
  if (!r) return null;
  if (r.sinCambios) return file;
  const base = String(file.name || 'documento').replace(/\.\w+$/, '');
  const f = new File([r.blob], base + '.jpg', { type:'image/jpeg' });
  f._rcEstado = r.estado; f._rcOrig = op.orig || file;
  return f;
}
// Para volver a ajustar un archivo que ya pasó por el editor: parte de la foto original con lo que se había elegido
function docReajustar(file, op = {}){
  if (file && file._rcOrig) return docPreparar(file._rcOrig, { ...op, estado:file._rcEstado, orig:file._rcOrig });
  return docPreparar(file, op);
}

function rcEditor(im, op = {}){
  return new Promise(resolve => {
    const e0 = op.estado || {};
    let rot = e0.rot || 0, filtro = e0.filtro || 'orig', listo = false;
    let src = rot ? rcGirar(im, rot) : im;
    let pts = e0.pts ? e0.pts.map(p => [...p]) : rcSugerir(im);
    let base = SCAN.aCanvas(src, 1400);
    const v = document.createElement('div'); v.className = 'rc-wrap'; v.setAttribute('role', 'dialog'); v.setAttribute('aria-modal', 'true');
    v.innerHTML = `<div class="rc-bar">
        <button type="button" class="rc-ib" data-x aria-label="Cancelar">${RC_SVG.x}</button>
        <div class="rc-tt"><b>Recortar documento</b><span>${esc(op.titulo || 'Ajuste las esquinas y gire si hace falta')}</span></div>
        <button type="button" class="rc-listo" data-ok>${RC_SVG.ok}<span>Listo</span></button>
      </div>
      <div class="rc-cuerpo">
        <div class="rc-esc"><canvas aria-label="Foto del documento: arrastre los puntos azules a las esquinas"></canvas></div>
        <div class="rc-lado">
          <div class="rc-ayuda">Arrastre los puntos azules a las esquinas del documento. Lo oscuro se recorta.</div>
          <div class="rc-herr">
            <button type="button" data-g="izq">${RC_SVG.izq}<span>Girar a la izquierda</span></button>
            <button type="button" data-g="der">${RC_SVG.der}<span>Girar a la derecha</span></button>
            <button type="button" data-auto>${RC_SVG.auto}<span>Buscar el documento</span></button>
            <button type="button" data-todo>${RC_SVG.todo}<span>Toda la foto</span></button>
          </div>
          <div class="rc-sec">Acabado</div>
          <div class="rc-fil">
            <button type="button" data-f="orig">Original</button><button type="button" data-f="doc">Mejorado</button><button type="button" data-f="bn">Blanco y negro</button>
          </div>
          <div class="rc-sec rc-solo-pc">Así quedará</div>
          <div class="rc-prev rc-solo-pc"><canvas></canvas></div>
          <button type="button" class="rc-tal" data-tal>Usar la foto así, sin recortar</button>
        </div>
      </div>`;
    document.body.appendChild(v); history.pushState({ dlg:1 }, ''); v._hist = true; S.dlgs = (S.dlgs || []).concat(v);
    const cv = v.querySelector('.rc-esc canvas'), esc2 = v.querySelector('.rc-esc'), g = cv.getContext('2d'), pv = v.querySelector('.rc-prev canvas');
    let cw = 0, ch = 0, act = -1, lado = -1, desde = null, ultimo = null, tPrev = null;
    const dpr = () => Math.min(2, window.devicePixelRatio || 1);
    const medir = () => {
      const r = esc2.getBoundingClientRect(), mw = Math.max(120, r.width - 36), mh = Math.max(120, r.height - 36);
      const k = Math.min(mw / base.width, mh / base.height);
      cw = Math.round(base.width * k); ch = Math.round(base.height * k);
      cv.style.width = cw + 'px'; cv.style.height = ch + 'px'; cv.width = Math.round(cw * dpr()); cv.height = Math.round(ch * dpr());
      dibujar();
    };
    const P = () => pts.map(([x, y]) => [x * cw, y * ch]);
    const medios = Q => Q.map((p, i) => { const o = Q[(i + 1) % 4]; return [(p[0] + o[0]) / 2, (p[1] + o[1]) / 2]; });
    function dibujar(){
      const k = dpr(); g.setTransform(k, 0, 0, k, 0, 0);
      g.clearRect(0, 0, cw, ch); g.drawImage(base, 0, 0, cw, ch);
      const Q = P();
      g.fillStyle = 'rgba(8,12,20,.62)'; g.beginPath(); g.rect(0, 0, cw, ch); g.moveTo(...Q[0]); Q.slice(1).reverse().forEach(p => g.lineTo(...p)); g.closePath(); g.fill('evenodd');
      g.strokeStyle = '#fff'; g.lineWidth = 4; g.beginPath(); g.moveTo(...Q[0]); Q.slice(1).forEach(p => g.lineTo(...p)); g.closePath(); g.stroke();
      g.strokeStyle = '#1877F2'; g.lineWidth = 2; g.stroke();
      medios(Q).forEach(([x, y], i) => { const hz = i % 2 === 0; g.fillStyle = '#fff'; g.strokeStyle = '#1877F2'; g.lineWidth = 2;
        g.beginPath(); if (g.roundRect) g.roundRect(x - (hz ? 14 : 4), y - (hz ? 4 : 14), hz ? 28 : 8, hz ? 8 : 28, 4); else g.rect(x - (hz ? 14 : 4), y - (hz ? 4 : 14), hz ? 28 : 8, hz ? 8 : 28); g.fill(); g.stroke(); });
      Q.forEach(([x, y], i) => { g.beginPath(); g.arc(x, y, act === i ? 14 : 11, 0, 7); g.fillStyle = 'rgba(24,119,242,.9)'; g.fill(); g.lineWidth = 3; g.strokeStyle = '#fff'; g.stroke(); });
      // lupa mientras se arrastra una esquina (en el teléfono el dedo tapa el punto)
      if (act >= 0){
        const [x, y] = Q[act], R = 58, z = 2.6, izq = x > cw / 2, lx = izq ? R + 10 : cw - R - 10, ly = R + 10;
        g.save(); g.beginPath(); g.arc(lx, ly, R, 0, 7); g.closePath(); g.fillStyle = '#000'; g.fill(); g.clip();
        const sx = x / cw * base.width, sy = y / ch * base.height, sr = R / z / cw * base.width;
        g.drawImage(base, sx - sr, sy - sr, sr * 2, sr * 2, lx - R, ly - R, R * 2, R * 2);
        g.strokeStyle = '#1877F2'; g.lineWidth = 1.5; g.beginPath(); g.moveTo(lx - 10, ly); g.lineTo(lx + 10, ly); g.moveTo(lx, ly - 10); g.lineTo(lx, ly + 10); g.stroke(); g.restore();
        g.beginPath(); g.arc(lx, ly, R, 0, 7); g.lineWidth = 3; g.strokeStyle = '#fff'; g.stroke();
      }
    }
    // vista previa (computadora): el recorte real con el acabado, a tamaño chico
    const previa = () => { if (!pv.offsetParent) return; clearTimeout(tPrev); tPrev = setTimeout(() => {
      try { const out = SCAN.procesar(SCAN.aCanvas(src, 900), pts, filtro, 520);
        pv.width = out.width; pv.height = out.height; pv.getContext('2d').drawImage(out, 0, 0); } catch(e){} }, 60); };
    const marcar = () => v.querySelectorAll('[data-f]').forEach(b => b.classList.toggle('on', b.dataset.f === filtro));
    const pos = e => { const r = cv.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
    const ajustar = p => [Math.min(1, Math.max(0, p[0])), Math.min(1, Math.max(0, p[1]))];
    cv.onpointerdown = e => {
      const [x, y] = pos(e), Q = P(), M = medios(Q), alc = e.pointerType === 'mouse' ? 18 : 30;
      let md = alc; act = -1; lado = -1;
      Q.forEach((p, i) => { const d = Math.hypot(p[0] - x, p[1] - y); if (d < md){ md = d; act = i; } });
      if (act < 0){ md = alc; M.forEach((p, i) => { const d = Math.hypot(p[0] - x, p[1] - y); if (d < md){ md = d; lado = i; } }); }
      if (act < 0 && lado < 0) return;
      e.preventDefault(); cv.setPointerCapture(e.pointerId); desde = [x, y]; ultimo = pts.map(p => [...p]); dibujar();
    };
    cv.onpointermove = e => {
      if (act < 0 && lado < 0){ const [x, y] = pos(e), Q = P(), alc = e.pointerType === 'mouse' ? 18 : 30;
        cv.style.cursor = Q.concat(medios(Q)).some(p => Math.hypot(p[0] - x, p[1] - y) < alc) ? 'grab' : 'default'; return; }
      const [x, y] = pos(e), dx = (x - desde[0]) / cw, dy = (y - desde[1]) / ch;
      if (act >= 0) pts[act] = ajustar([ultimo[act][0] + dx, ultimo[act][1] + dy]);
      else { const a = lado, b2 = (lado + 1) % 4; pts[a] = ajustar([ultimo[a][0] + dx, ultimo[a][1] + dy]); pts[b2] = ajustar([ultimo[b2][0] + dx, ultimo[b2][1] + dy]); }
      dibujar();
    };
    cv.onpointerup = cv.onpointercancel = () => { if (act >= 0 || lado >= 0){ act = -1; lado = -1; dibujar(); previa(); } };
    const girar = der => { rot = (rot + (der ? 90 : 270)) % 360; src = rot ? rcGirar(im, rot) : im; base = SCAN.aCanvas(src, 1400); pts = rcGirarPts(pts, der); medir(); previa(); };
    v.querySelector('[data-g="izq"]').onclick = () => girar(false);
    v.querySelector('[data-g="der"]').onclick = () => girar(true);
    v.querySelector('[data-auto]').onclick = () => { pts = rcSugerir(src); dibujar(); previa(); };
    v.querySelector('[data-todo]').onclick = () => { pts = RC_TODO(); dibujar(); previa(); };
    v.querySelectorAll('[data-f]').forEach(b => b.onclick = () => { filtro = b.dataset.f; marcar(); previa(); });
    const salir = val => { if (listo) return; listo = true; window.removeEventListener('resize', medir); document.removeEventListener('keydown', tecla, true); cerrarDialogo(v); resolve(val); };
    const tecla = e => { if (!v.isConnected) return; if (e.key === 'Escape'){ e.stopPropagation(); e.preventDefault(); salir(null); } };
    document.addEventListener('keydown', tecla, true);
    v.querySelector('[data-x]').onclick = () => salir(null);
    v.querySelector('[data-tal]').onclick = () => salir({ sinCambios:true });
    v.querySelector('[data-ok]').onclick = async e => {
      const b = e.currentTarget; b.disabled = true; b.querySelector('span').textContent = 'Preparando…';
      await new Promise(r => setTimeout(r, 30));
      try {
        const todo = pts.every((p, i) => Math.abs(p[0] - RC_TODO()[i][0]) < 0.002 && Math.abs(p[1] - RC_TODO()[i][1]) < 0.002);
        const out = todo && filtro === 'orig' ? SCAN.aCanvas(src, 2000) : SCAN.procesar(src, pts, filtro, 2000);
        const blob = await new Promise((ok, ko) => out.toBlob(x => x ? ok(x) : ko(new Error('No se pudo preparar la imagen')), 'image/jpeg', 0.9));
        salir({ blob, estado:{ rot, pts:pts.map(p => [...p]), filtro } });
      } catch(err){ b.disabled = false; b.querySelector('span').textContent = 'Listo'; toast(errMsg(err), true); }
    };
    // si se cierra con el botón «atrás» del teléfono
    const obs = new MutationObserver(() => { if (!v.isConnected){ obs.disconnect(); if (!listo){ listo = true; window.removeEventListener('resize', medir); document.removeEventListener('keydown', tecla, true); resolve(null); } } });
    obs.observe(document.body, { childList:true });
    window.addEventListener('resize', medir);
    marcar(); requestAnimationFrame(() => { medir(); previa(); });
  });
}
