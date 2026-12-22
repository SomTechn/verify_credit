-- Oportunidad de colocación (22-dic-2026, pedido de Somar): pestaña Reingresar con los clientes que cancelaron
-- su préstamo y estadística de los refinanciamientos y reingresos que salen de esta gestión.
-- La gestión (Aplica, contactado, análisis, límite, comentarios) sigue en refi_clientes con la misma clave.

-- 1) Clientes que cancelaron (sin préstamos en la lista del sistema)
create table if not exists reing_clientes (
  clave text primary key,
  nombre text not null,
  cancelado_en date,                 -- día de la carga en que ya no apareció; null = canceló antes del 04/12/2026 (historial del sistema)
  fuente text not null default 'carga', -- 'carga' (detectado en la carga diaria) o 'historial' (exportación del 04/12/2026)
  ult_fecha date, ult_monto numeric, ult_tipo text, ult_cartera text,
  n_prestamos int, primer_prestamo date,
  carteras text[] not null default '{}',   -- carteras en las que estuvieron sus préstamos
  arreglo boolean not null default false,  -- tuvo arreglo de pago (sistema actual o Jarsoft)
  atraso_salida int,                        -- días de atraso que tenía en la última carga en que salió
  activo boolean not null default true,     -- false cuando vuelve a tener préstamo
  reingreso_en date, reingreso_monto numeric, reingreso_tipo text, reingreso_sol bigint,
  detectado_en timestamptz not null default now()
);
create index if not exists reing_clientes_activo on reing_clientes (activo);
alter table reing_clientes enable row level security;
drop policy if exists reing_sel on reing_clientes;
create policy reing_sel on reing_clientes for select using ((select mi_rol()) is not null);

alter table cobro_cargas add column if not exists reing_en timestamptz;

-- 2) Bitácora de la gestión en Oportunidad de colocación (para la estadística; no se borra con "Empezar a marcar de cero")
create table if not exists oport_gestiones (
  id bigserial primary key,
  clave text not null,
  pestana text not null check (pestana in ('refi','reing')),
  accion text not null check (accion in ('aplica','contactado','solicitud')),
  usuario uuid default auth.uid(),
  en timestamptz not null default now()
);
create index if not exists oport_gestiones_clave on oport_gestiones (clave, en);
alter table oport_gestiones enable row level security;
drop policy if exists oport_sel on oport_gestiones;
create policy oport_sel on oport_gestiones for select using ((select mi_rol()) is not null);
drop policy if exists oport_ins on oport_gestiones;
create policy oport_ins on oport_gestiones for insert with check ((select mi_rol()) = any (array['analista','admin','asesor']));

create or replace function _oport_pestana(p_clave text) returns text language sql stable security definer set search_path = public as $$
  select case when exists (select 1 from reing_clientes r where r.clave = p_clave and r.activo) then 'reing' else 'refi' end $$;

create or replace function _oport_log() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.aplica = 'si' and (tg_op = 'INSERT' or old.aplica is distinct from 'si') then
    insert into oport_gestiones (clave, pestana, accion) values (new.clave, _oport_pestana(new.clave), 'aplica');
  end if;
  if coalesce(new.contactado, false) and (tg_op = 'INSERT' or not coalesce(old.contactado, false)) then
    insert into oport_gestiones (clave, pestana, accion) values (new.clave, _oport_pestana(new.clave), 'contactado');
  end if;
  return new;
end $$;
drop trigger if exists oport_log on refi_clientes;
create trigger oport_log after insert or update of aplica, contactado on refi_clientes for each row execute function _oport_log();

-- Lo ya marcado antes de hoy entra a la bitácora con su fecha
insert into oport_gestiones (clave, pestana, accion, usuario, en)
select clave, 'refi', 'aplica', actualizado_por, aplica_si_en from refi_clientes r
 where aplica_si_en is not null and not exists (select 1 from oport_gestiones o where o.clave = r.clave and o.accion = 'aplica');
