-- Chat de WhatsApp en la gestión de cobro (13-dic-2026, pedido de Somar)
-- 1) Resultado "Recordatorio enviado": lo registra solo el botón Recordatorio (no cuenta como contacto).
-- 2) cobro_wa_chat(clave): el gestor ve el chat de WhatsApp de los clientes de su cartera (sin permiso a toda la bandeja).
-- 3) Fotos: el gestor ve los comprobantes que el cliente mandó por WhatsApp y la foto de perfil del cliente.
-- 4) wa_numeros: qué número (proyecto de BuilderBot) usa cada usuario. Sin número no hay WhatsApp en cobro; el de pruebas es de admin.
-- 5) Si el cliente contesta el día del recordatorio, queda una gestión "Contactado" a nombre del gestor.

insert into cobro_resultados (codigo, nombre, color, contacto, sistema, activo, orden)
values ('recordatorio', 'Recordatorio enviado', 'c-teal', false, true, true, 15)
on conflict (codigo) do nothing;

-- Teléfonos (8 dígitos) de un cliente de cobro: los de YIT y los de sus solicitudes
create or replace function _cobro_tels(p_clave text)
returns table (tel text, fecha date)
language sql stable security definer set search_path to 'public' as $$
  select tel, max(f) from (
    select right(regexp_replace(tel, '\D', '', 'g'), 8) tel, coalesce(fecha, date '1900-01-01') f
      from hist_telefonos where fuente = 'actual' and rol = 'cliente' and cliente_cod = p_clave
    union all
    select right(regexp_replace(telefono, '\D', '', 'g'), 8), (creado_en at time zone 'America/Tegucigalpa')::date
      from solicitudes where _rf_key(nombre_cliente) = p_clave and nullif(trim(telefono), '') is not null) s
  where length(tel) = 8 group by tel order by max(f) desc
$$;

-- Clientes de cobro que tienen ese teléfono
create or replace function _cobro_claves_tel(p_tel text)
returns setof text
language sql stable security definer set search_path to 'public' as $$
  select cliente_cod from hist_telefonos where fuente = 'actual' and rol = 'cliente' and tel = right(regexp_replace(p_tel, '\D', '', 'g'), 8)
  union
  select _rf_key(nombre_cliente) from solicitudes
   where right(regexp_replace(coalesce(telefono, ''), '\D', '', 'g'), 8) = right(regexp_replace(p_tel, '\D', '', 'g'), 8)
$$;


-- Número de WhatsApp de cada gestor (en producción: uno para créditos y uno por gestor)
create table if not exists wa_numeros (
  id smallserial primary key,
  uso text not null check (uso in ('creditos', 'cobro', 'admin')),   -- admin: número de los usuarios admin
  gestor_id uuid unique references perfiles(id),
  proyecto text not null,           -- id del proyecto de BuilderBot que tiene ese número
  numero text,                      -- para mostrar, p. ej. 9243-1739
  activo boolean not null default true,
  creado_en timestamptz not null default now()
);
alter table wa_numeros enable row level security;
drop policy if exists wa_numeros_admin on wa_numeros;
create policy wa_numeros_admin on wa_numeros for all to authenticated using (tiene_rol('admin')) with check (tiene_rol('admin'));
-- El número de pruebas 9243-1739 es de los admin (13-dic-2026, Somar: "de momento solo debe funcionar para admin")
insert into wa_numeros (uso, proyecto, numero)
select 'admin', '177187f4-8b19-457d-8675-1eed9b3f09ff', '9243-1739'
where not exists (select 1 from wa_numeros where uso = 'admin' and gestor_id is null);

-- Número de WhatsApp del usuario para cobro: el asignado a él o, si es admin, el de admin. Null = no tiene (no ve el chat ni el botón)
create or replace function cobro_wa_numero()
returns text
language sql stable security definer set search_path to 'public' as $$
  select coalesce(
    (select numero from wa_numeros where activo and gestor_id = auth.uid() limit 1),
    (select n.numero from wa_numeros n join perfiles p on p.id = auth.uid() and p.activo and p.rol = 'admin'
      where n.activo and n.uso = 'admin' and n.gestor_id is null limit 1))
$$;


-- ¿El usuario puede gestionar por WhatsApp ese teléfono? (bandeja completa, o cliente de su cartera)
create or replace function _wa_cobro_tel(p_tel text)
returns boolean
language sql stable security definer set search_path to 'public' as $$
  select puede_ver_whatsapp() or (cobro_wa_numero() is not null
    and exists (select 1 from _cobro_claves_tel(p_tel) k where _cobro_puede_cliente(k)))
$$;

-- ¿Ese teléfono es de ese cliente y el cliente es de su cartera? (lo usa la función wa-enviar)
create or replace function cobro_wa_permiso(p_clave text, p_tel text)
returns boolean
language sql stable security definer set search_path to 'public' as $$
  select cobro_wa_numero() is not null and _cobro_puede_cliente(p_clave)
     and right(regexp_replace(p_tel, '\D', '', 'g'), 8) in (select tel from _cobro_tels(p_clave))
