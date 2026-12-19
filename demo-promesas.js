// DEMO para capturas: promesas de pago a futuro fuera de "Sin gestionar hoy". Datos de ejemplo, sin servidor. Nunca fusionar.
(function(){
  const Q = new URLSearchParams(location.search), V = Q.get('v') || 'sinhoy', ANTES = Q.get('antes') === '1';
  const hoy = hoyHN();
  const G = { id:'g1', nombre:'Carla Mejía', rol:'gestor', activo:true, roles_extra:[] };
  const en = h => new Date(Date.now() - h * 3600e3).toISOString();
  const cuota = (dias, monto, int) => [cbMas(hoy, -dias), 'NIVELADO QUINCENAL', monto - int, int, monto, int, monto - int, true, 0, null];
  const prest = (monto, bal, cuota) => ['NIVELADO QUINCENAL', '2026-08-15', monto, bal, cuota, '15 y 30', 0, null, null];
  const cl = (k, tel, dias, monto, int, extra = {}) => ({ k, nombre:k, cartera_id:1, tel, q:[cuota(dias, monto, int)], p:[prest(monto * 8, monto * 5, monto)], g:null, ...extra });
  const g = (hoyG, h, r) => ({ n:3, hoy:hoyG, en:en(h), r, canal:'llamada', com:'', autor:G.nombre });
  const pr = (dias, monto) => ({ id:Math.round(Math.random() * 1e6), fecha:cbMas(hoy, dias), hora:'10:00', monto, pagado:0, en:en(20) });
  const raw = {
    yo:G.id, todos:false, mias:[1], carteras:[{ id:1, nombre:'Telefónica 1' }], gestores:[{ id:G.id, nombre:G.nombre, carteras:[1] }],
    fecha_cuotas:hoy, fecha_prestamos:hoy, params:{}, resultados:[], prom_hoy:[], actividad:[],
    clientes:[
      cl('JOSE LUIS MARTINEZ PAZ', '9811-2034', 18, 1850, 1000, { g:g(false, 22, 'promesa'), pr:pr(3, 1850) }),
      cl('MARIA FERNANDA REYES CRUZ', '9733-4410', 33, 2150, 900, { g:g(false, 30, 'promesa'), pr:pr(5, 2150) }),
      cl('CARLOS ALBERTO SOSA MEJIA', '9580-7712', 10, 1060, 560, { g:g(false, 26, 'promesa'), pr:pr(0, 1060) }),
      cl('ANA LUCIA PEREZ ORELLANA', '9902-1188', 25, 1400, 700, { g:g(false, 50, 'no_contesta') }),
      cl('KEVIN ADONIS RIVERA LOPEZ', '9455-3021', 40, 2600, 1300, { g:null }),
      cl('SANDRA MARIBEL CASTRO DIAZ', '9677-0442', 15, 980, 480, { g:g(true, 2, 'no_contesta') }),
      cl('LUIS FERNANDO BONILLA ARITA', '9310-5567', 8, 1200, 600, { g:g(false, 28, 'promesa'), pr:pr(7, 1200) }),
    ],
  };
  const tablas = { perfiles:[G], carteras:[{ id:1, nombre:'Telefónica 1' }], parametros:[], feriados:[], empleados:[], solicitudes:[], eventos:[], config_app:[] };
  const cadena = t => { let rows = (tablas[t] || []).slice(), uno = false;
    const px = new Proxy(function(){}, { get(_, k){
      if (k === 'then') return (a, b) => Promise.resolve(uno ? { data:rows[0] || null, error:null } : { data:rows, error:null }).then(a, b);
      if (k === 'maybeSingle' || k === 'single') return () => { uno = true; return px; };
      return () => px; } }); return px; };
  sb.from = t => cadena(t);
  sb.storage = { from: () => ({ createSignedUrls: async r => ({ data:[] }), createSignedUrl: async () => ({ data:{ signedUrl:'' } }) }) };
  sb.rpc = async () => ({ data:[], error:null });
  sb.functions = { invoke: async () => ({ data:{}, error:null }) };
  sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; } });
  // ?antes=1 muestra cómo se veía antes del cambio (la promesa a futuro no se tomaba en cuenta)
  if (ANTES){ const prep = cbPrep; cbPrep = function(){ prep(); for (const c of CB.d.clientes || []) c.prFut = false; }; }
  init = async function(){
    S.user = { id:G.id }; S.me = G;
    $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
    $('#whoName').textContent = G.nombre; $('#whoRol').textContent = rolTxt(G);
    try { await Promise.all([cargarPerfiles(), cargarParams(), cargarCarteras()]); } catch(e){ console.error(e); }
    S.sols = []; S.evs = {}; S.solFull = Date.now();
    CB.d = raw; CB.x = {}; CB.cargado = true; CB.at = Date.now() + 864e5; try { cbResSync(); } catch(e){} cbPrep();
    CB.f.v = V; S.tab = 'cobro'; pintarTabs(); await pintar();
    await new Promise(r => setTimeout(r, 400)); document.querySelector('.nv-vs')?.scrollIntoView({ block:'start' }); window.scrollBy(0, -12);
    window.__listo = true;
  };
  setTimeout(() => init(), 50);
})();
