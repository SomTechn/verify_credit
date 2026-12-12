-- =====================================================================================================
-- Fase 1 de la migración desde YIT: el préstamo nace en VerifyCredit al desembolsar.
-- * Modalidad nueva 'insoluto' (francés): cuota fija, interés sobre saldo. Quincenal paga los días 15 y fin de mes
--   (la primera cuota cae en el primer 15 o fin de mes que esté a 10 días o más del desembolso); mensual, el mismo día
--   del mes siguiente. La tasa por cuota = tasa mensual ÷ pagos del mes (igual que modulos/comun/insoluto.js).
-- * Al quedar una solicitud desembolsada (nuevo, refinanciamiento o reingreso, colocada desde el 11-dic-2026) se crea
--   el préstamo con su plan de pagos, ligado a la solicitud y al cliente. Si falta el plazo, no se crea y el
--   administrador lo crea desde Posteo.
-- * Caja: el desembolso (NP) ya lo registra el trigger cj_sync_desembolso. En refinanciamientos se registra además el
--   pago del préstamo anterior (PPR) y el préstamo anterior queda "Refinanciado". En transferencias, al elegir en
--   Posteo el banco de donde salió el dinero, se registra el traslado banco → Caja (IFB) del monto entregado.
-- * Nada de esto bloquea el desembolso: si algo falla, queda un aviso en el log y el préstamo se crea a mano.
-- =====================================================================================================

-- ---------- esquema
alter table public.prestamos drop constraint if exists prestamos_modalidad_check;
alter table public.prestamos add constraint prestamos_modalidad_check check (modalidad in ('nivelado','solo_interes','insoluto'));
alter table public.prestamos add column if not exists tasa_mensual numeric;
create unique index if not exists prestamos_solicitud_uq on public.prestamos (solicitud_id) where solicitud_id is not null and origen = 'propio';

alter table public.cj_movimientos drop constraint if exists cj_movimientos_origen_check;
alter table public.cj_movimientos add constraint cj_movimientos_origen_check
  check (origen in ('manual','pago','desembolso','migracion','refinanciamiento','traslado_desembolso'));
create unique index if not exists cj_mov_origen_refi_uq on public.cj_movimientos (origen, origen_id, tipo)
  where origen in ('refinanciamiento','traslado_desembolso');

-- ---------- fechas de pago del insoluto
create or replace function public._presta_fin_mes(p date) returns date language sql immutable as $$
  select (date_trunc('month', p) + interval '1 month - 1 day')::date $$;

-- siguiente 15 o fin de mes estrictamente después de p
create or replace function public._presta_sig_15_30(p date) returns date language sql immutable as $$
  select case when extract(day from p) < 15 then (date_trunc('month', p) + interval '14 days')::date
              when p < public._presta_fin_mes(p) then public._presta_fin_mes(p)
              else (date_trunc('month', p) + interval '1 month 14 days')::date end $$;

create or replace function public._presta_sig_ins(p date, p_frecuencia text) returns date language sql immutable as $$
  select case when p_frecuencia = 'mensual' then (p + interval '1 month')::date else public._presta_sig_15_30(p) end $$;

-- primera cuota: quincenal, el primer 15 o fin de mes a 10 días o más del desembolso; mensual, un mes después
create or replace function public._presta_primera_ins(p_desembolso date, p_frecuencia text) returns date language sql immutable as $$
  select case when p_frecuencia = 'mensual' then (p_desembolso + interval '1 month')::date
              else public._presta_sig_15_30(p_desembolso + 9) end $$;

-- ---------- generador de cuotas (nivelado e insoluto usan cuota fija francesa)
create or replace function public._presta_generar(p_prestamo_id bigint, p_desde integer, p_saldo numeric, p_fecha_base date, p_cuota_fija numeric default null)
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare pr prestamos; v_r numeric; n int; v_cuota numeric; v_saldo numeric := round(p_saldo, 2); v_fecha date := p_fecha_base;
  i int; v_int numeric; v_cap numeric; v_fija boolean;
begin
  select * into pr from prestamos where id = p_prestamo_id;
  delete from prestamos_cuotas where prestamo_id = pr.id and numero >= p_desde;
  v_r := pr.tasa / 100.0; n := pr.plazo - p_desde + 1;
  v_fija := pr.modalidad in ('nivelado', 'insoluto');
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
      v_fecha := _presta_fecha_cuota(pr, i, v_fecha);
      v_cap := case when i = pr.plazo then v_saldo else 0 end;
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, v_int, v_cap + v_int);
    end loop;
  end if;
