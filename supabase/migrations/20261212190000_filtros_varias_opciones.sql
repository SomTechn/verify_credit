-- Filtros de varias opciones (12-dic-2026).
-- cobro_historial y calidad_colocacion aceptan listas además del valor único de antes.
-- Compatible hacia atrás: los parámetros viejos siguen funcionando igual.

drop function if exists public.cobro_historial(date, date, uuid, text, text, smallint, text, integer);
create or replace function public.cobro_historial(p_desde date default null, p_hasta date default null, p_gestor uuid default null,
  p_resultado text default null, p_canal text default null, p_cartera smallint default null, p_q text default null, p_pag integer default 1,
  p_gestores uuid[] default null, p_resultados text[] default null, p_canales text[] default null, p_carteras smallint[] default null)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare todos boolean := tiene_rol('asesor', 'analista'); mis smallint[] := '{}'; yo uuid := auth.uid();
  v_desde date := coalesce(p_desde, _cobro_hoy() - 6); v_hasta date := coalesce(p_hasta, _cobro_hoy());
  v_q text := nullif(trim(lower(coalesce(p_q, ''))), ''); v_pag int := greatest(1, coalesce(p_pag, 1));
begin
  if not todos then
    if not _soy_gestor() then raise exception 'Sin permiso'; end if;
    mis := _mis_carteras();
  end if;
  return (
    with base as (
      select g.* from cobro_gestiones g
      where (g.creado_en at time zone 'America/Tegucigalpa')::date between v_desde and v_hasta
        and (todos or g.autor_id = yo or g.cartera_id = any(mis))
        and (p_gestor is null or g.autor_id = p_gestor)
        and (p_resultado is null or g.resultado = p_resultado)
        and (p_canal is null or g.canal = p_canal)
        and (p_cartera is null or g.cartera_id = p_cartera)
        and (coalesce(cardinality(p_gestores), 0) = 0 or g.autor_id = any(p_gestores))
        and (coalesce(cardinality(p_resultados), 0) = 0 or g.resultado = any(p_resultados))
        and (coalesce(cardinality(p_canales), 0) = 0 or g.canal = any(p_canales))
        and (coalesce(cardinality(p_carteras), 0) = 0 or g.cartera_id = any(p_carteras))
        and (v_q is null or lower(g.nombre) like '%' || v_q || '%' or g.clave like '%' || replace(v_q, ' ', '-') || '%')
    )
    select jsonb_build_object(
      'desde', v_desde, 'hasta', v_hasta, 'pag', v_pag,
      'total', (select count(*) from base),
      'clientes', (select count(distinct clave) from base),
      'pagos', (select jsonb_build_object('n', count(*), 'monto', coalesce(sum(pago_monto), 0)) from base where resultado = 'ya_pago'),
      'por_res', (select coalesce(jsonb_agg(jsonb_build_object('r', resultado, 'n', n) order by n desc), '[]') from (select resultado, count(*) n from base group by 1) z),
      'por_autor', (select coalesce(jsonb_agg(jsonb_build_object('a', autor_id, 'nombre', (select nombre from perfiles where id = autor_id), 'n', n) order by n desc), '[]')
                    from (select autor_id, count(*) n from base group by 1) z),
      'filas', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'k', b.clave, 'nombre', b.nombre, 'cartera_id', b.cartera_id, 'en', b.creado_en,
                   'canal', b.canal, 'r', b.resultado, 'com', b.comentario, 'dias', b.dias_atraso, 'saldo', b.saldo, 'interes', b.interes,
                   'pm', b.pago_monto, 'pf', b.pago_fecha, 'autor', (select nombre from perfiles where id = b.autor_id),
                   'pr', (select jsonb_build_object('fecha', p.fecha, 'monto', p.monto, 'estado', p.estado) from cobro_promesas p where p.id = b.promesa_id))
                   order by b.creado_en desc), '[]')
                from (select * from base order by creado_en desc offset (v_pag - 1) * 25 limit 25) b)
    ));
end $function$;
revoke all on function public.cobro_historial(date, date, uuid, text, text, smallint, text, integer, uuid[], text[], text[], smallint[]) from public, anon;
grant execute on function public.cobro_historial(date, date, uuid, text, text, smallint, text, integer, uuid[], text[], text[], smallint[]) to authenticated, service_role;

drop function if exists public.calidad_colocacion(date, date, text, text, text, numeric, numeric, uuid, uuid, uuid, text);
create or replace function public.calidad_colocacion(p_desde date default null, p_hasta date default null, p_agrupar text default 'ciclo',
  p_frecuencia text default null, p_modalidad text default null, p_monto_min numeric default null, p_monto_max numeric default null,
  p_asesor uuid default null, p_analista uuid default null, p_verificador uuid default null, p_tipo_sol text default null,
  p_frecuencias text[] default null, p_modalidades text[] default null, p_bandas text[] default null,
  p_asesores uuid[] default null, p_analistas uuid[] default null, p_verificadores uuid[] default null, p_tipos_sol text[] default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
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
      case when cp.tipo ~* 'insoluto' then 'insoluto' when cp.tipo ~* 'nivelado' then 'nivelado' else 'solo_interes' end modal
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
      and (p_tipo_sol is null or coalesce(s.tipo, 'sin_solicitud') = p_tipo_sol)
      and (coalesce(cardinality(p_frecuencias), 0) = 0 or p.frec = any(p_frecuencias))
      and (coalesce(cardinality(p_modalidades), 0) = 0 or p.modal = any(p_modalidades))
      and (coalesce(cardinality(p_bandas), 0) = 0 or (case when p.capital < 5000 then 'b1' when p.capital < 10000 then 'b2' when p.capital < 20000 then 'b3' else 'b4' end) = any(p_bandas))
      and (coalesce(cardinality(p_asesores), 0) = 0 or s.asesor_id = any(p_asesores))
      and (coalesce(cardinality(p_analistas), 0) = 0 or s.analista_id = any(p_analistas))
      and (coalesce(cardinality(p_verificadores), 0) = 0 or s.verificador_id = any(p_verificadores))
      and (coalesce(cardinality(p_tipos_sol), 0) = 0 or coalesce(s.tipo, 'sin_solicitud') = any(p_tipos_sol))),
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
end $function$;
revoke all on function public.calidad_colocacion(date, date, text, text, text, numeric, numeric, uuid, uuid, uuid, text, text[], text[], text[], uuid[], uuid[], uuid[], text[]) from public, anon;
grant execute on function public.calidad_colocacion(date, date, text, text, text, numeric, numeric, uuid, uuid, uuid, text, text[], text[], text[], uuid[], uuid[], uuid[], text[]) to authenticated, service_role;
