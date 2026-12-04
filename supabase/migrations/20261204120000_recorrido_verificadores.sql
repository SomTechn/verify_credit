-- Recorrido diario de los verificadores (solo admin) y paso "Tomar verificación".
-- 1) El verificador toma la verificación cuando se la asignan (hora y GPS, como los demás pasos).
-- 2) solicitudes.verif_paso resume en qué va la verificación (para las tarjetas; sin horas).
-- 3) verif_recorrido(fecha, verificador): pasos del día con horas y GPS, solo administrador.

alter table verificacion_items
  add column if not exists tomada_en timestamptz,
  add column if not exists tomada_por uuid references perfiles(id),
  add column if not exists tomada_lat double precision,
  add column if not exists tomada_lng double precision;
-- Igual que los demás pasos: la hora se puede leer, las coordenadas no (solo por RPC con permiso)
grant select (tomada_en, tomada_por) on verificacion_items to authenticated;

alter table solicitudes add column if not exists verif_paso text;

-- En qué va la verificación: llegada_<lugar> | en_camino_<lugar> | verificada | verificado_<lugar> | tomada | null
create or replace function _verif_paso(p_sid bigint) returns text
language sql stable security definer set search_path to 'public' as $$
  select coalesce(
    (select 'llegada_' || item from verificacion_items where solicitud_id = p_sid and item in ('domicilio','trabajo') and llegada_en is not null and not completado order by llegada_en desc limit 1),
    (select 'en_camino_' || item from verificacion_items where solicitud_id = p_sid and item in ('domicilio','trabajo') and en_camino_en is not null and llegada_en is null and not completado order by en_camino_en desc limit 1),
    (select 'verificada' from verificacion_items where solicitud_id = p_sid having count(*) > 0 and bool_and(completado)),
    (select 'verificado_' || item from verificacion_items where solicitud_id = p_sid and item in ('domicilio','trabajo') and completado order by completado_en desc nulls last limit 1),
    (select 'tomada' from verificacion_items where solicitud_id = p_sid and (tomada_en is not null or completado) limit 1))
$$;

create or replace function tg_verif_paso() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare v_sid bigint := coalesce(new.solicitud_id, old.solicitud_id); v text := _verif_paso(v_sid);
begin
  update solicitudes set verif_paso = v where id = v_sid and verif_paso is distinct from v;
  return null;
end $$;
create trigger verif_paso after insert or update or delete on verificacion_items for each row execute function tg_verif_paso();

-- Si cambian el verificador, la toma del anterior se quita (solo en lugares sin empezar)
create or replace function tg_verif_reasignada() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if new.verificador_id is distinct from old.verificador_id then
    update verificacion_items set tomada_en = null, tomada_por = null, tomada_lat = null, tomada_lng = null
     where solicitud_id = new.id and tomada_en is not null and not completado and en_camino_en is null
       and (item <> 'trabajo' or new.verificador_trabajo_id is null);
  end if;
  if new.verificador_trabajo_id is distinct from old.verificador_trabajo_id then
    update verificacion_items set tomada_en = null, tomada_por = null, tomada_lat = null, tomada_lng = null
     where solicitud_id = new.id and item = 'trabajo' and tomada_en is not null and not completado and en_camino_en is null;
  end if;
  return null;
end $$;
create trigger verif_reasignada after update of verificador_id, verificador_trabajo_id on solicitudes for each row execute function tg_verif_reasignada();

