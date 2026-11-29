-- Tiempos de Verify sin el almuerzo (marcajes de Mi Planilla: pl_marcajes tipo almuerzo_inicio / almuerzo_fin)
-- Regla: en cada paso se descuenta el almuerzo de la persona responsable de ese paso
--   Captura y Completar datos = asesor; Análisis = quien tomó el análisis; Verificación = verificador asignado.
--   Espera de análisis y Desembolso no tienen responsable fijo: no se descuenta.
-- Un almuerzo sin marcar el regreso cuenta como máximo 2 horas.

insert into parametros (clave, valor) values ('descontar_almuerzo', 1), ('almuerzo_max_min', 120)
on conflict (clave) do nothing;

alter table eventos add column if not exists almuerzo_seg int not null default 0;

-- Intervalos de almuerzo (hora real) de un usuario entre dos fechas, dentro del horario hábil
create or replace function almuerzo_intervalos(p_user uuid, p_desde date, p_hasta date)
returns table(i timestamptz, f timestamptz, abierto boolean)
language sql stable security definer set search_path = public as $$
  with l as (
    select m.fecha,
           min(m.marcado_en) filter (where m.tipo = 'almuerzo_inicio') ini,
           max(m.marcado_en) filter (where m.tipo = 'almuerzo_fin') fin
      from pl_marcajes m join pl_empleados e on e.id = m.empleado_id
     where e.user_id = p_user and m.tipo in ('almuerzo_inicio','almuerzo_fin')
       and not coalesce(m.anulado, false) and coalesce(m.estado, '') <> 'rechazado'
       and m.fecha between p_desde and p_hasta
     group by m.fecha),
  d as (
    select fecha, ini,
           case when fin is not null and fin > ini then fin
                else least(ini + make_interval(mins => coalesce(p('almuerzo_max_min'), 120)::int), now()) end fin,
           (fin is null or fin <= ini) abierto
      from l where ini is not null and es_dia_habil(fecha))
  select z.i, z.f, z.abierto from (select greatest(ini, (fecha::timestamp + make_interval(secs => coalesce(p('hora_inicio'), 8.5) * 3600)) at time zone 'America/Tegucigalpa') as i,
         least(fin, (fecha::timestamp + make_interval(secs => (case when extract(isodow from fecha) = 6 then coalesce(p('hora_cierre_sab'), 12) else coalesce(p('hora_cierre_lv'), 16.5) end) * 3600)) at time zone 'America/Tegucigalpa') as f,
         abierto
    from d) z where z.f > z.i;
$$;

-- Segundos de almuerzo de un usuario dentro de [t0, t1]
create or replace function almuerzo_seg(p_user uuid, t0 timestamptz, t1 timestamptz)
returns int language sql stable security definer set search_path = public as $$
  select case when p_user is null or t0 is null or t1 is null or t1 <= t0 or coalesce(p('descontar_almuerzo'), 1) = 0 then 0
    else coalesce((select round(sum(greatest(0, extract(epoch from least(a.f, t1) - greatest(a.i, t0)))))::int
        from almuerzo_intervalos(p_user, (t0 at time zone 'America/Tegucigalpa')::date, (t1 at time zone 'America/Tegucigalpa')::date) a), 0) end;
$$;

-- Persona responsable de cada paso
create or replace function resp_paso(s solicitudes, p_estado text)
returns uuid language sql stable set search_path = public as $$
  select case p_estado
    when 'borrador' then s.asesor_id
    when 'aprobada' then s.asesor_id
    when 'en_analisis' then s.analisis_tomado_por
    when 'por_verificar' then s.verificador_id
    else null end;
$$;

-- Segundos hábiles sin el almuerzo de la persona indicada
create or replace function segundos_habiles_u(t0 timestamptz, t1 timestamptz, p_user uuid)
returns int language sql stable security definer set search_path = public as $$
  select case when segundos_habiles(t0, t1) is null then null
              else greatest(0, segundos_habiles(t0, t1) - almuerzo_seg(p_user, t0, t1)) end;
$$;

