-- 15-dic-2026: Estadísticas · prospectos que la asistente pasa a la asesora por día.
-- Cuenta los casos de WhatsApp con resultado «asesora» que pasó una persona (revisado_por); los que pasaron solos
-- por ser ya clientes (revisado_por nulo) no cuentan. Día en hora de Honduras.
create or replace function public.wa_pases_dia(p_desde date, p_hasta date)
returns table(dia date, pasado_por uuid, asesora uuid, n bigint, con_solicitud bigint, desembolsadas bigint)
language sql stable security definer set search_path = public as $$
  select (k.revisado_en at time zone 'America/Tegucigalpa')::date, k.revisado_por, k.asesor_id,
         count(*), count(k.solicitud_id),
         count(*) filter (where s.estado = 'desembolsada')
    from wa_casos k left join solicitudes s on s.id = k.solicitud_id
   where auth.uid() is not null and k.resultado = 'asesora' and k.revisado_por is not null and k.revisado_en is not null
     and (k.revisado_en at time zone 'America/Tegucigalpa')::date between p_desde and p_hasta
   group by 1, 2, 3
$$;
revoke all on function public.wa_pases_dia(date, date) from public, anon;
grant execute on function public.wa_pases_dia(date, date) to authenticated;
