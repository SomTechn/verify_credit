// DEMO para capturas: avisos de la bandeja de WhatsApp de crédito. Datos de ejemplo, sin servidor. Nunca fusionar.
// ?m=lista | sinresp | avisar | enviado | cobro | cobrodlg
(function(){
  const M = new URLSearchParams(location.search).get('m') || 'lista';
  const hoy = hoyHN();
  const a = (h, m) => { const d = new Date(hoy + 'T00:00:00-06:00'); d.setHours(d.getHours() + h); d.setMinutes(d.getMinutes() + m); return d.toISOString(); };
  // Sábado: horario de 8:30 a 12:00. Las horas de la demo caen en la mañana para que cuente la espera.
  const ADM = { id:'u-adm', nombre:'Somar Ramos', rol:'admin', activo:true, ver_whatsapp:true, roles_extra:[], carteras:[] };
  const ASI = { id:'u-asi', nombre:'Annie Mendoza', rol:'asistente', activo:true, ver_whatsapp:true, roles_extra:[], carteras:[] };
  const GES = { id:'u-ges', nombre:'Carla Mejía', rol:'gestor', activo:true, ver_whatsapp:false, roles_extra:[], carteras:[1] };
  const YO = M.startsWith('cobro') ? GES : ADM;
  const ahora = new Date(); const fin = new Date(hoy + 'T12:00:00-06:00');
  const base = ahora > fin ? fin : ahora;   // "ahora" para la demo: el mediodía si ya cerró la oficina
  const antes = min => new Date(base.getTime() - min * 60000).toISOString();
  Date.now = (n => () => base.getTime())(Date.now);
  const _D = Date; window.Date = class extends _D { constructor(...x){ x.length ? super(...x) : super(base.getTime()); } static now(){ return base.getTime(); } };
  const convs = [
    { telefono:'50499991111', nombre:'Mafer', nombre_cliente:'', ultimo_texto:'quien me puede ayudar, el cobrador me amenazó de muerte', ultimo_autor:'cliente', ultimo_en:antes(12), no_leidos:2, etapa:'asesora', atendido_por:ASI.id, sin_resp_desde:antes(14) },
    { telefono:'50498761234', nombre:'Kevin', nombre_cliente:'', ultimo_texto:'Buenas, ¿qué requisitos piden?', ultimo_autor:'cliente', ultimo_en:antes(41), no_leidos:1, etapa:'filtro', atendido_por:null, sin_resp_desde:antes(41) },
    { telefono:'50497773333', nombre:'Jose', nombre_cliente:'', ultimo_texto:'Le paso la queja al área correspondiente', ultimo_autor:'asesor', ultimo_en:antes(70), no_leidos:0, etapa:'asesora', atendido_por:ADM.id },
    { telefono:'50495552222', nombre:'Carlos', nombre_cliente:'', ultimo_texto:'Quiero pagar mi cuota, mi gestor no me contesta', ultimo_autor:'cliente', ultimo_en:antes(6), no_leidos:1, etapa:'asesora', atendido_por:ADM.id, sin_resp_desde:antes(6) },
    { telefono:'50496664444', nombre:'Dania', nombre_cliente:'Dania Pineda', ultimo_texto:'Gracias, mañana le mando los comprobantes', ultimo_autor:'cliente', ultimo_en:antes(95), no_leidos:0, etapa:'filtro', atendido_por:ASI.id, sin_resp_desde:antes(95) },
    { telefono:'50493338888', nombre:'Luis', nombre_cliente:'', ultimo_texto:'Le envío la lista de requisitos', ultimo_autor:'asesor', ultimo_en:antes(130), no_leidos:0, etapa:'filtro', atendido_por:ASI.id },
  ];
  let mid = 100; const msg = (tel, autor, texto, min, por) => ({ id:++mid, telefono:tel, autor, tipo:'text', texto, enviado_en:antes(min), enviado_por:por || null });
  const msjs = [
    msg('50499991111', 'cliente', 'Buenas tardes, soy clienta', 30), msg('50499991111', 'cliente', 'estuve enferma y por eso me atrasé, ya había abonado', 29),
    msg('50499991111', 'asesor', 'Buenas tardes, con gusto. Para temas de su préstamo hable con su gestor', 20, ASI.id),
    msg('50499991111', 'cliente', 'le dije que no podía y me amenazó de muerte a mí y a mi familia si no pagaba antes de las 3', 14),
    msg('50499991111', 'cliente', 'quien me puede ayudar, el cobrador me amenazó de muerte', 12),
    msg('50498761234', 'cliente', 'Buenas, ¿qué requisitos piden?', 41),
    msg('50495552222', 'cliente', 'Buenos días', 8), msg('50495552222', 'cliente', 'Quiero pagar mi cuota, mi gestor no me contesta', 6),
    msg('50497773333', 'cliente', 'pero parece que anda de mal humor el muchacho de cobros', 80), msg('50497773333', 'asesor', 'Le paso la queja al área correspondiente', 70, ADM.id),
  ];
  const avisos = [
    { id:1, telefono:'50499991111', tipo:'amenaza', texto:'le dije que no podía y me amenazó de muerte a mí y a mi familia si no pagaba antes de las 3', mensaje_id:104, cliente_nombre:'MARIA FERNANDA REYES CRUZ', para:[ADM.id], creado_en:antes(14) },
    { id:2, telefono:'50497773333', tipo:'queja', texto:'pero parece que anda de mal humor el muchacho de cobros', mensaje_id:109, cliente_nombre:'JOSE LUIS MARTINEZ PAZ', para:[ADM.id], creado_en:antes(80) },
  ];
  if (M === 'enviado') avisos.push({ id:3, telefono:'50495552222', tipo:'gestor', motivo:'Quiere pagar', nota:'Quiere pagar L 1,060 hoy en la tarde', cliente_nombre:'CARLOS ALBERTO SOSA MEJIA', cartera_id:1, para:[GES.id], creado_por:ADM.id, creado_en:antes(3) });
  const clientes = [{ tel8:'99991111', cliente_id:1, nombre:'MARIA FERNANDA REYES CRUZ' }, { tel8:'97773333', cliente_id:2, nombre:'JOSE LUIS MARTINEZ PAZ' }, { tel8:'95552222', cliente_id:3, nombre:'CARLOS ALBERTO SOSA MEJIA' }];
  const tablas = { perfiles:[ADM, ASI, GES], carteras:[{ id:1, nombre:'Telefónica 1' }], parametros:[], feriados:[], empleados:[], solicitudes:[], eventos:[], config_app:[],
    wa_conversaciones:convs, wa_mensajes:msjs, wa_avisos:avisos, wa_empleados:[], bot_leads:[], wa_respuestas:[], bot_control:[{ id:1, modo:'apagado' }] };
  const cadena = t => { let rows = (tablas[t] || []).slice(), uno = false;
    const px = new Proxy(function(){}, { get(_, k){
      if (k === 'then') return (ok, ko) => Promise.resolve(uno ? { data:rows[0] || null, error:null } : { data:rows, error:null }).then(ok, ko);
      if (k === 'maybeSingle' || k === 'single') return () => { uno = true; return px; };
      if (k === 'eq') return (c, v) => { rows = rows.filter(r => r[c] === undefined || r[c] === v); return px; };
      return () => px; } }); return px; };
  sb.from = t => cadena(t);
  sb.storage = { from: () => ({ createSignedUrls: async () => ({ data:[] }), createSignedUrl: async () => ({ data:{ signedUrl:'' } }) }) };
  const R = {
    wa_clientes_de: () => clientes,
    wa_gestor_de: () => ({ cliente_id:3, cliente:'CARLOS ALBERTO SOSA MEJIA', cartera_id:1, cartera:'Telefónica 1', gestores:[{ id:GES.id, nombre:GES.nombre }], atencion:[{ id:ADM.id, nombre:ADM.nombre }], atencion_config:false }),
    wa_avisos_mios: () => [
      { id:3, telefono:'50495552222', tipo:'gestor', motivo:'Quiere pagar', nota:'Quiere pagar L 1,060 hoy en la tarde', cliente:'CARLOS ALBERTO SOSA MEJIA', cartera_id:1, creado_en:antes(3), por:ADM.nombre },
      { id:4, telefono:'50494441010', tipo:'gestor', motivo:'Pide su saldo o la cuenta para pagar', nota:null, cliente:'ANA LUCIA PEREZ ORELLANA', cartera_id:1, creado_en:antes(55), por:ASI.nombre }],
    wa_seg_lista: () => ({}), wa_seg_auto_activo: () => false, wa_tip_lista: () => ({}),
  };
  sb.rpc = async (fn, args) => ({ data:R[fn] ? R[fn](args) : [], error:null });
  sb.functions = { invoke: async () => ({ data:{}, error:null }) };
  sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; }, send(){} });
  const cuota = (dias, monto, int) => [cbMas(hoy, -dias), 'NIVELADO QUINCENAL', monto - int, int, monto, int, monto - int, true, 0, null];
  const prest = (monto, bal, c) => ['NIVELADO QUINCENAL', '2026-08-15', monto, bal, c, '15 y 30', 0, null, null];
  const cl = (k, tel, dias, monto, int) => ({ k, nombre:k, cartera_id:1, tel, q:[cuota(dias, monto, int)], p:[prest(monto * 8, monto * 5, monto)], g:null });
  const raw = { yo:GES.id, todos:false, mias:[1], carteras:[{ id:1, nombre:'Telefónica 1' }], gestores:[{ id:GES.id, nombre:GES.nombre, carteras:[1] }],
    fecha_cuotas:hoy, fecha_prestamos:hoy, params:{}, resultados:[], prom_hoy:[], actividad:[],
    clientes:[cl('CARLOS ALBERTO SOSA MEJIA', '9555-2222', 10, 1060, 560), cl('ANA LUCIA PEREZ ORELLANA', '9444-1010', 25, 1400, 700), cl('KEVIN ADONIS RIVERA LOPEZ', '9455-3021', 40, 2600, 1300), cl('SANDRA MARIBEL CASTRO DIAZ', '9677-0442', 15, 980, 480)] };
  // El navegador de las capturas está en otra zona horaria: las horas se muestran en la de Honduras
  ['toLocaleString','toLocaleTimeString','toLocaleDateString'].forEach(f => { const o = _D.prototype[f]; _D.prototype[f] = function(l, op){ return o.call(this, l || 'es-HN', Object.assign({ timeZone:'America/Tegucigalpa' }, op || {})); }; });
  const espera = ms => new Promise(r => setTimeout(r, ms));
  init = async function(){
    S.user = { id:YO.id }; S.me = YO;
    $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
    $('#whoName').textContent = YO.nombre; $('#whoRol').textContent = rolTxt(YO);
    try { await Promise.all([cargarPerfiles(), cargarParams(), cargarCarteras()]); } catch(e){ console.error(e); }
    S.sols = []; S.evs = {}; S.solFull = Date.now();
    if (M.startsWith('cobro')){
      CB.d = raw; CB.x = {}; CB.cargado = true; CB.at = Date.now() + 864e5; try { cbResSync(); } catch(e){} cbPrep();
      S.tab = 'cobro'; pintarTabs(); await pintar(); await espera(600); await pintar();
      if (M === 'cobrodlg') { await espera(300); document.querySelector('[data-wavmios]')?.click(); }
      window.__listo = true; return;
    }
    S.tab = 'whatsapp'; pintarTabs(); await waCargar();
    WA.filtro = M === 'sinresp' ? 'sinresp' : 'todos';
    pintar(); await espera(300);
    const tel = M === 'sinresp' ? '50498761234' : M === 'avisar' || M === 'enviado' ? '50495552222' : '50499991111';
    await waAbrir(tel); await espera(400);
    if (M === 'avisar'){
      document.querySelector('[data-wavav]')?.click(); await espera(500);
      document.querySelector('[data-wavm="Quiere pagar"]')?.click();
      const n = document.querySelector('#wavNota'); if (n) n.value = 'Quiere pagar L 1,060 hoy en la tarde';
    }
    window.__listo = true;
  };
  setTimeout(() => init(), 50);
})();
