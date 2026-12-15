-- Aviso al gestor cuando llega la hora de una promesa de pago.
--  · Promesa con hora: aviso individual a esa hora (cron cada 5 min).
--  · Promesa sin hora: un resumen a las 8:30 a. m. del día de la promesa ("Tienes N promesas de pago para hoy").
-- Destinatario: quien registró la promesa si lleva esa cartera; si no (supervisor/admin), los que llevan la cartera;
-- si nadie la lleva, quien la registró. Solo promesas pendientes del día (no se avisan las viejas).

alter table public.cobro_promesas add column if not exists avisado_en timestamptz;

-- Las pendientes de hoy y de días anteriores no se avisan al publicar esto (ya pasó la jornada)
update public.cobro_promesas set avisado_en = now()
 where estado = 'pendiente' and avisado_en is null and fecha <= (now() at time zone 'America/Tegucigalpa')::date;

create or replace function private._promesa_destinos(p_autor uuid, p_cartera smallint)
returns uuid[] language sql stable security definer set search_path = public as $$
  select case
    when p_cartera is null or exists (select 1 from perfiles where id = p_autor and activo and p_cartera = any(carteras)) then array[p_autor]
    else coalesce(nullif((select array_agg(id) from perfiles where activo and p_cartera = any(carteras)), '{}'), array[p_autor])
  end
$$;

create or replace function private.avisar_promesas()
returns void language plpgsql security definer set search_path = public as $$
declare
  ahora timestamp := now() at time zone 'America/Tegucigalpa';
  hoy date := ahora::date;
  r record;
  hl text;
begin
  -- 1) Con hora: aviso cuando llega la hora
  for r in select id, clave, nombre, monto, hora, autor_id, cartera_id from cobro_promesas
            where estado = 'pendiente' and avisado_en is null and hora is not null
              and fecha = hoy and (fecha + hora) <= ahora
            order by hora limit 100
  loop
    hl := to_char(r.hora, 'FMHH12:MI') || case when extract(hour from r.hora) < 12 then ' a. m.' else ' p. m.' end;
    perform private.push_directo(private._promesa_destinos(r.autor_id, r.cartera_id),
      '⏰ Promesa de pago: ' || initcap(lower(r.nombre)),
      'Prometió pagar L ' || to_char(r.monto, 'FM999,999,990') || ' a las ' || hl || '. Llámelo para confirmar el pago.',
      null, 'prom-' || r.clave);
    update cobro_promesas set avisado_en = now() where id = r.id;
  end loop;

  -- 2) Sin hora: resumen por persona desde las 8:30 a. m. del día
  if ahora::time >= time '08:30' then
    for r in select d.persona, count(*) n, sum(p.monto) total,
                    string_agg(initcap(lower(p.nombre)), ', ' order by p.monto desc) nombres, array_agg(p.id) ids
               from cobro_promesas p
               cross join lateral unnest(private._promesa_destinos(p.autor_id, p.cartera_id)) d(persona)
              where p.estado = 'pendiente' and p.avisado_en is null and p.hora is null and p.fecha = hoy
              group by d.persona
    loop
      perform private.push_directo(array[r.persona],
        '⏰ ' || case when r.n = 1 then 'Tiene 1 promesa de pago para hoy' else 'Tiene ' || r.n || ' promesas de pago para hoy' end,
        case when r.n <= 3 then r.nombres || '. ' else '' end || 'Total L ' || to_char(r.total, 'FM999,999,990') || '. Llámelos para confirmar el pago.',
        null, 'prom-dia-' || hoy);
      update cobro_promesas set avisado_en = now() where id = any(r.ids);
    end loop;
  end if;
end $$;

revoke all on function private.avisar_promesas() from public, anon, authenticated;
revoke all on function private._promesa_destinos(uuid, smallint) from public, anon, authenticated;

-- Si se cambia la fecha u hora de la promesa, se vuelve a avisar
create or replace function private.promesa_reavisar()
returns trigger language plpgsql as $$
begin
  if new.fecha is distinct from old.fecha or new.hora is distinct from old.hora then new.avisado_en := null; end if;
  return new;
end $$;
drop trigger if exists zz_promesa_reavisar on public.cobro_promesas;
create trigger zz_promesa_reavisar before update on public.cobro_promesas
  for each row execute function private.promesa_reavisar();

select cron.unschedule('vc_promesas') where exists (select 1 from cron.job where jobname = 'vc_promesas');
select cron.schedule('vc_promesas', '*/5 * * * *', 'select private.avisar_promesas()');
