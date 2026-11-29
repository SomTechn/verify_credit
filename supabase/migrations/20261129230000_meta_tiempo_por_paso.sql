-- Meta de tiempo por cada paso de la solicitud (pedido de Somar 29-nov). Valores iniciales = promedio hábil de los últimos 7 días (23–29 nov):
-- captura 130, espera de análisis 15, análisis 7, completar datos 86, verificación 199, desembolso 35 minutos. Reemplaza a meta_paso_min.
insert into public.parametros (clave, valor, descripcion) values
  ('meta_paso_borrador_min', 130, 'Meta de minutos hábiles del paso Captura (asesor)'),
  ('meta_paso_cola_analisis_min', 15, 'Meta de minutos hábiles del paso Espera de análisis (desde que se envía hasta que el analista la toma)'),
  ('meta_paso_en_analisis_min', 7, 'Meta de minutos hábiles del paso Análisis (desde que el analista la toma hasta el dictamen)'),
  ('meta_paso_aprobada_min', 86, 'Meta de minutos hábiles del paso Completar datos (asesor)'),
  ('meta_paso_por_verificar_min', 199, 'Meta de minutos hábiles del paso Verificación'),
  ('meta_paso_desembolso_pendiente_min', 35, 'Meta de minutos hábiles del paso Desembolso')
on conflict (clave) do nothing;

-- Meta de un paso en segundos (si falta el parámetro del paso, 60 minutos)
create or replace function public.meta_paso_seg(p_estado text) returns numeric
 language sql stable security definer set search_path to 'public' as $$
  select coalesce(p('meta_paso_' || p_estado || '_min'), 60) * 60
$$;

create or replace function public.reporte_tiempos(p_desde date, p_hasta date)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare d0 timestamptz; d1 timestamptz; r jsonb;
  pasos text[] := array['borrador','cola_analisis','en_analisis','aprobada','por_verificar','desembolso_pendiente'];
