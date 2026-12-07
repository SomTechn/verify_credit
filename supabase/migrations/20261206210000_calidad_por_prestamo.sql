-- Indicadores por cuota (primera cuota, 3 primeras, 30+ en 60/90/120): se cuentan préstamo por préstamo, solo los desembolsados
-- desde el inicio del registro diario, en vez de ocultar toda la cosecha cuando tiene préstamos anteriores.
create or replace function calidad_colocacion(
  p_desde date default null, p_hasta date default null, p_agrupar text default 'ciclo',
  p_frecuencia text default null, p_modalidad text default null,
  p_monto_min numeric default null, p_monto_max numeric default null,
  p_asesor uuid default null, p_analista uuid default null, p_verificador uuid default null,
  p_tipo_sol text default null) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare uf date; pf date; d0 date; d1 date; ndias int; filas jsonb; opc jsonb;
begin
  if not tiene_rol('analista') then raise exception 'Sin permiso'; end if;
  perform private.colocacion_sync();
  select max(fecha), min(fecha), count(*) into uf, pf, ndias from colocacion_cargas;
  if uf is null then return jsonb_build_object('vacio', true); end if;
  d0 := coalesce(p_desde, (date_trunc('month', uf)::date - interval '11 months')::date);
  d1 := coalesce(p_hasta, uf);
  with
  prest as (
    select cp.id, cp.clave, cp.fecha_desembolso fd, cp.capital, cp.solicitud_id, (cp.ultima_vista = uf) activo,
      case when cp.tipo ~* 'semanal' then 'semanal' when cp.tipo ~* 'quincenal' then 'quincenal' when cp.tipo ~* 'mensual' then 'mensual' else 'otra' end frec,
      case when cp.tipo ~* 'semanal' then 7 when cp.tipo ~* 'mensual' then 30 else 15 end pd,
      case when cp.tipo ~* 'nivelado' then 'nivelado' else 'solo_interes' end modal
    from colocacion_prestamos cp),
  met as (
    select b.id,
      bool_or(f.dias_atraso >= 30 or (f.en_presencial and f.fecha - pp.fd >= 30)) paro,
      coalesce(bool_or(f.dias_atraso >= 30 or (f.en_presencial and f.fecha - pp.fd >= 30)) filter (where f.fecha = uf), false) hoy,
      coalesce(bool_or(true) filter (where f.dias_atraso > 3 and (f.fecha - f.dias_atraso) <= pp.fd + pp.pd + 10), false) pt,
      coalesce(bool_or(true) filter (where f.dias_atraso > 3 and (f.fecha - f.dias_atraso) <= pp.fd + 3 * pp.pd + 10), false) t3,
      coalesce(bool_or(true) filter (where f.dias_atraso >= 30 and f.fecha <= pp.fd + 60), false) a60,
      coalesce(bool_or(true) filter (where f.dias_atraso >= 30 and f.fecha <= pp.fd + 90), false) a90,
      coalesce(bool_or(true) filter (where f.dias_atraso >= 30 and f.fecha <= pp.fd + 120), false) a120
    from colocacion_foto f
    cross join lateral (select l2.id from prest l2 where l2.clave = f.clave and l2.fd < (f.fecha - f.dias_atraso) order by l2.fd desc limit 1) b
    join prest pp on pp.id = b.id
    group by b.id),
  l as (
    select p.id, p.capital, p.activo,
      case when p_agrupar = 'mes' then date_trunc('month', p.fd)::date else (date_trunc('month', p.fd - 8)::date + 8) end cos,
      p.frec, p.modal, s.tipo tipo_sol, s.asesor_id, s.analista_id, s.verificador_id,
      case when p.capital < 5000 then 'b1' when p.capital < 10000 then 'b2' when p.capital < 20000 then 'b3' else 'b4' end banda,
      coalesce(m.paro, false) paro, coalesce(m.hoy, false) hoy, coalesce(m.pt, false) pt, coalesce(m.t3, false) t3,
      coalesce(m.a60, false) a60, coalesce(m.a90, false) a90, coalesce(m.a120, false) a120,
      (uf >= p.fd + p.pd + 13) mad_p, (uf >= p.fd + 3 * p.pd + 13) mad_3,
      (uf >= p.fd + 60) mad60, (uf >= p.fd + 90) mad90, (uf >= p.fd + 120) mad120,
      (p.fd < pf) parcial, (p.fd >= pf) okc
    from prest p left join met m on m.id = p.id left join solicitudes s on s.id = p.solicitud_id
    where p.fd between d0 and d1
      and (p_frecuencia is null or p.frec = p_frecuencia) and (p_modalidad is null or p.modal = p_modalidad)
      and (p_monto_min is null or p.capital >= p_monto_min) and (p_monto_max is null or p.capital <= p_monto_max)
      and (p_asesor is null or s.asesor_id = p_asesor) and (p_analista is null or s.analista_id = p_analista)
      and (p_verificador is null or s.verificador_id = p_verificador)
      and (p_tipo_sol is null or coalesce(s.tipo, 'sin_solicitud') = p_tipo_sol)),
  ld as (
    select to_char(cos, 'YYYY-MM-DD') d_cos, frec d_frec, modal d_modal, coalesce(tipo_sol, 'sin_solicitud') d_tipo,
      coalesce(asesor_id::text, 'sin_solicitud') d_ase, coalesce(analista_id::text, 'sin_solicitud') d_ana,
      coalesce(verificador_id::text, 'sin_solicitud') d_ver, banda d_banda, l.*
    from l),
  g as (
    select d_cos, d_frec, d_modal, d_tipo, d_ase, d_ana, d_ver, d_banda,
      count(*) n, coalesce(sum(capital), 0) cap,
      count(*) filter (where activo) act,
      count(*) filter (where paro) paro, coalesce(sum(capital) filter (where paro), 0) paro_cap,
      count(*) filter (where hoy) hoy, coalesce(sum(capital) filter (where hoy), 0) hoy_cap,
      count(*) filter (where mad_p and okc) p1_n, count(*) filter (where mad_p and okc and pt) p1,
      count(*) filter (where mad_3 and okc) t3_n, count(*) filter (where mad_3 and okc and t3) t3,
      count(*) filter (where mad60 and okc) a60_n, count(*) filter (where mad60 and okc and a60) a60,
      count(*) filter (where mad90 and okc) a90_n, count(*) filter (where mad90 and okc and a90) a90,
      coalesce(sum(capital) filter (where mad90 and okc), 0) a90c_n, coalesce(sum(capital) filter (where mad90 and okc and a90), 0) a90c,
      count(*) filter (where mad120 and okc) a120_n, count(*) filter (where mad120 and okc and a120) a120,
      count(*) filter (where okc) okc_n,
      bool_or(parcial) parcial
    from ld
    group by grouping sets ((d_cos), (d_frec), (d_modal), (d_tipo), (d_ase), (d_ana), (d_ver), (d_banda), ()))
  select jsonb_agg(jsonb_build_object(
      'dim', case when d_cos is not null then 'cosecha' when d_frec is not null then 'frecuencia' when d_modal is not null then 'modalidad'
                  when d_tipo is not null then 'tipo' when d_ase is not null then 'asesor' when d_ana is not null then 'analista'
                  when d_ver is not null then 'verificador' when d_banda is not null then 'monto' else 'total' end,
      'k', coalesce(d_cos, d_frec, d_modal, d_tipo, d_ase, d_ana, d_ver, d_banda, 'total'),
      'n', n, 'cap', cap, 'act', act, 'paro', paro, 'paro_cap', paro_cap, 'hoy', hoy, 'hoy_cap', hoy_cap,
      'p1_n', p1_n, 'p1', p1, 't3_n', t3_n, 't3', t3, 'a60_n', a60_n, 'a60', a60, 'a90_n', a90_n, 'a90', a90,
      'a90c_n', a90c_n, 'a90c', a90c, 'a120_n', a120_n, 'a120', a120, 'okc_n', okc_n, 'parcial', coalesce(parcial, false))
    order by coalesce(d_cos, d_frec, d_modal, d_tipo, d_ase, d_ana, d_ver, d_banda, 'total'))
  into filas from g;

  opc := jsonb_build_object(
    'asesores', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'nombre', pr.nombre) order by pr.nombre) from perfiles pr
      where pr.id in (select s.asesor_id from solicitudes s join colocacion_prestamos cp on cp.solicitud_id = s.id)), '[]'::jsonb),
    'analistas', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'nombre', pr.nombre) order by pr.nombre) from perfiles pr
      where pr.id in (select s.analista_id from solicitudes s join colocacion_prestamos cp on cp.solicitud_id = s.id)), '[]'::jsonb),
    'verificadores', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'nombre', pr.nombre) order by pr.nombre) from perfiles pr
      where pr.id in (select s.verificador_id from solicitudes s join colocacion_prestamos cp on cp.solicitud_id = s.id)), '[]'::jsonb));

  return jsonb_build_object(
    'meta', jsonb_build_object('primera_foto', pf, 'ultima_foto', uf, 'dias_foto', ndias, 'desde', d0, 'hasta', d1, 'agrupar', p_agrupar),
    'filas', coalesce(filas, '[]'::jsonb), 'opciones', opc);
end $$;
