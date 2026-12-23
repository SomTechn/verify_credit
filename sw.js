// VerifiCrédito · service worker: permite abrir la app sin señal.
// Los datos (Supabase) NO pasan por aquí: la app los guarda en el teléfono y envía los cambios al volver la conexión.
const V = 'verificredito-v8';
const CDN = /^(cdn\.jsdelivr\.net|cdnjs\.cloudflare\.com|fonts\.googleapis\.com|fonts\.gstatic\.com|unpkg\.com)$/;

self.addEventListener('install', e => {
  e.waitUntil(caches.open(V).then(c => c.addAll(['./', './index.html', './manifest.json', './icon-192.png', './icon-512.png', './badge-96.png', 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2']).catch(() => {})));
  self.skipWaiting();
});
self.addEventListener('activate', e => {
  e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== V).map(k => caches.delete(k)))).then(() => self.clients.claim()));
});
const conLimite = (p, ms) => Promise.race([p, new Promise((_, ko) => setTimeout(() => ko(new Error('timeout')), ms))]);

self.addEventListener('fetch', e => {
  const r = e.request;
  if (r.method !== 'GET') return;
  const u = new URL(r.url);
  if (u.hostname.endsWith('supabase.co') || u.hostname.endsWith('supabase.in')) return;   // datos en vivo
  if (u.pathname.endsWith('/panel.html')) return;   // Panel de gestión (archivo aparte): no se guarda como si fuera la app
  if (u.searchParams.has('vc')) return;   // revisión de versión nueva: siempre directo a la red
  if (u.pathname.includes('/tutoriales/')) return;   // videos: directo a la red (se piden por partes y no se guardan)
  // Rendimiento etapa 1 (23-dic-2026): archivos propios con número de versión (?v=, los módulos): se usan de la copia
  // guardada sin esperar a la red y se revisan por detrás; si cambiaron, la próxima vez ya sale el nuevo.
  if (r.mode !== 'navigate' && u.origin === location.origin && u.searchParams.has('v')){
    e.respondWith(caches.open(V).then(c => c.match(r).then(hit => {
      const red = fetch(r).then(res => {
        if (res.ok){ c.put(r, res.clone());
          c.keys().then(ks => ks.forEach(k => { const x = new URL(k.url); if (x.pathname === u.pathname && x.search !== u.search) c.delete(k); })); }   // borra versiones viejas
        return res; }).catch(() => hit || Response.error());
      if (hit){ e.waitUntil(red.catch(() => {})); return hit; }
      return red;
    })));
    return;
  }
  // La app (index.html y archivos propios): red primero, con límite de 3 s; si falla, la copia guardada
  if (r.mode === 'navigate' || u.origin === location.origin){
    // la app siempre se revalida con el servidor (no usa la copia vieja del navegador)
    const req = r.mode === 'navigate' ? new Request(r.url, { cache: 'no-cache', credentials: 'same-origin' }) : r;
    e.respondWith(conLimite(fetch(req), 3000).then(res => {
      if (res.ok) { const cp = res.clone(); caches.open(V).then(c => c.put(r.mode === 'navigate' ? './index.html' : r, cp)); }
      return res;
    }).catch(() => caches.match(r.mode === 'navigate' ? './index.html' : r).then(x => x || caches.match('./index.html'))));
    return;
  }
  // Librerías y tipografías: copia guardada primero y se actualiza en segundo plano
  if (CDN.test(u.hostname)){
    e.respondWith(caches.open(V).then(c => c.match(r).then(hit => {
      const red = fetch(r).then(res => { if (res.ok || res.type === 'opaque') c.put(r, res.clone()); return res; }).catch(() => hit);
      return hit || red;
    })));
    return;
  }
  // Mapas (OpenStreetMap): guarda las zonas ya vistas
  if (u.hostname.endsWith('tile.openstreetmap.org')){
    e.respondWith(caches.open(V + '-mapa').then(c => c.match(r).then(hit => hit || fetch(r).then(res => { c.put(r, res.clone()); return res; }).catch(() => hit))));
  }
});

// Notificaciones push: llegan aunque la app esté cerrada
self.addEventListener('push', e => {
  let d = {}; try { d = e.data ? e.data.json() : {}; } catch(_) { d = { body: e.data ? e.data.text() : '' }; }
  // icon = logo a color; badge = silueta blanca para la barra de estado de Android
  const url = f => new URL(f, self.registration.scope).href;
  // Con la app abierta: se le pasa el aviso para que suene la caja y lo lea en voz alta (aquí no se puede reproducir sonido)
  const apple = /iPhone|iPad|iPod|Macintosh/.test(self.navigator.userAgent) && !/Chrome|Edg|Firefox/.test(self.navigator.userAgent);
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(cs => {
    cs.forEach(c => c.postMessage({ aviso: { title: d.title || 'VerifyCredit', body: d.body || '', id: d.id || null, k: d.k || null, voz: d.voz != null ? d.voz : null, ts: Date.now() } }));
    // si la app está en pantalla, el aviso ya se ve y suena dentro de ella (Safari exige mostrarlo siempre)
    if (!apple && cs.some(c => c.visibilityState === 'visible' && c.focused)) return;
    const callado = /^wasr-/.test(d.k || '');   // chats con 30 min sin respuesta: llega sin sonido
    return self.registration.showNotification(d.title || 'VerifyCredit', {
      body: d.body || '', tag: d.tag || 'vc', renotify: !callado, silent: callado, icon: url('icon-192.png'), badge: url('badge-96.png'), data: { id: d.id || null, k: d.k || null } });
  }));
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  const id = e.notification.data && e.notification.data.id;
  const k = e.notification.data && e.notification.data.k;
  const prom = typeof k === 'string' && /^(prom|wag|waal|wasr)-/.test(k);   // promesa de pago o aviso del WhatsApp de crédito: lo abre la app
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(cs => {
    const c = cs.find(x => x.focused) || cs[0];
    if (c){ if (prom) c.postMessage({ abrirK: k }); else if (id) c.postMessage({ abrir: id }); return c.focus(); }
    return self.clients.openWindow('./' + (prom ? '?k=' + encodeURIComponent(k) : id ? '?sol=' + id : ''));
  }));
});
