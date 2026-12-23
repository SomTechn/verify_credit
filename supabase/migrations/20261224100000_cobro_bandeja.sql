-- Bandeja de WhatsApp de cobro (23-dic-2026, pedido de Somar: "Armar la bandeja").
-- Todos los chats que llegan al número de cobro del gestor, sean o no clientes de su lista de Cobro.
-- El gestor ve solo los de su número; admin ve los de todos los números de cobro.
-- wa_cobro_chats: nombre de WhatsApp del cliente y hasta cuándo se leyó cada chat (para los no leídos).

create table if not exists wa_cobro_chats (
  proyecto text not null,
  telefono text not null,
  nombre_wa text,
  leido_en timestamptz,
  leido_por uuid references perfiles(id),
  primary key (proyecto, telefono)
);
alter table wa_cobro_chats enable row level security;   -- solo por las funciones de abajo
revoke all on wa_cobro_chats from anon, authenticated;

create index if not exists wa_mensajes_cobro_idx on wa_mensajes (proyecto, telefono, enviado_en desc) where canal = 'cobro';

-- Proyectos (números) de cobro que el usuario puede ver: el suyo; admin, todos los de cobro
create or replace function _wa_cobro_proys() returns setof text
language sql stable security definer set search_path = public as $$
  select proyecto from wa_numeros where activo and gestor_id = auth.uid() and _wa_canal(proyecto) = 'cobro'
  union
  select n.proyecto from wa_numeros n join perfiles p on p.id = auth.uid() and p.activo and p.rol = 'admin'
   where n.activo and _wa_canal(n.proyecto) = 'cobro'
$$;
revoke all on function _wa_cobro_proys() from public, anon;

-- Mensajes del webhook: en cobro también se guarda el nombre de WhatsApp del cliente
create or replace function public.wa_guardar_mensaje(p_tel text, p_nombre text, p_wamid text, p_autor text, p_tipo text, p_texto text,
  p_media_estado text, p_enviado_en timestamp with time zone, p_evento_id bigint, p_proyecto text DEFAULT NULL::text)
 RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare v_id bigint; v_resumen text; v_canal text := _wa_canal(p_proyecto);
  v_nom text := case when p_autor = 'cliente' and lower(trim(coalesce(p_nombre, ''))) not in ('', 'unknown') then trim(p_nombre) end;
begin
  if v_canal = 'cobro' then
    insert into wa_mensajes (telefono, wamid, autor, tipo, texto, media_estado, enviado_en, evento_id, canal, proyecto)
    values (p_tel, nullif(p_wamid, ''), p_autor, coalesce(p_tipo, case when p_autor = 'sistema' then 'aviso' else 'text' end),
            nullif(p_texto, ''), case when p_autor = 'sistema' then null else p_media_estado end, p_enviado_en, p_evento_id, 'cobro', p_proyecto)
    on conflict (wamid) do nothing returning id into v_id;
    insert into wa_cobro_chats (proyecto, telefono, nombre_wa) values (p_proyecto, p_tel, v_nom)
    on conflict (proyecto, telefono) do update set nombre_wa = coalesce(excluded.nombre_wa, wa_cobro_chats.nombre_wa);
    return v_id;
  end if;
  if p_autor = 'sistema' then
    insert into wa_conversaciones (telefono, nombre, ultimo_en) values (p_tel, v_nom, p_enviado_en) on conflict (telefono) do nothing;
    insert into wa_mensajes (telefono, wamid, autor, tipo, texto, media_estado, enviado_en, evento_id, proyecto)
    values (p_tel, nullif(p_wamid, ''), 'sistema', coalesce(p_tipo, 'aviso'), nullif(p_texto, ''), null, p_enviado_en, p_evento_id, p_proyecto)
    on conflict (wamid) do nothing returning id into v_id;
    return v_id;
  end if;
  v_resumen := coalesce(nullif(p_texto, ''), case p_tipo when 'image' then 'Foto' when 'document' then 'Documento'
                 when 'audio' then 'Audio' when 'video' then 'Video' when 'sticker' then 'Sticker' else 'Mensaje' end);
  insert into wa_conversaciones (telefono, nombre, ultimo_texto, ultimo_autor, ultimo_en, no_leidos)
  values (p_tel, v_nom, v_resumen, p_autor, p_enviado_en, case when p_autor = 'cliente' then 1 else 0 end)
  on conflict (telefono) do update set
    nombre = coalesce(excluded.nombre, case when lower(trim(coalesce(wa_conversaciones.nombre, ''))) = 'unknown' then null else wa_conversaciones.nombre end),
    ultimo_texto = case when excluded.ultimo_en >= coalesce(wa_conversaciones.ultimo_en, '-infinity') then excluded.ultimo_texto else wa_conversaciones.ultimo_texto end,
    ultimo_autor = case when excluded.ultimo_en >= coalesce(wa_conversaciones.ultimo_en, '-infinity') then excluded.ultimo_autor else wa_conversaciones.ultimo_autor end,
    ultimo_en = greatest(excluded.ultimo_en, wa_conversaciones.ultimo_en),
    no_leidos = case when p_autor = 'cliente' then wa_conversaciones.no_leidos + 1
                     when p_autor = 'asesor' then 0 else wa_conversaciones.no_leidos end;
  insert into wa_mensajes (telefono, wamid, autor, tipo, texto, media_estado, enviado_en, evento_id, proyecto)
  values (p_tel, nullif(p_wamid, ''), p_autor, coalesce(p_tipo, 'text'), nullif(p_texto, ''), p_media_estado, p_enviado_en, p_evento_id, p_proyecto)
  on conflict (wamid) do nothing
  returning id into v_id;
  return v_id;