create or replace function tg_evento_duracion() returns trigger
language plpgsql security definer set search_path = public as $$
declare prev timestamptz; s solicitudes; alm int := 0;
begin
  if new.de_estado is not null then
    select max(creado_en) into prev from eventos
     where solicitud_id = new.solicitud_id and a_estado is not null;
    if prev is null then select creado_en into prev from solicitudes where id = new.solicitud_id; end if;
    select * into s from solicitudes where id = new.solicitud_id;
    alm := almuerzo_seg(resp_paso(s, new.de_estado), prev, new.creado_en);
    new.duracion_seg := greatest(0, round(extract(epoch from new.creado_en - prev)))::int;
    new.almuerzo_seg := alm;
    new.duracion_habil_seg := greatest(0, coalesce(segundos_habiles(prev, new.creado_en), 0) - alm);
  end if;
  return new;
end $$;

-- Tiempo total: sin el almuerzo de los pasos ya cerrados ni el del paso que se cierra ahora
do $$
declare d text;
begin
  d := pg_get_functiondef('tg_solicitud_estado'::regproc);
  d := replace(d, 'new.duracion_total_habil_seg := segundos_habiles(new.creado_en, now());',
    'new.duracion_total_habil_seg := greatest(0, coalesce(segundos_habiles(new.creado_en, now()), 0)
        - coalesce((select sum(almuerzo_seg) from eventos where solicitud_id = new.id), 0)
        - almuerzo_seg(resp_paso(old, old.estado), old.estado_desde, now()));');
  if position('almuerzo_seg' in d) = 0 then raise exception 'No se encontró la línea del total hábil'; end if;
  execute d;
end $$;

-- Quién está en almuerzo ahora y los intervalos de los últimos días (para los cronómetros de la app)
create or replace function almuerzos_estado(p_dias int default 10)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r jsonb;
begin
  if not tiene_rol('asesor','analista','verificador') then raise exception 'Sin permiso'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('u', x.uid, 'i', x.i, 'f', x.f, 'a', x.abierto)), '[]'::jsonb) into r
    from (select pf.id uid, a.i, a.f, a.abierto
            from perfiles pf
            join lateral almuerzo_intervalos(pf.id, (now() at time zone 'America/Tegucigalpa')::date - p_dias, (now() at time zone 'America/Tegucigalpa')::date) a on true
           where pf.activo and pf.rol <> 'gestor') x;
  return jsonb_build_object('ahora', now(), 'int', r, 'activo', coalesce(p('descontar_almuerzo'), 1) <> 0,
    'en', (select coalesce(jsonb_agg(jsonb_build_object('u', e->>'u', 'd', e->>'i')), '[]'::jsonb)
             from jsonb_array_elements(r) e where (e->>'a')::boolean and (e->>'f')::timestamptz >= now()));
end $$;
grant execute on function almuerzos_estado(int) to authenticated;

revoke execute on function almuerzo_intervalos(uuid, date, date), almuerzo_seg(uuid, timestamptz, timestamptz), segundos_habiles_u(timestamptz, timestamptz, uuid) from public, anon, authenticated;

-- Historial desde que hay marcajes de almuerzo (6-nov): se recalculan los pasos y los totales ya cerrados
update eventos e set almuerzo_seg = a.alm,
       duracion_habil_seg = greatest(0, coalesce(segundos_habiles(e.creado_en - make_interval(secs => e.duracion_seg), e.creado_en), 0) - a.alm)
  from (select ev.id, almuerzo_seg(resp_paso(s, ev.de_estado), ev.creado_en - make_interval(secs => ev.duracion_seg), ev.creado_en) alm
          from eventos ev join solicitudes s on s.id = ev.solicitud_id
         where ev.de_estado is not null and ev.duracion_seg is not null and ev.creado_en >= '2026-11-06') a
 where e.id = a.id and a.alm > 0;

alter table solicitudes disable trigger solicitud_touch;
update solicitudes s set duracion_total_habil_seg = greatest(0, coalesce(segundos_habiles(s.creado_en, s.cerrado_en), 0) - x.alm)
  from (select solicitud_id, sum(almuerzo_seg) alm from eventos group by 1 having sum(almuerzo_seg) > 0) x
 where x.solicitud_id = s.id and s.cerrado_en is not null and s.duracion_total_habil_seg is not null;
alter table solicitudes enable trigger solicitud_touch;
