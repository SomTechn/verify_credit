// DEMO para capturas: Reportes y ficha con crédito bloqueado. Datos de ejemplo, sin servidor. Nunca fusionar.
// ?m=prestamos | clientes | referencias | cuotas | ficha
(function(){
  const M = new URLSearchParams(location.search).get('m') || 'prestamos';
  const hoy = hoyHN(), mas = (f, d) => { const x = new Date(f + 'T12:00'); x.setDate(x.getDate() + d); return x.toLocaleDateString('en-CA'); };
  const AD = { id:'ad', nombre:'Administrador (ejemplo)', rol:'admin', activo:true, roles_extra:[] };
  const NOM = ['JOSE LUIS MARTINEZ PAZ','MARIA FERNANDA REYES CRUZ','CARLOS ALBERTO SOSA MEJIA','ANA LUCIA PEREZ BONILLA','KEVIN ADONIS RIVERA LOPEZ','SANDRA MARIBEL CASTRO DIAZ','LUIS FERNANDO ORTEGA PINEDA','DANIA YOLANDA FLORES CANALES',
    'MARVIN JOEL ESPINAL MEJIA','KAREN LISSETH ZELAYA ROMERO','OSCAR DANILO MEDINA REYES','GLENDA PATRICIA AGUILAR SOTO','ERICK ROBERTO BANEGAS LARA','ANDREA MICHELLE VARGAS DUBON','JORGE ALBERTO PINTO CRUZ','SUYAPA MARLENE RIVERA ORTIZ'];
  const CARTS = ['Gestión Telefónica', 'Gestión Telefónica', 'Gestión Presencial', 'Mora Temprana', 'Gestión Telefónica #2'];
  const cli = NOM.map((n, i) => ({ id:2700 + i * 7, yit:i % 5 === 4 ? null : 300 + i * 131, nombre:n, cart:CARTS[i % 5], aprob:i === 3 ? 'Bloqueado' : i === 9 ? 'Vetado' : i % 3 ? 'Aprobado' : 'Precalificando' }));
  const cc = c => c.yit != null ? String(c.yit).padStart(4, '0') : 'CL-' + String(c.id).padStart(5, '0');
  const prs = [];
  cli.forEach((c, i) => { const n = 1 + (i % 3);
    for (let j = 0; j < n; j++){ const act = j === n - 1, monto = [8000, 10000, 12000, 15000, 20000][(i + j) % 5], mod = ['nivelado', 'solo_interes', 'insoluto'][(i + j) % 3];
      prs.push({ id:2100 + prs.length * 3, c, yit:c.yit != null ? j + 1 : null, monto, mod, tasa:mod === 'solo_interes' ? 8 : 7, plazo:mod === 'solo_interes' ? 12 : 22, fecha:mas(hoy, -(40 + (n - j) * 150 + i * 6)),
        est:act ? (i === 6 ? 'refinanciado' : 'activo') : 'cancelado', origen:c.yit != null ? 'importado_yit' : 'propio' }); } });
  const D = {
    prestamos:prs.map((p, k) => { const venc = p.est === 'activo' ? [0, 0, 1, 2, 0, 3][k % 6] : 0, cap = p.est === 'activo' ? Math.round(p.monto * (0.55 + (k % 4) * 0.1)) : 0;
      return ['PR-' + String(p.id).padStart(5, '0'), p.yit, cc(p.c), p.c.nombre, p.c.id, p.c.cart, p.mod, 'quincenal', p.monto, p.tasa, p.plazo, p.fecha, p.est, p.origen, cap, venc, venc * 1060, p.est === 'activo' ? mas(hoy, 8) : null]; }),
    clientes:cli.map((c, i) => { const ps = prs.filter(p => p.c === c), act = ps.filter(p => p.est === 'activo');
      return [cc(c), c.nombre, c.id, '0501-19' + (80 + i) + '-0' + (1200 + i * 37), '9' + (4500000 + i * 21337), c.cart, c.aprob, 'A', 10000 + (i % 3) * 5000, ps.length, act.length, act.reduce((s, p) => s + Math.round(p.monto * 0.7), 0),
        ps.map(p => p.fecha).sort()[0], ['San Pedro Sula', 'Choloma', 'Villanueva'][i % 3], ['Col. Jardines del Valle', 'Res. La Europa', 'Col. Rivera', 'Bo. El Centro'][i % 4], true, '2025-03-1' + (i % 9)]; }),
    referencias:cli.flatMap((c, i) => [['Hermano', 'Hermana', 'Tía'][i % 3], ['Prima', 'Primo', 'Mamá'][i % 3]].map((par, j) => [cc(c), c.nombre, c.id, ['ROGER', 'BLANCA', 'GERSON', 'SUNI', 'KEVIN', 'JOSTIN'][(i + j) % 6] + ' ' + c.nombre.split(' ').slice(-2)[0], par, '9' + (8800000 + i * 1777 + j * 31), '2026-0' + (1 + i % 9) + '-1' + j, c.cart]))
  };
  const ini = hoy.slice(0, 8) + '01';
  D.cuotas = prs.filter(p => p.est === 'activo').flatMap((p, k) => [0, 15].map((d, j) => { const f = mas(ini, d + (k % 2) * 14), cap = p.mod === 'solo_interes' ? 0 : Math.round(p.monto / p.plazo), int = Math.round(p.monto * p.tasa / 200);
    const pag = f < hoy ? (k % 4 === 0 ? 0 : k % 4 === 1 ? Math.round((cap + int) / 2) : cap + int) : 0, mora = f < mas(hoy, -3) && pag < cap + int ? 200 : 0;
    return [f, 'PR-' + String(p.id).padStart(5, '0'), p.yit, cc(p.c), p.c.nombre, p.c.id, p.c.cart, p.mod, 'quincenal', 5 + j + (k % 6), p.plazo, cap, int, mora, pag, cap + int + mora - pag, pag >= cap + int ? f : null, p.origen, p.est]; }))
    .sort((a, b) => a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : a[4].localeCompare(b[4]));
  // ficha con crédito bloqueado
  const cb = cli[3];
  const ficha = { archivos:[], referencias:[], domicilios:[], limite_historial:[],
    cliente:{ id:cb.id, yit_id:cb.yit, nombre:'ANA LUCIA PEREZ BONILLA', dni:'0501-1992-05520', telefono:'98112034', fecha_nacimiento:'1992-04-12', sexo:'Mujer', limite_credito:10000, tasa_aprobada:7, fechas_pago:'15 y 30',
      estado_credito:'Bloqueado', nota_credito:'Dejó de pagar el préstamo anterior; no se le presta hasta que se ponga al día', tipo_cliente:'A', activo:true, creado_en:'2025-03-10T15:00:00Z', yit_copiado_en:'2026-12-22T03:00:00Z', cartera_id:2 },
    prestamos:[] };
  const tablas = { perfiles:[AD], carteras:[{ id:2, nombre:'Gestión Telefónica' }], parametros:[], feriados:[], empleados:[], solicitudes:[], eventos:[], config_app:[], refi_clientes:[] };
  const cadena = t => { let rows = (tablas[t] || []).slice(), uno = false;
    const px = new Proxy(function(){}, { get(_, k){
      if (k === 'then') return (a, b) => Promise.resolve(uno ? { data:rows[0] || null, error:null } : { data:rows, error:null }).then(a, b);
      if (k === 'eq') return (c, v) => { rows = rows.filter(r => r[c] == null || String(r[c]) === String(v)); return px; };
      if (k === 'maybeSingle' || k === 'single') return () => { uno = true; return px; };
      return () => px; } }); return px; };
  sb.from = t => cadena(t);
  sb.storage = { from: () => ({ createSignedUrls: async r => ({ data:r.map(path => ({ path, signedUrl:'' })) }), createSignedUrl: async () => ({ data:{ signedUrl:'' } }) }) };
  sb.rpc = async (fn, a) => {
    const d = { reporte_listado:() => D[a.p_vista], cliente_ficha:() => JSON.parse(JSON.stringify(ficha)), cliente_ficha_extra:() => ({ abonos:{}, cartera:null, cartera_editable:false, cartera_cambios:[] }),
      cliente_telefonos:() => [], cliente_domicilio_eventos:() => [], cliente_perfil_historial:() => [], clientes_lista:() => [], ubicacion_momento_ver:() => [] }[fn];
    return { data:d ? d() : null, error:null };
  };
  sb.functions = { invoke: async () => ({ data:{}, error:null }) };
  sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; } });
  const esperar = ms => new Promise(r => setTimeout(r, ms));
  init = async function(){
    S.user = { id:AD.id }; S.me = AD;
    $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
    $('#whoName').textContent = AD.nombre; $('#whoRol').textContent = rolTxt(AD);
    try { await Promise.all([cargarPerfiles(), cargarParams(), cargarCarteras()]); } catch(e){ console.error(e); }
    S.sols = []; S.evs = {}; S.solFull = Date.now();
    if (M === 'ficha'){ S.tab = 'clientes'; pintarTabs(); await pintar(); await esperar(400); abrirFichaCliente(cb.id); await esperar(1500); window.__listo = true; return; }
    RP.vista = M; S.tab = 'reportes'; pintarTabs(); await pintar(); window.__listo = true;
  };
  setTimeout(() => init(), 50);
})();