end $function$;
revoke all on function wa_guardar_mensaje(text, text, text, text, text, text, text, timestamptz, bigint, text) from public, anon, authenticated;

-- Fotos y archivos: también los de chats de su número de cobro aunque no sean clientes de su lista
create or replace function public._wa_cobro_tel(p_tel text)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
  select puede_ver_whatsapp() or (cobro_wa_numero() is not null
    and exists (select 1 from _cobro_claves_tel(p_tel) k where _cobro_puede_cliente(k)))
    or exists (select 1 from wa_mensajes m where m.canal = 'cobro' and m.telefono = p_tel and m.proyecto in (select _wa_cobro_proys()))
$function$;

-- Cliente de su lista de Cobro que tiene ese teléfono (el primero que encuentre), con su nombre
create or replace function _wa_cobro_cliente(p_tel text, out clave text, out nombre text)
language sql stable security definer set search_path = public as $$
  select k, (select c.nombre from clientes c where coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) = k limit 1)
    from _cobro_claves_tel(p_tel) k where _cobro_puede_cliente(k) limit 1
$$;
revoke all on function _wa_cobro_cliente(text) from public, anon;

-- Lista de chats de la bandeja (los 500 más recientes)
create or replace function cobro_wa_bandeja() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if not exists (select 1 from _wa_cobro_proys()) then raise exception 'Aún no tiene un número de WhatsApp de cobro asignado'; end if;
  with u as (
    select distinct on (m.proyecto, m.telefono) m.proyecto, m.telefono, m.autor, m.tipo, m.texto, m.enviado_en
      from wa_mensajes m where m.canal = 'cobro' and m.proyecto in (select _wa_cobro_proys()) and m.autor <> 'sistema'
     order by m.proyecto, m.telefono, m.enviado_en desc, m.id desc
  ), r as (select * from u order by enviado_en desc limit 500)
  select coalesce(jsonb_agg(jsonb_build_object(
      'proyecto', r.proyecto, 'tel', r.telefono, 'numero', n.numero,
      'gestor', (select p.nombre from wa_numeros x join perfiles p on p.id = x.gestor_id where x.proyecto = r.proyecto and x.activo limit 1),
      'autor', r.autor, 'tipo', r.tipo, 'texto', left(r.texto, 160), 'en', r.enviado_en,
      'nombre_wa', ch.nombre_wa, 'clave', cl.clave, 'nombre', cl.nombre,
      'cliente_en', (select max(enviado_en) from wa_mensajes y where y.canal = 'cobro' and y.proyecto = r.proyecto and y.telefono = r.telefono and y.autor = 'cliente'),
      'no_leidos', (select count(*) from wa_mensajes y where y.canal = 'cobro' and y.proyecto = r.proyecto and y.telefono = r.telefono
                     and y.autor = 'cliente' and y.enviado_en > coalesce(ch.leido_en, '-infinity')),
      'comprobantes', (select count(*) from cobro_comprobantes cc where cc.estado = 'pendiente' and cc.proyecto = r.proyecto and cc.telefono = r.telefono)
    ) order by r.enviado_en desc), '[]') into v
    from r left join wa_numeros n on n.proyecto = r.proyecto and n.activo and n.uso <> 'creditos'
           left join wa_cobro_chats ch on ch.proyecto = r.proyecto and ch.telefono = r.telefono
           left join lateral _wa_cobro_cliente(r.telefono) cl on true;
  return v;
