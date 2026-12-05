-- Calidad de colocación: cosechas por mes o por ciclo contable (del 9 al 8).
-- Guarda una foto diaria por cliente (días de atraso y si está en Presencial) tomada de las cargas de Cobro, y un
-- registro permanente de cada préstamo visto en las cargas (aunque después se cancele). Con eso se mide, por cosecha,
-- cuántos clientes se atrasan en las primeras cuotas y cuántos terminan en Presencial (30 días o más de atraso).

create table if not exists colocacion_cargas (
  fecha date primary key,
  carga_id bigint not null,
  registrada_en timestamptz not null default now());

create table if not exists colocacion_foto (
  fecha date not null,
  clave text not null,
  dias_atraso integer not null default 0,
  en_presencial boolean not null default false,
  primary key (fecha, clave));
create index if not exists colocacion_foto_clave_idx on colocacion_foto (clave);

create table if not exists colocacion_prestamos (
  id bigserial primary key,
  clave text not null,
  nombre text,
  tipo text not null default '',
  fecha_desembolso date not null,
  capital numeric not null default 0,
  cartera_id smallint,
  primera_vista date not null,
  ultima_vista date not null,
  solicitud_id bigint,
  unique (clave, fecha_desembolso, tipo, capital));
create index if not exists colocacion_prestamos_clave_idx on colocacion_prestamos (clave);

-- Solo se leen por medio de las funciones de abajo
alter table colocacion_cargas enable row level security;
alter table colocacion_foto enable row level security;
alter table colocacion_prestamos enable row level security;
revoke all on colocacion_cargas, colocacion_foto, colocacion_prestamos from anon, authenticated;

-- Registra las cargas de Cobro que todavía no se han guardado (la última de cada día). No pasa nada si se llama de más.
create or replace function private.colocacion_sync() returns void
language plpgsql security definer set search_path to 'public' as $$
declare c record; nuevas int := 0;
begin
  perform pg_advisory_xact_lock(7426001);
  for c in select distinct on (fecha) id, fecha from cobro_cargas order by fecha, id desc loop
    if exists (select 1 from colocacion_cargas x where x.fecha = c.fecha and x.carga_id = c.id) then continue; end if;
    nuevas := nuevas + 1;
    delete from colocacion_foto where fecha = c.fecha;
    -- Días de atraso del cliente = fecha de la carga - cuota pendiente más antigua que cuenta como atraso
    insert into colocacion_foto (fecha, clave, dias_atraso, en_presencial)
    select c.fecha, q.clave, greatest(0, c.fecha - min(q.fecha_cuota)), coalesce(bool_or(q.cartera_id = 3), false)
    from cobro_cuotas q where q.carga_id = c.id and q.cuenta and q.clave is not null group by q.clave;
    -- Clientes de la cartera Gestión Presencial que no aparecen con cuota vencida contada
    insert into colocacion_foto (fecha, clave, dias_atraso, en_presencial)
    select c.fecha, p.clave, 0, true from cobro_prestamos p where p.carga_id = c.id and p.cartera_id = 3 and p.clave is not null group by p.clave
    on conflict (fecha, clave) do update set en_presencial = true;
    -- Préstamos vistos en la carga
    insert into colocacion_prestamos as cp (clave, nombre, tipo, fecha_desembolso, capital, cartera_id, primera_vista, ultima_vista)
    select p.clave, min(p.nombre), coalesce(p.tipo, ''), p.fecha, coalesce(p.capital, 0), max(p.cartera_id), c.fecha, c.fecha
    from cobro_prestamos p where p.carga_id = c.id and p.fecha is not null and p.clave is not null
    group by p.clave, coalesce(p.tipo, ''), p.fecha, coalesce(p.capital, 0)
    on conflict (clave, fecha_desembolso, tipo, capital) do update set
      ultima_vista = greatest(cp.ultima_vista, excluded.ultima_vista),
      primera_vista = least(cp.primera_vista, excluded.primera_vista),
      cartera_id = case when excluded.ultima_vista >= cp.ultima_vista then excluded.cartera_id else cp.cartera_id end,
      nombre = excluded.nombre;
    insert into colocacion_cargas (fecha, carga_id) values (c.fecha, c.id)
    on conflict (fecha) do update set carga_id = excluded.carga_id, registrada_en = now();
  end loop;
  -- Une cada préstamo con su solicitud de VerifyCredit (mismo cliente y desembolso con máximo 3 días de diferencia)
  if nuevas > 0 then
    with s as (
      select sol.id, _rf_key(sol.nombre_cliente) k, dia_colocacion(sol) f
      from solicitudes sol where sol.estado = 'desembolsada' and not coalesce(sol.importado, false)),
    x as (
      select cp2.id pid, (select s.id from s where s.k = cp2.clave and s.f is not null and abs(s.f - cp2.fecha_desembolso) <= 3
                           order by abs(s.f - cp2.fecha_desembolso), s.id desc limit 1) sid
      from colocacion_prestamos cp2 where cp2.solicitud_id is null and cp2.fecha_desembolso >= date '2026-09-01')
    update colocacion_prestamos cp set solicitud_id = x.sid from x where cp.id = x.pid and x.sid is not null;
  end if;
end $$;
revoke all on function private.colocacion_sync() from public, anon, authenticated;

-- Cosechas: préstamos agrupados por mes (o ciclo contable) de desembolso, con los indicadores de calidad.
-- Devuelve filas por cosecha y también por frecuencia, modalidad, tipo de solicitud, asesor, analista, verificador y rango de monto.
-- El atraso de la cartera viene por cliente; cada cuota vencida se asigna al préstamo más reciente del cliente que ya existía a su fecha.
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
      bool_or(f.en_presencial or f.dias_atraso >= 30) paro,
      coalesce(bool_or(f.en_presencial or f.dias_atraso >= 30) filter (where f.fecha = uf), false) hoy,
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
      (p.fd < pf) parcial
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
      count(*) filter (where mad_p) p1_n, count(*) filter (where mad_p and pt) p1,
      count(*) filter (where mad_3) t3_n, count(*) filter (where mad_3 and t3) t3,
      count(*) filter (where mad60) a60_n, count(*) filter (where mad60 and a60) a60,
      count(*) filter (where mad90) a90_n, count(*) filter (where mad90 and a90) a90,
      coalesce(sum(capital) filter (where mad90), 0) a90c_n, coalesce(sum(capital) filter (where mad90 and a90), 0) a90c,
      count(*) filter (where mad120) a120_n, count(*) filter (where mad120 and a120) a120,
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
      'a90c_n', a90c_n, 'a90c', a90c, 'a120_n', a120_n, 'a120', a120, 'parcial', coalesce(parcial, false))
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
revoke all on function calidad_colocacion(date, date, text, text, text, numeric, numeric, uuid, uuid, uuid, text) from public, anon;
grant execute on function calidad_colocacion(date, date, text, text, text, numeric, numeric, uuid, uuid, uuid, text) to authenticated;

-- Guarda la foto cada noche (11:30 p. m. hora de Honduras) por si nadie abre Estadísticas ese día
select cron.schedule('colocacion_sync_nocturno', '30 5 * * *', $$select private.colocacion_sync()$$);

-- Carga inicial con las cargas de Cobro que ya existen
select private.colocacion_sync();
