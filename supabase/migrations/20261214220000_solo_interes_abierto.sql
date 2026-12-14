-- Préstamos Solo interés sin plazo (pedido de Somar 14-dic-2026), los que se crean al desembolsar un refinanciamiento a solo interés
-- (modalidad solo_interes con dias_pago). Las cuotas se van cargando: solo existen las vencidas y la próxima (la que vence hoy o
-- después). Cada cuota es de intereses, calculados por día (tasa mensual ÷ 30 × días del periodo, base 30/360) sobre el saldo; el
-- capital queda en la última cuota cargada y se paga cuando el cliente quiera (abono a capital). Fechas en sus días de pago.
-- Los solo interés de antes (sin dias_pago, con plazo fijo) no cambian.

-- 1. Fechas: los solo interés abiertos usan los días de pago, igual que los insolutos
create or replace function _presta_fecha_cuota(pr prestamos, i integer, anterior date) returns date
language sql stable as $$
  select case when pr.modalidad <> 'insoluto' and not (pr.modalidad = 'solo_interes' and pr.dias_pago is not null)
                then public._presta_siguiente_fecha(anterior, pr.frecuencia)
              when i = 1 then public._presta_primera_ins(pr.fecha_desembolso, pr.frecuencia, public._presta_dias(pr))
              else public._presta_sig_pago(anterior, public._presta_dias(pr)) end
$$;

-- 2. Cuántas cuotas lleva cargadas: hasta la primera que vence hoy o después
create or replace function _presta_si_plazo(pr prestamos) returns integer
language plpgsql stable as $$
declare v_f date := pr.fecha_desembolso; i int := 0; v_hoy date := _presta_hoy();
begin
  loop
    i := i + 1;
    v_f := _presta_fecha_cuota(pr, i, v_f);
    exit when v_f is null or v_f >= v_hoy or i >= 600;
  end loop;
  return i;
end $$;

-- 3. Generar: en los solo interés abiertos el interés de cada cuota es por día
create or replace function _presta_generar(p_prestamo_id bigint, p_desde integer, p_saldo numeric, p_fecha_base date, p_cuota_fija numeric DEFAULT NULL::numeric)
returns void language plpgsql security definer set search_path = public as $$
declare pr prestamos; v_r numeric; n int; v_cuota numeric; v_saldo numeric := round(p_saldo, 2); v_fecha date := p_fecha_base;
  i int; v_int numeric; v_cap numeric; v_fija boolean; v_abierto boolean; v_ant date; v_tm numeric;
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
    for i in p_desde..pr.plazo loop
      v_ant := v_fecha;
      v_fecha := _presta_fecha_cuota(pr, i, v_fecha);
      if v_abierto then v_int := round(v_saldo * v_tm / 30.0 * greatest(_d360(v_ant, v_fecha), 1), 2); end if;
      v_cap := case when i = pr.plazo then v_saldo else 0 end;
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, v_int, v_cap + v_int);
    end loop;
  end if;
end $$;

-- 4. Recalcular: antes de rearmar las cuotas, un solo interés abierto y activo se pone al día (cuotas vencidas + la próxima)
do $mig$
declare src text;
begin
  select prosrc into src from pg_proc where proname = '_presta_recalcular';
  if src !~ '_presta_si_plazo' then
    src := replace(src, 'if pr.id is null or pr.origen <> ''propio'' then return; end if;',
      'if pr.id is null or pr.origen <> ''propio'' then return; end if;' || chr(10) ||
      '  if pr.modalidad = ''solo_interes'' and pr.dias_pago is not null and pr.estado = ''activo'' then' || chr(10) ||
      '    update prestamos set plazo = _presta_si_plazo(pr) where id = pr.id returning * into pr;' || chr(10) ||
      '  end if;');
    if src !~ '_presta_si_plazo' then raise exception 'No se pudo ajustar _presta_recalcular'; end if;
    execute format('create or replace function _presta_recalcular(%s) returns void language plpgsql security definer set search_path = public as %L',
      (select pg_get_function_arguments(oid) from pg_proc where proname = '_presta_recalcular'), src);
  end if;
end $mig$;

-- 5. Cada día: los solo interés abiertos cargan la cuota que sigue (antes de la mora del día)
do $mig$
declare src text;
begin
  select prosrc into src from pg_proc where proname = 'presta_mora_diaria';
  if src !~ 'solo_interes' then
    src := replace(src, 'v_x := _presta_mora_al_dia(r.id);',
      'if exists (select 1 from prestamos x where x.id = r.id and x.modalidad = ''solo_interes'' and x.dias_pago is not null) then perform _presta_recalcular(r.id); end if;' || chr(10) ||
      '      v_x := _presta_mora_al_dia(r.id);');
    if src !~ 'solo_interes' then raise exception 'No se pudo ajustar presta_mora_diaria'; end if;
    execute format('create or replace function presta_mora_diaria() returns jsonb language plpgsql security definer set search_path = public as %L', src);
  end if;
