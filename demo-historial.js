// DEMO para capturas del historial diario (Cobro y Panel). Datos de ejemplo, sin servidor. Nunca fusionar.
(function(){
  const Q = new URLSearchParams(location.search), VER = Q.get('ver') || 'total';
  const TZ_ = 'America/Tegucigalpa', hoy = new Date().toLocaleDateString('en-CA', { timeZone:TZ_ });
  const ini = (() => { const d = new Date(hoy + 'T12:00'); if (d.getDate() < 9) d.setMonth(d.getMonth() - 1); d.setDate(9); return d.toLocaleDateString('en-CA'); })();
  const dias = []; for (let d = new Date(ini + 'T12:00'); d.toLocaleDateString('en-CA') <= hoy; d.setDate(d.getDate() + 1)) dias.push(d.toLocaleDateString('en-CA'));
  const CARS = [[2, 'Gestión Telefónica', 541000], [3, 'Gestión Presencial', 469600], [4, 'Gestión Telefónica #2', 612300], [6, 'Mora Temprana', 3640], [7, 'Tipo B', 600], [15, 'Zona 2 - Recuperación', 27600], [18, 'Mora Alta', 1800]];
  const GES = [['g1', 'Carla Mejía', [2, 6, 7]], ['g2', 'Daniel Flores', [3, 15, 18]], ['g3', 'Andrea Paz', [4]]];
  const actualiza = { 0:[2, 3, 4, 6, 7], 3:[2, 3, 4], 6:[2, 3, 4, 6, 7, 15, 18], 7:[2, 4], 9:[2, 3, 4], 10:[2, 3, 4] };
  let meta = Object.fromEntries(CARS.map(c => [c[0], { m:c[2], f:ini }]));
  const rows = dias.map((f, i) => {
    if (actualiza[i]) for (const id of actualiza[i]) meta[id] = { m:Math.round(meta[id].m * (1 + (Math.sin(i * 3 + id) * 0.012 + (id === 3 && i === 6 ? -0.055 : 0) + (id === 2 && i === 10 ? 0.07 : 0))) * 100) / 100, f };
    const carteras = CARS.filter(c => i >= 6 || ![15, 18].includes(c[0])).map(c => ({ id:c[0], nombre:c[1], meta:meta[c[0]].m, fecha:meta[c[0]].f }));
    const mc = carteras.reduce((a, c) => a + c.meta, 0), avance = (i + 1) / 31, mf = Math.round(mc * avance * (0.88 + 0.02 * Math.cos(i)) * 100) / 100;
    const lg = [0.97, 0.91, 0.88, 0.93, 0.95, 0.9, 0.86, 0.92, 0.96, 0.94, 0.95][i % 11], int = i < 1 ? null : Math.round(mf * lg * 100) / 100;
    const gestores = GES.map(([id, nombre, cs], k) => { const mcg = carteras.filter(c => cs.includes(c.id)).reduce((a, c) => a + c.meta, 0), mg = Math.round(mcg * avance * 0.9 * 100) / 100;
      return { id, nombre, meta:mg, meta_cierre:mcg, intereses:int == null ? null : Math.round(mg * (lg + [0.12, -0.05, -0.07][k]) * 100) / 100, mora:int == null ? null : 3000 + 900 * i * (k + 1), fecha:int == null ? null : f }; });
    const co = { meta_fecha:mf, meta_cierre:Math.round(mc * 100) / 100, intereses:int, mora:int == null ? null : 2500 * i, cobrado_fecha:int == null ? null : f, logro:int == null ? null : lg * 100, logro_cierre:int == null ? null : int / mc * 100, score:int == null ? null : Math.min(100, lg * 100), carteras, gestores };
    const dow = new Date(f + 'T12:00').getDay(), dm = dow === 0 ? 0 : dow === 6 ? 50000 : 145000, dc = dm ? Math.round(dm * [0.62, 0.41, 0.83, 0.55, 1.08, 0.37, 0.71][i % 7]) : 0;
    return { fecha:f, credito:{ dia_colocado:dc, dia_meta:dm }, cobros:co, origen:f === hoy ? 'en_vivo' : 'cierre' };
  });
  let ac = 0, am = 0; for (const r of rows){ ac += r.credito.dia_colocado; am += r.credito.dia_meta; r.credito.colocado = ac; r.credito.meta_fecha = am; r.credito.logro = am ? ac / am * 100 : null; r.credito.score = r.credito.logro == null ? null : Math.min(100, r.credito.logro) * 0.8 + 0.2 * 37; }
  rows.forEach((r, i) => { r.admin = i < 4 ? null : { rentabilidad:0.4 * (i - 3) + 0.3, esperada:10 * (i + 1) / 31, score:Math.min(100, (0.4 * (i - 3) + 0.3) / (10 * (i + 1) / 31) * 100) };
    const s = [r.credito.score, r.cobros.score, r.admin && r.admin.score].filter(v => v != null); r.global = s.length ? s.reduce((a, v) => a + v, 0) / s.length : null; });
  // Traslados de ejemplo entre carteras
  const TR = { 3:[[7, 'Tipo B', 18, 'Mora Alta', 3, 25000, null]], 7:[[3, 'Gestión Presencial', 2, 'Gestión Telefónica', 21, 159660, 33131], [3, 'Gestión Presencial', 4, 'Gestión Telefónica #2', 5, 70078, 13423], [4, 'Gestión Telefónica #2', 6, 'Mora Temprana', 4, 41277, 7607], [2, 'Gestión Telefónica', 3, 'Gestión Presencial', 1, 5833, 980]], 10:[[4, 'Gestión Telefónica #2', 2, 'Gestión Telefónica', 4, 40601, 8610]] };
  rows.forEach((r, i) => { r.cobros.traslados = (TR[i] || []).map(([de, dn, a, an, n, cap, meta]) => ({ de, de_nombre:dn, a, a_nombre:an, n, capital:cap, meta, n_meta:meta == null ? 0 : n })); });
  // Los primeros días del ciclo, como los que se arman al publicar
  rows.slice(0, 3).forEach(r => { if (r.origen !== 'en_vivo') r.origen = 'reconstruido'; });
  const lista = rows.slice().reverse();
  if (typeof PANEL_VER !== 'undefined'){
    // ---------- Panel de gestión ----------
    sb.rpc = async fn => fn === 'panel_historial' ? { data:lista, error:null } : { data:null, error:null };
    refrescar = async () => {}; revisarVersion = async () => {};
    setTimeout(() => {
      P.me = { nombre:'Somar', rol:'admin' }; $('#uNombre').textContent = 'Somar'; $('#uRol').textContent = 'Administrador';
      P.ciclo = cicloKey(hoyHN()); P.tab = 'historial';
      $('#selCiclo').innerHTML = listaCiclos().map(c => `<option value="${c.k}" ${c.k === P.ciclo ? 'selected' : ''}>${c.t}</option>`).join('');
      const u = rows[rows.length - 1];
      P.vistas = { cr:{ score:u.credito.score }, co:{ score:u.cobros.score }, ad:{ score:u.admin && u.admin.score }, res:{ html:'' }, glob:u.global };
      vista('vPanel'); render(); $('#liveTxt').textContent = 'En vivo';
      setTimeout(() => { window.__listo = true; }, 500);
    }, 400);
  } else {
    // ---------- Cobro: Historial de la meta ----------
    const A = { id:'a1', nombre:'Somar', rol:'admin', activo:true, roles_extra:[] };
    sb.rpc = async fn => fn === 'cobro_meta_historial' ? { data:lista.map(r => ({ fecha:r.fecha, origen:r.origen, cobros:r.cobros })), error:null } : { data:[], error:null };
    sb.from = () => { const px = new Proxy(function(){}, { get(_, k){ if (k === 'then') return (a, b) => Promise.resolve({ data:[], error:null }).then(a, b); return () => px; } }); return px; };
    sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; } });
    init = async function(){
      S.user = { id:A.id }; S.me = A; $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
      await cbMetaHistDlg();
      if (VER !== 'total'){ const b = document.querySelector(`.cbh-ch [data-v="${VER}"]`); if (b){ b.click(); b.scrollIntoView({ inline:'center', block:'nearest' }); } }
      setTimeout(() => { window.__listo = true; }, 500);
    };
    setTimeout(() => init(), 50);
  }
})();