insert into oport_gestiones (clave, pestana, accion, usuario, en)
select clave, 'refi', 'contactado', actualizado_por, (fecha_contacto + time '12:00') at time zone 'America/Tegucigalpa' from refi_clientes r
 where fecha_contacto is not null and not exists (select 1 from oport_gestiones o where o.clave = r.clave and o.accion = 'contactado');

-- 3) Detectar cancelaciones de una carga contra la carga anterior con lista de préstamos.
-- Solo cuentan los que estaban en carteras de Cobro (no los de Incobrables, que a veces no vienen en la lista).
create or replace function _reing_procesar(p_carga bigint) returns int language plpgsql security definer set search_path = public as $$
declare v_f date; v_prev bigint; v_fprev date; n int := 0; v_np int; v_nc int;
begin
  select fecha into v_f from cobro_cargas where id = p_carga;
  if not exists (select 1 from cobro_prestamos where carga_id = p_carga) then return 0; end if;
  select c.id, c.fecha into v_prev, v_fprev from cobro_cargas c
   where c.fecha < v_f and exists (select 1 from cobro_prestamos p where p.carga_id = c.id) order by c.fecha desc limit 1;
  if v_prev is null then return 0; end if;
  -- Lista incompleta (menos del 90% de los clientes de Cobro del día anterior): no se toma
  select count(distinct clave) into v_np from cobro_prestamos where carga_id = v_prev;
  select count(distinct clave) into v_nc from cobro_prestamos where carga_id = p_carga;
  if v_nc < v_np * 0.9 then return 0; end if;
  with sale as (
    select clave from cobro_prestamos where carga_id = v_prev
    except select clave from cobro_prestamos where carga_id = p_carga
    except select clave from inc_prestamos where carga_id = p_carga
    -- Refinanció (el préstamo viejo se pagó con uno nuevo desembolsado esos días): no es cancelación
    except select _rf_key(s.nombre_cliente) from solicitudes s
            where s.estado = 'desembolsada' and dia_colocacion(s) between v_fprev - 3 and v_f
    except select _rf_key(cl.nombre) from prestamos p join clientes cl on cl.id = p.cliente_id
            where p.origen = 'propio' and p.fecha_desembolso between v_fprev - 3 and v_f),
  ult as (
    select distinct on (p.clave) p.clave, p.nombre, p.fecha, p.capital, p.tipo, p.cartera_txt
      from cobro_prestamos p join sale s using (clave) where p.carga_id = v_prev order by p.clave, p.fecha desc nulls last, p.capital desc),
  h as (
    select x.clave, count(*) n, min(x.fecha) primero, array_agg(distinct x.cart) filter (where x.cart is not null) carts, bool_or(x.arr) arr
      from (select cliente_cod clave, fecha, zona cart, arreglo arr from hist_prestamos where fuente = 'actual' and cliente_cod in (select clave from sale)
            union all select clave, fecha, cartera_txt, upper(coalesce(tipo, '')) like 'ARREGLO%' from cobro_prestamos where clave in (select clave from sale)) x
     group by x.clave),
  atr as (
    select q.clave, max(v_fprev - q.fecha_cuota) d from cobro_cuotas q join cobro_cargas c on c.id = q.carga_id
     where q.clave in (select clave from sale) and q.cuenta and c.fecha = (select max(c2.fecha) from cobro_cargas c2 join cobro_cuotas q2 on q2.carga_id = c2.id where c2.fecha <= v_fprev)
     group by q.clave)
  insert into reing_clientes (clave, nombre, cancelado_en, fuente, ult_fecha, ult_monto, ult_tipo, ult_cartera, n_prestamos, primer_prestamo, carteras, arreglo, atraso_salida)
  select u.clave, u.nombre, v_f, 'carga', u.fecha, u.capital, u.tipo, u.cartera_txt,
         (select count(distinct (hp.fecha, hp.monto)) from hist_prestamos hp where hp.fuente = 'actual' and hp.cliente_cod = u.clave and hp.fecha < coalesce(u.fecha, v_f)) + 1,
         least(h.primero, u.fecha), coalesce(h.carts, array[u.cartera_txt]), coalesce(h.arr, false), coalesce(a.d, 0)
    from ult u left join h using (clave) left join atr a using (clave)
  on conflict (clave) do update set nombre = excluded.nombre, cancelado_en = excluded.cancelado_en, fuente = 'carga', ult_fecha = excluded.ult_fecha,
     ult_monto = excluded.ult_monto, ult_tipo = excluded.ult_tipo, ult_cartera = excluded.ult_cartera, n_prestamos = excluded.n_prestamos,
     primer_prestamo = excluded.primer_prestamo, carteras = excluded.carteras, arreglo = excluded.arreglo, atraso_salida = excluded.atraso_salida,
     activo = true, reingreso_en = null, reingreso_monto = null, reingreso_tipo = null, reingreso_sol = null, detectado_en = now()
   where reing_clientes.activo = false and reing_clientes.reingreso_en is not null and reing_clientes.reingreso_en < excluded.cancelado_en;
  get diagnostics n = row_count;
  return n;
