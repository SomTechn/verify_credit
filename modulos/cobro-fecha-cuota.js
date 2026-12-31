// Filtro «Cuota del … al …» en Cobro > Cartera y clientes (31-dic-2026, pedido de Somar).
// En las vistas «Sin gestionar hoy» y «Nunca gestionados» el gestor elige un rango de fechas y ve solo a los clientes cuya
// cuota pendiente más antigua (la que cuenta como mora, c.vieja de cbPrep: la misma de los días de atraso) cae en ese rango.
// Así cada cliente sale en un solo rango. Atajos: esta quincena, quincena pasada, este mes y mes pasado (quincenas del 1 al 15
// y del 16 al fin de mes). Todo sale de la cartera ya cargada en la app: no hace consultas a la base.
// «Siguiente sin gestionar» respeta el rango mientras se esté en una de esas vistas.

const CBFQ_VISTAS = ['sinhoy', 'nunca'];
const CBFQ = { d:'', h:'' };   // aaaa-mm-dd; vacío = sin límite

const cbfqActivo = () => !!(CBFQ.d || CBFQ.h);
const cbfqEnVista = v => CBFQ_VISTAS.includes(v ?? CB.f.v);
const cbfqDentro = c => !!c.vieja && (!CBFQ.d || c.vieja >= CBFQ.d) && (!CBFQ.h || c.vieja <= CBFQ.h);
// Para cbFiltrar: solo filtra en las vistas de sin gestionar
const cbfqAplica = (ls, v) => cbfqActivo() && cbfqEnVista(v) ? ls.filter(cbfqDentro) : ls;
// Para cbSiguiente: el cliente pasa si no hay rango o si no se está en esas vistas
const cbfqOk = c => !cbfqActivo() || !cbfqEnVista() || cbfqDentro(c);

function cbfqRangos(){
  const hoy = cbHoy(), [y, m, d] = hoy.split('-').map(Number), p2 = n => String(n).padStart(2, '0');
  const fin = (yy, mm) => new Date(yy, mm, 0).getDate();
  const ym = (yy, mm) => `${yy}-${p2(mm)}`;
  const pm = m === 1 ? 12 : m - 1, py = m === 1 ? y - 1 : y;
  const q1 = (yy, mm) => [`${ym(yy, mm)}-01`, `${ym(yy, mm)}-15`], q2 = (yy, mm) => [`${ym(yy, mm)}-16`, `${ym(yy, mm)}-${p2(fin(yy, mm))}`];
  return [
    ['qa', 'Esta quincena', ...(d <= 15 ? q1(y, m) : q2(y, m))],
    ['qp', 'Quincena pasada', ...(d <= 15 ? q2(py, pm) : q1(y, m))],
    ['ma', 'Este mes', `${ym(y, m)}-01`, `${ym(y, m)}-${p2(fin(y, m))}`],
    ['mp', 'Mes pasado', `${ym(py, pm)}-01`, `${ym(py, pm)}-${p2(fin(py, pm))}`]
  ];
}

// Campo de fecha: se ve siempre dd/mm/aaaa (regla de Somar) y al tocarlo abre el calendario del teléfono o de la computadora
const cbfqCampo = (id, v, min, max) => `<span class="cbfq-c${v ? ' on' : ''}"><button type="button" class="cbfq-b" data-cbfqb="${id}">${v ? fechaDMY(v) : 'dd/mm/aaaa'}</button><input type="date" id="cbfq${id}" value="${v}"${min ? ` min="${min}"` : ''}${max ? ` max="${max}"` : ''} tabindex="-1" aria-label="${id === 'D' ? 'Cuota desde' : 'Cuota hasta'}"></span>`;

function cbfqHTML(fila){
  if (!cbfqEnVista()) return '';
  const rs = cbfqRangos(), act = cbfqActivo();
  const info = '<p>Muestra solo a los clientes cuya <b>cuota pendiente más antigua</b> cae entre esas fechas. Es la misma cuota de la que se cuentan los días de atraso.</p><p>Las quincenas van del 1 al 15 y del 16 al fin de mes. Se puede dejar una fecha vacía para no poner límite.</p>';
  const chips = rs.map(([k, t, a, b]) => `<button type="button" data-cbfq="${a}|${b}" class="${CBFQ.d === a && CBFQ.h === b ? 'on' : ''}" title="${fechaDMY(a)} al ${fechaDMY(b)}">${t}</button>`).join('');
  return `<div class="cbfq${act ? ' act' : ''}">
    <div class="cbfq-r"><span class="cbfq-t">${ico('cal', 'sm')}Cuota del</span>${cbfqCampo('D', CBFQ.d, '', CBFQ.h)}<span class="cbfq-t">al</span>${cbfqCampo('H', CBFQ.h, CBFQ.d, '')}${act ? `<button type="button" class="cbfq-x" id="cbfqX" title="Quitar fechas" aria-label="Quitar fechas">${ico('x', 'sm')}</button>` : ''}${ii(info, 'Filtro por fecha de cuota')}</div>
    ${fila('cbfqF', chips, 'cbfq-w')}</div>`;
}

function cbfqEnlazar(m){
  const rep = () => { CB.pag = 1; pintarCobro(); };
  const leer = () => {
    let d = m.querySelector('#cbfqD')?.value || '', h = m.querySelector('#cbfqH')?.value || '';
    if (d && h && d > h) [d, h] = [h, d];
    CBFQ.d = d; CBFQ.h = h; rep();
  };
  const di = m.querySelector('#cbfqD'), hi = m.querySelector('#cbfqH');
  if (di) di.onchange = leer;
  if (hi) hi.onchange = leer;
  m.querySelectorAll('[data-cbfqb]').forEach(b => b.onclick = () => { const i = m.querySelector('#cbfq' + b.dataset.cbfqb); if (!i) return;
    try { i.showPicker(); } catch(e){ i.focus(); i.click(); } });
  const x = m.querySelector('#cbfqX'); if (x) x.onclick = () => { CBFQ.d = ''; CBFQ.h = ''; rep(); };
  m.querySelectorAll('[data-cbfq]').forEach(b => b.onclick = () => {
    const [a, z] = b.dataset.cbfq.split('|');
    if (CBFQ.d === a && CBFQ.h === z){ CBFQ.d = ''; CBFQ.h = ''; } else { CBFQ.d = a; CBFQ.h = z; }
    rep();
  });
}