end $$;
revoke all on function cobro_wa_bandeja() from public, anon;
grant execute on function cobro_wa_bandeja() to authenticated;

-- Mensajes de un chat de la bandeja; lo marca como leído
create or replace function cobro_wa_hilo(p_tel text, p_proyecto text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_cl record;
begin
  if p_proyecto is null or p_proyecto not in (select _wa_cobro_proys()) then raise exception 'Este chat no es de su número de cobro'; end if;
  insert into wa_cobro_chats (proyecto, telefono, leido_en, leido_por) values (p_proyecto, p_tel, now(), auth.uid())
  on conflict (proyecto, telefono) do update set leido_en = now(), leido_por = auth.uid();
  select * into v_cl from _wa_cobro_cliente(p_tel);
  return jsonb_build_object('tel', p_tel, 'proyecto', p_proyecto, 'clave', v_cl.clave, 'nombre', v_cl.nombre,
    'nombre_wa', (select nombre_wa from wa_cobro_chats where proyecto = p_proyecto and telefono = p_tel),
    'numero', (select numero from wa_numeros where proyecto = p_proyecto and activo and uso <> 'creditos' limit 1),
    'msjs', coalesce((select jsonb_agg(m order by m.enviado_en, m.id) from (
        select id, autor, tipo, texto, media_path, media_mime, media_estado, enviado_en, enviado_por
          from wa_mensajes where canal = 'cobro' and proyecto = p_proyecto and telefono = p_tel
         order by enviado_en desc, id desc limit 300) m), '[]'));
end $$;
revoke all on function cobro_wa_hilo(text, text) from public, anon;
grant execute on function cobro_wa_hilo(text, text) to authenticated;

-- ¿Puede escribirle a ese teléfono desde ese número? (lo usa wa-enviar con la sesión del usuario)
create or replace function cobro_wa_bandeja_ok(p_tel text, p_proyecto text) returns boolean
language sql stable security definer set search_path = public as $$
  select p_proyecto in (select _wa_cobro_proys())
     and exists (select 1 from wa_mensajes m where m.canal = 'cobro' and m.proyecto = p_proyecto and m.telefono = p_tel and m.autor = 'cliente')
$$;
revoke all on function cobro_wa_bandeja_ok(text, text) from public, anon;
grant execute on function cobro_wa_bandeja_ok(text, text) to authenticated;

-- Número nuevo que escribe a la bandeja: el gestor lo guarda como teléfono de un cliente de su lista (pedido de Somar 23-dic-2026)
-- Queda en hist_telefonos (fuente 'actual', rol 'cliente'), de donde Cobro toma los teléfonos del cliente.
create or replace function cobro_wa_tel_asignar(p_tel text, p_proyecto text, p_clave text) returns boolean
language plpgsql security definer set search_path = public as $$
declare v_tel text := right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8);
begin
  if not cobro_wa_bandeja_ok(p_tel, p_proyecto) then raise exception 'Este chat no es de su número de cobro'; end if;
  if length(v_tel) <> 8 then raise exception 'Teléfono no válido'; end if;
  if coalesce(trim(p_clave), '') = '' or not _cobro_puede_cliente(p_clave) then raise exception 'Ese cliente no es de su cartera'; end if;
  insert into hist_telefonos (fuente, cliente_cod, tel, rol, quien, fecha, nota)
  values ('actual', p_clave, v_tel, 'cliente', (select nombre from perfiles where id = auth.uid()),
          (now() at time zone 'America/Tegucigalpa')::date, 'Escribió al WhatsApp de cobro')
  on conflict (fuente, cliente_cod, tel, rol) do update set fecha = excluded.fecha, quien = excluded.quien, nota = excluded.nota;
  return true;
end $$;
revoke all on function cobro_wa_tel_asignar(text, text, text) from public, anon;
grant execute on function cobro_wa_tel_asignar(text, text, text) to authenticated;
