-- WhatsApp: botones de respuestas rápidas arriba de la caja para escribir, ordenados por las más usadas (pedido de Somar 19-dic-2026).
-- usos = cuántas veces se envió cada respuesta desde el chat; usado_en = la última vez. La app llama wa_respuesta_usada al enviar.
alter table public.wa_respuestas add column if not exists usos int not null default 0;
alter table public.wa_respuestas add column if not exists usado_en timestamptz;

create or replace function public.wa_respuesta_usada(p_ids bigint[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.puede_ver_whatsapp() then raise exception 'Sin permiso para WhatsApp'; end if;
  update public.wa_respuestas set usos = usos + 1, usado_en = now() where id = any(p_ids);
end $$;
revoke all on function public.wa_respuesta_usada(bigint[]) from public, anon;
grant execute on function public.wa_respuesta_usada(bigint[]) to authenticated;

-- Punto de partida: lo que ya se envió antes de este cambio. A cada mensaje del equipo se le asigna la respuesta cuyo texto
-- (sus primeros 90 caracteres sin {cliente} ni {yo}) aparece más al inicio del mensaje; así un mensaje cuenta para una sola.
with r as (
  select id, left(trim((select x from regexp_split_to_table(trim(regexp_replace(texto, '\s+', ' ', 'g')), '\{(cliente|yo)\}') x order by length(trim(x)) desc limit 1)), 90) frag,
         length(texto) largo
  from public.wa_respuestas
), m as (
  select id, enviado_en, regexp_replace(coalesce(texto, ''), '\s+', ' ', 'g') tx from public.wa_mensajes where autor = 'asesor' and texto is not null
), par as (
  select distinct on (m.id) m.id mid, r.id rid, m.enviado_en
  from m join r on length(r.frag) >= 15 and position(r.frag in m.tx) > 0
  order by m.id, position(r.frag in m.tx), r.largo desc
), cnt as (select rid, count(*) n, max(enviado_en) ult from par group by rid)
update public.wa_respuestas w set usos = cnt.n, usado_en = cnt.ult from cnt where w.id = cnt.rid and w.usos = 0;
