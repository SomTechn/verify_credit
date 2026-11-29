-- Estadísticas: el ciclo de tiempo se separa por tipo (nuevos / demás) para mostrar el cumplimiento global, de préstamos nuevos y de refinanciamientos
-- en los últimos 7 días y en el período (pedido de Somar 29-nov).
create or replace function public.estadisticas_tiempos(p_desde date, p_hasta date)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare d0 timestamptz; d1 timestamptz; r jsonb;
begin
  if mi_rol() is null then raise exception 'Sin permiso'; end if;
  d0 := (p_desde::timestamp) at time zone 'America/Tegucigalpa';
  d1 := ((p_hasta + 1)::timestamp) at time zone 'America/Tegucigalpa';
  select jsonb_build_object(
    'por_paso', (select coalesce(jsonb_agg(x order by orden),'[]') from (
        select de_estado estado, count(*) n,
          round(avg(duracion_seg)) prom_seg, round(avg(duracion_habil_seg)) prom_habil_seg,
          max(duracion_habil_seg) max_habil_seg,
          array_position(array['borrador','cola_analisis','en_analisis','aprobada','por_verificar','desembolso_pendiente'], de_estado) orden
        from eventos where creado_en >= d0 and creado_en < d1 and de_estado is not null
          and de_estado in ('borrador','cola_analisis','en_analisis','aprobada','por_verificar','desembolso_pendiente')
        group by de_estado) x),
    'por_gestor', (select coalesce(jsonb_agg(x order by n desc),'[]') from (
        select p.nombre, p.rol, count(*) n, round(avg(e.duracion_habil_seg)) prom_habil_seg
        from eventos e join perfiles p on p.id = e.usuario_id
        where e.creado_en >= d0 and e.creado_en < d1 and e.de_estado is not null
          and e.accion not in ('desistida','regresada_revisadas','analisis_tomado') and e.de_estado <> 'desembolso_pendiente'
        group by p.nombre, p.rol) x),
    'ciclo', (select jsonb_build_object(
        'n', count(*), 'prom_seg', round(avg(duracion_total_seg)), 'prom_habil_seg', round(avg(duracion_total_habil_seg)),
        'min_habil_seg', min(duracion_total_habil_seg), 'max_habil_seg', max(duracion_total_habil_seg),
        'dentro_meta', count(*) filter (where duracion_total_habil_seg <= m * 60),
        'meta_prom_seg', round(avg(m * 60)),
        'n_nuevos', count(*) filter (where tipo = 'nuevo'),
        'dentro_meta_nuevos', count(*) filter (where tipo = 'nuevo' and duracion_total_habil_seg <= m * 60),
        'prom_habil_nuevos', round(avg(duracion_total_habil_seg) filter (where tipo = 'nuevo')),
        'n_otros', count(*) filter (where tipo <> 'nuevo'),
        'dentro_meta_otros', count(*) filter (where tipo <> 'nuevo' and duracion_total_habil_seg <= m * 60),
        'prom_habil_otros', round(avg(duracion_total_habil_seg) filter (where tipo <> 'nuevo')))
        from (select s.*, case when s.tipo = 'nuevo' then coalesce(p('meta_total_nuevo_min'), 150) else coalesce(p('meta_total_otros_min'), 40) end m
              from sol_credito() s where s.estado = 'desembolsada' and dia_colocacion(s) between p_desde and p_hasta) z)
  ) into r;
  return r;
end $function$;
