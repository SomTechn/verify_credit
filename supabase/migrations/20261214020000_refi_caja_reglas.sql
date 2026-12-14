-- Refinanciamiento en Caja y bancos con las reglas de Somar (14 dic 2026).
-- Orden: NP (desembolso, ya lo crea el trigger) → CDI condonación de intereses de la cuota en curso (si aplica, no mueve dinero)
--        → PP intereses atrasados (si aplica) → PPR solo capital → TFB ingreso de fondos a Caja → TFB traslado de fondos desde el banco.

alter table solicitudes add column if not exists int_cuota_curso numeric;
comment on column solicitudes.int_cuota_curso is 'Refinanciamiento: intereses de la cuota en curso del préstamo anterior. Se condonan con CDI porque se cobran en el préstamo nuevo; no se descuentan al cliente.';

alter table cj_movimientos add column if not exists sin_efectivo boolean not null default false;
comment on column cj_movimientos.sin_efectivo is 'Movimiento que queda registrado pero no mueve dinero (no suma ni resta en el saldo). Ej.: CDI al refinanciar.';

drop index if exists cj_mov_origen_refi_uq;
create unique index cj_mov_origen_refi_uq on cj_movimientos (origen, origen_id, documento, tipo)
  where origen in ('refinanciamiento', 'traslado_desembolso');

CREATE OR REPLACE FUNCTION public._cj_saldo(p_cuenta smallint, p_hasta date)
 RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
  select (select saldo_inicial from cj_cuentas where id = p_cuenta)
       + coalesce((select sum(case when tipo = 'ingreso' then monto else -monto end) from cj_movimientos
                    where cuenta_id = p_cuenta and fecha <= p_hasta and not anulado and not es_prueba and not sin_efectivo), 0)
$function$;

CREATE OR REPLACE FUNCTION public.caja_datos(p_desde date, p_hasta date)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
begin
  if not _cj_admin() then raise exception 'Solo el administrador puede ver la caja'; end if;
  return jsonb_build_object(
    'cuentas', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'orden', orden, 'activa', activa,
        'saldo_inicial', saldo_inicial, 'saldo_antes', _cj_saldo(id, p_desde - 1), 'saldo_hoy', _cj_saldo(id, (now() at time zone 'America/Tegucigalpa')::date)) order by orden, id), '[]') from cj_cuentas),
    'movimientos', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'fecha', m.fecha, 'cuenta_id', m.cuenta_id, 'documento', m.documento, 'tipo', m.tipo,
        'monto', m.monto, 'descripcion', m.descripcion, 'cliente_id', m.cliente_id, 'cliente', c.nombre, 'prestamo_id', m.prestamo_id,
        'empleado_id', m.empleado_id, 'empleado', e.nombre, 'origen', m.origen, 'traslado_id', m.traslado_id,
        'comprobante_path', m.comprobante_path, 'comprobante_mime', m.comprobante_mime, 'es_prueba', m.es_prueba, 'sin_efectivo', m.sin_efectivo,
        'conciliado', m.conciliado, 'anulado', m.anulado, 'motivo_anulacion', m.motivo_anulacion, 'anulado_en', m.anulado_en, 'anulado_por', pa.nombre,
        'editado_en', m.editado_en, 'editado_por', pe.nombre, 'creado_por', pc.nombre, 'creado_en', m.creado_en) order by m.fecha, m.cuenta_id, m.id), '[]')
      from cj_movimientos m left join clientes c on c.id = m.cliente_id left join pl_empleados e on e.id = m.empleado_id
        left join perfiles pc on pc.id = m.creado_por left join perfiles pe on pe.id = m.editado_por left join perfiles pa on pa.id = m.anulado_por
      where m.fecha between p_desde and p_hasta),
    'cierres', (select coalesce(jsonb_agg(jsonb_build_object('fecha', x.fecha, 'cuenta_id', x.cuenta_id, 'saldo_sistema', x.saldo_sistema, 'contado', x.contado,
        'diferencia', x.diferencia, 'nota', x.nota, 'por', p.nombre, 'en', x.cerrado_en, 'saldo_actual', _cj_saldo(x.cuenta_id, x.fecha))), '[]')
      from cj_cierres x left join perfiles p on p.id = x.cerrado_por where x.fecha between p_desde and p_hasta),
    'documentos', (select coalesce(jsonb_agg(to_jsonb(d) order by d.orden, d.codigo), '[]') from cj_documentos d),
    'empleados', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre) order by nombre), '[]') from pl_empleados where activo)
  );
