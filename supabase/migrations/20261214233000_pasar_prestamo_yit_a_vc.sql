-- Pasar un préstamo importado de YIT a VerifiCrédito (pedido de Somar 14-dic-2026, primero el de Keidy Tatiana Navarrete Mejia).
-- prestamos.inicio_vc = desde cuándo lo lleva VerifiCrédito (las cuotas se arman desde ahí, no desde el desembolso original);
-- prestamos.int_inicial = intereses que venía debiendo en YIT a esa fecha: quedan como la cuota #1, con fecha inicio_vc.
-- Mientras siga en las cargas de YIT, Cobro lo toma solo de VerifiCrédito (no se cuenta dos veces).
alter table prestamos add column if not exists inicio_vc date, add column if not exists int_inicial numeric(12,2);

-- Cuotas cargadas de un solo interés abierto: (la inicial) + hasta la primera que vence hoy o después
create or replace function _presta_si_plazo(pr prestamos) returns integer
language plpgsql stable as $$
declare v_f date := coalesce(pr.inicio_vc, pr.fecha_desembolso); i int := 0; v_hoy date := _presta_hoy();
begin
  loop
    i := i + 1;
    v_f := _presta_fecha_cuota(pr, i, v_f);
    exit when v_f is null or v_f >= v_hoy or i >= 600;
  end loop;
  return i + case when coalesce(pr.int_inicial, 0) > 0 then 1 else 0 end;
end $$;

do $mig$
declare src text;
begin
  -- Generar: la cuota #1 de un préstamo pasado de YIT son los intereses que traía, con fecha inicio_vc
  select prosrc into src from pg_proc where proname = '_presta_generar';
  if src !~ 'int_inicial' then
    src := replace(src, '      v_ant := v_fecha;' || chr(10) || '      v_fecha := _presta_fecha_cuota(pr, i, v_fecha);',
      '      v_ant := v_fecha;' || chr(10) ||
      '      if v_abierto and i = 1 and coalesce(pr.int_inicial, 0) > 0 then' || chr(10) ||
      '        v_fecha := coalesce(pr.inicio_vc, v_fecha); v_cap := case when i = pr.plazo then v_saldo else 0 end;' || chr(10) ||
      '        insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, pr.int_inicial, v_cap + pr.int_inicial);' || chr(10) ||
      '        continue;' || chr(10) ||
      '      end if;' || chr(10) ||
      '      v_fecha := _presta_fecha_cuota(pr, i, v_fecha);');
    if src !~ 'int_inicial' then raise exception 'No se pudo ajustar _presta_generar'; end if;
    execute format('create or replace function _presta_generar(%s) returns void language plpgsql security definer set search_path = public as %L',
      (select pg_get_function_arguments(oid) from pg_proc where proname = '_presta_generar'), src);
  end if;

  -- Recalcular: arma las cuotas desde inicio_vc
  select prosrc into src from pg_proc where proname = '_presta_recalcular';
  if src !~ 'inicio_vc' then
    src := replace(src, 'perform _presta_generar(pr.id, 1, pr.monto, pr.fecha_desembolso);',
      'perform _presta_generar(pr.id, 1, pr.monto, coalesce(pr.inicio_vc, pr.fecha_desembolso));');
    if src !~ 'inicio_vc' then raise exception 'No se pudo ajustar _presta_recalcular'; end if;
    execute format('create or replace function _presta_recalcular(%s) returns void language plpgsql security definer set search_path = public as %L',
      (select pg_get_function_arguments(oid) from pg_proc where proname = '_presta_recalcular'), src);
  end if;

  -- Liquidar: los días de la cuota en curso se cuentan desde inicio_vc
  select prosrc into src from pg_proc where proname = '_presta_liquidar';
  if src !~ 'inicio_vc' then
    src := replace(src, 'v_prev := pr.fecha_desembolso;', 'v_prev := coalesce(pr.inicio_vc, pr.fecha_desembolso);');
    if src !~ 'inicio_vc' then raise exception 'No se pudo ajustar _presta_liquidar'; end if;
    execute format('create or replace function _presta_liquidar(%s) returns table(numero integer, fecha date, mora numeric, interes numeric, capital numeric, interes_total numeric, dias integer, dias_periodo integer) language plpgsql stable security definer set search_path = public as %L',
      (select pg_get_function_arguments(oid) from pg_proc where proname = '_presta_liquidar'), src);
  end if;
