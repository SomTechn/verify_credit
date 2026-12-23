// DEMO para capturas de la bandeja de WhatsApp de cobro: datos de ejemplo, sin servidor. No es parte de la app. Nunca fusionar.
(function(){
  const V = new URLSearchParams(location.search).get('v') || 'chat';
  const G = { id:'g1', nombre:'Carla Mejía', rol:'gestor', activo:true, roles_extra:[] };
  const P = '7d4ae74e', hace = m => new Date(Date.now() - m * 60e3).toISOString();
  const recibo = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="360" height="420" viewBox="0 0 360 420"><rect width="360" height="420" fill="#fff"/><rect width="360" height="64" fill="#c8102e"/><text x="20" y="40" font-family="Arial" font-size="21" fill="#fff" font-weight="bold">Transferencia exitosa</text>${[['Banco','BAC Credomatic'],['Fecha','23/12/2026 10:42'],['Monto','L 1,850.00'],['Origen','Jose Luis Martinez Paz'],['Referencia','784512309']].map(([a,b],i)=>`<text x="20" y="${108+i*56}" font-family="Arial" font-size="14" fill="#6b7280">${a}</text><text x="20" y="${130+i*56}" font-family="Arial" font-size="18" fill="#111827" font-weight="bold">${b}</text>`).join('')}<text x="20" y="400" font-family="Arial" font-size="12" fill="#9ca3af">Imagen de ejemplo</text></svg>`);
  const ls = [
    { proyecto:P, tel:'50498112034', numero:'9999-0001', autor:'cliente', tipo:'image', texto:'', en:hace(6), nombre_wa:'Jose Luis', clave:'JOSE LUIS MARTINEZ PAZ', nombre:'JOSE LUIS MARTINEZ PAZ', cliente_en:hace(6), no_leidos:2, comprobantes:1 },
    { proyecto:P, tel:'50497334410', numero:'9999-0001', autor:'cliente', tipo:'text', texto:'Buenas tardes, el viernes le hago el pago completo', en:hace(38), nombre_wa:'Mafer Reyes', clave:'MARIA FERNANDA REYES CRUZ', nombre:'MARIA FERNANDA REYES CRUZ', cliente_en:hace(38), no_leidos:1, comprobantes:0 },
    { proyecto:P, tel:'50433015566', numero:'9999-0001', autor:'cliente', tipo:'text', texto:'Hola, ¿me pueden dar mi saldo? Soy hermana de Rosa Cáceres', en:hace(95), nombre_wa:'Lesly C.', clave:null, nombre:null, cliente_en:hace(95), no_leidos:1, comprobantes:0 },
    { proyecto:P, tel:'50495807712', numero:'9999-0001', autor:'asesor', tipo:'text', texto:'Con gusto don Carlos, quedamos para el sábado entonces.', en:hace(180), nombre_wa:'Carlos Sosa', clave:'CARLOS ALBERTO SOSA MEJIA', nombre:'CARLOS ALBERTO SOSA MEJIA', cliente_en:hace(200), no_leidos:0, comprobantes:0 },
    { proyecto:P, tel:'50489904411', numero:'9999-0001', autor:'cliente', tipo:'text', texto:'Ok gracias', en:hace(60 * 27), nombre_wa:'Kenia', clave:'KENIA PATRICIA LOPEZ', nombre:'KENIA PATRICIA LOPEZ', cliente_en:hace(60 * 27), no_leidos:0, comprobantes:0 },
    { proyecto:P, tel:'50431227788', numero:'9999-0001', autor:'asesor', tipo:'text', texto:'Buen día, le saluda Carla de Más Pisto.', en:hace(60 * 50), nombre_wa:null, clave:null, nombre:null, cliente_en:hace(60 * 52), no_leidos:0, comprobantes:0 },
  ];
  const hilo = { tel:'50498112034', proyecto:P, clave:'JOSE LUIS MARTINEZ PAZ', nombre:'JOSE LUIS MARTINEZ PAZ', nombre_wa:'Jose Luis', numero:'9999-0001', msjs:[
    { id:1, autor:'asesor', tipo:'text', texto:'Hola José Luis, le saluda Carla de Más Pisto. Le recordamos que su cuota del 15/12/2026 está pendiente, con un saldo de L 1,850.00. ¿Nos confirma cuándo realizará su pago? Muchas gracias.', enviado_en:hace(180), enviado_por:G.id },
    { id:2, autor:'cliente', tipo:'text', texto:'Buenas, sí hoy le transfiero', enviado_en:hace(150) },
    { id:3, autor:'asesor', tipo:'text', texto:'Perfecto, quedo pendiente. Me manda la foto del comprobante por favor.', enviado_en:hace(148), enviado_por:G.id },
    { id:4, autor:'cliente', tipo:'text', texto:'Listo ya se lo mandé', enviado_en:hace(7) },
    { id:5, autor:'cliente', tipo:'image', texto:'', media_path:'r.jpg', media_mime:'image/jpeg', media_estado:'guardada', enviado_en:hace(6) } ] };
  const tablas = { perfiles:[G], carteras:[{ id:1, nombre:'Telefónica 1' }], parametros:[], feriados:[], empleados:[], solicitudes:[], eventos:[], config_app:[] };
  const cadena = t => { let rows = (tablas[t] || []).slice(), uno = false;
    const px = new Proxy(function(){}, { get(_, k){
      if (k === 'then') return (a, b) => Promise.resolve(uno ? { data:rows[0] || null, error:null } : { data:rows, error:null }).then(a, b);
      if (k === 'maybeSingle' || k === 'single') return () => { uno = true; return px; };
      return () => px; } }); return px; };
  sb.from = t => cadena(t);
  sb.storage = { from: () => ({ createSignedUrls: async r => ({ data:r.map(path => ({ path, signedUrl:recibo })) }), createSignedUrl: async () => ({ data:{ signedUrl:'' } }) }) };
  sb.rpc = async fn => ({ data:{ cobro_wa_numero:'9999-0001', cobro_wa_bandeja:ls, cobro_wa_hilo:hilo }[fn] ?? [], error:null });
  sb.functions = { invoke: async () => ({ data:{}, error:null }) };
  sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; } });
  init = async function(){
    S.user = { id:G.id }; S.me = G;
    $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
    $('#whoName').textContent = G.nombre; $('#whoRol').textContent = rolTxt(G);
    try { await Promise.all([cargarPerfiles(), cargarParams(), cargarCarteras()]); } catch(e){ console.error(e); }
    S.sols = []; S.evs = {}; S.solFull = Date.now();
    CBW.num = '9999-0001';
    S.tab = 'cobrowa'; pintarTabs(); await pintar();
    if (V === 'chat') cbbAbrir(P + '|50498112034');
    window.__listo = true;
  };
  setTimeout(() => init(), 50);
})();
