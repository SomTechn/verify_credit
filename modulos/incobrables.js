// =====================================================================================================
// VerifyCredit · Módulo Incobrables
// Carteras de Recuperación, Investigación e Incobrables. Salen de la lista de préstamos completa que se sube en
// Cobro (Cargar archivos del día): al cargar, las filas de estas carteras se separan y no cuentan en Cobro.
// Recuperado = lo que bajó el saldo total entre una carga y la siguiente, o todo el saldo si el préstamo salió de la lista.
// Datos: función inc_datos (administrador y analista). Usa del index: $, rpc, esc, ico, errMsg, stCard, stKp, graficoBarras,
// carteraNombre, hoyHN, fDate.
// =====================================================================================================

const INC = { d:null, err:null, cargando:false, q:'', cart:'', orden:'saldo', pag:1, seq:0 };
const incL = n => 'L ' + Math.round(+n || 0).toLocaleString('es-HN');
const incN = n => Number(n || 0).toLocaleString('es-HN');
const incF = d => d ? fDate(String(d).slice(0, 10) + 'T12:00') : '—';
const incNorm = t => String(t || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();
const INC_POR_PAG = 50;

async function incCargar(){
  const mi = ++INC.seq; INC.cargando = true;
  try { INC.d = await rpc('inc_datos'); INC.err = null; }
  catch(e){ INC.err = errMsg(e); }
  if (mi !== INC.seq) return;
  INC.cargando = false;
  if (S.tab === 'incobrables') pintarIncobrables(true);
}

function pintarIncobrables(yaCargado){
  const m = $('#main'); if (!m) return;
  if (!yaCargado){ if (!INC.d) m.innerHTML = '<div class="card"><div class="empty">Cargando…</div></div>'; incCargar(); if (!INC.d) return; }
  if (INC.err && !INC.d){ m.innerHTML = `<div class="card"><div class="alert err">${esc(INC.err)}</div></div>`; return; }
  const d = INC.d || {}, meta = d.meta || {};
  const enc = `<div class="card inc-top"><h2>Incobrables</h2>
    <div class="small muted">Carteras de Recuperación, Investigación e Incobrables. No cuentan en las estadísticas ni en la gestión de Cobro.</div></div>`;
  if (d.vacio){
    m.innerHTML = enc + `<div class="card"><div class="empty" style="text-align:left">
      <b>Todavía no hay datos de estas carteras.</b><br><br>
      En <b>Cobro → Cargar archivos del día</b>, suba la <b>lista de préstamos</b> y el <b>reporte de cuotas pendientes</b> con <b>todas las carteras</b>, incluidas
      ${(d.carteras || []).map(c => esc(c.nombre)).join(', ') || 'Recuperación, Investigación e Incobrables'}.
      El sistema separa solo esas carteras y las muestra aquí. Lo recuperado se calcula comparando una carga con la siguiente.</div></div>`;
    return;
  }
  const cs = d.carteras || [], S_ = k => cs.reduce((a, c) => a + (+c[k] || 0), 0);
  const una = (meta.cargas || 0) < 2;
  let h = enc + `<div class="st-nota">${ico('cal')}Última carga con todas las carteras: <b>${incF(meta.carga)}</b>. Ciclo contable desde el ${incF(meta.ciclo)}.${una ? ' Con una sola carga todavía no se puede calcular lo recuperado: aparece desde la siguiente.' : ''}</div>
    <div class="inc-kps">
      ${stKp('list', 'Préstamos', incN(S_('n')), `${incN(S_('clientes'))} clientes · capital ${incL(S_('capital'))}`)}
      ${stKp('bank', 'Saldo por cobrar', incL(S_('saldo')), `Capital pendiente ${incL(S_('saldo_cap'))}`)}
      ${stKp('cash', 'Recuperado en el ciclo', una ? '—' : incL(S_('rec_ciclo')), `${incN(S_('salieron'))} préstamo(s) salieron de la lista`)}
      ${stKp('clock', 'Recuperado en la última carga', una ? '—' : incL(S_('rec_ult')), `${incN(S_('entraron'))} préstamo(s) entraron en el ciclo`)}</div>`;

  h += stCard('Por cartera', 'Saldo de hoy y lo recuperado. "Salieron" son préstamos que ya no vienen en la lista (cancelados o dados de baja); su saldo se cuenta como recuperado.',
    `<div class="cal-tab"><table class="t"><thead><tr><th>Cartera</th><th class="num">Préstamos</th><th class="num">Clientes</th><th class="num">Saldo por cobrar</th><th class="num">Capital pendiente</th><th class="num">Recuperado en el ciclo</th><th class="num">Última carga</th><th class="num">Entraron</th><th class="num">Salieron</th></tr></thead><tbody>${
      cs.map(c => `<tr><td><b>${esc(c.nombre)}</b></td><td class="num">${incN(c.n)}</td><td class="num">${incN(c.clientes)}</td><td class="num">${incL(c.saldo)}</td><td class="num">${incL(c.saldo_cap)}</td>
        <td class="num">${una ? '—' : incL(c.rec_ciclo)}</td><td class="num">${una ? '—' : incL(c.rec_ult)}</td><td class="num">${incN(c.entraron)}</td><td class="num">${incN(c.salieron)}</td></tr>`).join('')}
      <tr class="cal-tot"><td>Total</td><td class="num">${incN(S_('n'))}</td><td class="num">${incN(S_('clientes'))}</td><td class="num">${incL(S_('saldo'))}</td><td class="num">${incL(S_('saldo_cap'))}</td>
        <td class="num">${una ? '—' : incL(S_('rec_ciclo'))}</td><td class="num">${una ? '—' : incL(S_('rec_ult'))}</td><td class="num">${incN(S_('entraron'))}</td><td class="num">${incN(S_('salieron'))}</td></tr></tbody></table></div>`);

  if ((d.dias || []).length) h += stCard('Recuperado por carga', 'Lo que bajó el saldo de estas carteras entre cada carga y la anterior (últimos 45 días).', '<div class="chart" id="incGraf"></div>');

  // Lista de préstamos
  const q = incNorm(INC.q);
  let ps = (d.prestamos || []).filter(p => (!INC.cart || String(p.c) === INC.cart) && (!q || incNorm(p.n).includes(q)));
  const ord = { saldo:(a, b) => b.st - a.st, atraso:(a, b) => (b.d || 0) - (a.d || 0), recuperado:(a, b) => b.rc - a.rc, nombre:(a, b) => String(a.n).localeCompare(String(b.n)) };
  ps = ps.sort(ord[INC.orden] || ord.saldo);
  const pags = Math.max(1, Math.ceil(ps.length / INC_POR_PAG)); INC.pag = Math.min(INC.pag, pags);
  const vista = ps.slice((INC.pag - 1) * INC_POR_PAG, INC.pag * INC_POR_PAG);
  const pager = pags > 1 ? `<div class="inc-pag"><button class="btn sm ghost" data-ipg="${INC.pag - 1}" ${INC.pag <= 1 ? 'disabled' : ''}>Anterior</button><span class="small muted">Página ${INC.pag} de ${pags}</span><button class="btn sm ghost" data-ipg="${INC.pag + 1}" ${INC.pag >= pags ? 'disabled' : ''}>Siguiente</button></div>` : '';
  h += stCard('Préstamos', `${incN(ps.length)} préstamo(s)${INC.q || INC.cart ? ' con estos filtros' : ''}. "Nuevo" = entró a estas carteras en este ciclo.`,
    `<div class="inc-fil"><input id="incQ" type="search" placeholder="Buscar cliente" value="${esc(INC.q)}">
      <select id="incC"><option value="">Todas las carteras</option>${cs.map(c => `<option value="${c.id}"${String(c.id) === INC.cart ? ' selected' : ''}>${esc(c.nombre)}</option>`).join('')}</select>
      <select id="incO">${[['saldo', 'Mayor saldo'], ['atraso', 'Más días de atraso'], ['recuperado', 'Más recuperado'], ['nombre', 'Nombre']].map(([v, t]) => `<option value="${v}"${INC.orden === v ? ' selected' : ''}>${t}</option>`).join('')}</select></div>
    <div class="cal-tab"><table class="t"><thead><tr><th>Cliente</th><th>Cartera</th><th>Desembolso</th><th class="num">Capital</th><th class="num">Capital pendiente</th><th class="num">Saldo por cobrar</th><th class="num">Días de atraso</th><th class="num">Recuperado en el ciclo</th></tr></thead><tbody>${
      vista.length ? vista.map(p => `<tr><td><b>${esc(p.n)}</b>${p.nuevo ? ' <span class="chip c-amber">Nuevo</span>' : ''}</td><td>${esc(cs.find(c => c.id === p.c)?.nombre || carteraNombre(p.c) || '')}</td><td>${incF(p.f)}</td>
        <td class="num">${incL(p.cap)}</td><td class="num">${incL(p.sc)}</td><td class="num">${incL(p.st)}</td><td class="num">${p.d != null ? incN(p.d) : '—'}</td><td class="num">${p.rc ? incL(p.rc) : '—'}</td></tr>`).join('')
      : '<tr><td colspan="8" class="muted small">No hay préstamos con estos filtros.</td></tr>'}</tbody></table></div>${pager}`);

  const sal = d.salidas || [];
  if (sal.length) h += stCard('Salieron de la lista en el ciclo', 'Préstamos que estaban en estas carteras y ya no vienen en la carga: se cancelaron o se dieron de baja en el sistema.',
    `<div class="cal-tab"><table class="t"><thead><tr><th>Cliente</th><th>Cartera</th><th>Salió el</th><th>Desembolso</th><th class="num">Capital</th><th class="num">Saldo que tenía</th></tr></thead><tbody>${
      sal.map(x => `<tr><td><b>${esc(x.n || '')}</b></td><td>${esc(cs.find(c => c.id === x.c)?.nombre || carteraNombre(x.c) || '')}</td><td>${incF(x.f)}</td><td>${incF(x.fd)}</td><td class="num">${incL(x.cap)}</td><td class="num">${incL(x.rec)}</td></tr>`).join('')}</tbody></table></div>`);

  m.innerHTML = h;
  const g = $('#incGraf');
  if (g) graficoBarras(g, (d.dias || []).map(x => ({ l:`${+x.f.slice(8)}/${+x.f.slice(5, 7)}`, v:+x.rec || 0, t:incL(x.rec), tip:`${incF(x.f)}<br>Recuperado ${incL(x.rec)}` })));
  const q1 = $('#incQ');
  if (q1) q1.oninput = () => { INC.q = q1.value; INC.pag = 1; clearTimeout(INC.t); INC.t = setTimeout(() => { pintarIncobrables(true); const x = $('#incQ'); if (x){ x.focus(); x.setSelectionRange(x.value.length, x.value.length); } }, 250); };
  $('#incC') && ($('#incC').onchange = e => { INC.cart = e.target.value; INC.pag = 1; pintarIncobrables(true); });
  $('#incO') && ($('#incO').onchange = e => { INC.orden = e.target.value; INC.pag = 1; pintarIncobrables(true); });
  m.querySelectorAll('[data-ipg]').forEach(b => b.onclick = () => { if (b.disabled) return; INC.pag = +b.dataset.ipg; pintarIncobrables(true); });
}
