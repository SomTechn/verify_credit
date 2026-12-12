// DEMO para capturas: datos de ejemplo, sin servidor. No es parte de la app.
(function(){
  const P = new URLSearchParams(location.search), ROLQ = P.get('rol') || 'asistente', VISTA = P.get('vista') || 'filtro';
  const iso = ms => new Date(ms).toISOString(), m = x => iso(Date.now() - x * 60e3);
  const AS = { id:'as', nombre:'Asistente (ejemplo)', rol:'asistente', activo:true, ver_whatsapp:true, roles_extra:[], email:'asistente@ejemplo.hn' };
  const TS = { id:'ts', nombre:'Asesora (ejemplo)', rol:'asesor', activo:true, ver_whatsapp:true, roles_extra:[], email:'asesora@ejemplo.hn' };
  const AD = { id:'ad', nombre:'Administrador (ejemplo)', rol:'admin', activo:true, ver_whatsapp:true, roles_extra:[], email:'admin@ejemplo.hn' };
  const yo = { asistente:AS, asesor:TS, admin:AD }[ROLQ];
  const perfiles = [AS, TS, AD, { id:'v1', nombre:'Verificador (ejemplo)', rol:'verificador', activo:true, roles_extra:[] }];
  const pasado = VISTA === 'asesora';
  const convs = [
    { telefono:'50498112034', nombre:'Karla Mejía', ultimo_texto:'Trabajo en Gildan desde hace 2 años', ultimo_autor:'cliente', ultimo_en:m(3), no_leidos:1, atendido_por:null, etapa:null,
      perfil: VISTA === 'completo' ? { empresa:'Gildan Activewear', puesto:'Operaria', antiguedad:'2 años', salario:7800, frecuencia:'Quincenal', ciudad:'Choloma', sector:'López Arellano', nota:'Puede mandar los comprobantes hoy en la tarde' } : {} },
    { telefono:'50497334410', nombre:'José Antonio Reyes', ultimo_texto:'Sí, me pagan cada quincena', ultimo_autor:'cliente', ultimo_en:m(25), no_leidos:0, atendido_por: pasado ? 'ts' : 'as',
      etapa: pasado ? 'asesora' : null, pasado_por: pasado ? 'as' : null, pasado_en: pasado ? m(12) : null,
      perfil:{ empresa:'Supermercados La Colonia', puesto:'Bodeguero', antiguedad:'3 años', salario:8500, frecuencia:'Quincenal', ciudad:'San Pedro Sula', sector:'Rivera Hernández', nota:'Quiere L 15,000 para arreglar su casa' } },
    { telefono:'50495807712', nombre:'Dilcia Banegas', ultimo_texto:'Gano 9 mil al mes', ultimo_autor:'cliente', ultimo_en:m(52), no_leidos:0, atendido_por:'as', etapa:null,
      perfil:{ empresa:'Hospital del Valle', salario:9000, frecuencia:'Mensual' } },
    { telefono:'50494551288', nombre:'Wilmer Cardona', ultimo_texto:'Vivo en Tela', ultimo_autor:'cliente', ultimo_en:m(140), no_leidos:0, atendido_por:'as', etapa:'no_aplica', no_aplica_motivo:'Vive fuera de la zona', pasado_por:'as', pasado_en:m(120),
      perfil:{ empresa:'Dole', salario:6000, frecuencia:'Quincenal', ciudad:'Tela', sector:'Centro' } },
    { telefono:'50498770042', nombre:'Marvin Ortiz', ultimo_texto:'Gracias, ya le escribe la asesora', ultimo_autor:'asesor', ultimo_en:m(300), no_leidos:0, atendido_por:'ts', etapa:'asesora', pasado_por:'as', pasado_en:m(320),
      perfil:{ empresa:'Grupo Karim’s', salario:12000, frecuencia:'Mensual', ciudad:'Villanueva', sector:'Dos Caminos' } },
  ];
  const ms = {
    '50498112034':[['cliente','Buenas, vi el anuncio de los préstamos',30],['bot','¡Hola! Soy el asistente de Más Pisto. ¿Me dice su nombre completo?',29],['cliente','Karla Mejía',28],
      ['bot','Gracias, Karla. ¿Dónde trabaja y cuánto tiempo tiene ahí?',27],['cliente','Trabajo en Gildan desde hace 2 años',3]],
    '50497334410':[['cliente','Buenos días, quiero un préstamo',60],['bot','¡Hola! ¿Me dice su nombre completo?',59],['cliente','José Antonio Reyes',58],
      ['asesor','Buen día, José. Le atiende la asistente de crédito. ¿Dónde trabaja y en qué colonia vive?',40,'as'],['cliente','En La Colonia de bodeguero, 3 años. Vivo en la Rivera Hernández',35],
      ['asesor','¿Cuánto gana y cada cuánto le pagan?',30,'as'],['cliente','Sí, me pagan cada quincena',25], ...(pasado ? [['asesor','Hola José, soy su asesora. Le ayudo con su solicitud. ¿Me manda foto de su identidad?',8,'ts']] : [])],
    '50495807712':[['cliente','Hola, información de préstamos',70],['asesor','Buenas tardes. ¿Dónde trabaja y cuánto gana?',60,'as'],['cliente','Gano 9 mil al mes',52]],
    '50494551288':[['cliente','Quiero un préstamo',150],['asesor','¿En qué ciudad vive?',145,'as'],['cliente','Vivo en Tela',140]],
    '50498770042':[['cliente','Buenas',340],['asesor','Gracias, ya le escribe la asesora',300,'ts']],
  };
  let idn = 1; const wa_mensajes = Object.entries(ms).flatMap(([t, l]) => l.map(([a, x, mins, por]) => ({ id:idn++, telefono:t, autor:a, tipo:'text', texto:x, enviado_en:m(mins), enviado_por:por || null })));
  const bot_leads = [{ id:1, telefono:'50498112034', nombre:'Karla Mejía', tipo:'nuevo', estado:'nuevo', empresa:'Gildan Activewear', antiguedad:'2 años', ingreso_pago:null, tipo_pago:'Quincenal', ciudad:'Choloma', sector:null, creado_en:m(26), datos:{}, detalle:{} }];
  const parametros = [['ingreso_minimo',13000],['factor_quincenal',2],['factor_semanal',4.33],['tipob_ingreso_min',8000],['tipob_activa',0],['redondeo',1000],['porcentaje_limite',0.8],['techo_regular',15000]].map(([clave, valor]) => ({ clave, valor }));
  const lugares = [['San Pedro Sula','Rivera Hernández','Col. Rivera Hernández'],['San Pedro Sula','Chamelecón','Col. Chamelecón'],['Choloma','López Arellano','Col. López Arellano'],['Choloma','Centro','Barrio El Centro'],['Villanueva','Dos Caminos','Col. Dos Caminos'],['La Lima','Centro','Barrio Suyapa']]
    .map(([ciudad, sector, colonia], i) => ({ id:i + 1, ciudad, departamento:'Cortés', sector, colonia, usos:10 - i }));
  const empresas = [['Gildan Activewear','Maquila'],['Supermercados La Colonia','Comercio'],['Hospital del Valle','Salud']].map(([nombre, rubro], i) => ({ id:i + 1, nombre, rubro, ciudad:'San Pedro Sula', usos:5 }));
  const tablas = { perfiles, parametros, feriados:[], empleados:[], solicitudes:[], eventos:[], config_app:[], carteras:[], wa_conversaciones:convs, wa_mensajes, bot_leads, lugares, empresas };
  const cadena = t => { let rows = (tablas[t] || []).slice(), uno = false;
    const px = new Proxy(function(){}, { get(_, k){
      if (k === 'then') return (a, b) => Promise.resolve(uno ? { data:rows[0] || null, error:null } : { data:rows, error:null }).then(a, b);
      if (k === 'eq') return (c, v) => { rows = rows.filter(r => r[c] == null || String(r[c]) === String(v)); return px; };
      if (k === 'maybeSingle' || k === 'single') return () => { uno = true; return px; };
      return () => px; } }); return px; };
  sb.from = t => cadena(t);
  sb.rpc = async (fn, a) => {
    window.__rpcs = (window.__rpcs || []).concat([[fn, a]]);
    if (fn === 'wa_pasar_asesora'){ const c = convs.find(x => x.telefono === a.p_tel); Object.assign(c, { etapa:'asesora', atendido_por:a.p_asesora, pasado_por:yo.id, pasado_en:new Date().toISOString(), perfil:a.p_perfil }); }
    if (fn === 'wa_guardar_perfil'){ const c = convs.find(x => x.telefono === a.p_tel); c.perfil = a.p_perfil; }
    if (fn === 'wa_no_aplica'){ const c = convs.find(x => x.telefono === a.p_tel); Object.assign(c, { etapa:'no_aplica', no_aplica_motivo:a.p_motivo, perfil:a.p_perfil, pasado_por:yo.id, pasado_en:new Date().toISOString() }); }
    return { data:null, error:null };
  };
  sb.functions.invoke = async (fn, o) => { window.__fns = (window.__fns || []).concat([[fn, o.body]]); if (o.body?.accion === 'tomar'){ const c = convs.find(x => x.telefono === o.body.telefono); c.atendido_por = yo.id; } return { data:{ ok:true }, error:null }; };
  sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; }, send: async () => 'ok' });
  const esperar = ms => new Promise(r => setTimeout(r, ms));
  init = async function(){
    S.user = { id:yo.id }; S.me = yo;
    $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
    $('#whoName').textContent = yo.nombre; $('#whoRol').textContent = rolTxt(yo);
    await Promise.all([cargarPerfiles(), cargarParams(), cargarCarteras()]); S.sols = []; S.evs = {}; S.solFull = Date.now();
    await pbCargar(); await waCargar();
    S.tab = tabsRol()[0][0];
    const ir = async t => { S.tab = t; pintarTabs(); await pintar(); await esperar(400); };
    if (VISTA === 'usuarios'){ await ir('usuarios'); await esperar(300); $('#uNuevo').click(); await esperar(200);
      const r = $('#uR'); r.value = 'asistente'; r.dispatchEvent(new Event('change')); $('#uN').value = 'Nombre de la asistente'; $('#uE').value = 'asistente@ejemplo.hn'; return; }
    await ir('whatsapp');
    const sel = { filtro:'50498112034', completo:'50498112034', asesora:'50497334410', noaplica:'50494551288', revisar:'50495807712' }[VISTA];
    if (VISTA === 'noaplica') WA.filtro = 'noaplica';
    if (VISTA === 'asesora' && ROLQ === 'asesor') WA.filtro = 'mios';
    if (sel){ await waAbrir(sel); await esperar(300); }
    if (VISTA === 'dlgno'){ await waAbrir('50495807712'); await esperar(300); $('#wpNo').click(); await esperar(200); document.querySelector('[data-m="Salario menor al mínimo"]')?.click(); }
  };
  setTimeout(() => init(), 50);
})();
