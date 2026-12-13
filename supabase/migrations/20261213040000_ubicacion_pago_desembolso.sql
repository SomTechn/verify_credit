-- Fase 3: guardar la ubicación del momento (no en tiempo real) al registrar un pago y al confirmar un desembolso.
-- Las visitas y las verificaciones ya guardan su ubicación. Solo la ven el administrador y quien tenga perfiles.ver_gps.

create table if not exists public.ubicacion_momento (
  id bigserial primary key,
  evento text not null check (evento in ('pago', 'desembolso')),
  abono_id bigint references public.prestamos_abonos(id) on delete cascade,
  solicitud_id bigint references public.solicitudes(id) on delete cascade,
  user_id uuid not null default auth.uid(),
  lat double precision,
  lng double precision,
  precision_m integer,
  motivo text check (motivo in ('sin_permiso', 'no_disponible')),
  en timestamptz not null default now(),
  check ((evento = 'pago' and abono_id is not null and solicitud_id is null) or (evento = 'desembolso' and solicitud_id is not null and abono_id is null)),
  check ((lat is not null and lng is not null and motivo is null) or (lat is null and lng is null and motivo is not null))
);
create unique index if not exists ubicacion_momento_abono_uq on public.ubicacion_momento (abono_id) where evento = 'pago';
create unique index if not exists ubicacion_momento_sol_uq on public.ubicacion_momento (solicitud_id) where evento = 'desembolso';
alter table public.ubicacion_momento enable row level security;
revoke all on public.ubicacion_momento from anon, authenticated;

-- Lo llama la app justo después de guardar el pago o el desembolso. Solo quien lo hizo, y en los 30 minutos siguientes.
create or replace function public.ubicacion_momento_guardar(p_evento text, p_ref bigint, p_lat double precision, p_lng double precision, p_precision integer, p_motivo text)
returns void language plpgsql security definer set search_path to 'public' as $$
declare v_ok boolean;
begin
  if auth.uid() is null then raise exception 'Sin sesión'; end if;
  if p_lat is not null and (p_lat not between -90 and 90 or p_lng is null or p_lng not between -180 and 180) then raise exception 'Ubicación inválida'; end if;
  if p_lat is null and coalesce(p_motivo, '') not in ('sin_permiso', 'no_disponible') then raise exception 'Falta el motivo sin ubicación'; end if;
  if p_evento = 'pago' then
    select true into v_ok from prestamos_abonos where id = p_ref and creado_por = auth.uid() and creado_en > now() - interval '30 minutes';
    if v_ok is null then raise exception 'Pago no encontrado'; end if;
    insert into ubicacion_momento (evento, abono_id, lat, lng, precision_m, motivo)
    values ('pago', p_ref, p_lat, case when p_lat is null then null else p_lng end, case when p_lat is null then null else p_precision end, case when p_lat is null then p_motivo end)
    on conflict (abono_id) where evento = 'pago' do nothing;
  elsif p_evento = 'desembolso' then
    select true into v_ok from solicitudes where id = p_ref and estado = 'desembolsada' and desembolsado_por = auth.uid() and desembolsado_en > now() - interval '30 minutes';
    if v_ok is null then raise exception 'Desembolso no encontrado'; end if;
    insert into ubicacion_momento (evento, solicitud_id, lat, lng, precision_m, motivo)
    values ('desembolso', p_ref, p_lat, case when p_lat is null then null else p_lng end, case when p_lat is null then null else p_precision end, case when p_lat is null then p_motivo end)
    on conflict (solicitud_id) where evento = 'desembolso' do nothing;
  else
    raise exception 'Evento inválido';
  end if;
end $$;

-- Para la ficha del cliente y la solicitud. Vacío para quien no puede ver GPS.
create or replace function public.ubicacion_momento_ver(p_abonos bigint[], p_solicitudes bigint[])
returns jsonb language sql stable security definer set search_path to 'public' as $$
  select case when not puede_ver_gps() then '[]'::jsonb else coalesce((
    select jsonb_agg(jsonb_build_object('evento', u.evento, 'ref', coalesce(u.abono_id, u.solicitud_id), 'lat', u.lat, 'lng', u.lng,
      'precision', u.precision_m, 'motivo', u.motivo, 'en', u.en, 'por', pf.nombre) order by u.en)
    from ubicacion_momento u left join perfiles pf on pf.id = u.user_id
    where (u.evento = 'pago' and u.abono_id = any(coalesce(p_abonos, '{}')))
       or (u.evento = 'desembolso' and u.solicitud_id = any(coalesce(p_solicitudes, '{}')))), '[]'::jsonb) end
$$;

revoke all on function public.ubicacion_momento_guardar(text, bigint, double precision, double precision, integer, text) from public, anon;
revoke all on function public.ubicacion_momento_ver(bigint[], bigint[]) from public, anon;
grant execute on function public.ubicacion_momento_guardar(text, bigint, double precision, double precision, integer, text) to authenticated;
grant execute on function public.ubicacion_momento_ver(bigint[], bigint[]) to authenticated;
