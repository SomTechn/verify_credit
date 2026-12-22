// Fechas en pantalla, en Excel y en mensajes: siempre dd/mm/aaaa (regla de Somar, 22-dic-2026).
// Lo guardado en la base no cambia (sigue aaaa-mm-dd). Esto solo da formato a lo que se ve.
// - Una fecha sola 'aaaa-mm-dd' se toma tal cual (no se corre el día por la zona horaria).
// - Una marca con hora (timestamp, Date) se pasa al día de Honduras (America/Tegucigalpa).
(function(g){
  const TZH = 'America/Tegucigalpa';
  const p2 = n => String(n).padStart(2, '0');
  const DSEM = ['domingo', 'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado'];
  const DSEM_C = ['dom', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb'];
  // { y, m, d, t } o null. t = Date cuando trae hora.
  function fPartes(v){
    if (v == null || v === '') return null;
    if (typeof v === 'string'){
      const s = v.trim(), m = s.match(/^(\d{4})-(\d{2})-(\d{2})$/);
      if (m) return { y:+m[1], m:+m[2], d:+m[3], t:null };
    }
    const t = v instanceof Date ? v : new Date(v); if (isNaN(t)) return null;
    const [y, m, d] = t.toLocaleDateString('en-CA', { timeZone:TZH }).split('-').map(Number);
    return { y, m, d, t };
  }
  // 22/12/2026
  g.fechaDMY = (v, vacio = '') => { const x = fPartes(v); return x ? `${p2(x.d)}/${p2(x.m)}/${x.y}` : vacio; };
  // 22/12 (solo para ejes de gráficos donde no cabe el año)
  g.fechaDM = v => { const x = fPartes(v); return x ? `${p2(x.d)}/${p2(x.m)}` : ''; };
  // 3:15 p. m. (hora de Honduras)
  g.horaHN = v => { const x = fPartes(v); return x?.t ? x.t.toLocaleTimeString('es-HN', { timeZone:TZH, hour:'numeric', minute:'2-digit' }) : ''; };
  // 22/12/2026 3:15 p. m. (si no trae hora, solo la fecha)
  g.fechaHoraDMY = (v, vacio = '') => { const x = fPartes(v); if (!x) return vacio; const h = g.horaHN(v); return g.fechaDMY(v) + (h ? ' ' + h : ''); };
  // 'lunes' / 'lun' del día (sin correr la fecha)
  g.diaSemana = (v, corto) => { const x = fPartes(v); if (!x) return ''; const w = new Date(Date.UTC(x.y, x.m - 1, x.d, 12)).getUTCDay(); return (corto ? DSEM_C : DSEM)[w]; };
  // Lunes 22/12/2026 (mayus = primera letra en mayúscula)
  g.fechaDiaDMY = (v, corto, mayus = true) => { const w = g.diaSemana(v, corto); if (!w) return ''; return (mayus ? w.charAt(0).toUpperCase() + w.slice(1) : w) + ' ' + g.fechaDMY(v); };
  // Texto con fecha escrita ('22 de diciembre de 2026 · tarde') → '22/12/2026 · tarde'
  const MES_L = ['enero','febrero','marzo','abril','mayo','junio','julio','agosto','septiembre','octubre','noviembre','diciembre'];
  g.fechaTextoDMY = t => String(t || '').replace(/\b(\d{1,2}) de (enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|setiembre|octubre|noviembre|diciembre) de (\d{4})\b/gi,
    (_, d, m, y) => `${p2(+d)}/${p2((m.toLowerCase() === 'setiembre' ? 8 : MES_L.indexOf(m.toLowerCase())) + 1)}/${y}`);
  // Mes contable (del 9 al 8): 09/12/2026 – 08/01/2027. y = año, m = mes 1-12 del día 9.
  g.cicloDMY = (y, m) => { const m2 = m === 12 ? 1 : m + 1, y2 = m === 12 ? y + 1 : y; return `09/${p2(m)}/${y} – 08/${p2(m2)}/${y2}`; };
  // Excel: las celdas con fecha 'aaaa-mm-dd' (o marca con hora ISO) pasan a fecha real con formato dd/mm/aaaa,
  // así se pueden ordenar y filtrar como fecha. La fila 1 (títulos) no se toca.
  g.fechasExcel = ws => {
    if (!ws || !ws['!ref'] || !g.XLSX) return ws;
    const R = g.XLSX.utils.decode_range(ws['!ref']);
    for (let r = R.s.r + 1; r <= R.e.r; r++) for (let c = R.s.c; c <= R.e.c; c++){
      const k = g.XLSX.utils.encode_cell({ r, c }), cel = ws[k];
      if (!cel || cel.t !== 's') continue;
      const s = String(cel.v).trim();
      const soloF = /^\d{4}-\d{2}-\d{2}$/.test(s), conH = !soloF && /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}/.test(s);
      if (!soloF && !conH) continue;
      const x = fPartes(s); if (!x) continue;
      let n = Date.UTC(x.y, x.m - 1, x.d) / 864e5 + 25569;
      if (conH && x.t){ const [h, mi] = x.t.toLocaleTimeString('en-GB', { timeZone:TZH, hour:'2-digit', minute:'2-digit', hourCycle:'h23' }).split(':').map(Number); n += (h * 60 + mi) / 1440; }
      ws[k] = { t:'n', v:n, z:conH ? 'dd/mm/yyyy h:mm AM/PM' : 'dd/mm/yyyy' };
    }
    return ws;
  };
})(window);
