-- Préstamo pasado de YIT (inicio_vc + int_inicial): el plan empieza en la primera cuota real del préstamo, no en inicio_vc.
-- Pedido de Somar 14-dic-2026 (Keidy Tatiana Navarrete Mejia, PR-01617: primera cuota el 14-nov-2026).
-- Las cuotas que vencieron antes de inicio_vc se arman con su interés por días (meses de 30) y quedan pagadas (se cobraron en YIT);
-- la de inicio_vc lleva los intereses que traía de YIT (int_inicial) y las siguientes siguen como antes.

-- Cuotas que vencieron en YIT antes de pasar a VerifiCrédito
create or replace function _presta_si_previas(pr prestamos) returns integer
language plpgsql stable as $$
declare v_f date := pr.fecha_desembolso; i int := 0;
begin
  if pr.inicio_vc is null or coalesce(pr.int_inicial, 0) <= 0 or pr.inicio_vc <= pr.fecha_desembolso then return 0; end if;
  loop
    v_f := case when i = 0 then _presta_primera_ins(pr.fecha_desembolso, pr.frecuencia, _presta_dias(pr)) else _presta_sig_pago(v_f, _presta_dias(pr)) end;
    exit when v_f is null or v_f >= pr.inicio_vc or i >= 600;
    i := i + 1;
  end loop;
  return i;
end $$;

create or replace function _presta_si_plazo(pr prestamos) returns integer
language plpgsql stable as $$
declare v_f date := coalesce(pr.inicio_vc, pr.fecha_desembolso); i int := 0; v_hoy date := _presta_hoy();
begin
  loop
    i := i + 1;
    v_f := _presta_fecha_cuota(pr, i, v_f);
    exit when v_f is null or v_f >= v_hoy or i >= 600;
  end loop;
  return i + case when coalesce(pr.int_inicial, 0) > 0 then 1 + _presta_si_previas(pr) else 0 end;
end $$;

create or replace function _presta_generar(p_prestamo_id bigint, p_desde integer, p_saldo numeric, p_fecha_base date, p_cuota_fija numeric default null)
returns void language plpgsql security definer set search_path = public as $$
declare pr prestamos; v_r numeric; n int; v_cuota numeric; v_saldo numeric := round(p_saldo, 2); v_fecha date := p_fecha_base;
  i int; v_int numeric; v_cap numeric; v_fija boolean; v_abierto boolean; v_ant date; v_tm numeric; v_hasta date;
begin
  select * into pr from prestamos where id = p_prestamo_id;
  delete from prestamos_cuotas where prestamo_id = pr.id and numero >= p_desde;
  v_r := pr.tasa / 100.0; n := pr.plazo - p_desde + 1;
  v_fija := pr.modalidad in ('nivelado', 'insoluto');
  v_abierto := pr.modalidad = 'solo_interes' and pr.dias_pago is not null;
  v_tm := coalesce(pr.tasa_mensual, v_r * case when pr.frecuencia = 'mensual' then 1 else 2 end);
  if n <= 0 or v_saldo <= 0.005 then return; end if;
  if v_fija and p_cuota_fija is not null then
    i := p_desde;
    while v_saldo > 0.005 loop
      v_fecha := _presta_fecha_cuota(pr, i, v_fecha);
      v_int := round(v_saldo * v_r, 2);
      v_cap := p_cuota_fija - v_int;
      if v_cap >= v_saldo or v_cap <= 0 or i >= pr.plazo then v_cap := v_saldo; end if;
      v_saldo := round(v_saldo - v_cap, 2);
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, v_int, v_cap + v_int);
      i := i + 1;
    end loop;
  elsif v_fija then
    v_cuota := round(case when v_r > 0 then v_saldo * v_r / (1 - power(1 + v_r, -n)) else v_saldo / n end, 2);
    for i in p_desde..pr.plazo loop
      v_fecha := _presta_fecha_cuota(pr, i, v_fecha);
      v_int := round(v_saldo * v_r, 2);
      v_cap := v_cuota - v_int;
      if i = pr.plazo or v_cap > v_saldo then v_cap := v_saldo; end if;
      v_saldo := round(v_saldo - v_cap, 2);
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, v_int, v_cap + v_int);
    end loop;
  else
    v_int := round(v_saldo * v_r, 2);
    i := p_desde;
    if v_abierto and p_desde = 1 and coalesce(pr.int_inicial, 0) > 0 then
      -- Cuotas vencidas en YIT antes de pasar a VerifiCrédito: interés por días y pagadas
      if pr.inicio_vc is not null and pr.inicio_vc > pr.fecha_desembolso then
        v_ant := pr.fecha_desembolso;
        loop
          v_fecha := case when i = 1 then _presta_primera_ins(pr.fecha_desembolso, pr.frecuencia, _presta_dias(pr)) else _presta_sig_pago(v_ant, _presta_dias(pr)) end;
          exit when v_fecha is null or v_fecha >= pr.inicio_vc or i >= pr.plazo;
          v_int := round(v_saldo * v_tm / 30.0 * greatest(_d360(v_ant, v_fecha), 0), 2);
          insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota, pagado_interes, pagada_en)
          values (pr.id, i, v_fecha, 0, v_int, v_int, v_int, v_fecha);
          v_ant := v_fecha; i := i + 1;
        end loop;
      end if;
      -- La cuota de inicio_vc: los intereses que traía de YIT
      v_fecha := coalesce(pr.inicio_vc, p_fecha_base);
      v_cap := case when i = pr.plazo then v_saldo else 0 end;
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, pr.int_inicial, v_cap + pr.int_inicial);
      i := i + 1;
    end if;
    while i <= pr.plazo loop
      v_ant := v_fecha;
      v_fecha := _presta_fecha_cuota(pr, i, v_fecha);
      if v_abierto then
        v_hasta := least(v_fecha, _presta_hoy());   -- la cuota en curso: solo los días que ya pasaron
        v_int := round(v_saldo * v_tm / 30.0 * greatest(_d360(v_ant, v_hasta), 0), 2);
      end if;
      v_cap := case when i = pr.plazo then v_saldo else 0 end;
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, v_int, v_cap + v_int);
      i := i + 1;
    end loop;
  end if;
end $$;

select _presta_recalcular(id) from prestamos where origen = 'propio' and inicio_vc is not null and coalesce(int_inicial, 0) > 0;