end $function$;

-- fecha de la cuota i: insoluto con su calendario (15 y fin de mes; mensual, el mismo día de cada mes); los demás, como siempre (+7, +15, +1 mes)
create or replace function public._presta_fecha_cuota(pr prestamos, i int, anterior date) returns date language sql stable as $$
  select case when pr.modalidad <> 'insoluto' then public._presta_siguiente_fecha(anterior, pr.frecuencia)
              when pr.frecuencia = 'mensual' then (pr.fecha_desembolso + make_interval(months => i))::date   -- sin correrse en meses cortos
              when i = 1 then public._presta_primera_ins(pr.fecha_desembolso, pr.frecuencia)
              else public._presta_sig_ins(anterior, pr.frecuencia) end $$;

-- prestamo_crear: el plan lo arma el generador (misma cuenta de antes para nivelado y solo interés) y acepta insoluto
create or replace function public.prestamo_crear(p_cliente_id bigint, p_modalidad text, p_frecuencia text, p_monto numeric, p_tasa numeric,
  p_plazo integer, p_fecha_desembolso date, p_producto_id smallint default null, p_solicitud_id bigint default null)
 returns bigint language plpgsql security definer set search_path to 'public' as $function$
declare v_id bigint;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  if not exists (select 1 from clientes where id = p_cliente_id) then raise exception 'Cliente no encontrado'; end if;
  if p_modalidad not in ('nivelado', 'solo_interes', 'insoluto') then raise exception 'Modalidad inválida'; end if;
  if p_monto <= 0 or p_plazo <= 0 or p_tasa <= 0 then raise exception 'Monto, tasa y plazo deben ser mayores a cero'; end if;
  insert into prestamos (cliente_id, solicitud_id, producto_id, modalidad, frecuencia, monto, tasa, plazo, fecha_desembolso, creado_por)
  values (p_cliente_id, p_solicitud_id, p_producto_id, p_modalidad, p_frecuencia, p_monto, p_tasa, p_plazo, p_fecha_desembolso, auth.uid())
  returning id into v_id;
  perform _presta_generar(v_id, 1, p_monto, p_fecha_desembolso);
  return v_id;
end $function$;

-- ---------- recalcular: el abono a capital rehace las cuotas con la misma cuota fija también en insoluto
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
     where prestamo_id = pr.id and pagada_en is null and mora_cargo = 0 and fecha + 3 < a.fecha;
    if a.cancelacion then
      select coalesce(sum(x.mora + x.interes + x.capital), 0) into v_tot from _presta_liquidar(pr.id, a.fecha) x;
      if v_tot > 0 and v_rest >= v_tot - 0.005 then
        for l in select * from _presta_liquidar(pr.id, a.fecha) loop
          update prestamos_cuotas set pagado_mora = pagado_mora + l.mora, pagado_interes = pagado_interes + l.interes,
            pagado_capital = pagado_capital + l.capital, interes = l.interes_total, cuota = capital + l.interes_total, pagada_en = a.fecha
           where prestamo_id = pr.id and numero = l.numero;
          if l.mora + l.interes + l.capital > 0 then
            insert into prestamos_pagos (prestamo_id, abono_id, cuota_numero, fecha, recibo, banco, capital, interes, mora, total, dias_tarde, creado_por)
            values (pr.id, a.id, l.numero, a.fecha, a.descripcion, a.banco, l.capital, l.interes, l.mora, l.capital + l.interes + l.mora, greatest(a.fecha - l.fecha, 0), a.creado_por);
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
        values (pr.id, a.id, q.numero, a.fecha, a.descripcion, a.banco, a_c, a_i, a_m, a_m + a_i + a_c, greatest(a.fecha - q.fecha, 0), a.creado_por);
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
end $function$;

-- ---------- tasa mensual de una solicitud (misma regla que tasasSol del index, en insoluto)
-- fijada por el analista > política tipo B > preferencial (16%) > normal (20%)
create or replace function public._presta_tasa_sol(s solicitudes) returns numeric language sql stable as $$
  select coalesce(nullif(s.tasa_solo_interes, 0),
    case when coalesce(s.politica_b, false) then coalesce((select valor from parametros where clave = 'tipob_tasa'), 0.20) end,
    case when coalesce(s.tasa_preferencial, false) then 0.16 end,
    0.20) $$;

