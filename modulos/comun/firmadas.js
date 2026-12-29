// Fotos y archivos de WhatsApp (bucket privado wa-media) con enlace temporal (29-dic-2026, pedido de Somar).
// Supabase da enlaces que vencen a la hora. Antes la app guardaba el enlace para siempre y, pasada la hora,
// las fotos de los comprobantes en Pagos por postear (y en los chats) salían como ícono roto. Ahora:
// - firmarWa() pide enlace nuevo para lo que no tiene o ya está por vencer (se renueva a los 50 min),
// - si una foto no carga, se pide un enlace nuevo y se vuelve a intentar (hasta 2 veces),
// - al tocar una foto o archivo vencido, primero se renueva y luego se abre el visor,
// - al volver a la pestaña del navegador se renuevan los que están en pantalla.
// CBW.urls, CBB.urls y WA.urls apuntan a FIRMA.wa (ruta → enlace).
const FIRMA = { wa:{}, exp:{}, cola:new Set(), t:null, esperan:[] };
const firmaViva = p => !!(p && FIRMA.wa[p] && (FIRMA.exp[p] || 0) > Date.now());
async function firmarWa(rutas, forzar){
  const faltan = [...new Set((rutas || []).filter(p => p && (forzar || !firmaViva(p))))];
  for (let i = 0; i < faltan.length; i += 100){
    try {
      const { data } = await sb.storage.from('wa-media').createSignedUrls(faltan.slice(i, i + 100), 3600);
      (data || []).forEach(d => { if (d.signedUrl && d.path){ FIRMA.wa[d.path] = d.signedUrl; FIRMA.exp[d.path] = Date.now() + 50 * 60e3; } });
    } catch(e){}
  }
}
// Pone el enlace vigente en las fotos y enlaces que ya están en pantalla
function firmaAplicar(root){
  (root || document).querySelectorAll('[data-wa]').forEach(el => {
    const u = FIRMA.wa[el.dataset.wa]; if (!u) return;
    if (el.tagName === 'IMG'){ if (el.getAttribute('src') !== u) el.src = u; }
    if (el.hasAttribute('data-visor')) el.dataset.visor = u;
    if (el.tagName === 'A') el.href = u;
  });
}
// Varias fotos que fallan a la vez se renuevan en una sola petición
function firmaRenovar(p){
  FIRMA.cola.add(p);
  return new Promise(ok => {
    FIRMA.esperan.push(ok);
    clearTimeout(FIRMA.t);
    FIRMA.t = setTimeout(async () => {
      const r = [...FIRMA.cola], es = FIRMA.esperan; FIRMA.cola = new Set(); FIRMA.esperan = [];
      await firmarWa(r, true); firmaAplicar(); es.forEach(f => f());
    }, 60);
  });
}
// Foto que no carga: enlace nuevo y otro intento; si sigue sin cargar, queda el ícono de archivo
document.addEventListener('error', async e => {
  const img = e.target; if (!(img instanceof HTMLImageElement) || !img.dataset.wa) return;
  const falla = () => {
    const s = document.createElement('span'); s.className = 'wa-falla'; s.title = 'No se pudo cargar la foto';
    s.style.cssText = 'display:flex;align-items:center;justify-content:center;width:100%;height:100%;color:var(--muted,#888)';
    s.innerHTML = typeof ico === 'function' ? ico('file') : '';
    if (img.isConnected) img.replaceWith(s);
  };
  const n = +(img.dataset.waIntento || 0), antes = img.getAttribute('src');
  if (n >= 2) return falla();
  img.dataset.waIntento = n + 1;
  await firmaRenovar(img.dataset.wa);
  if (img.getAttribute('src') === antes) falla();
}, true);
// Tocar una foto o archivo vencido: se renueva antes de abrir el visor (que lee data-visor al tocar)
window.addEventListener('click', async e => {
  const a = e.target.closest && e.target.closest('[data-visor][data-wa]'); if (!a) return;
  const g = a.dataset.visorGrupo, todos = g ? [...document.querySelectorAll(`[data-wa][data-visor-grupo="${CSS.escape(g)}"]`)] : [a];
  const vencidos = todos.map(x => x.dataset.wa).filter(p => !firmaViva(p));
  if (!vencidos.length) return;
  e.preventDefault(); e.stopPropagation();
  await firmarWa(vencidos, true); firmaAplicar();
  if (firmaViva(a.dataset.wa)) a.click();
}, true);
// Al volver a la pestaña después de un rato
document.addEventListener('visibilitychange', async () => {
  if (document.hidden) return;
  const r = [...document.querySelectorAll('[data-wa]')].map(x => x.dataset.wa).filter(p => !firmaViva(p));
  if (r.length){ await firmarWa(r, true); firmaAplicar(); }
});
