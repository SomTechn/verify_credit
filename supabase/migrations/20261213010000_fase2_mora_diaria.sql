-- Fase 2, parte 1: mora automática de los préstamos de VerifiCrédito.
-- Regla (la misma de los pagos): una cuota sin pagar que pasa de 3 días vencida (meses de 30 días) lleva un cargo de mora
-- del 15% de la cuota, máximo L 200 (quincenal/semanal) o L 400 (mensual). Antes se cargaba solo al registrar un pago;
-- ahora se carga cada mañana y los saldos del préstamo quedan al día para cobro y reportes.

-- hoy en Honduras
create or replace function public._presta_hoy() returns date language sql stable as $$
  select (now() at time zone 'America/Tegucigalpa')::date $$;

-- carga la mora que corresponde a una fecha y deja los saldos del préstamo al día
create or replace function public._presta_mora_al_dia(p_prestamo_id bigint, p_fecha date default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare pr prestamos; v_f date := coalesce(p_fecha, _presta_hoy()); v_n int;
begin
  select * into pr from prestamos where id = p_prestamo_id;
  if pr.id is null or pr.origen <> 'propio' then return jsonb_build_object('ok', false); end if;
  if pr.estado = 'activo' then
    update prestamos_cuotas set mora_cargo = _presta_mora(cuota, pr.frecuencia)
     where prestamo_id = pr.id and pagada_en is null and mora_cargo = 0 and public._d360(fecha, v_f) > 3;
    get diagnostics v_n = row_count;
  end if;
  update prestamos p set
    saldo_cuotas = x.cuotas, saldo_mora = x.mora, saldo_total = x.cuotas + x.mora, saldo_en = v_f
  from (select round(coalesce(sum(greatest(cuota - pagado_capital - pagado_interes, 0)) filter (where pagada_en is null), 0), 2) cuotas,
               round(coalesce(sum(greatest(mora_cargo - pagado_mora, 0)) filter (where pagada_en is null), 0), 2) mora
          from prestamos_cuotas where prestamo_id = pr.id) x
  where p.id = pr.id;
  return jsonb_build_object('ok', true, 'nuevas_moras', coalesce(v_n, 0));
end $$;

-- corrida de cada mañana: todos los préstamos propios activos
create or replace function public.presta_mora_diaria() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record; v_n int := 0; v_p int := 0; v_x jsonb;
begin
  for r in select id from prestamos where origen = 'propio' and estado = 'activo' order by id loop
    begin
      v_x := _presta_mora_al_dia(r.id);
      v_n := v_n + coalesce((v_x->>'nuevas_moras')::int, 0); v_p := v_p + 1;
    exception when others then
      raise warning 'Mora diaria: préstamo %: %', r.id, sqlerrm;
    end;
  end loop;
  -- promesas de cobro: se cierran también con los pagos de VerifiCrédito, aunque ese día no se suba el reporte de YIT
  begin perform _cobro_evaluar_promesas(_presta_hoy()); exception when others then raise warning 'Promesas: %', sqlerrm; end;
  return jsonb_build_object('prestamos', v_p, 'nuevas_moras', v_n, 'fecha', _presta_hoy());
end $$;

-- al recalcular (pagos, ediciones, anulaciones) se vuelve a cargar la mora de hoy: igual que antes + la última línea
create or replace function public._presta_recalcular(p_prestamo_id bigint)
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare pr prestamos; a record; q record; l record; v_rest numeric; v_saldo numeric; v_ab numeric; v_tot numeric;
  v_m numeric; v_i numeric; v_c numeric; a_m numeric; a_i numeric; a_c numeric;
begin
  select * into pr from prestamos where id = p_prestamo_id for update;
  if pr.id is null or pr.origen <> 'propio' then return; end if;
  perform _presta_generar(pr.id, 1, pr.monto, pr.fecha_desembolso);
  delete from prestamos_pagos where prestamo_id = pr.id;
  for a in select * from prestamos_abonos where prestamo_id = pr.id and not anulado order by fecha, id loop
    v_rest := round(a.monto, 2);
    update prestamos_cuotas set mora_cargo = _presta_mora(cuota, pr.frecuencia)
     where prestamo_id = pr.id and pagada_en is null and mora_cargo = 0 and public._d360(fecha, a.fecha) > 3;
    if a.cancelacion then
      select coalesce(sum(x.mora + x.interes + x.capital), 0) into v_tot from _presta_liquidar(pr.id, a.fecha) x;
      if v_tot > 0 and v_rest >= v_tot - 0.005 then
        for l in select * from _presta_liquidar(pr.id, a.fecha) loop
          update prestamos_cuotas set pagado_mora = pagado_mora + l.mora, pagado_interes = pagado_interes + l.interes,
            pagado_capital = pagado_capital + l.capital, interes = l.interes_total, cuota = capital + l.interes_total, pagada_en = a.fecha
           where prestamo_id = pr.id and numero = l.numero;
          if l.mora + l.interes + l.capital > 0 then
            insert into prestamos_pagos (prestamo_id, abono_id, cuota_numero, fecha, recibo, banco, capital, interes, mora, total, dias_tarde, creado_por)
            values (pr.id, a.id, l.numero, a.fecha, a.descripcion, a.banco, l.capital, l.interes, l.mora, l.capital + l.interes + l.mora, greatest(public._d360(l.fecha, a.fecha), 0), a.creado_por);
          end if;
        end loop;
        v_rest := v_rest - v_tot;
        update prestamos_abonos set excedente = greatest(round(v_rest, 2), 0) where id = a.id;
        continue;
      end if;
    end if;
    for q in select * from prestamos_cuotas where prestamo_id = pr.id and pagada_en is null order by numero loop
      exit when v_rest <= 0;
      v_m := greatest(q.mora_cargo - q.pagado_mora, 0);
      v_i := greatest(q.interes - q.pagado_interes, 0);
      v_c := greatest(q.capital - q.pagado_capital, 0);
      a_m := least(v_rest, v_m); v_rest := v_rest - a_m;
      a_i := least(v_rest, v_i); v_rest := v_rest - a_i;
      a_c := least(v_rest, v_c); v_rest := v_rest - a_c;
      if a_m + a_i + a_c > 0 then
        update prestamos_cuotas set pagado_mora = pagado_mora + a_m, pagado_interes = pagado_interes + a_i, pagado_capital = pagado_capital + a_c,
          pagada_en = case when (v_m - a_m) + (v_i - a_i) + (v_c - a_c) <= 0.005 then a.fecha end
         where id = q.id;
        insert into prestamos_pagos (prestamo_id, abono_id, cuota_numero, fecha, recibo, banco, capital, interes, mora, total, dias_tarde, creado_por)
        values (pr.id, a.id, q.numero, a.fecha, a.descripcion, a.banco, a_c, a_i, a_m, a_m + a_i + a_c, greatest(public._d360(q.fecha, a.fecha), 0), a.creado_por);
      end if;
      if v_rest > 0.005 and (v_m - a_m) + (v_i - a_i) + (v_c - a_c) <= 0.005 and a.fecha <= q.fecha then
        select coalesce(sum(capital - pagado_capital), 0) into v_saldo from prestamos_cuotas where prestamo_id = pr.id and numero > q.numero;
        v_ab := least(v_rest, round(v_saldo, 2));
        if v_ab > 0 then
          insert into prestamos_pagos (prestamo_id, abono_id, cuota_numero, fecha, recibo, banco, capital, interes, mora, total, dias_tarde, creado_por)
          values (pr.id, a.id, null, a.fecha, a.descripcion, a.banco, v_ab, 0, 0, v_ab, 0, a.creado_por);
          perform _presta_generar(pr.id, q.numero + 1, v_saldo - v_ab, q.fecha,
            case when pr.modalidad in ('nivelado', 'insoluto') then (select cuota from prestamos_cuotas where prestamo_id = pr.id and numero = 1) end);
          v_rest := v_rest - v_ab;
        end if;
        exit;
      end if;
    end loop;
    update prestamos_abonos set excedente = greatest(round(v_rest, 2), 0) where id = a.id;
  end loop;
  update prestamos_abonos set excedente = 0 where prestamo_id = pr.id and anulado;
  update prestamos set
    saldo_capital = (select coalesce(sum(capital - pagado_capital), 0) from prestamos_cuotas where prestamo_id = pr.id),
    estado = case when estado not in ('activo', 'cancelado') then estado
                  when exists (select 1 from prestamos_cuotas where prestamo_id = pr.id and pagada_en is null) then 'activo'
                  else 'cancelado' end
  where id = pr.id;
  perform _presta_mora_al_dia(pr.id);
end $function$;

revoke execute on function public._presta_mora_al_dia(bigint, date), public.presta_mora_diaria() from public, anon, authenticated;

-- 6:00 a. m. de Honduras (12:00 UTC), todos los días
select cron.unschedule('presta_mora_diaria') where exists (select 1 from cron.job where jobname = 'presta_mora_diaria');
select cron.schedule('presta_mora_diaria', '0 12 * * *', $$select public.presta_mora_diaria()$$);

-- poner al día los préstamos que ya existen
select public._presta_mora_al_dia(id) from public.prestamos where origen = 'propio';
