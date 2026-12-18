-- Cobro por WhatsApp con su propio número (18-dic-2026, elegido por Somar: "Usar un número aparte").
-- El bot de créditos (proyecto de BuilderBot 177187f4…) pasó al número de anuncios 9665-8360 y perdió las plantillas.
-- Cobro sale de otro proyecto de BuilderBot con su propio número. Cada mensaje guarda de qué número es (canal):
--   'creditos' → la bandeja de WhatsApp, casos y seguimientos, como siempre
--   'cobro'    → solo el chat de la ficha de Cobro; no entra a la bandeja ni a los casos de créditos
-- Un proyecto es de cobro si está en wa_numeros con uso 'cobro' o 'admin' y no con uso 'creditos'.

alter table wa_mensajes add column if not exists canal text not null default 'creditos';
alter table wa_mensajes add column if not exists proyecto text;
do $$ begin
  alter table wa_mensajes add constraint wa_mensajes_canal_chk check (canal in ('creditos', 'cobro'));
exception when duplicate_object then null; end $$;
create index if not exists wa_mensajes_tel_canal_idx on wa_mensajes (telefono, canal, enviado_en desc);

-- El número de créditos queda registrado (así el de admin, mientras siga en ese proyecto, cuenta como créditos)
insert into wa_numeros (uso, proyecto, numero)
select 'creditos', '177187f4-8b19-457d-8675-1eed9b3f09ff', '9665-8360'
 where not exists (select 1 from wa_numeros where uso = 'creditos' and gestor_id is null);

create or replace function _wa_canal(p_proyecto text) returns text
language sql stable security definer set search_path = public as $$
  select case when coalesce(p_proyecto, '') <> ''
     and exists (select 1 from wa_numeros where activo and proyecto = p_proyecto and uso in ('cobro', 'admin'))
     and not exists (select 1 from wa_numeros where activo and proyecto = p_proyecto and uso = 'creditos')
    then 'cobro' else 'creditos' end
$$;
revoke all on function _wa_canal(text) from public, anon, authenticated;

-- Proyecto de BuilderBot del usuario para cobro (el suyo, o el de admin si es admin)
create or replace function cobro_wa_proyecto() returns text
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select proyecto from wa_numeros where activo and gestor_id = auth.uid() limit 1),
    (select n.proyecto from wa_numeros n join perfiles p on p.id = auth.uid() and p.activo and p.rol = 'admin'
      where n.activo and n.uso = 'admin' and n.gestor_id is null limit 1))
$$;
revoke all on function cobro_wa_proyecto() from public, anon;
grant execute on function cobro_wa_proyecto() to authenticated;

-- Mensajes del webhook: ahora con el proyecto de BuilderBot de donde llegan
drop function if exists wa_guardar_mensaje(text, text, text, text, text, text, text, timestamptz, bigint);
create or replace function wa_guardar_mensaje(p_tel text, p_nombre text, p_wamid text, p_autor text, p_tipo text, p_texto text,
  p_media_estado text, p_enviado_en timestamptz, p_evento_id bigint, p_proyecto text default null)
returns bigint language plpgsql security definer set search_path = public as $function$
declare v_id bigint; v_resumen text; v_canal text := _wa_canal(p_proyecto);
  v_nom text := case when p_autor = 'cliente' and lower(trim(coalesce(p_nombre, ''))) not in ('', 'unknown') then trim(p_nombre) end;
begin
  -- Número de cobro: solo el mensaje (la bandeja de créditos no lo ve)
  if v_canal = 'cobro' then
    insert into wa_mensajes (telefono, wamid, autor, tipo, texto, media_estado, enviado_en, evento_id, canal, proyecto)
    values (p_tel, nullif(p_wamid, ''), p_autor, coalesce(p_tipo, case when p_autor = 'sistema' then 'aviso' else 'text' end),
            nullif(p_texto, ''), case when p_autor = 'sistema' then null else p_media_estado end, p_enviado_en, p_evento_id, 'cobro', p_proyecto)
    on conflict (wamid) do nothing returning id into v_id;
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