end $function$;

CREATE OR REPLACE FUNCTION public.actualizar_datos_refi(p_id bigint, p_datos jsonb)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare v_b boolean;
begin
  if not puede_editar_ingresos(p_id) then raise exception 'No puede editar esta solicitud en su estado actual'; end if;
  if (p_datos ? 'politica_b' or p_datos ? 'plazo_meses') and not tiene_rol('analista') then
    raise exception 'Solo el analista puede aplicar la política tipo B'; end if;
  update solicitudes set
    fecha_ingreso   = case when p_datos ? 'fecha_ingreso'   then nullif(p_datos->>'fecha_ingreso','')::date else fecha_ingreso end,
    ultimo_aumento  = case when p_datos ? 'ultimo_aumento'  then nullif(p_datos->>'ultimo_aumento','')::date else ultimo_aumento end,
    limite_actual   = case when p_datos ? 'limite_actual'   then nullif(p_datos->>'limite_actual','')::numeric else limite_actual end,
    pct_manual      = case when p_datos ? 'pct_manual'      then nullif(p_datos->>'pct_manual','')::numeric else pct_manual end,
    tasa_actual     = case when p_datos ? 'tasa_actual'     then nullif(p_datos->>'tasa_actual','')::numeric else tasa_actual end,
    saldo_capital   = case when p_datos ? 'saldo_capital'   then nullif(p_datos->>'saldo_capital','')::numeric else saldo_capital end,
    saldo_intereses = case when p_datos ? 'saldo_intereses' then nullif(p_datos->>'saldo_intereses','')::numeric else saldo_intereses end,
    int_cuota_curso = case when p_datos ? 'int_cuota_curso' then nullif(p_datos->>'int_cuota_curso','')::numeric else int_cuota_curso end,
    plan_pago       = case when p_datos ? 'politica_b' and (p_datos->>'politica_b')::boolean then 'nivelado'
                           when p_datos ? 'plan_pago' and not politica_b then p_datos->>'plan_pago' else plan_pago end,
    politica_b      = case when p_datos ? 'politica_b' then coalesce((p_datos->>'politica_b')::boolean, false) else politica_b end,
    plazo_meses     = case when p_datos ? 'politica_b' and not coalesce((p_datos->>'politica_b')::boolean,false) then null else plazo_meses end,
    pagos_historial = case when p_datos ? 'pagos_historial' then p_datos->'pagos_historial' else pagos_historial end
  where id = p_id
  returning politica_b into v_b;
  if p_datos ? 'politica_b' then
    perform _evento(p_id, case when v_b then 'politica_b_aplicada' else 'politica_b_quitada' end, null, null, null);
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public._presta_desde_solicitud(p_sid bigint)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare s solicitudes; v_id bigint; v_cli bigint; v_fecha date; p jsonb; v_frec text; f int;
  v_ant record; v_nombre text; v_prueba boolean; v_ant_id bigint; v_tm numeric; v_monto numeric; v_caja smallint;
  v_cap numeric; v_int numeric; v_cdi numeric;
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
  p := _presta_plan_sol(s, v_fecha);
  v_monto := (p->>'monto')::numeric; v_cli := (p->>'cliente_id')::bigint; v_frec := p->>'frecuencia'; v_tm := (p->>'tasa_mensual')::numeric;
  f := case when v_frec = 'mensual' then 1 else 2 end;
  if coalesce(v_monto, 0) <= 0 then return jsonb_build_object('ok', false, 'motivo', 'La solicitud no tiene monto'); end if;
  if v_cli is null then return jsonb_build_object('ok', false, 'motivo', 'No se encontró el cliente'); end if;

  if s.tipo in ('refinanciamiento', 'reingreso') then
    for v_ant in select id from prestamos where cliente_id = v_cli and estado = 'activo' order by fecha_desembolso desc loop
      update prestamos set estado = 'refinanciado',
        notas = concat_ws(E'\n', nullif(notas, ''), 'Refinanciado con ' || coalesce(s.codigo, 'la solicitud ' || s.id) || ' el ' || to_char(v_fecha, 'DD/MM/YYYY'))
       where id = v_ant.id;
      v_ant_id := coalesce(v_ant_id, v_ant.id);
    end loop;
  end if;

  -- 1. Desembolso del préstamo nuevo (NP): el trigger de prestamos lo registra en Caja al insertar.
  insert into prestamos (cliente_id, solicitud_id, modalidad, frecuencia, monto, tasa, tasa_mensual, plazo, fecha_desembolso, estado, origen, notas, creado_por, dias_pago)
  values (v_cli, s.id, 'insoluto', v_frec, v_monto, round(v_tm * 100 / f, 4), v_tm, (p->>'cuotas')::int, v_fecha, 'activo', 'propio',
    'Creado al desembolsar ' || coalesce(s.codigo, 'la solicitud ' || s.id) || '. Insoluto ' || v_frec || ', tasa ' || trim(to_char(v_tm * 100, 'FM990.##')) || '% mensual, '
      || s.plazo_meses || ' meses, días de pago ' || array_to_string(array(select jsonb_array_elements_text(p->'dias_pago')), ' y ') || '.',
    s.desembolsado_por, array(select jsonb_array_elements_text(p->'dias_pago')::smallint))
  returning id into v_id;
  perform _presta_generar(v_id, 1, v_monto, v_fecha);
  update prestamos set saldo_capital = v_monto where id = v_id;

  if s.desembolso_comprobante_path is not null then
    update cj_movimientos set comprobante_path = s.desembolso_comprobante_path, comprobante_mime = s.desembolso_comprobante_mime
     where origen = 'desembolso' and origen_id = v_id and comprobante_path is null;
  end if;

  if s.tipo = 'refinanciamiento' then
    select nombre, coalesce(es_prueba, false) into v_nombre, v_prueba from clientes where id = v_cli;
    v_caja := _cj_cuenta_de('Caja');
    v_cdi := round(coalesce(s.int_cuota_curso, 0), 2);
    v_int := round(coalesce(s.saldo_intereses, 0), 2);
    v_cap := round(coalesce(s.saldo_capital, 0), 2);
    -- 2. Condonación de intereses de la cuota en curso (CDI): se cobran en el préstamo nuevo, no mueve dinero.
    if v_cdi > 0 then
      insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id, es_prueba, sin_efectivo, creado_por)
      values (v_fecha, v_caja, 'CDI', 'ingreso', v_cdi, 'Intereses de la cuota en curso del préstamo anterior, se cobran en el préstamo nuevo · ' || v_nombre,
        v_cli, coalesce(v_ant_id, v_id), 'refinanciamiento', v_id, v_prueba, true, s.desembolsado_por)
      on conflict (origen, origen_id, documento, tipo) where origen in ('refinanciamiento','traslado_desembolso') do nothing;
    end if;
    -- 3. Intereses atrasados del préstamo anterior (PP).
    if v_int > 0 then
      insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id, es_prueba, creado_por)
      values (v_fecha, v_caja, 'PP', 'ingreso', v_int, 'Intereses atrasados del préstamo anterior · ' || v_nombre,
        v_cli, coalesce(v_ant_id, v_id), 'refinanciamiento', v_id, v_prueba, s.desembolsado_por)
      on conflict (origen, origen_id, documento, tipo) where origen in ('refinanciamiento','traslado_desembolso') do nothing;
    end if;
    -- 4. Capital del préstamo anterior (PPR, solo capital).
    if v_cap > 0 then
      insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id, es_prueba, creado_por)
      values (v_fecha, v_caja, 'PPR', 'ingreso', v_cap, 'Capital del préstamo anterior · ' || v_nombre,
        v_cli, coalesce(v_ant_id, v_id), 'refinanciamiento', v_id, v_prueba, s.desembolsado_por)
      on conflict (origen, origen_id, documento, tipo) where origen in ('refinanciamiento','traslado_desembolso') do nothing;
    end if;
  end if;

  -- 5 y 6. Ingreso de fondos a Caja y traslado de fondos desde el banco (TFB).
  perform _presta_traslado_desembolso(s.id);
  return jsonb_build_object('ok', true, 'prestamo_id', v_id, 'cuotas', (p->>'cuotas')::int, 'tasa_mensual', v_tm);
