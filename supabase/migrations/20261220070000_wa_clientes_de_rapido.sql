-- 20-dic-2026: la bandeja de WhatsApp ahora carga todos los chats (antes solo los 300 más recientes).
-- wa_clientes_de comparaba cada teléfono contra cada cliente (cruce de 863 × clientes con expresiones regulares)
-- y con todos los chats tardaba unos 6 segundos. Ahora limpia una sola vez los teléfonos de los clientes y cruza
-- por igualdad (unos 15 ms). Devuelve lo mismo: si un número coincide con varios clientes, gana el que lo tiene
-- como teléfono principal y luego el cliente más reciente.
create or replace function public.wa_clientes_de(p_tels text[])
returns table(tel8 text, cliente_id bigint, nombre text)
language sql stable security definer set search_path = public as $$
  with t as (
    select distinct right(regexp_replace(x, '\D', '', 'g'), 8) t8 from unnest(p_tels) x
  ), cl as materialized (
    select c.id, c.nombre,
           right(regexp_replace(coalesce(c.telefono, ''), '\D', '', 'g'), 8) t1,
           right(regexp_replace(coalesce(c.telefono2, ''), '\D', '', 'g'), 8) t2
    from clientes c
  ), m as (
    select t.t8, cl.id, cl.nombre, 1 pri from t join cl on cl.t1 = t.t8
    union all
    select t.t8, cl.id, cl.nombre, 0 pri from t join cl on cl.t2 = t.t8
  )
  select distinct on (m.t8) m.t8, m.id::bigint, m.nombre
  from m
  where auth.uid() is not null and length(m.t8) = 8
  order by m.t8, m.pri desc, m.id desc
$$;
revoke all on function public.wa_clientes_de(text[]) from public, anon;
grant execute on function public.wa_clientes_de(text[]) to authenticated;
