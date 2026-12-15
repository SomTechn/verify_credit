/**
 * VerifyCredit · Contactos de Google (pedido de Somar 14-dic-2026)
 * Se pega en script.google.com con la cuenta prestamosexpress2020@gmail.com.
 * Guarda o actualiza en sus contactos a los clientes de WhatsApp que la asistente nombra en VerifyCredit.
 * Necesita el servicio avanzado "People API" (Servicios > People API > Agregar).
 * Publicar: Implementar > Nueva implementación > Aplicación web · Ejecutar como: Yo · Quién tiene acceso: Cualquier usuario.
 */
const TOKEN = 'PEGUE_AQUI_LA_CLAVE';   // la clave está en bot_config (gcontactos_token); no se guarda en el repositorio

function doPost(e) {
  try {
    const b = JSON.parse(e.postData.contents || '{}');
    if (b.token !== TOKEN) return salida({ ok: false, error: 'No autorizado' });
    const tel = String(b.telefono || '').replace(/\D/g, '');
    const nombre = String(b.nombre || '').trim();
    if (tel.length < 8 || !nombre) return salida({ ok: false, error: 'Faltan datos' });
    const ocho = tel.slice(-8);
    const existente = buscar(ocho);
    if (existente) {
      const p = People.People.get(existente.resourceName, { personFields: 'names' });
      p.names = [{ givenName: nombre }];
      People.People.updateContact(p, existente.resourceName, { updatePersonFields: 'names' });
      return salida({ ok: true, accion: 'actualizado' });
    }
    People.People.createContact({
      names: [{ givenName: nombre }],
      phoneNumbers: [{ value: '+' + tel, type: 'mobile' }],
      biographies: [{ value: b.nota || 'Cliente de WhatsApp (VerifyCredit)', contentType: 'TEXT_PLAIN' }]
    });
    return salida({ ok: true, accion: 'creado' });
  } catch (err) {
    return salida({ ok: false, error: String(err && err.message || err) });
  }
}

// Busca un contacto con ese número (últimos 8 dígitos)
function buscar(ocho) {
  People.People.searchContacts({ query: '', readMask: 'phoneNumbers' });   // Google pide una búsqueda vacía antes de la primera
  const r = People.People.searchContacts({ query: ocho, readMask: 'names,phoneNumbers' });
  const hit = (r.results || []).map(x => x.person).find(p => (p.phoneNumbers || []).some(n => String(n.value || '').replace(/\D/g, '').slice(-8) === ocho));
  return hit || null;
}

function salida(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}

// Prueba manual desde el editor: ejecute esta función una vez para dar los permisos
function probar() {
  Logger.log(buscar('00000000'));
}