end $mig$;

-- Cobro: el préstamo pasado a VerifiCrédito no se toma también de la carga de YIT
create or replace function _cobro_pasado_vc(p_clave text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from prestamos x join clientes c on c.id = x.cliente_id
    where x.origen = 'propio' and x.estado = 'activo' and x.inicio_vc is not null
      and coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) = p_clave)
$$;

create or replace view cobro_p_actual as
 SELECT p.clave, p.nombre, p.tipo, p.fecha, p.capital, p.balance_capital, p.balance_cuotas, p.balance_mora, p.balance_total, p.dia_pago, p.cartera_id,
    NULL::bigint AS prestamo_id, NULL::bigint AS cliente_id
   FROM cobro_prestamos p
  WHERE p.carga_id = (SELECT c.id FROM cobro_cargas c WHERE EXISTS (SELECT 1 FROM cobro_prestamos x WHERE x.carga_id = c.id) ORDER BY c.fecha DESC LIMIT 1)
    AND NOT _cobro_pasado_vc(p.clave)
UNION ALL
 SELECT v.clave, v.nombre, v.tipo, v.fecha, v.capital, v.balance_capital, v.balance_cuotas, v.balance_mora, v.balance_total, v.dia_pago, v.cartera_id,
    v.prestamo_id, v.cliente_id
   FROM cobro_vc_p v;

create or replace view cobro_q_actual as
 SELECT q.clave, q.nombre, q.modalidad, q.nivelado, q.fecha_cuota, q.capital, q.interes, q.balance_cuota, q.mora, q.balance_total, q.int_pend, q.cap_pend, q.cuenta,
    q.cartera_id, NULL::bigint AS prestamo_id, NULL::bigint AS cliente_id
   FROM cobro_cuotas q
  WHERE q.carga_id = (SELECT c.id FROM cobro_cargas c WHERE EXISTS (SELECT 1 FROM cobro_cuotas x WHERE x.carga_id = c.id) ORDER BY c.fecha DESC LIMIT 1)
    AND NOT _cobro_pasado_vc(q.clave)
UNION ALL
 SELECT v.clave, v.nombre, v.modalidad, v.nivelado, v.fecha_cuota, v.capital, v.interes, v.balance_cuota, v.mora, v.balance_total, v.int_pend, v.cap_pend,
    _cobro_cuenta(v.nivelado, v.balance_total, v.interes) AS cuenta, v.cartera_id, v.prestamo_id, v.cliente_id
   FROM cobro_vc_q v;

-- Keidy Tatiana Navarrete Mejia (PR-01617): solo interés 16% mensual, día 14, L 11,000; la cuota del 14-dic sigue pendiente con L 1,349.37
update prestamos set origen = 'propio', modalidad = 'solo_interes', frecuencia = 'mensual', tasa = 16, tasa_mensual = 0.16, dias_pago = '{14}',
  inicio_vc = '2026-12-14', int_inicial = 1349.37, plazo = 2, estado = 'activo',
  notas = 'Pasado de YIT a VerifiCrédito el 14-dic-2026. Solo interés mensual 16%, sin plazo, días de pago 14. Saldo de capital L 11,000; la cuota del 14-dic-2026 venía de YIT con L 1,349.37 de intereses pendientes.'
 where id = 1617 and origen = 'importado_yit';
select _presta_recalcular(1617);
