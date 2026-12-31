// «Pasar a la asesora» deja creada la solicitud (31-dic-2026, Somar: "la idea es que la solicitud se cree desde que el asistente
// le de pasar con el asesor"). Solo en préstamo nuevo (tipo de gestión nuevo ingreso o sin tipo). La asistente confirma el nombre
// y escribe la identidad (de la foto que mandó el cliente); la base (wa_pasar_crear_solicitud) pasa el chat y crea la solicitud
// en borrador a nombre de la asesora, con lo del chat en la hoja y los pagos anotados en «Análisis de ingresos».
// Si el cliente ya existe o ya tiene una solicitud abierta, se pasa el chat sin crearla (la asesora la crea con el tipo correcto).
// 31-dic-2026 (Somar: "no está pidiendo como llegó el cliente, ese dato es importante"): el pase pide «¿Cómo llegó a nosotros?»
// (mismo campo del formulario de cliente nuevo), obligatorio; ya no se asume WhatsApp.
const waPasarCreaSol = tel => { const t = waTipDe(tel); return !waSinReq(tel) && (!t || t === 'nuevo_ingreso'); };
function waPasarDlg(tel, ase, c, pf){
  // 31-dic-2026: el nombre y la identidad que la asistente anotó al abrir la foto de la cédula (perfil.cliente_nombre / perfil.dni) van primero
  const p = waLead(tel) || {}, nom = (pf?.cliente_nombre || c?.nombre_cliente || p.nombre || waNomWa(c || {}) || '').trim(), quien = S.perfiles[ase]?.nombre || 'la asesora';
  const dni0 = String(pf?.dni || p.dni || '');
  return new Promise(res => {
    const w = dialogo(`<h3>Pasar a ${esc(quien)}${ii('El chat queda a nombre de la asesora y se crea la solicitud en borrador con lo del chat: empresa, dónde vive y los pagos anotados. La asesora la abre desde el chat y completa la hoja con el cliente.', 'Pasar a la asesora')}</h3>
      <label class="f">Nombre completo del cliente</label><input id="ppNom" autocomplete="off" value="${esc(nom)}">
      <label class="f">Número de identidad${ii('Tómela de la foto de la identidad que mandó el cliente.', 'Identidad')}</label>
      <input id="ppDni" data-enter-skip inputmode="numeric" maxlength="15" placeholder="0501-1990-12345" autocomplete="off" value="${esc(dni0 ? RD.fmtId(dni0) : '')}">
      <div id="ppEnc"></div>
      <div id="ppOrg">${origenCampos({ origen_canal:pf?.origen || '' })}</div>
      ${hojaPreHTML(hojaPreDe({ lead:p, wa:pf || {} }).lst)}
      <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn ghost" id="ppSin">Pasar sin solicitud</button><button class="btn pri" id="ppOk" disabled>${ico('send', 'sm')}Pasar y crear solicitud</button></div>`);
    const q = s => w.querySelector(s); let listo = false, buscado = '';
    const fin = v => { listo = true; cerrarDialogo(w); res(v); };
    new MutationObserver((_, o) => { if (!w.isConnected){ o.disconnect(); if (!listo) res(null); } }).observe(document.body, { childList:true });
    const revisar = async () => {
      const d = q('#ppDni').value.replace(/\D/g, ''), ok = q('#ppOk');
      if (d.length !== 13){ buscado = ''; ok.disabled = true; q('#ppEnc').innerHTML = ''; return; }
      if (d === buscado) return; buscado = d; ok.disabled = true;
      q('#ppEnc').innerHTML = `<div class="ns-enc muted small">${ico('loader', 'sm')} Buscando…</div>`;
      let e = null; try { e = await buscarClienteDNI(d); } catch(x){}
      if (buscado !== d || !w.isConnected) return;
      if (!e){ q('#ppEnc').innerHTML = '<div class="alert warn small">No se pudo revisar la identidad (sin señal).</div>'; return; }
      if (e.abierta){ q('#ppEnc').innerHTML = `<div class="alert warn small">Ya tiene la solicitud <b>${esc(e.abierta.codigo || '')}</b> en proceso: páselo sin crear otra.</div>`; return; }
      if (e.actual || e.ultima?.desembolsada){ q('#ppEnc').innerHTML = `<div class="alert warn small">Ya es cliente${e.nombre || e.actual?.nombre ? ': ' + esc(e.nombre || e.actual.nombre) : ''}. Páselo sin solicitud y la asesora la crea con el tipo que corresponda.</div>`; return; }
      q('#ppEnc').innerHTML = `<div class="ns-enc no">${ico('user', 'sm')}<div><b>Cliente nuevo</b>${e.encontrado ? ' · tuvo solicitudes que no se desembolsaron' : ' · sin solicitudes anteriores'}</div></div>`;
      ok.disabled = false;
    };
    origenEnlazar(w);
    q('#ppDni').oninput = () => { q('#ppDni').value = RD.fmtId(q('#ppDni').value); revisar(); };
    q('#ppSin').onclick = () => fin({ modo:'sin' });
    q('#ppOk').onclick = () => { const n = q('#ppNom').value.trim(); if (n.length < 3) return toast('Escriba el nombre completo del cliente', true);
      let origen; try { origen = origenLeer(w, true); } catch(x){ return toast(x.message, true); }   // 31-dic: Somar, "ese dato es importante"
      fin({ modo:'crear', nombre:n, dni:q('#ppDni').value, origen }); };
    if (q('#ppDni').value) revisar(); else setTimeout(() => q('#ppDni').focus(), 50);
  });
}