-- cliente de la solicitud (misma búsqueda que _cl_tras_desembolso: identidad y luego teléfono)
create or replace function public._presta_cliente_sol(s solicitudes) returns bigint language plpgsql stable security definer set search_path to 'public' as $$
declare v_cli bigint; v_dni text := nullif(regexp_replace(coalesce(s.dni, ''), '\D', '', 'g'), '');
begin
  if v_dni is not null then
    select c.id into v_cli from clientes c where regexp_replace(coalesce(c.dni, ''), '\D', '', 'g') = v_dni order by c.id limit 1;
  end if;
  if v_cli is null and length(_cl_tel(s.telefono)) = 8 then
    select c.id into v_cli from clientes c where _cl_tel(c.telefono) = _cl_tel(s.telefono)
      and (v_dni is null or nullif(regexp_replace(coalesce(c.dni, ''), '\D', '', 'g'), '') is null) order by c.id limit 1;
  end if;
  return v_cli;
end $$;

-- ---------- crea el préstamo de una solicitud desembolsada. Devuelve el id (o null y el motivo en un aviso).
create or replace function public._presta_desde_solicitud(p_sid bigint) returns jsonb
 language plpgsql security definer set search_path to 'public' as $function$
declare s solicitudes; v_id bigint; v_cli bigint; v_frec text; f int; n int; v_tm numeric; v_monto numeric; v_fecha date;
  v_ant record; v_pago numeric; v_nombre text; v_prueba boolean; v_ant_id bigint;
begin
  select * into s from solicitudes where id = p_sid;
  if s.id is null then return jsonb_build_object('ok', false, 'motivo', 'Solicitud no encontrada'); end if;
  select id into v_id from prestamos where solicitud_id = s.id and origen = 'propio';
  if v_id is not null then return jsonb_build_object('ok', true, 'prestamo_id', v_id, 'ya_existia', true); end if;
  if s.estado <> 'desembolsada' then return jsonb_build_object('ok', false, 'motivo', 'La solicitud no está desembolsada'); end if;
  if s.tipo not in ('nuevo', 'refinanciamiento', 'reingreso') then return jsonb_build_object('ok', false, 'motivo', 'Esta gestión no lleva préstamo nuevo'); end if;
  if coalesce(s.importado, false) then return jsonb_build_object('ok', false, 'motivo', 'Solicitud importada'); end if;
  v_fecha := coalesce(s.fecha_colocacion, (s.desembolsado_en at time zone 'America/Tegucigalpa')::date);
  if v_fecha < date '2026-12-11' then return jsonb_build_object('ok', false, 'motivo', 'Colocada antes de los insolutos (11-dic-2026)'); end if;
  if coalesce(s.plazo_meses, 0) <= 0 then return jsonb_build_object('ok', false, 'motivo', 'La solicitud no tiene plazo'); end if;
  v_monto := coalesce(nullif(s.monto_solicitado, 0), s.monto_aprobado);
  if coalesce(v_monto, 0) <= 0 then return jsonb_build_object('ok', false, 'motivo', 'La solicitud no tiene monto'); end if;
  v_cli := _presta_cliente_sol(s);
  if v_cli is null then return jsonb_build_object('ok', false, 'motivo', 'No se encontró el cliente'); end if;

  v_frec := case when s.tipo_pago ilike 'mensual%' then 'mensual' else 'quincenal' end;
  f := case when v_frec = 'mensual' then 1 else 2 end;
  n := round(s.plazo_meses * f);
  v_tm := _presta_tasa_sol(s);

  -- préstamos anteriores del cliente (refinanciamiento y reingreso): quedan refinanciados
  if s.tipo in ('refinanciamiento', 'reingreso') then
    for v_ant in select id, origen from prestamos where cliente_id = v_cli and estado = 'activo' order by fecha_desembolso desc loop
      update prestamos set estado = 'refinanciado',
        notas = concat_ws(E'\n', nullif(notas, ''), 'Refinanciado con ' || coalesce(s.codigo, 'la solicitud ' || s.id) || ' el ' || to_char(v_fecha, 'DD/MM/YYYY'))
       where id = v_ant.id;
      v_ant_id := coalesce(v_ant_id, v_ant.id);
    end loop;
  end if;

  insert into prestamos (cliente_id, solicitud_id, modalidad, frecuencia, monto, tasa, tasa_mensual, plazo, fecha_desembolso, estado, origen, notas, creado_por)
  values (v_cli, s.id, 'insoluto', v_frec, round(v_monto, 2), round(v_tm * 100 / f, 4), v_tm, n, v_fecha, 'activo', 'propio',
    'Creado al desembolsar ' || coalesce(s.codigo, 'la solicitud ' || s.id) || '. Insoluto ' || v_frec || ', tasa ' || trim(to_char(v_tm * 100, 'FM990.##')) || '% mensual, '
      || s.plazo_meses || ' meses.', s.desembolsado_por)
  returning id into v_id;
  perform _presta_generar(v_id, 1, round(v_monto, 2), v_fecha);
  update prestamos set saldo_capital = round(v_monto, 2) where id = v_id;

  -- caja: el pago del préstamo anterior que se hace con el refinanciamiento (PPR, ingreso a Caja)
  v_pago := round(coalesce(s.saldo_capital, 0) + coalesce(s.saldo_intereses, 0), 2);
  if s.tipo = 'refinanciamiento' and v_pago > 0 then
    select nombre, coalesce(es_prueba, false) into v_nombre, v_prueba from clientes where id = v_cli;
    insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id, es_prueba, creado_por)
    values (v_fecha, _cj_cuenta_de('Caja'), 'PPR', 'ingreso', v_pago,
      'Pago del préstamo anterior con refinanciamiento · ' || v_nombre
        || ' (capital ' || to_char(coalesce(s.saldo_capital, 0), 'FM999,999,990.00') || ', intereses ' || to_char(coalesce(s.saldo_intereses, 0), 'FM999,999,990.00') || ')',
      v_cli, coalesce(v_ant_id, v_id), 'refinanciamiento', v_id, v_prueba, s.desembolsado_por)
    on conflict (origen, origen_id, tipo) where origen in ('refinanciamiento','traslado_desembolso') do nothing;
  end if;

  perform _presta_traslado_desembolso(s.id);
  return jsonb_build_object('ok', true, 'prestamo_id', v_id, 'cuotas', n, 'tasa_mensual', v_tm);