end $function$;

CREATE OR REPLACE FUNCTION public._presta_traslado_desembolso(p_sid bigint)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare s solicitudes; pr prestamos; v_cta smallint; v_caja smallint := _cj_cuenta_de('Caja'); v_monto numeric;
  v_tr uuid; v_banco text; v_cli text; v_prueba boolean; v_eg cj_movimientos;
begin
  select * into s from solicitudes where id = p_sid;
  if s.id is null or s.forma_desembolso is distinct from 'transferencia' or nullif(trim(s.desembolso_banco), '') is null then return; end if;
  select * into pr from prestamos where solicitud_id = s.id and origen = 'propio';
  if pr.id is null then return; end if;
  select id into v_cta from cj_cuentas where lower(nombre) = lower(trim(s.desembolso_banco)) limit 1;
  if v_cta is null or v_cta = v_caja then return; end if;
  -- La CDI no se descuenta: el cliente la paga en el préstamo nuevo.
  v_monto := round(pr.monto - case when s.tipo = 'refinanciamiento' then coalesce(s.saldo_capital, 0) + coalesce(s.saldo_intereses, 0) else 0 end, 2);
  if v_monto <= 0 then return; end if;
  select coalesce(es_prueba, false) into v_prueba from clientes where id = pr.cliente_id;
  v_banco := (select nombre from cj_cuentas where id = v_cta);
  v_cli := trim(coalesce(s.nombre_cliente, ''));
  select * into v_eg from cj_movimientos where origen = 'traslado_desembolso' and origen_id = pr.id and tipo = 'egreso';
  if v_eg.id is not null then
    if v_eg.anulado or v_eg.conciliado then return; end if;
    update cj_movimientos set cuenta_id = case when tipo = 'egreso' then v_cta else v_caja end, monto = v_monto, documento = 'TFB',
      descripcion = case when tipo = 'egreso' then 'Traslado' else 'Ingreso' end || ' de fondos entre ' || v_banco || ' a CAJA, Préstamo aprobado (' || v_cli || ')',
      comprobante_path = case when tipo = 'egreso' then coalesce(s.desembolso_comprobante_path, comprobante_path) else comprobante_path end,
      comprobante_mime = case when tipo = 'egreso' then coalesce(s.desembolso_comprobante_mime, comprobante_mime) else comprobante_mime end,
      editado_en = now() where traslado_id = v_eg.traslado_id;
    return;
  end if;
  v_tr := gen_random_uuid();
  -- Primero el ingreso de fondos en Caja, luego el traslado de fondos desde el banco.
  insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id, traslado_id,
    comprobante_path, comprobante_mime, es_prueba, creado_por)
  values (pr.fecha_desembolso, v_caja, 'TFB', 'ingreso', v_monto, 'Ingreso de fondos entre ' || v_banco || ' a CAJA, Préstamo aprobado (' || v_cli || ')',
            pr.cliente_id, pr.id, 'traslado_desembolso', pr.id, v_tr, null, null, v_prueba, s.desembolsado_por);
  insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id, traslado_id,
    comprobante_path, comprobante_mime, es_prueba, creado_por)
  values (pr.fecha_desembolso, v_cta, 'TFB', 'egreso', v_monto, 'Traslado de fondos entre ' || v_banco || ' a CAJA, Préstamo aprobado (' || v_cli || ')',
            pr.cliente_id, pr.id, 'traslado_desembolso', pr.id, v_tr, s.desembolso_comprobante_path, s.desembolso_comprobante_mime, v_prueba, s.desembolsado_por);
end $function$;
