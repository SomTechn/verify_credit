-- Los mensajes del número de cobro no tienen fila en wa_conversaciones (esa tabla es la bandeja de créditos), así que la llave
-- wa_mensajes.telefono → wa_conversaciones no dejaba guardarlos (23-dic-2026, encontrado al probar la bandeja de cobro antes de
-- que llegara el primer mensaje real). Se quita la llave y se mantiene el borrado en cascada solo para los mensajes de créditos.
alter table wa_mensajes drop constraint if exists wa_mensajes_telefono_fkey;

create or replace function private.wa_conversacion_borrada() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from wa_mensajes where telefono = old.telefono and canal = 'creditos';
  return old;
end $$;
drop trigger if exists wa_conversacion_borrada on wa_conversaciones;
create trigger wa_conversacion_borrada after delete on wa_conversaciones
  for each row execute function private.wa_conversacion_borrada();
