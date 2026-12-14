-- Solo interés sin plazo (pedido de Somar 14-dic-2026): la cuota en curso no se carga completa; sus intereses se van sumando cada
-- día (hasta hoy) y en su fecha de pago queda completa. El recálculo diario (presta_mora_diaria) la pone al día cada mañana.
-- Al cancelar, el interés de la cuota en curso es el de los días transcurridos sobre el capital.
do $mig$
declare src text;
begin
  select prosrc into src from pg_proc where proname = '_presta_generar';
  if src !~ 'v_hasta' then
    src := replace(src, 'v_ant date; v_tm numeric;', 'v_ant date; v_tm numeric; v_hasta date;');
    src := replace(src, 'if v_abierto then v_int := round(v_saldo * v_tm / 30.0 * greatest(_d360(v_ant, v_fecha), 1), 2); end if;',
      'if v_abierto then' || chr(10) ||
      '        v_hasta := least(v_fecha, _presta_hoy());   -- la cuota en curso: solo los días que ya pasaron' || chr(10) ||
      '        v_int := round(v_saldo * v_tm / 30.0 * greatest(_d360(v_ant, v_hasta), 0), 2);' || chr(10) ||
      '      end if;');
    if src !~ 'v_hasta := least' then raise exception 'No se pudo ajustar _presta_generar'; end if;
    execute format('create or replace function _presta_generar(%s) returns void language plpgsql security definer set search_path = public as %L',
      (select pg_get_function_arguments(oid) from pg_proc where proname = '_presta_generar'), src);
  end if;

  select prosrc into src from pg_proc where proname = '_presta_liquidar';
  if src !~ 'tasa_mensual' then
    src := replace(src, 'v_due := round(q.interes * dias / dias_periodo, 2);',
      'v_due := case when pr.modalidad = ''solo_interes'' and pr.dias_pago is not null' || chr(10) ||
      '        then round(greatest(q.capital - q.pagado_capital, 0) * coalesce(pr.tasa_mensual, pr.tasa / 100.0) / 30.0 * dias, 2)' || chr(10) ||
      '        else round(q.interes * dias / dias_periodo, 2) end;');
    if src !~ 'tasa_mensual' then raise exception 'No se pudo ajustar _presta_liquidar'; end if;
    execute format('create or replace function _presta_liquidar(%s) returns table(numero integer, fecha date, mora numeric, interes numeric, capital numeric, interes_total numeric, dias integer, dias_periodo integer) language plpgsql stable security definer set search_path = public as %L',
      (select pg_get_function_arguments(oid) from pg_proc where proname = '_presta_liquidar'), src);
  end if;
end $mig$;
do $$ declare r record; begin for r in select id from prestamos where modalidad = 'solo_interes' and dias_pago is not null and estado = 'activo' loop perform _presta_recalcular(r.id); end loop; end $$;