end $mig$;

-- 6. Días de pago del préstamo nuevo: hoja → (refinanciamiento o reingreso) los del préstamo anterior → los del cliente
create or replace function _presta_dias_sol(s solicitudes, p_frecuencia text, p_cliente bigint) returns smallint[]
language plpgsql stable security definer set search_path = public as $$
declare c jsonb := s.datos_cliente->'hoja'->'cobro'; v int[]; t text;
begin
  if s.tipo_pago ilike 'semanal%' or c->>'mod' in ('semanal', 'bisemanal', 'diario') then
    return case when p_frecuencia = 'mensual' then array[30] else array[15, 30] end::smallint[];
  end if;
  v := array_remove(array[(case when c->>'d1' ~ '^\d{1,2}$' then (c->>'d1')::int end), (case when c->>'d2' ~ '^\d{1,2}$' then (c->>'d2')::int end)], null);
  if coalesce(array_length(v, 1), 0) = 0 and s.tipo in ('refinanciamiento', 'reingreso') then
    -- préstamo anterior en VerifiCrédito
    if p_cliente is not null then
      select array_agg(d::int) into v from (select unnest(dias_pago) d from (select dias_pago from prestamos
        where cliente_id = p_cliente and solicitud_id is distinct from s.id and dias_pago is not null
        order by fecha_desembolso desc limit 1) y) z;
    end if;
    -- préstamo anterior del sistema general (YIT), según la carga de Cobro: "Día 20", "5 y 20"
    if coalesce(array_length(v, 1), 0) = 0 then
      select dia_pago into t from cobro_p_actual
       where clave = _rf_key(s.nombre_cliente) and dia_pago ~ '\d' and fecha < coalesce(s.fecha_colocacion, _presta_hoy())
       order by fecha desc limit 1;
      select array_agg(m[1]::int) into v from regexp_matches(coalesce(t, ''), '(\d{1,2})', 'g') m where m[1]::int between 1 and 31;
    end if;
  end if;
  if coalesce(array_length(v, 1), 0) = 0 and p_cliente is not null then
    select fechas_pago into t from clientes where id = p_cliente;
    select array_agg(m[1]::int) into v from regexp_matches(coalesce(t, ''), '(\d{1,2})', 'g') m where m[1]::int between 1 and 31;
  end if;
  return _presta_dias_norm(coalesce(v, '{}'), p_frecuencia);
end $$;

-- 7. Al desembolsar un refinanciamiento a solo interés: no pide plazo y arma las cuotas abiertas
do $mig$
declare src text;
begin
  select prosrc into src from pg_proc where proname = '_presta_desde_solicitud';
  if src !~ '_presta_recalcular\(v_id\)' then
    src := replace(src, 'if coalesce(s.plazo_meses, 0) <= 0 then',
      'if coalesce(s.plazo_meses, 0) <= 0 and not (s.tipo = ''refinanciamiento'' and s.plan_pago = ''solo_interes'') then');
    src := replace(src, '(p->>''cuotas'')::int, v_fecha, ''activo''', 'greatest(coalesce((p->>''cuotas'')::int, 0), 1), v_fecha, ''activo''');
    src := replace(src, '|| s.plazo_meses || '' meses, días de pago ''',
      '|| case when v_mod = ''solo_interes'' then ''sin plazo'' else s.plazo_meses || '' meses'' end || '', días de pago ''');
    src := replace(src, 'perform _presta_generar(v_id, 1, v_monto, v_fecha);',
      'if v_mod = ''solo_interes'' then perform _presta_recalcular(v_id); else perform _presta_generar(v_id, 1, v_monto, v_fecha); end if;');
    if src !~ '_presta_recalcular\(v_id\)' or src !~ 'sin plazo' then raise exception 'No se pudo ajustar _presta_desde_solicitud'; end if;
    execute format('create or replace function _presta_desde_solicitud(p_sid bigint) returns jsonb language plpgsql security definer set search_path = public as %L', src);
  end if;
end $mig$;

-- 8. Corrección del préstamo de Delmy Linneth Pineda Maldonado (S-2612-1394): días de pago 20, como su préstamo anterior
update prestamos set dias_pago = '{20}', notas = 'Creado al desembolsar S-2612-1394. Solo interés mensual, tasa 16% mensual, sin plazo, días de pago 20.' where id = 2143;
update clientes set fechas_pago = '20' where id = 3299;
select _presta_recalcular(2143);