-- Envíos desde VerifiCrédito (wa-enviar): con el proyecto de donde salen
drop function if exists wa_guardar_envio(text, text, uuid);
create or replace function wa_guardar_envio(p_tel text, p_texto text, p_usuario uuid, p_proyecto text default null)
returns bigint language plpgsql security definer set search_path = public as $function$
declare v_id bigint; v_canal text := _wa_canal(p_proyecto);
begin
  if v_canal = 'creditos' then
    insert into wa_conversaciones (telefono, ultimo_texto, ultimo_autor, ultimo_en, no_leidos)
    values (p_tel, p_texto, 'asesor', now(), 0)
    on conflict (telefono) do update set ultimo_texto = excluded.ultimo_texto, ultimo_autor = 'asesor', ultimo_en = now(), no_leidos = 0;
  end if;
  insert into wa_mensajes (telefono, autor, tipo, texto, enviado_en, enviado_por, canal, proyecto)
  values (p_tel, 'asesor', 'text', p_texto, now(), p_usuario, v_canal, p_proyecto)
  returning id into v_id;
  return v_id;
end $function$;
revoke all on function wa_guardar_envio(text, text, uuid, text) from public, anon, authenticated;

-- Casos y seguimientos de créditos: solo con mensajes de créditos
drop trigger if exists wa_caso_mensaje on wa_mensajes;
create trigger wa_caso_mensaje after insert on wa_mensajes
  for each row when (new.canal = 'creditos') execute function private.wa_caso_mensaje();

-- Chat de la ficha de Cobro: con número propio, solo los mensajes de ese número
create or replace function cobro_wa_chat(p_clave text, p_tel text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $function$
declare v_tels text[]; v_tel text; v_conv record; v_foto text; v_proy text := cobro_wa_proyecto();
  v_propio boolean := _wa_canal(cobro_wa_proyecto()) = 'cobro'; v_telefono text;
begin
  if cobro_wa_numero() is null then raise exception 'Aún no tiene un número de WhatsApp asignado'; end if;
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  select array_agg(tel) into v_tels from _cobro_tels(p_clave);
  v_tel := right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8);
  if v_tel = '' or not v_tel = any(coalesce(v_tels, '{}')) then
    -- el que ya tiene chat (el más reciente); si ninguno, el teléfono principal
    if v_propio then
      select right(m.telefono, 8) into v_tel from wa_mensajes m
       where m.canal = 'cobro' and m.proyecto = v_proy and right(m.telefono, 8) = any(coalesce(v_tels, '{}'))
       order by m.enviado_en desc limit 1;
    else
      select right(c.telefono, 8) into v_tel from wa_conversaciones c
       where right(c.telefono, 8) = any(coalesce(v_tels, '{}')) order by c.ultimo_en desc nulls last limit 1;
    end if;
    v_tel := coalesce(v_tel, v_tels[1]);
  end if;
  if v_propio then
    select m.telefono into v_telefono from wa_mensajes m
     where m.canal = 'cobro' and m.proyecto = v_proy and right(m.telefono, 8) = v_tel order by m.enviado_en desc limit 1;
  else
    select c.telefono, c.atendido_por, p.nombre atendido_nombre, c.ultimo_en, c.nombre into v_conv
      from wa_conversaciones c left join perfiles p on p.id = c.atendido_por where right(c.telefono, 8) = v_tel
      order by c.ultimo_en desc nulls last limit 1;
    v_telefono := v_conv.telefono;
  end if;
  select foto_path into v_foto from clientes
   where foto_path is not null and coalesce(nullif(trim(cod_yit), ''), _rf_key(nombre)) = p_clave limit 1;
  return jsonb_build_object(
    'tel', v_tel, 'tels', coalesce(to_jsonb(v_tels), '[]'), 'foto', v_foto, 'propio', v_propio, 'numero', cobro_wa_numero(),
    'telefono', coalesce(v_telefono, case when v_tel is not null then '504' || v_tel end),
    'atendido_por', case when v_propio then null else v_conv.atendido_por end,
    'atendido_nombre', case when v_propio then null else v_conv.atendido_nombre end,
    'nombre_wa', case when v_propio then null else v_conv.nombre end,
    'msjs', coalesce((select jsonb_agg(m order by m.enviado_en, m.id) from (
        select id, autor, tipo, texto, media_path, media_mime, media_estado, enviado_en, enviado_por
          from wa_mensajes
         where telefono = coalesce(v_telefono, '504' || v_tel)
           and (case when v_propio then canal = 'cobro' and proyecto = v_proy else canal = 'creditos' end)
         order by enviado_en desc, id desc limit 200) m), '[]'));
end $function$;
revoke all on function cobro_wa_chat(text, text) from public, anon;
grant execute on function cobro_wa_chat(text, text) to authenticated;

-- Para pasar a número propio cuando exista el proyecto de cobro en BuilderBot:
--   update wa_numeros set proyecto = '<proyecto de cobro>', numero = '<número>' where uso = 'admin' and gestor_id is null;