end $$;

-- 4) Al día: procesa las cargas nuevas, siembra el historial la primera vez y marca a los que ya volvieron a tener préstamo
create or replace function reing_sync() returns jsonb language plpgsql security definer set search_path = public set statement_timeout = '60s' as $$
declare r record; nuevos int := 0; reing int := 0; sem int := 0; v_ult bigint;
begin
  if not tiene_rol('asesor', 'analista') then raise exception 'Sin permiso'; end if;
  perform pg_advisory_xact_lock(hashtext('reing_sync'));
  -- Semilla: clientes con todos sus préstamos cancelados en la exportación del 04/12/2026 que no salen en ninguna carga
  if not exists (select 1 from reing_clientes where fuente = 'historial') then
    insert into reing_clientes (clave, nombre, cancelado_en, fuente, ult_fecha, ult_monto, ult_tipo, ult_cartera, n_prestamos, primer_prestamo, carteras, arreglo, atraso_salida)
    select g.clave, g.nombre, null, 'historial', g.ult_fecha, g.ult_monto, g.ult_tipo, g.ult_cartera, g.n, g.primero, g.carts,
           g.arr or exists (select 1 from clientes cl join hist_prestamos j on j.fuente = 'jarsoft' and j.dni = cl.dni and j.arreglo
                             where cl.dni is not null and _rf_key(cl.nombre) = g.clave), null
      from (select cliente_cod clave, max(nombre) nombre, count(*) n, min(fecha) primero, max(fecha) ult_fecha,
                   (array_agg(monto order by fecha desc))[1] ult_monto, (array_agg(modalidad order by fecha desc))[1] ult_tipo,
                   (array_agg(zona order by fecha desc))[1] ult_cartera, array_agg(distinct zona) filter (where zona is not null) carts,
                   bool_or(arreglo) arr, bool_and(cancelado) todo
              from hist_prestamos where fuente = 'actual' group by cliente_cod) g
     where g.todo
       and not exists (select 1 from cobro_prestamos p where p.clave = g.clave)
       and not exists (select 1 from inc_prestamos p where p.clave = g.clave)
    on conflict (clave) do nothing;
    get diagnostics sem = row_count;
  end if;
  for r in select c.id from cobro_cargas c
            where exists (select 1 from cobro_prestamos p where p.carga_id = c.id) and (c.reing_en is null or c.reing_en < c.cargado_en)
            order by c.fecha loop
    nuevos := nuevos + _reing_procesar(r.id);
    update cobro_cargas set reing_en = now() where id = r.id;
  end loop;
  -- Volvió a tener préstamo: solicitud desembolsada después de cancelar, préstamo nuevo en VerifyCredit o de nuevo en la lista del sistema
  select c.id into v_ult from cobro_cargas c where exists (select 1 from cobro_prestamos p where p.carga_id = c.id) order by c.fecha desc limit 1;
  with sol as (
    select distinct on (rc.clave) rc.clave, s.id, dia_colocacion(s) dia, coalesce(s.monto_aprobado, s.monto_solicitado) monto, s.tipo
      from reing_clientes rc join solicitudes s on _rf_key(s.nombre_cliente) = rc.clave
     where rc.activo and s.estado = 'desembolsada' and dia_colocacion(s) >= coalesce(rc.cancelado_en, date '2026-12-04')
     order by rc.clave, dia_colocacion(s)),
  pr as (
    select distinct on (rc.clave) rc.clave, p.fecha_desembolso dia, p.monto, 'préstamo en VerifyCredit' tipo
      from reing_clientes rc join clientes cl on _rf_key(cl.nombre) = rc.clave join prestamos p on p.cliente_id = cl.id
     where rc.activo and p.origen = 'propio' and p.fecha_desembolso >= coalesce(rc.cancelado_en, date '2026-12-04')
     order by rc.clave, p.fecha_desembolso),
  li as (
    select distinct on (rc.clave) rc.clave, p.fecha dia, p.capital monto, 'préstamo en el sistema' tipo
      from reing_clientes rc join cobro_prestamos p on p.clave = rc.clave and p.carga_id = v_ult
     where rc.activo order by rc.clave, p.fecha desc nulls last),
  todo as (
    select clave, id sol, dia, monto, tipo, 1 pri from sol
    union all select clave, null, dia, monto, tipo, 2 from pr
    union all select clave, null, dia, monto, tipo, 3 from li),
  uno as (select distinct on (clave) * from todo order by clave, pri)
  update reing_clientes rc set activo = false, reingreso_en = coalesce(u.dia, _cobro_hoy()), reingreso_monto = u.monto, reingreso_tipo = u.tipo, reingreso_sol = u.sol
    from uno u where u.clave = rc.clave;
  get diagnostics reing = row_count;
  return jsonb_build_object('semilla', sem, 'nuevos', nuevos, 'volvieron', reing);
