
// DEMO para capturas: datos de ejemplo, sin servidor. No es parte de la app.
(function(){
  const P = new URLSearchParams(location.search), ROLQ = P.get('rol') || 'admin', VISTA = P.get('vista') || 'lista';
  const hoy = hoyHN(), dd = n => cbMas(hoy, n), iso = ms => new Date(ms).toISOString(), h = x => iso(Date.now() - x * 3600e3);
  const GT = { id:'g1', nombre:'Yair Ramos', rol:'gestor', activo:true, carteras:[2, 4], roles_extra:[] };
  const GT2 = { id:'g2', nombre:'Cristian Pinel', rol:'gestor', activo:true, carteras:[4], roles_extra:[] };
  const LZ = { id:'lz', nombre:'Lenin Zamora', rol:'verificador', activo:true, carteras:[], roles_extra:ROLQ === 'admin' && VISTA === 'usuarios' ? [] : ['presencial'] };
  const AD = { id:'ad', nombre:'Administrador (ejemplo)', rol:'admin', activo:true, roles_extra:[] };
  const yo = ROLQ === 'presencial' ? LZ : ROLQ === 'admin' ? AD : GT;
  const perfiles = [GT, GT2, LZ, AD, { id:'v2', nombre:'Davin Garcia', rol:'verificador', activo:true, roles_extra:[] }];
  const q = (dias, n, cuota = 1450, int = 520) => Array.from({ length:n }, (_, i) => [dd(-dias + i * 15), 'NIVELADO QUINCENAL', cuota - int, int, cuota, int, cuota - int, true, 0]).filter(x => x[0] <= hoy);
  const pr = (cap, bal) => [['NIVELADO QUINCENAL', '2026-03-15', cap, bal, bal + 900, '15 y 30', 0]];
  const cli = [
    { k:'jose-luis-martinez-paz', nombre:'JOSE LUIS MARTINEZ PAZ', cartera_id:2, q:q(44, 3), p:pr(20000, 12400), tel:'9811-2034', pg:{ n:14, tardios:5 },
      g:{ n:6, hoy:false, en:h(26), r:'no_contesta', canal:'llamada', com:'Tercer día sin contestar', autor:'Yair Ramos' } },
    { k:'maria-fernanda-reyes-cruz', nombre:'MARIA FERNANDA REYES CRUZ', cartera_id:2, q:q(28, 2), p:pr(15000, 9800), tel:'9733-4410', pg:{ n:10, tardios:3 },
      g:{ n:4, hoy:true, en:h(1), r:'num_equivocado', canal:'llamada', com:'El número es de otra persona', autor:'Yair Ramos' },
      vp:{ id:31, fecha:dd(1), hora:'10:00', motivo:'Teléfono equivocado o sin teléfono', nota:'Trabaja en la tarde. Casa celeste frente a la iglesia', g:'lz' } },
    { k:'carlos-alberto-sosa-mejia', nombre:'CARLOS ALBERTO SOSA MEJIA', cartera_id:2, q:q(62, 4), p:pr(25000, 17300), tel:'9580-7712', pg:{ n:18, tardios:9 },
      g:{ n:9, hoy:false, en:h(30), r:'promesa', canal:'llamada', com:'Prometió pagar el viernes', autor:'Yair Ramos' }, pr:{ id:7, fecha:dd(-3), hora:null, monto:2900, pagado:0, en:h(120) },
      vp:{ id:32, fecha:hoy, hora:'14:30', motivo:'Promesa de pago incumplida', nota:'Prometió dos veces y no pagó', g:'lz' } },
    { k:'ana-gabriela-orellana-luna', nombre:'ANA GABRIELA ORELLANA LUNA', cartera_id:4, q:q(95, 6), p:pr(18000, 14100), tel:'3345-9021', pg:{ n:8, tardios:6 },
      g:{ n:12, hoy:false, en:h(50), r:'buzon', canal:'llamada', autor:'Cristian Pinel' },
      vp:{ id:33, fecha:dd(-1), hora:null, motivo:'No contesta el teléfono', nota:'', g:'lz' } },
    { k:'roberto-carlos-mejia-diaz', nombre:'ROBERTO CARLOS MEJIA DIAZ', cartera_id:2, q:q(20, 1), p:pr(12000, 6100), tel:'9902-6655', pg:{ n:20, tardios:2 },
      g:{ n:3, hoy:true, en:h(3), r:'promesa', canal:'visita', com:'Lo encontré en la casa, paga el lunes', autor:'Lenin Zamora' } },
    { k:'kenia-patricia-flores-amaya', nombre:'KENIA PATRICIA FLORES AMAYA', cartera_id:2, q:q(16, 1), p:pr(10000, 7200), tel:'9644-3001', pg:{ n:12, tardios:1 },
      g:{ n:2, hoy:true, en:h(2), r:'contactado', canal:'whatsapp', autor:'Yair Ramos' } },
    { k:'edwin-josue-paz-romero', nombre:'EDWIN JOSUE PAZ ROMERO', cartera_id:2, q:q(25, 2), p:pr(9000, 6300), tel:'9721-5540', pg:{ n:7, tardios:2 },
      g:{ n:2, hoy:false, en:h(22), r:'contactado', canal:'whatsapp', com:'Dice que paga el miércoles', autor:'Yair Ramos' } },
    { k:'dilcia-marisol-banegas', nombre:'DILCIA MARISOL BANEGAS', cartera_id:3, q:q(58, 4), p:pr(14000, 11200), tel:'9877-0042', pg:{ n:6, tardios:4 } },
    { k:'wilmer-antonio-cardona', nombre:'WILMER ANTONIO CARDONA', cartera_id:4, q:q(38, 2), p:pr(16000, 11000), tel:'9455-1288', pg:{ n:9, tardios:4 },
      vp:{ id:34, fecha:dd(4), hora:null, motivo:'Confirmar dirección o trabajo', nota:'Se mudó, preguntar a la mamá', g:'lz' } },
    { k:'lesly-yamileth-ortiz', nombre:'LESLY YAMILETH ORTIZ', cartera_id:4, q:q(33, 2), p:pr(11000, 7600), tel:'9412-7781', pg:{ n:9, tardios:3 } },
    { k:'jorge-ivan-zelaya', nombre:'JORGE IVAN ZELAYA', cartera_id:4, q:q(47, 3), p:pr(13000, 9900), tel:'3190-2287', pg:{ n:11, tardios:5 } },
    { k:'sonia-maribel-castro', nombre:'SONIA MARIBEL CASTRO', cartera_id:3, q:q(72, 5), p:pr(17000, 13800), tel:'9966-1043', pg:{ n:5, tardios:4 } },
  ];
  const carteras = [{ id:2, nombre:'Gestión Telefónica' }, { id:4, nombre:'Gestión Telefónica #2' }, { id:3, nombre:'Gestión Presencial' }];
  const resultados = [['contactado','Contactado','c-blue',true],['no_contesta','No contesta','c-gray',false],['promesa','Promesa de pago','c-amber',true],['ya_pago','Ya pagó','c-green',true],['buzon','Buzón','c-gray',false],['tercero','Tercero recibió mensaje','c-violet',false],['se_niega','Se niega a pagar','c-red',true],['num_equivocado','Número equivocado','c-red',false],['solicitud_refi','Pidió refinanciamiento','c-violet',true]]
    .map(([c, n, col, con]) => ({ c, n, col, con, sis:false, act:true, usos:10 }));
  const pres = ROLQ === 'presencial';
  const vis = cli.filter(c => !pres || c.vp);
  const cobroDatos = () => ({ todos:ROLQ === 'admin', carga:ROLQ === 'admin', hoy, yo:yo.id, admin:ROLQ === 'admin', hoy_real:true, presencial:pres,
    presenciales:[{ id:'lz', nombre:'Lenin Zamora' }],
    params:{ prest_min:100, prest_pct:20, niv_min:200, dias_tardio:3, meta_gestiones:40 }, resultados, carteras, mias:pres ? [] : yo.carteras || [],
    gestores:[{ id:'g1', nombre:'Yair Ramos', carteras:[2] }, { id:'g2', nombre:'Cristian Pinel', carteras:[4] }], plantillas:[], cargas:[{ fecha:hoy, en:h(5), por:'Administrador' }],
    fecha_cuotas:hoy, fecha_prestamos:hoy, ciclo:{ ini:hoy.slice(0, 8) + '01', fin:cbMas(hoy, 12), fecha_meta:hoy, carteras:[{ cartera_id:2, meta:180000, cobrado_ciclo:96500, cobrado_viejo:8200 }, { cartera_id:4, meta:120000, cobrado_ciclo:51300, cobrado_viejo:4100 }, { cartera_id:3, meta:90000, cobrado_ciclo:30200, cobrado_viejo:2500 }] }, ranking:[], pagos_dia:[], pagos_hoy:[], actividad:[], prom_hoy:[],
    clientes:JSON.parse(JSON.stringify(vis.filter(c => pres || ROLQ === 'admin' || (yo.carteras || []).includes(c.cartera_id)))) });
  const VIS = [
    ...cli.filter(c => c.vp).map(c => ({ id:c.vp.id, k:c.k, nombre:c.nombre, cartera_id:c.cartera_id, fecha:c.vp.fecha, hora:c.vp.hora, motivo:c.vp.motivo, nota:c.vp.nota, estado:'pendiente',
      en:h(c.cartera_id === 4 ? 30 : 4), g:'lz', gestor:'Lenin Zamora', por_id:c.cartera_id === 4 ? 'g2' : 'g1', por:c.cartera_id === 4 ? 'Cristian Pinel' : 'Yair Ramos' })),
    { id:29, k:'roberto-carlos-mejia-diaz', nombre:'ROBERTO CARLOS MEJIA DIAZ', cartera_id:2, fecha:hoy, hora:'09:00', motivo:'Cobrar cuotas atrasadas', nota:'', estado:'hecha',
      en:h(28), cerrada_en:h(3), res:'promesa', gcom:'Lo encontré en la casa, paga el lunes', g:'lz', gestor:'Lenin Zamora', por_id:'g1', por:'Yair Ramos' },
  ];
  const histo = k => { const c = cli.find(x => x.k === k) || {};
    return { gestiones:c.g ? [{ id:1, en:c.g.en, resultado:c.g.r, canal:c.g.canal, comentario:c.g.com, autor:c.g.autor }] : [], promesas:[], pagos:[], nivelado:[],
      visitas:VIS.filter(v => v.k === k).map(v => ({ ...v })) }; };
  const tablas = { perfiles, carteras:carteras.map(c => ({ ...c, activa:true })), parametros:[], feriados:[], empleados:[], solicitudes:[], eventos:[], config_app:[] };
  const cadena = t => { let rows = (tablas[t] || []).slice(), uno = false;
    const px = new Proxy(function(){}, { get(_, k){
      if (k === 'then') return (a, b) => Promise.resolve(uno ? { data:rows[0] || null, error:null } : { data:rows, error:null }).then(a, b);
      if (k === 'eq') return (c, v) => { rows = rows.filter(r => r[c] == null || String(r[c]) === String(v)); return px; };
      if (k === 'maybeSingle' || k === 'single') return () => { uno = true; return px; };
      return () => px; } }); return px; };
  sb.from = t => cadena(t);
  sb.rpc = async (fn, a) => {
    const d = { cobro_datos:cobroDatos, cobro_extra:() => ({}), cobro_cliente:() => histo(a.p_clave), gestor_datos:() => ({ carteras, mias:yo.carteras || [], sols:[] }),
      cobro_visitas_datos:() => ({ hoy, todos:false, presencial:pres, visitas:pres ? VIS : VIS.filter(v => v.cartera_id === 2) }), nv_datos:() => ({}),
      cobro_ruta_datos:() => ({ hoy, paradas:[] }) }[fn];
    return { data:d ? d() : null, error:null };
  };
  sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; } });
  const esperar = ms => new Promise(r => setTimeout(r, ms));
  init = async function(){
    S.user = { id:yo.id }; S.me = yo;
    $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
    $('#whoName').textContent = yo.nombre; $('#whoRol').textContent = rolTxt(yo);
    if (yo.rol === 'gestor'){ await initGestor(); }
    else { await Promise.all([cargarPerfiles(), cargarParams(), cargarCarteras()]); S.sols = []; S.evs = {}; S.solFull = Date.now(); S.tab = tabsRol()[0][0]; pintarTabs(); pintar(); }
    const ir = async t => { S.tab = t; pintarTabs(); await pintar(); await esperar(500); };
    if (VISTA === 'ficha'){ await ir('cobro'); cbDetalle('jose-luis-martinez-paz'); await esperar(300); document.querySelector('.cb-vista .scroll, .cb-vista')?.scrollTo?.(0, 0); }
    else if (VISTA === 'dlg'){ await ir('cobro'); cbDetalle('jose-luis-martinez-paz'); await esperar(600); document.querySelector('[data-vsprog]')?.click(); await esperar(200); document.querySelector('[data-vsm="No contesta el teléfono"]')?.click(); const n = $('#vsN'); if (n) n.value = 'Casa de dos pisos, portón negro. Trabaja de noche, buscarlo antes de las 11'; const hh = $('#vsH'); if (hh) hh.value = '09:30'; }
    else if (VISTA === 'fichaVis'){ await ir('cobro'); cbDetalle('maria-fernanda-reyes-cruz'); }
    else if (VISTA === 'lista'){ await ir('cobro'); }
    else if (VISTA.startsWith('tab-')){ await ir(VISTA.slice(4)); const pop = P.get('pop'); if (pop){ await esperar(300); document.querySelector(pop + ' .msel-b')?.click(); } }
    else if (VISTA === 'listaSel'){ CB.f.cart = '2,4'; await ir('cobro'); }
    else if (VISTA === 'listaPop'){ CB.f.cart = '2,4'; await ir('cobro'); window.scrollTo(0, 0); document.querySelector('#cbCart .msel-b')?.click(); }
    else if (VISTA === 'pres' || VISTA === 'pres2'){ CB.f.v = VISTA; await ir('cobro'); }
    else if (VISTA === 'fichaPres'){ await ir('cobro'); cbDetalle('maria-fernanda-reyes-cruz'); }
    else if (VISTA === 'visitas'){ await ir('visitas'); }
    else if (VISTA === 'registrar'){ await ir('visitas'); cbDetalle('carlos-alberto-sosa-mejia'); }
    else if (VISTA === 'usuarios'){ await ir('usuarios'); await esperar(400); const b = [...document.querySelectorAll('#main [data-edit], #main button, #main .u-row')].find(x => /Lenin/.test(x.closest('tr,.card,.u-row,div')?.textContent || '') && /Editar|✎/.test(x.textContent || x.title || '')); b?.click(); await esperar(400); const cb = [...document.querySelectorAll('input[type=checkbox]')].find(x => /gestor presencial/i.test(x.closest('label')?.textContent || x.parentElement?.textContent || '')); if (cb){ cb.checked = true; cb.dispatchEvent(new Event('change', { bubbles:true })); cb.closest('label')?.scrollIntoView({ block:'center' }); } }
  };
  setTimeout(() => init(), 50);
})();