end $function$;

-- ---------- traslado banco → Caja del monto entregado (transferencias), cuando ya se sabe el banco
create or replace function public._presta_traslado_desembolso(p_sid bigint) returns void
 language plpgsql security definer set search_path to 'public' as $function$
declare s solicitudes; pr prestamos; v_banco text; v_cta smallint; v_caja smallint := _cj_cuenta_de('Caja'); v_monto numeric;
  v_tr uuid; v_desc text; v_prueba boolean; v_eg cj_movimientos;
begin
  select * into s from solicitudes where id = p_sid;
  if s.id is null or s.forma_desembolso is distinct from 'transferencia' then return; end if;
  select * into pr from prestamos where solicitud_id = s.id and origen = 'propio';
  if pr.id is null then return; end if;
  select banco into v_banco from posteos where solicitud_id = s.id;
  if nullif(trim(v_banco), '') is null then return; end if;
  select id into v_cta from cj_cuentas where lower(nombre) = lower(trim(v_banco)) limit 1;
  if v_cta is null or v_cta = v_caja then return; end if;
  v_monto := round(pr.monto - case when s.tipo = 'refinanciamiento' then coalesce(s.saldo_capital, 0) + coalesce(s.saldo_intereses, 0) else 0 end, 2);
  if v_monto <= 0 then return; end if;
  select coalesce(es_prueba, false) into v_prueba from clientes where id = pr.cliente_id;
  v_desc := 'Ingreso de fondos entre ' || (select nombre from cj_cuentas where id = v_cta) || ' a CAJA, Préstamo aprobado (' || trim(coalesce(s.nombre_cliente, '')) || ')';
  select * into v_eg from cj_movimientos where origen = 'traslado_desembolso' and origen_id = pr.id and tipo = 'egreso';
  if v_eg.id is not null then
    if v_eg.anulado or v_eg.conciliado then return; end if;   -- ya revisado en caja: no se toca
    update cj_movimientos set cuenta_id = case when tipo = 'egreso' then v_cta else v_caja end, monto = v_monto, descripcion = v_desc,
      editado_en = now() where traslado_id = v_eg.traslado_id;
    return;
  end if;
  v_tr := gen_random_uuid();
  insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id, traslado_id, es_prueba, creado_por)
  values (pr.fecha_desembolso, v_cta, 'IFB', 'egreso', v_monto, v_desc, pr.cliente_id, pr.id, 'traslado_desembolso', pr.id, v_tr, v_prueba, auth.uid()),
         (pr.fecha_desembolso, v_caja, 'IFB', 'ingreso', v_monto, v_desc, pr.cliente_id, pr.id, 'traslado_desembolso', pr.id, v_tr, v_prueba, auth.uid());