end $$;

-- 5) Datos para la pestaña Reingresar (con lo que se sabe de atrasos y presencial)
create or replace function reing_datos() returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'k', r.clave, 'nombre', r.nombre, 'cancelado', r.cancelado_en, 'fuente', r.fuente, 'f', r.ult_fecha, 'cap', r.ult_monto, 't', r.ult_tipo,
      'cart', r.ult_cartera, 'n', r.n_prestamos, 'primero', r.primer_prestamo, 'carts', r.carteras, 'arreglo', r.arreglo, 'atr_salida', r.atraso_salida,
      'activo', r.activo, 'reing_en', r.reingreso_en, 'reing_monto', r.reingreso_monto, 'reing_tipo', r.reingreso_tipo, 'reing_sol', r.reingreso_sol,
      'tard', t.n, 'tard_max', t.mx, 'pagos', t.np, 'pres', (rp.clave is not null),
      'cid', cl.id, 'dni', cl.dni, 'tel', cl.telefono, 'estado', cl.estado_credito) order by r.cancelado_en desc nulls last, r.ult_fecha desc nulls last), '[]'::jsonb)
    from reing_clientes r
    left join lateral (select count(*) filter (where dias > 3) n, max(dias) mx, count(*) np from cobro_pagos p where p.clave = r.clave) t on true
    left join refi_presencial rp on rp.clave = r.clave
    left join lateral (select id, dni, telefono, estado_credito from clientes c where _rf_key(c.nombre) = r.clave order by id limit 1) cl on true
   where mi_rol() is not null and (r.activo or r.reingreso_en >= current_date - 120) $$;