begin
  if mi_rol() is null then raise exception 'Sin permiso'; end if;
  d0 := (p_desde::timestamp) at time zone 'America/Tegucigalpa';
  d1 := ((p_hasta + 1)::timestamp) at time zone 'America/Tegucigalpa';
  with ev as (
    select e.*, s.asesor_id, s.verificador_id, s.nombre_cliente, s.codigo
    from eventos e join sol_credito() s on s.id = e.solicitud_id
    where e.creado_en >= d0 and e.creado_en < d1 and e.de_estado = any(pasos)
      and e.a_estado is not null and e.a_estado <> e.de_estado and e.duracion_habil_seg is not null
      and not coalesce(s.importado, false)
  ),
  esp as (
    select w.*, espera_quien(w.categoria) quien,
      coalesce(w.habil_seg, segundos_habiles(w.desde, now()), 0) hs
    from esperas w where w.desde >= d0 and w.desde < d1
  ),
  ver as (
    select v.*, least(greatest(coalesce(v.t_asig0, v.t0), v.t0), v.t1) t_asig,
      least(greatest(coalesce(v.t_vis0, v.t1), v.t0), v.t1) t_vis
    from (
      select e.solicitud_id, e.verificador_id, e.creado_en t1,
        e.creado_en - make_interval(secs => e.duracion_seg) t0,
        (select min(x.creado_en) from eventos x where x.solicitud_id = e.solicitud_id and x.accion = 'verificador_asignado'
            and coalesce(x.nota,'') <> 'Sin asignar' and x.creado_en <= e.creado_en
            and x.creado_en >= e.creado_en - make_interval(secs => e.duracion_seg)
            and not exists (select 1 from eventos y where y.solicitud_id = e.solicitud_id and y.accion = 'verificador_asignado'
              and coalesce(y.nota,'') <> 'Sin asignar' and y.creado_en < e.creado_en - make_interval(secs => e.duracion_seg))) t_asig0,
        (select min(vi.creado_en) from visitas vi where vi.solicitud_id = e.solicitud_id and vi.creado_en <= e.creado_en
            and vi.creado_en >= e.creado_en - make_interval(secs => e.duracion_seg)) t_vis0
      from ev e where e.de_estado = 'por_verificar' and e.a_estado in ('desembolsada','desembolso_pendiente','rechazada_verificacion') and e.duracion_seg is not null
    ) v
  ),
  ver2 as (
    select solicitud_id, verificador_id,
      coalesce(segundos_habiles(t0, t_asig), 0) s_asig,
      coalesce(segundos_habiles(least(t_asig, t_vis), t_vis), 0) s_ruta,
      coalesce(segundos_habiles(t_vis, t1), 0) s_cierre,
      coalesce(segundos_habiles(t0, t1), 0) s_total
    from ver
  )
  select jsonb_build_object(
    'por_paso', (select coalesce(jsonb_agg(to_jsonb(x) order by x.orden), '[]') from (
        select e.de_estado estado, array_position(pasos, e.de_estado) orden, count(*) n,
          round(percentile_cont(0.5) within group (order by e.duracion_habil_seg)) mediana_seg,
          round(percentile_cont(0.9) within group (order by e.duracion_habil_seg)) p90_seg,
          round(avg(e.duracion_habil_seg)) prom_seg, sum(e.duracion_habil_seg) total_seg,
          meta_paso_seg(e.de_estado) meta_seg,
          count(*) filter (where e.duracion_habil_seg > meta_paso_seg(e.de_estado)) fuera_meta,
          coalesce((select sum(w.hs) from esp w where w.estado = e.de_estado and w.quien = 'cliente'), 0) espera_cliente_seg,
          coalesce((select sum(w.hs) from esp w where w.estado = e.de_estado and w.quien <> 'cliente'), 0) espera_equipo_seg
        from ev e where e.a_estado <> 'desistida' group by e.de_estado) x),
    'desistidas', (select coalesce(jsonb_agg(to_jsonb(x) order by x.orden), '[]') from (
        select e.de_estado estado, array_position(pasos, e.de_estado) orden, count(*) n,
          round(percentile_cont(0.5) within group (order by e.duracion_habil_seg)) mediana_seg, sum(e.duracion_habil_seg) total_seg
        from ev e where e.a_estado = 'desistida' group by e.de_estado) x),
    'esperas', (select coalesce(jsonb_agg(to_jsonb(x) order by x.total_seg desc), '[]') from (
        select coalesce(w.categoria, 'sin_clasificar') categoria, w.quien, count(*) n, sum(w.hs) total_seg,
          round(percentile_cont(0.5) within group (order by w.hs)) mediana_seg,
          count(*) filter (where w.hasta is null) abiertas
        from esp w group by 1, 2) x),
    'verificacion', (select jsonb_build_object('n', count(*),
          'asignar_mediana', round(percentile_cont(0.5) within group (order by s_asig)), 'asignar_total', sum(s_asig),
          'ruta_mediana', round(percentile_cont(0.5) within group (order by s_ruta)), 'ruta_total', sum(s_ruta),
          'cierre_mediana', round(percentile_cont(0.5) within group (order by s_cierre)), 'cierre_total', sum(s_cierre),
          'total_mediana', round(percentile_cont(0.5) within group (order by s_total))) from ver2),
    'por_verificador', (select coalesce(jsonb_agg(to_jsonb(x) order by x.n desc), '[]') from (
        select coalesce(pf.nombre, 'Sin asignar') nombre, count(*) n,
          round(percentile_cont(0.5) within group (order by v.s_total)) mediana_seg,
          round(percentile_cont(0.5) within group (order by v.s_ruta)) ruta_mediana_seg,
          round(percentile_cont(0.9) within group (order by v.s_total)) p90_seg
        from ver2 v left join perfiles pf on pf.id = v.verificador_id group by 1) x),
    'por_asesor', (select coalesce(jsonb_agg(to_jsonb(x) order by x.n desc), '[]') from (
        select pf.nombre, count(*) filter (where e.de_estado = 'borrador') n,
          round(percentile_cont(0.5) within group (order by e.duracion_habil_seg) filter (where e.de_estado = 'borrador')) captura_mediana_seg,
          round(percentile_cont(0.9) within group (order by e.duracion_habil_seg) filter (where e.de_estado = 'borrador')) captura_p90_seg,
          round(percentile_cont(0.5) within group (order by e.duracion_habil_seg) filter (where e.de_estado = 'aprobada')) completar_mediana_seg
        from ev e join perfiles pf on pf.id = e.asesor_id
        where e.de_estado in ('borrador','aprobada') and e.a_estado <> 'desistida' group by pf.nombre) x),
    'por_analista', (select coalesce(jsonb_agg(to_jsonb(x) order by x.n desc), '[]') from (
        select pf.nombre, e.de_estado estado, count(*) n,
          round(percentile_cont(0.5) within group (order by e.duracion_habil_seg)) mediana_seg,
          round(percentile_cont(0.9) within group (order by e.duracion_habil_seg)) p90_seg
        from ev e join perfiles pf on pf.id = e.usuario_id
        where e.de_estado in ('en_analisis','desembolso_pendiente') and e.a_estado in ('aprobada','denegada','desembolsada') group by pf.nombre, e.de_estado) x),
    'lentas', (select coalesce(jsonb_agg(to_jsonb(x) order by x.seg desc), '[]') from (
        select e.solicitud_id id, e.nombre_cliente cliente, e.codigo, e.de_estado estado, e.a_estado, e.duracion_habil_seg seg
        from ev e where e.a_estado <> 'desistida' order by e.duracion_habil_seg desc limit 10) x)
  ) into r;
  return r;
end $function$;

delete from public.parametros where clave = 'meta_paso_min';
