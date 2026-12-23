-- Número de WhatsApp de cobro de cada gestor, desde Usuarios → editar (22-dic-2026, Somar eligió "Agregar el campo").
-- Cada número de cobro es un bot de BuilderBot (una fila de wa_numeros con uso 'cobro', proyecto y número). La fila la crea
-- quien conecta el bot; aquí el administrador solo elige a qué usuario le toca. Cada usuario tiene a lo más un número (unique gestor_id).
-- También: los avisos de queja o amenaza y el "sin respuesta" de la bandeja de créditos no toman los mensajes del canal de cobro.
-- Requiere 20261218150000_cobro_numero_propio.sql (columna canal).

create or replace function wa_numeros_cobro()
returns jsonb language plpgsql stable security definer set search_path = public as $function$
begin
  if coalesce(mi_rol(), '') <> 'admin' then raise exception 'Solo el administrador asigna números de WhatsApp'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'numero', n.numero, 'gestor_id', n.gestor_id, 'gestor', p.nombre, 'activo', n.activo) order by n.numero)
                     from wa_numeros n left join perfiles p on p.id = n.gestor_id where n.uso = 'cobro'), '[]');
end $function$;
revoke all on function wa_numeros_cobro() from public, anon;
grant execute on function wa_numeros_cobro() to authenticated;

-- p_numero null = quitarle el número. Si el número era de otro usuario, pasa a este.
create or replace function wa_numero_asignar(p_usuario uuid, p_numero smallint)
returns void language plpgsql security definer set search_path = public as $function$
begin
  if coalesce(mi_rol(), '') <> 'admin' then raise exception 'Solo el administrador asigna números de WhatsApp'; end if;
  if not exists (select 1 from perfiles where id = p_usuario) then raise exception 'Usuario no encontrado'; end if;
  if p_numero is not null and not exists (select 1 from wa_numeros where id = p_numero and uso = 'cobro') then
    raise exception 'Ese número no es de cobro';
  end if;
  update wa_numeros set gestor_id = null where gestor_id = p_usuario and uso = 'cobro' and id is distinct from p_numero;
  if p_numero is not null then update wa_numeros set gestor_id = p_usuario where id = p_numero; end if;
end $function$;
revoke all on function wa_numero_asignar(uuid, smallint) from public, anon;
grant execute on function wa_numero_asignar(uuid, smallint) to authenticated;

drop trigger if exists wa_avisos_mensaje on wa_mensajes;
create trigger wa_avisos_mensaje after insert on wa_mensajes for each row
  when (new.canal = 'creditos') execute function private.wa_avisos_mensaje();

-- Bot de cobro 1 (BuilderBot "Cobro 1 - Más Pisto"): el número se pone cuando Somar lo conecte
insert into wa_numeros (uso, proyecto, numero)
select 'cobro', '7d4ae74e-a8c3-49a7-9224-ebe89f5c8bc0', null
 where not exists (select 1 from wa_numeros where proyecto = '7d4ae74e-a8c3-49a7-9224-ebe89f5c8bc0');
