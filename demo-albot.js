// DEMO para capturas del botón «Al bot»: datos de ejemplo, sin servidor. No es parte de la app. No publicar.
(function(){
  const P = new URLSearchParams(location.search), VISTA = P.get('vista') || 'antes';
  const iso = ms => new Date(ms).toISOString(), m = x => iso(Date.now() - x * 60e3);
  const AD = { id:'ad', nombre:'Administrador (ejemplo)', rol:'admin', activo:true, ver_whatsapp:true, roles_extra:[], email:'admin@ejemplo.hn' };
  const AS = { id:'as', nombre:'Asistente (ejemplo)', rol:'asistente', activo:true, ver_whatsapp:true, roles_extra:[], email:'asistente@ejemplo.hn' };
  const yo = AD, perfiles = [AD, AS];
  const T = '50490000001';
  const convs = [
    { telefono:T, nombre:'Cliente de ejemplo', ultimo_texto: VISTA === 'despues' ? 'Para ayudarle con su préstamo…' : 'Información para préstamo', ultimo_autor: VISTA === 'despues' ? 'bot' : 'cliente', ultimo_en:m(VISTA === 'despues' ? 0 : 70), no_leidos:0, atendido_por:null, etapa:null, perfil:{} },
    { telefono:'50490000002', nombre:'Otro cliente (ejemplo)', ultimo_texto:'Buenas tardes', ultimo_autor:'cliente', ultimo_en:m(90), no_leidos:1, atendido_por:null, etapa:null, perfil:{} },
    { telefono:'50490000003', nombre:'Prospecto (ejemplo)', ultimo_texto:'Gracias', ultimo_autor:'asesor', ultimo_en:m(200), no_leidos:0, atendido_por:'as', etapa:null, perfil:{} },
  ];
  const SALUDO = '¡Hola! 👋 Gracias por escribirnos. Soy el asistente virtual de Más Pisto.\n\nPara ayudarle con su préstamo, por favor respóndanos estas preguntas:\n1. ¿Cuál es su nombre completo?\n2. ¿En qué empresa trabaja y en qué puesto?\n3. ¿En qué colonia y ciudad vive?\n4. ¿Cuánto recibe y cada cuánto le pagan (semanal, quincenal o mensual)?\n5. ¿Recibe su pago por transferencia o en efectivo?';
  const ms = { [T]:[['cliente','Hla',72],['cliente','Informacion para préstamo',70], ...(VISTA === 'despues' ? [['bot', SALUDO, 0]] : [])],
    '50490000002':[['cliente','Buenas tardes',90]], '50490000003':[['cliente','Hola',220],['asesor','Gracias',200,'as']] };
  let idn = 1; const wa_mensajes = Object.entries(ms).flatMap(([t, l]) => l.map(([a, x, mins, por]) => ({ id:idn++, telefono:t, autor:a, tipo:'text', texto:x, enviado_en:m(mins), enviado_por:por || null })));
  const bot_control = [{ id:1, modo:'horario', fuera:true, horario:{1:[['08:15','16:30']],2:[['08:15','16:30']],3:[['08:15','16:30']],4:[['08:15','16:30']],5:[['08:15','16:30']],6:[['08:15','12:00']],7:[]} }];
  const parametros = [['ingreso_minimo',13000]].map(([clave, valor]) => ({ clave, valor }));
  const tablas = { perfiles, parametros, feriados:[], empleados:[], solicitudes:[], eventos:[], config_app:[], carteras:[], wa_conversaciones:convs, wa_mensajes, bot_leads:[], lugares:[], empresas:[], bot_control };
  const cadena = t => { let rows = (tablas[t] || []).slice(), uno = false;
    const px = new Proxy(function(){}, { get(_, k){
      if (k === 'then') return (a, b) => Promise.resolve(uno ? { data:rows[0] || null, error:null } : { data:rows, error:null }).then(a, b);
      if (k === 'eq') return (c, v) => { rows = rows.filter(r => r[c] == null || String(r[c]) === String(v)); return px; };
      if (k === 'maybeSingle' || k === 'single') return () => { uno = true; return px; };
      return () => px; } }); return px; };
  sb.from = t => cadena(t);
  sb.rpc = async () => ({ data:null, error:null });
  sb.functions.invoke = async () => ({ data:{ ok:true }, error:null });
  sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; }, send: async () => 'ok' });
  const esperar = x => new Promise(r => setTimeout(r, x));
  init = async function(){
    S.user = { id:yo.id }; S.me = yo;
    $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
    $('#whoName').textContent = yo.nombre; $('#whoRol').textContent = rolTxt(yo);
    await Promise.all([cargarPerfiles(), cargarParams(), cargarCarteras()]); S.sols = []; S.evs = {}; S.solFull = Date.now();
    try { await pbCargar(); } catch(e){}
    await waCargar(); await botCargar();
    S.tab = 'whatsapp'; pintarTabs(); await pintar(); await esperar(400);
    await waAbrir(T); await esperar(400);
  };
  setTimeout(() => init(), 50);
})();