-- 6) Estadística: refinanciamientos y reingresos desembolsados que salen de la gestión de Oportunidad de colocación.
-- Cuenta si el cliente se marcó «Aplica», se contactó o se le creó la solicitud desde el módulo en los 60 días antes de la solicitud.
create or replace function oport_estadisticas(p_desde date, p_hasta date) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if mi_rol() is null then raise exception 'Sin permiso'; end if;
  with sol as (
    select s.id, s.codigo, s.tipo, s.nombre_cliente, _rf_key(s.nombre_cliente) clave, s.asesor_id, s.creado_en, dia_colocacion(s) dia,
           coalesce(s.monto_aprobado, s.monto_solicitado, 0) monto, capital_colocado(s) capital,
           (select o.pestana from oport_gestiones o where o.clave = _rf_key(s.nombre_cliente) and o.en <= s.creado_en + interval '1 day'
              and o.en >= s.creado_en - interval '60 days' order by o.en desc limit 1) pestana,
           (select min(o.en) from oport_gestiones o where o.clave = _rf_key(s.nombre_cliente) and o.en <= s.creado_en + interval '1 day'
              and o.en >= s.creado_en - interval '60 days') gestion_en
      from solicitudes s
     where s.estado = 'desembolsada' and s.tipo in ('refinanciamiento', 'reingreso') and dia_colocacion(s) between p_desde and p_hasta),
  ges as (select * from oport_gestiones where (en at time zone 'America/Tegucigalpa')::date between p_desde and p_hasta)
  select jsonb_build_object(
    'desde', p_desde, 'hasta', p_hasta,
    'total', (select jsonb_build_object('n', count(*), 'monto', coalesce(sum(monto), 0), 'capital', coalesce(sum(capital), 0)) from sol),
    'gestion', (select jsonb_build_object('n', count(*), 'monto', coalesce(sum(monto), 0), 'capital', coalesce(sum(capital), 0)) from sol where pestana is not null),
    'por_tipo', (select coalesce(jsonb_object_agg(t, x), '{}') from (select tipo t, jsonb_build_object('n', count(*), 'gn', count(*) filter (where pestana is not null),
        'monto', coalesce(sum(monto), 0), 'gmonto', coalesce(sum(monto) filter (where pestana is not null), 0)) x from sol group by tipo) z),
    'acciones', (select coalesce(jsonb_object_agg(pestana || ':' || accion, n), '{}') from (select pestana, accion, count(distinct clave) n from ges group by 1, 2) z),
    'por_asesor', (select coalesce(jsonb_agg(x order by (x->>'gn')::int desc, (x->>'n')::int desc), '[]') from (
        select jsonb_build_object('a', asesor_id, 'n', count(*), 'gn', count(*) filter (where pestana is not null),
          'gmonto', coalesce(sum(monto) filter (where pestana is not null), 0)) x from sol group by asesor_id) z),
    'por_mes', (select coalesce(jsonb_agg(x order by x->>'mes'), '[]') from (
        select jsonb_build_object('mes', to_char(dia, 'YYYY-MM'), 'n', count(*), 'gn', count(*) filter (where pestana is not null),
          'gmonto', coalesce(sum(monto) filter (where pestana is not null), 0)) x from sol group by to_char(dia, 'YYYY-MM')) z),
    'lista', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'codigo', codigo, 'tipo', tipo, 'nombre', nombre_cliente, 'dia', dia, 'monto', monto,
        'capital', capital, 'asesor', asesor_id, 'pestana', pestana, 'gestion_en', gestion_en) order by dia desc, id desc), '[]') from sol where pestana is not null)
  ) into v;
  return v;
end $$;

grant execute on function reing_sync() to authenticated;
grant execute on function reing_datos() to authenticated;
grant execute on function oport_estadisticas(date, date) to authenticated;
revoke execute on function _reing_procesar(bigint) from public, anon, authenticated;