end $function$;

-- ---------- triggers
create or replace function public._presta_tras_desembolso() returns trigger
 language plpgsql security definer set search_path to 'public' as $function$
declare r jsonb;
begin
  begin
    r := _presta_desde_solicitud(new.id);
    if not coalesce((r->>'ok')::boolean, false) then raise log 'Préstamo no creado para la solicitud %: %', new.id, r->>'motivo'; end if;
  exception when others then
    raise warning 'No se pudo crear el préstamo de la solicitud %: %', new.id, sqlerrm;
  end;
  return new;
end $function$;

-- corre después de cl_tras_desembolso (orden alfabético), que crea o completa el cliente
drop trigger if exists cl_tras_prestamo on public.solicitudes;
create trigger cl_tras_prestamo after update of estado on public.solicitudes
  for each row when (new.estado = 'desembolsada' and old.estado is distinct from 'desembolsada')
  execute function public._presta_tras_desembolso();

create or replace function public._presta_tras_posteo_banco() returns trigger
 language plpgsql security definer set search_path to 'public' as $function$
begin
  begin perform _presta_traslado_desembolso(new.solicitud_id);
  exception when others then raise warning 'No se pudo registrar el traslado de la solicitud %: %', new.solicitud_id, sqlerrm; end;
  return new;
end $function$;

drop trigger if exists presta_traslado on public.posteos;
create trigger presta_traslado after insert or update of banco on public.posteos
  for each row execute function public._presta_tras_posteo_banco();

-- ---------- RPC para el administrador: crear a mano el préstamo de una desembolsada (desde Posteo)
create or replace function public.prestamo_desde_solicitud(p_sid bigint) returns jsonb
 language plpgsql security definer set search_path to 'public' as $function$
declare r jsonb;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  r := _presta_desde_solicitud(p_sid);
  if not coalesce((r->>'ok')::boolean, false) then raise exception '%', r->>'motivo'; end if;
  return r;
end $function$;

-- lista para Posteo: préstamo de VerifyCredit de cada solicitud y si su caja está completa
create or replace function public.posteo_prestamos() returns table (solicitud_id bigint, prestamo_id bigint, cliente_id bigint, cuotas int, cuota numeric,
  tasa_mensual numeric, frecuencia text, refi_caja boolean, traslado boolean)
 language sql stable security definer set search_path to 'public' as $$
  select p.solicitud_id, p.id, p.cliente_id, p.plazo, (select q.cuota from prestamos_cuotas q where q.prestamo_id = p.id and q.numero = 1),
    p.tasa_mensual, p.frecuencia,
    exists (select 1 from cj_movimientos m where m.origen = 'refinanciamiento' and m.origen_id = p.id and not m.anulado),
    exists (select 1 from cj_movimientos m where m.origen = 'traslado_desembolso' and m.origen_id = p.id and not m.anulado)
  from prestamos p where p.solicitud_id is not null and p.origen = 'propio' and _nuc_puede_editar() $$;

revoke execute on function public._presta_desde_solicitud(bigint), public._presta_traslado_desembolso(bigint), public._presta_cliente_sol(solicitudes),
  public._presta_tras_desembolso(), public._presta_tras_posteo_banco() from public, anon, authenticated;
grant execute on function public.prestamo_desde_solicitud(bigint), public.posteo_prestamos() to authenticated;

