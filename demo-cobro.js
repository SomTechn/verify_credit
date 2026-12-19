// DEMO para capturas de Pagos por postear: datos de ejemplo, sin servidor. No es parte de la app. Nunca fusionar.
(function(){
  const V = new URLSearchParams(location.search).get('v') || 'lista';
  const hoy = hoyHN(), ayer = cbMas(hoy, -1);
  const G = { id:'g1', nombre:'Carla Mejía', rol:'gestor', activo:true, roles_extra:[] };
  const recibo = (titulo, filas, color) => 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="360" height="480" viewBox="0 0 360 480">
    <rect width="360" height="480" fill="#fff"/><rect width="360" height="70" fill="${color}"/>
    <text x="20" y="44" font-family="Arial" font-size="22" fill="#fff" font-weight="bold">${titulo}</text>
    ${filas.map(([a, b], i) => `<text x="20" y="${120 + i * 52}" font-family="Arial" font-size="14" fill="#6b7280">${a}</text><text x="20" y="${142 + i * 52}" font-family="Arial" font-size="18" fill="#111827" font-weight="bold">${b}</text>`).join('')}
    <text x="20" y="455" font-family="Arial" font-size="12" fill="#9ca3af">Imagen de ejemplo</text></svg>`);
  const fotos = {
    'a.jpg': recibo('Transferencia exitosa', [['Banco', 'BAC Credomatic'], ['Fecha', '18/12/2026 10:42'], ['Monto', 'L 1,850.00'], ['Origen', 'Jose Luis Martinez Paz'], ['Referencia', '784512309'], ['Concepto', 'Pago cuota']], '#c8102e'),
    'b.jpg': recibo('Comprobante de depósito', [['Banco', 'Banco Atlántida'], ['Fecha', '18/12/2026'], ['Monto', 'L 2,400.00'], ['Depositante', 'Maria F. Reyes'], ['Autorización', 'A-55120'], ['Agencia', 'Choloma Centro']], '#1d4f91'),
    'c.jpg': recibo('Transferencia', [['Banco', 'Ficohsa'], ['Fecha', '17/12/2026 16:05'], ['Monto', 'No se ve'], ['Origen', 'Carlos A. Sosa'], ['Referencia', '00912345'], ['', '']], '#0b7a3b'),
  };
  const cl = (k, nombre, tel, q, p, extra = {}) => ({ k, nombre, cartera_id:1, tel, q, p, g:null, ...extra });
  const raw = {
    yo:G.id, todos:false, mias:[1], carteras:[{ id:1, nombre:'Telefónica 1' }], gestores:[{ id:G.id, nombre:G.nombre, carteras:[1] }],
    fecha_cuotas:hoy, fecha_prestamos:hoy, params:{}, resultados:[], prom_hoy:[], actividad:[],
    clientes:[
      cl('JOSE LUIS MARTINEZ PAZ', 'JOSE LUIS MARTINEZ PAZ', '9811-2034', [[cbMas(hoy, -18), 'INSOLUTO QUINCENAL', 850, 1000, 1850, 1000, 850, true, 0, 501]], [['INSOLUTO QUINCENAL', '2026-09-20', 10000, 7400, 1850, '15 y 30', 0, 501, 101]]),
      cl('MARIA FERNANDA REYES CRUZ', 'MARIA FERNANDA REYES CRUZ', '9733-4410', [[cbMas(hoy, -33), 'NIVELADO QUINCENAL', 1250, 900, 2150, 900, 1250, true, 200, null], [cbMas(hoy, -18), 'NIVELADO QUINCENAL', 1250, 900, 2150, 900, 1250, true, 200, null]], [['NIVELADO QUINCENAL', '2026-06-25', 15000, 3750, 4300, '15 y 30', 400, null, null]]),
      cl('CARLOS ALBERTO SOSA MEJIA', 'CARLOS ALBERTO SOSA MEJIA', '9580-7712', [[cbMas(hoy, -10), 'NIVELADO QUINCENAL', 500, 560, 1060, 560, 500, true, 0, null]], [['NIVELADO QUINCENAL', '2026-09-05', 8000, 6500, 1060, '15 y 30', 0, null, null]]),
    ],
  };
  const comp = [
    { id:3, mensaje_id:9003, clave:'JOSE LUIS MARTINEZ PAZ', nombre:'JOSE LUIS MARTINEZ PAZ', banco:'BAC', fecha:hoy, monto:1850, depositante:'Jose Luis Martinez Paz', referencia:'784512309', notas:null, duplicado_de:null, estado:'pendiente', tel:'98112034', media_path:'a.jpg', media_mime:'image/jpeg', recibido:new Date(Date.now() - 25 * 60e3).toISOString() },
    { id:2, mensaje_id:9002, clave:'MARIA FERNANDA REYES CRUZ', nombre:'MARIA FERNANDA REYES CRUZ', banco:'Banco Atlántida', fecha:hoy, monto:2400, depositante:'Maria F. Reyes', referencia:'A-55120', notas:null, duplicado_de:null, estado:'pendiente', tel:'97334410', media_path:'b.jpg', media_mime:'image/jpeg', recibido:new Date(Date.now() - 95 * 60e3).toISOString() },
    { id:1, mensaje_id:9001, clave:'CARLOS ALBERTO SOSA MEJIA', nombre:'CARLOS ALBERTO SOSA MEJIA', banco:'Ficohsa', fecha:ayer, monto:null, depositante:'Carlos A. Sosa', referencia:'00912345', notas:'La foto está cortada: no se ve el monto.', duplicado_de:null, estado:'pendiente', tel:'95807712', media_path:'c.jpg', media_mime:'image/jpeg', recibido:new Date(Date.now() - 20 * 3600e3).toISOString() },
    { id:0, mensaje_id:9000, clave:null, nombre:'Ana Pérez', banco:'BAC', fecha:ayer, monto:900, depositante:'Ana Pérez', referencia:'55120001', notas:null, duplicado_de:null, estado:'descartado', motivo:'Es de otro préstamo, ya pagado', cerrado_nombre:'Carla Mejía', tel:'99887766', media_path:'a.jpg', media_mime:'image/jpeg', recibido:new Date(Date.now() - 26 * 3600e3).toISOString() },
  ];
  const tablas = { perfiles:[G], carteras:[{ id:1, nombre:'Telefónica 1' }], parametros:[], feriados:[], empleados:[], solicitudes:[], eventos:[], config_app:[] };
  const cadena = t => { let rows = (tablas[t] || []).slice(), uno = false;
    const px = new Proxy(function(){}, { get(_, k){
      if (k === 'then') return (a, b) => Promise.resolve(uno ? { data:rows[0] || null, error:null } : { data:rows, error:null }).then(a, b);
      if (k === 'maybeSingle' || k === 'single') return () => { uno = true; return px; };
      return () => px; } }); return px; };
  sb.from = t => cadena(t);
  sb.storage = { from: () => ({ createSignedUrls: async r => ({ data:r.map(path => ({ path, signedUrl:fotos[path] || '' })) }), createSignedUrl: async () => ({ data:{ signedUrl:'' } }) }) };
  sb.rpc = async (fn, a) => {
    const chat = { tel:'98112034', tels:['98112034'], foto:null, propio:true, numero:'9999-0001', telefono:'50498112034', msjs:[
      { id:8990, autor:'asesor', tipo:'text', texto:'Buen día José Luis, le saluda Carla de Más Pisto. Le recordamos que su cuota está pendiente, con un saldo de L 1,850.00.', enviado_en:new Date(Date.now() - 3 * 3600e3).toISOString(), enviado_por:G.id },
      { id:8991, autor:'cliente', tipo:'text', texto:'Buenos días, ya le transfiero', enviado_en:new Date(Date.now() - 40 * 60e3).toISOString() },
      { id:9003, autor:'cliente', tipo:'image', texto:'', media_path:'a.jpg', media_mime:'image/jpeg', media_estado:'guardada', enviado_en:new Date(Date.now() - 25 * 60e3).toISOString() }] };
    const d = { cobro_wa_chat:chat, cobro_wa_numero:'9999-0001', cobro_comprobantes_lista:comp, cobro_historial:[], cobro_meta_diaria:null, cobro_extra:{} }[fn];
    return { data:d === undefined ? [] : d, error:null };
  };
  sb.functions = { invoke: async () => ({ data:{}, error:null }) };
  sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; } });
  const esperar = ms => new Promise(r => setTimeout(r, ms));
  init = async function(){
    S.user = { id:G.id }; S.me = G;
    $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
    $('#whoName').textContent = G.nombre; $('#whoRol').textContent = rolTxt(G);
    try { await Promise.all([cargarPerfiles(), cargarParams(), cargarCarteras()]); } catch(e){ console.error(e); }
    S.sols = []; S.evs = {}; S.solFull = Date.now();
    CB.d = raw; CB.x = {}; CB.cargado = true; CB.at = Date.now() + 864e5; cbResSync(); cbPrep();
    CBW.num = '9999-0001'; CBW.comp = comp; Object.assign(CBW.urls, fotos);
    S.tab = 'cobro'; pintarTabs(); await pintar(); await esperar(600);
    if (V === 'postear'){ await cbwPostear(3); await esperar(1500);
      const w = document.querySelector('.cb-vista'); const f = w?.querySelector('.cb-form'); if (f) f.scrollIntoView({ block:'start' }); }
    else document.querySelector('.cbw-pp')?.scrollIntoView({ block:'start' });
    window.__listo = true;
  };
  setTimeout(() => init(), 50);
})();
