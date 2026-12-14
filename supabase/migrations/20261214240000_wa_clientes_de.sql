-- WhatsApp: nombre del cliente registrado con ese número (teléfono o teléfono 2)
create or replace function public.wa_clientes_de(p_tels text[])
returns table(tel8 text, cliente_id bigint, nombre text)
language sql stable security definer set search_path = public as $$
  select distinct on (t.t8) t.t8, c.id::bigint, c.nombre
  from (select distinct right(regexp_replace(x,'\D','','g'),8) t8 from unnest(p_tels) x) t
  join clientes c on right(regexp_replace(coalesce(c.telefono,''),'\D','','g'),8) = t.t8
                  or right(regexp_replace(coalesce(c.telefono2,''),'\D','','g'),8) = t.t8
  where auth.uid() is not null and length(t.t8) = 8
  order by t.t8, (right(regexp_replace(coalesce(c.telefono,''),'\D','','g'),8) = t.t8) desc, c.id desc
$$;
revoke all on function public.wa_clientes_de(text[]) from public, anon;
grant execute on function public.wa_clientes_de(text[]) to authenticated;
