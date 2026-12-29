-- (29-dic-2026) Ubicaciones que mandaron los clientes antes del arreglo del webhook (desde el 15-dic se descartaban).
-- Se pasan de wa_eventos a wa_mensajes con el mismo texto que ahora guarda wa-webhook ("Ubicación: lat, lng · nombre · dirección").
-- No toca wa_conversaciones: no suma "sin leer" ni cambia el último mensaje de la lista. Es seguro repetirlo (no duplica).
with ev as (
  select e.id, e.payload->>'projectId' as proyecto, e.payload->'data' as d,
         coalesce((e.payload->'data'->'raw'->'location'->>'latitude')::numeric, (e.payload->'data'->>'latitude')::numeric) as lat,
         coalesce((e.payload->'data'->'raw'->'location'->>'longitude')::numeric, (e.payload->'data'->>'longitude')::numeric) as lng
    from wa_eventos e
   where e.payload->>'eventName' = 'message.incoming' and e.payload->'data'->>'type' = 'location'
), x as (
  select ev.*, regexp_replace(d->>'from', '\D', '', 'g') as tel,
         nullif(coalesce(d->>'messageId', d->>'message_id', d->'raw'->>'id'), '') as wamid,
         coalesce(nullif(d->>'timestamp', ''), d->'raw'->>'timestamp')::numeric as ts
    from ev where lat is not null and lng is not null and abs(lat) <= 85 and abs(lng) <= 180 and not (lat = 0 and lng = 0)
)
insert into wa_mensajes (telefono, wamid, autor, tipo, texto, media_estado, enviado_en, evento_id, canal, proyecto)
select x.tel, x.wamid, case when (x.d->>'fromMe') = 'true' then 'asesor' else 'cliente' end, 'location',
       concat_ws(' · ', 'Ubicación: ' || to_char(x.lat, 'FM9990.000000') || ', ' || to_char(x.lng, 'FM9990.000000'),
                 nullif(left(regexp_replace(trim(x.d->'raw'->'location'->>'name'), '\s+', ' ', 'g'), 150), ''),
                 nullif(left(regexp_replace(trim(x.d->'raw'->'location'->>'address'), '\s+', ' ', 'g'), 150), '')),
       null, case when x.ts < 1e12 then to_timestamp(x.ts) else to_timestamp(x.ts / 1000) end, x.id,
       case when _wa_canal(x.proyecto) = 'cobro' then 'cobro' else 'creditos' end, x.proyecto
  from x
 where length(x.tel) >= 8 and x.ts > 0
   and not exists (select 1 from wa_mensajes m where m.evento_id = x.id)
   and (x.wamid is null or not exists (select 1 from wa_mensajes m where m.wamid = x.wamid))
on conflict (wamid) do nothing;