-- Tomar la verificación: marca los lugares asignados a quien la toma
create or replace function tomar_verificacion(p_id bigint, p_lat double precision default null, p_lng double precision default null, p_ts timestamptz default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare s solicitudes; t timestamptz := now(); n int; yo uuid := auth.uid(); adm boolean := coalesce(mi_rol(),'') = 'admin';
begin
  if not tiene_rol('verificador') then raise exception 'Sin permiso'; end if;
  if p_ts is not null and p_ts <= now() and p_ts > now() - interval '24 hours' then t := p_ts; end if;
  select * into s from solicitudes where id = p_id;
  if s.id is null then raise exception 'Solicitud no encontrada'; end if;
  if s.estado <> 'por_verificar' and not adm then raise exception 'La solicitud no está por verificar'; end if;
  if s.verificador_id is null and s.estado = 'por_verificar' then
    update solicitudes set verificador_id = yo where id = p_id returning * into s;
    perform _evento(p_id, 'verificador_asignado', null, null, (select nombre from perfiles where id = yo));
  end if;
  update verificacion_items v set tomada_en = t, tomada_por = yo, tomada_lat = p_lat, tomada_lng = p_lng
   where v.solicitud_id = p_id and v.tomada_en is null and not v.completado
     and (adm or (case when v.item = 'trabajo' then coalesce(s.verificador_trabajo_id, s.verificador_id) else s.verificador_id end) = yo);
  get diagnostics n = row_count;
  if n = 0 and not exists (select 1 from verificacion_items v where v.solicitud_id = p_id and v.tomada_en is not null
       and (case when v.item = 'trabajo' then coalesce(s.verificador_trabajo_id, s.verificador_id) else s.verificador_id end) = yo) and not adm then
    raise exception 'Esta verificación está asignada a otro verificador';
  end if;
  return jsonb_build_object('tomados', n);
end $$;
revoke all on function tomar_verificacion(bigint, double precision, double precision, timestamptz) from public, anon;
grant execute on function tomar_verificacion(bigint, double precision, double precision, timestamptz) to authenticated;

-- "Voy en camino" o completar sin haber tomado (versiones viejas o cola sin señal): cuenta como tomada en ese momento
create or replace function tg_verif_toma_auto() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if new.tomada_en is null and (new.en_camino_en is not null or new.completado) then
    new.tomada_en := coalesce(new.en_camino_en, new.completado_en, now());
    new.tomada_por := coalesce(new.tomada_por, auth.uid());
  end if;
  return new;
end $$;
create trigger verif_toma_auto before update on verificacion_items for each row execute function tg_verif_toma_auto();

-- Recorrido de un día (solo admin): cada lugar con actividad ese día y lo que sigue por verificar
create or replace function verif_recorrido(p_fecha date default null, p_verificador uuid default null)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare d date := coalesce(p_fecha, (now() at time zone 'America/Tegucigalpa')::date);
  t0 timestamptz := (d::timestamp at time zone 'America/Tegucigalpa'); t1 timestamptz := ((d + 1)::timestamp at time zone 'America/Tegucigalpa');
  hoy boolean := d = (now() at time zone 'America/Tegucigalpa')::date; r jsonb;
begin
  if coalesce(mi_rol(),'') <> 'admin' then raise exception 'Solo el administrador puede ver el recorrido de los verificadores'; end if;
  with base as (
    select v.*, s.codigo, s.nombre_cliente, s.estado, s.tipo, s.forma_desembolso, s.verif_paso, s.estado_desde, s.en_espera,
      coalesce(case when v.item = 'trabajo' then coalesce(s.verificador_trabajo_id, s.verificador_id) else s.verificador_id end, v.tomada_por, v.actualizado_por) as ver,
      case when v.item = 'trabajo' then s.trab_lat else s.dom_lat end as ref_lat,
      case when v.item = 'trabajo' then s.trab_lng else s.dom_lng end as ref_lng,
      nullif(concat_ws(', ', case when v.item = 'trabajo' then s.trab_sector else s.dom_sector end, case when v.item = 'trabajo' then s.trab_ciudad else s.dom_ciudad end), '') as lugar,
      greatest(v.tomada_en, v.en_camino_en, v.llegada_en, v.completado_en) as ultimo
    from verificacion_items v join solicitudes s on s.id = v.solicitud_id
    where not coalesce(s.importado, false) and (
      (v.tomada_en >= t0 and v.tomada_en < t1) or (v.en_camino_en >= t0 and v.en_camino_en < t1) or (v.llegada_en >= t0 and v.llegada_en < t1)
      or (v.completado and v.completado_en >= t0 and v.completado_en < t1)
      or (hoy and s.estado = 'por_verificar' and not v.completado))
  )
  select jsonb_build_object(
    'fecha', d, 'hoy', hoy,
    'verificadores', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'activo', p.activo) order by p.nombre)
        from perfiles p where (p.rol = 'verificador' and p.activo) or p.id in (select ver from base)), '[]'::jsonb),
    'items', coalesce((select jsonb_agg(jsonb_build_object(
        'id', b.id, 'sid', b.solicitud_id, 'codigo', b.codigo, 'cliente', b.nombre_cliente, 'estado', b.estado, 'tipo', b.tipo, 'forma', b.forma_desembolso,
        'en_espera', b.en_espera, 'paso', b.verif_paso, 'estado_desde', b.estado_desde, 'item', b.item, 'ver', b.ver, 'lugar', b.lugar, 'nota', b.nota,
        'tomada_en', b.tomada_en, 'tomada_lat', b.tomada_lat, 'tomada_lng', b.tomada_lng,
        'en_camino_en', b.en_camino_en, 'en_camino_lat', b.en_camino_lat, 'en_camino_lng', b.en_camino_lng,
        'llegada_en', b.llegada_en, 'llegada_lat', b.llegada_lat, 'llegada_lng', b.llegada_lng,
        'completado', b.completado, 'completado_en', b.completado_en, 'lat', b.lat, 'lng', b.lng,
        'ref_lat', b.ref_lat, 'ref_lng', b.ref_lng) order by b.ultimo nulls last, b.id)
      from base b where p_verificador is null or b.ver = p_verificador), '[]'::jsonb)
  ) into r;
  return r;
end $$;
revoke all on function verif_recorrido(date, uuid) from public, anon;
grant execute on function verif_recorrido(date, uuid) to authenticated;

-- Estado inicial de las solicitudes que siguen por verificar
update solicitudes s set verif_paso = _verif_paso(s.id) where s.estado = 'por_verificar' and s.verif_paso is distinct from _verif_paso(s.id);

-- Punto GPS de la toma (mismo permiso que verif_gps: admin o autorizados)
create or replace function verif_gps_toma(p_ids bigint[])
returns table(id bigint, tomada_lat double precision, tomada_lng double precision)
language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not puede_ver_gps() then raise exception 'Sin permiso para ver la ubicación de las verificaciones'; end if;
  return query select v.id, v.tomada_lat, v.tomada_lng from verificacion_items v where v.solicitud_id = any(p_ids) and v.tomada_en is not null;
end $$;
revoke all on function verif_gps_toma(bigint[]) from public, anon;
grant execute on function verif_gps_toma(bigint[]) to authenticated;
