-- WhatsApp (pedido de Somar 16-dic-2026):
-- 1) Cuando el cliente manda varias fotos juntas (álbum) u otro tipo que WhatsApp Cloud no soporta (error 131051),
--    BuilderBot lo reenvía como texto «Mmm, entiendo. Continúa.» y se guardaba como mensaje del cliente.
--    Ahora es una nota del sistema (autor 'sistema', tipo 'aviso'): no cuenta como mensaje del cliente ni de nosotros,
--    no suma a sin leer, no cambia el último mensaje del chat y no mueve casos ni seguimientos.
-- 2) Los mensajes que se escriben desde el celular de WhatsApp Business llegan con nombre «Unknown» y borraban el nombre
--    de WhatsApp del cliente. El nombre solo se toma de mensajes del cliente y nunca «Unknown».

alter table public.wa_mensajes drop constraint if exists wa_mensajes_autor_check;
alter table public.wa_mensajes add constraint wa_mensajes_autor_check check (autor = any (array['cliente','bot','asesor','sistema']));

create or replace function public.wa_guardar_mensaje(p_tel text, p_nombre text, p_wamid text, p_autor text, p_tipo text, p_texto text,
  p_media_estado text, p_enviado_en timestamp with time zone, p_evento_id bigint) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_resumen text;
  v_nom text := case when p_autor = 'cliente' and lower(trim(coalesce(p_nombre, ''))) not in ('', 'unknown') then trim(p_nombre) end;
begin
  if p_autor = 'sistema' then
    insert into wa_conversaciones (telefono, nombre, ultimo_en) values (p_tel, v_nom, p_enviado_en) on conflict (telefono) do nothing;
    insert into wa_mensajes (telefono, wamid, autor, tipo, texto, media_estado, enviado_en, evento_id)
    values (p_tel, nullif(p_wamid, ''), 'sistema', coalesce(p_tipo, 'aviso'), nullif(p_texto, ''), null, p_enviado_en, p_evento_id)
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
  insert into wa_mensajes (telefono, wamid, autor, tipo, texto, media_estado, enviado_en, evento_id)
  values (p_tel, nullif(p_wamid, ''), p_autor, coalesce(p_tipo, 'text'), nullif(p_texto, ''), p_media_estado, p_enviado_en, p_evento_id)
  on conflict (wamid) do nothing
  returning id into v_id;
  return v_id;
end $$;

-- Las notas del sistema no mueven casos ni seguimientos (misma función, se agrega la salida al inicio)
do $$
declare src text;
begin
  select prosrc into src from pg_proc where proname = 'wa_caso_mensaje' and pronamespace = 'private'::regnamespace;
  if position($q$not in ('cliente', 'asesor', 'bot')$q$ in src) = 0 then
    if position($q$begin
  if new.autor = 'cliente' then$q$ in src) = 0 then raise exception 'wa_caso_mensaje cambió: revisar a mano'; end if;
    src := replace(src, $q$begin
  if new.autor = 'cliente' then$q$, $q$begin
  if new.autor not in ('cliente', 'asesor', 'bot') then return null; end if;
  if new.autor = 'cliente' then$q$);
    execute format('create or replace function private.wa_caso_mensaje() returns trigger language plpgsql security definer set search_path = public as %L', src);
  end if;
end $$;

-- Arreglo de lo que ya estaba guardado
-- a) los avisos de álbum o tipo no soportado pasan a notas del sistema
update public.wa_mensajes m set autor = 'sistema', tipo = 'aviso',
  texto = case when e.payload->'data'->'raw'->'unsupported'->>'type' = 'album'
               then 'El cliente envió varias fotos juntas. Las fotos llegan aparte, justo abajo.'
               else 'El cliente envió un tipo de mensaje que WhatsApp no deja ver aquí (por ejemplo, una encuesta, un contacto o una ubicación en vivo). Revíselo en el celular.' end
  from public.wa_eventos e
 where e.id = m.evento_id and m.autor = 'cliente'
   and (e.payload->'data'->'raw' ? 'unsupported'
        or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(e.payload->'data'->'raw'->'errors') = 'array' then e.payload->'data'->'raw'->'errors' else '[]'::jsonb end) x where x->>'code' = '131051'));

-- b) el último mensaje que se ve en la lista, si era uno de esos avisos
update public.wa_conversaciones w set ultimo_texto = coalesce(u.texto, case u.tipo when 'image' then 'Foto' when 'document' then 'Documento'
         when 'audio' then 'Audio' when 'video' then 'Video' when 'sticker' then 'Sticker' else 'Mensaje' end), ultimo_autor = u.autor
  from (select distinct on (x.telefono) x.telefono, x.texto, x.tipo, x.autor from public.wa_mensajes x
         where x.autor <> 'sistema' order by x.telefono, x.enviado_en desc, x.id desc) u
 where u.telefono = w.telefono and w.ultimo_texto like '%Mmm, entiendo. Continúa.%';

-- c) el nombre de WhatsApp que borró el «Unknown»: se toma del último mensaje del cliente que sí lo traía
update public.wa_conversaciones w set nombre = n.nom
  from (select distinct on (regexp_replace(e.payload->'data'->>'from', '\D', '', 'g'))
               regexp_replace(e.payload->'data'->>'from', '\D', '', 'g') tel,
               trim(coalesce(e.payload->'data'->>'pushName', e.payload->'data'->>'name')) nom
          from public.wa_eventos e
         where e.payload->>'eventName' = 'message.incoming' and coalesce(e.payload->'data'->>'fromMe', 'false') <> 'true'
           and lower(trim(coalesce(e.payload->'data'->>'pushName', e.payload->'data'->>'name', ''))) not in ('', 'unknown')
         order by regexp_replace(e.payload->'data'->>'from', '\D', '', 'g'), e.id desc) n
 where n.tel = w.telefono and (w.nombre is null or lower(trim(w.nombre)) in ('', 'unknown'));
update public.wa_conversaciones set nombre = null where lower(trim(nombre)) = 'unknown';