$$;

-- Chat del cliente para la ficha de cobro: teléfonos, a cargo de quién está, últimos 200 mensajes y foto de perfil
create or replace function cobro_wa_chat(p_clave text, p_tel text default null)
returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_tels text[]; v_tel text; v_conv record; v_foto text;
begin
  if cobro_wa_numero() is null then raise exception 'Aún no tiene un número de WhatsApp asignado'; end if;
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  select array_agg(tel) into v_tels from _cobro_tels(p_clave);
  v_tel := right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8);
  if v_tel = '' or not v_tel = any(coalesce(v_tels, '{}')) then
    -- el que ya tiene chat (el más reciente); si ninguno, el teléfono principal
    select right(c.telefono, 8) into v_tel from wa_conversaciones c
     where right(c.telefono, 8) = any(coalesce(v_tels, '{}')) order by c.ultimo_en desc nulls last limit 1;
    v_tel := coalesce(v_tel, v_tels[1]);
  end if;
  select c.telefono, c.atendido_por, p.nombre atendido_nombre, c.ultimo_en, c.nombre into v_conv
    from wa_conversaciones c left join perfiles p on p.id = c.atendido_por where right(c.telefono, 8) = v_tel
    order by c.ultimo_en desc nulls last limit 1;
  select foto_path into v_foto from clientes
   where foto_path is not null and coalesce(nullif(trim(cod_yit), ''), _rf_key(nombre)) = p_clave limit 1;
  return jsonb_build_object(
    'tel', v_tel, 'tels', coalesce(to_jsonb(v_tels), '[]'), 'foto', v_foto,
    'telefono', coalesce(v_conv.telefono, case when v_tel is not null then '504' || v_tel end),
    'atendido_por', v_conv.atendido_por, 'atendido_nombre', v_conv.atendido_nombre, 'nombre_wa', v_conv.nombre,
    'msjs', coalesce((select jsonb_agg(m order by m.enviado_en, m.id) from (
        select id, autor, tipo, texto, media_path, media_mime, media_estado, enviado_en, enviado_por
          from wa_mensajes where telefono = v_conv.telefono order by enviado_en desc, id desc limit 200) m), '[]'));
end $$;

-- Archivos: comprobantes del chat (wa-media) y foto de perfil del cliente (clientes/{id}/foto_perfil/...)
create or replace function _cobro_foto_ok(p_cliente text)
returns boolean
language sql stable security definer set search_path to 'public' as $$
  select p_cliente ~ '^\d+$' and cobro_wa_numero() is not null and coalesce(_cobro_puede_cliente(_cobro_clave_cli(p_cliente::bigint)), false)
$$;
drop policy if exists wa_media_cobro on storage.objects;
create policy wa_media_cobro on storage.objects for select to authenticated
  using (bucket_id = 'wa-media' and _wa_cobro_tel(split_part(name, '/', 1)));
drop policy if exists clientes_foto_cobro on storage.objects;
create policy clientes_foto_cobro on storage.objects for select to authenticated
  using (bucket_id = 'clientes' and split_part(name, '/', 2) = 'foto_perfil' and _cobro_foto_ok(split_part(name, '/', 1)));

-- El cliente contestó el día del recordatorio → gestión "Contactado" a nombre de quien mandó el recordatorio (una por día)
create or replace function _cobro_wa_respuesta() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare r record; hoy date := _cobro_hoy();
begin
  if new.autor <> 'cliente' then return new; end if;
  for r in
    select distinct on (g.clave) g.clave, g.nombre, g.cartera_id, g.autor_id, g.dias_atraso, g.saldo, g.interes
      from cobro_gestiones g
     where g.clave in (select _cobro_claves_tel(new.telefono)) and g.resultado = 'recordatorio'
       and (g.creado_en at time zone 'America/Tegucigalpa')::date = hoy
       and not exists (select 1 from cobro_gestiones x join cobro_resultados cr on cr.codigo = x.resultado
                        where x.clave = g.clave and cr.contacto and x.creado_en >= g.creado_en)
     order by g.clave, g.creado_en desc
  loop
    insert into cobro_gestiones (clave, nombre, cartera_id, autor_id, canal, resultado, comentario, dias_atraso, saldo, interes)
    values (r.clave, r.nombre, r.cartera_id, r.autor_id, 'whatsapp', 'contactado', 'Respondió al recordatorio por WhatsApp', r.dias_atraso, r.saldo, r.interes);
  end loop;
  return new;
end $$;
drop trigger if exists cobro_wa_respuesta on wa_mensajes;
create trigger cobro_wa_respuesta after insert on wa_mensajes for each row execute function _cobro_wa_respuesta();

revoke all on function _cobro_tels(text), _cobro_claves_tel(text), _cobro_wa_respuesta() from public, anon;
revoke all on function cobro_wa_chat(text, text), cobro_wa_permiso(text, text), cobro_wa_numero() from public, anon;
grant execute on function cobro_wa_chat(text, text), cobro_wa_permiso(text, text), cobro_wa_numero() to authenticated;