-- ---------- ficha del cliente: cada préstamo dice de qué solicitud nació (igual que antes + solicitud_id)
CREATE OR REPLACE FUNCTION public.cliente_ficha(p_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tel text; v_nombre text;
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  select telefono, nombre into v_tel, v_nombre from clientes where id = p_id;
  if v_nombre is null then raise exception 'Cliente no encontrado'; end if;
  return jsonb_build_object(
    'cliente', (select to_jsonb(c) from clientes c where c.id = p_id),
    'gerencia', _nuc_es_gerencia(),
    'domicilios', (select coalesce(jsonb_agg(to_jsonb(d) || jsonb_build_object(
        'n_historial', (select count(*) from clientes_domicilios h where h.cliente_id = p_id and h.tipo = d.tipo and not h.vigente)
      ) order by d.tipo), '[]') from clientes_domicilios d where d.cliente_id = p_id and d.vigente),
    'archivos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', a.id, 'tipo', a.tipo, 'path', a.path, 'nombre', a.nombre, 'mime', a.mime, 'monto', a.monto,
        'periodo', a.periodo, 'vence_en', a.vence_en, 'domicilio_id', a.domicilio_id, 'subido_en', a.subido_en
      ) order by a.subido_en), '[]') from clientes_archivos a where a.cliente_id = p_id and a.activo),
    'referencias', (select coalesce(jsonb_agg(to_jsonb(r) order by r.id), '[]') from clientes_referencias r where r.cliente_id = p_id),
    'limite_historial', (select coalesce(jsonb_agg(jsonb_build_object(
        'limite_anterior', h.limite_anterior, 'limite_nuevo', h.limite_nuevo, 'motivo', h.motivo,
        'por', (select nombre from perfiles where id = h.cambiado_por), 'en', h.creado_en
      ) order by h.creado_en desc), '[]') from clientes_limite_historial h where h.cliente_id = p_id),
    'prestamos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', pr.id, 'modalidad', pr.modalidad, 'frecuencia', pr.frecuencia, 'monto', pr.monto, 'tasa', pr.tasa,
        'plazo', pr.plazo, 'fecha_desembolso', pr.fecha_desembolso, 'estado', pr.estado,
        'origen', pr.origen, 'notas', pr.notas, 'solicitud_id', pr.solicitud_id, 'tasa_mensual', pr.tasa_mensual,
        'saldo_capital', pr.saldo_capital, 'saldo_cuotas', pr.saldo_cuotas, 'saldo_mora', pr.saldo_mora,
        'saldo_total', pr.saldo_total, 'saldo_en', pr.saldo_en,
        'pagos_tardios', (select count(distinct g.abono_id) from prestamos_pagos g where g.prestamo_id = pr.id and g.dias_tarde > 3),
        'cuotas', (select coalesce(jsonb_agg(jsonb_build_object(
            'numero', q.numero, 'fecha', q.fecha, 'capital', q.capital, 'interes', q.interes, 'cuota', q.cuota,
            'cap_pendiente', q.cap_pendiente, 'int_pendiente', q.int_pendiente, 'mora', q.mora,
            'pagado_capital', q.pagado_capital, 'pagado_interes', q.pagado_interes, 'pagado_mora', q.pagado_mora,
            'mora_cargo', q.mora_cargo, 'pagada_en', q.pagada_en
          ) order by q.numero), '[]') from prestamos_cuotas q where q.prestamo_id = pr.id),
        'abonos', (select coalesce(jsonb_agg(jsonb_build_object(
            'id', a.id, 'fecha', a.fecha, 'monto', a.monto, 'banco', a.banco, 'descripcion', a.descripcion,
            'comprobante_path', a.comprobante_path, 'comprobante_mime', a.comprobante_mime, 'excedente', a.excedente,
            'conciliado', a.conciliado, 'anulado', a.anulado, 'motivo_anulacion', a.motivo_anulacion, 'anulado_en', a.anulado_en,
            'editado_en', a.editado_en,
            'capital', (select coalesce(sum(g.capital), 0) from prestamos_pagos g where g.abono_id = a.id),
            'interes', (select coalesce(sum(g.interes), 0) from prestamos_pagos g where g.abono_id = a.id),
            'mora', (select coalesce(sum(g.mora), 0) from prestamos_pagos g where g.abono_id = a.id),
            'abono_capital', (select coalesce(sum(g.capital), 0) from prestamos_pagos g where g.abono_id = a.id and g.cuota_numero is null),
            'dias_tarde', (select coalesce(max(g.dias_tarde), 0) from prestamos_pagos g where g.abono_id = a.id),
            'cuotas', (select coalesce(jsonb_agg(g.cuota_numero order by g.cuota_numero), '[]') from prestamos_pagos g where g.abono_id = a.id and g.cuota_numero is not null)
          ) order by a.fecha desc, a.id desc), '[]') from prestamos_abonos a where a.prestamo_id = pr.id)
      ) order by (pr.estado = 'activo') desc, pr.fecha_desembolso desc), '[]') from prestamos pr where pr.cliente_id = p_id),
    'solicitudes', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'estado', s.estado, 'nombre_cliente', s.nombre_cliente, 'creado_en', s.creado_en
      ) order by s.creado_en desc), '[]')
      from solicitudes s where nullif(trim(v_tel), '') is not null and s.telefono = v_tel)
  );
end $function$;
