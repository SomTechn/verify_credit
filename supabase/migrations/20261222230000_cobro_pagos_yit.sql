-- Pagos de YIT a préstamos de VerifyCredit que siguen en YIT (gemelos)
alter table public.prestamos_abonos
  add column if not exists origen text not null default 'vc',
  add column if not exists yit_carga_id bigint references public.cobro_cargas(id) on delete set null;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'prestamos_abonos_origen_chk') then
    alter table public.prestamos_abonos add constraint prestamos_abonos_origen_chk check (origen in ('vc', 'yit'));
  end if;
end $$;
create unique index if not exists prestamos_abonos_yit_uq on public.prestamos_abonos (prestamo_id, yit_carga_id) where origen = 'yit';

-- Un pago que viene de YIT no entra a caja: el dinero se recibió en YIT
create or replace function public._cj_sync_abono()
 returns trigger language plpgsql security definer set search_path to 'public'
as $function$
declare pr record;
begin
  if tg_op = 'DELETE' then delete from cj_movimientos where origen = 'pago' and origen_id = old.id; return old; end if;
  if new.origen = 'yit' then delete from cj_movimientos where origen = 'pago' and origen_id = new.id; return new; end if;
  select p.id, p.cliente_id, c.nombre, coalesce(c.es_prueba, false) prueba into pr
    from prestamos p join clientes c on c.id = p.cliente_id where p.id = new.prestamo_id;
  insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id,
      comprobante_path, comprobante_mime, es_prueba, conciliado, conciliado_en, conciliado_por, anulado, motivo_anulacion, anulado_en, anulado_por, creado_por, creado_en)
  values (new.fecha, _cj_cuenta_de(new.banco), 'PP', 'ingreso', new.monto,
      'Pago a préstamo · ' || pr.nombre || coalesce(' · ' || nullif(trim(new.descripcion), ''), ''),
      pr.cliente_id, pr.id, 'pago', new.id, new.comprobante_path, new.comprobante_mime, pr.prueba,
      new.conciliado, new.conciliado_en, new.conciliado_por, new.anulado, new.motivo_anulacion, new.anulado_en, new.anulado_por, new.creado_por, new.creado_en)
  on conflict (origen, origen_id) where origen in ('pago','desembolso') do update set
      fecha = excluded.fecha, cuenta_id = excluded.cuenta_id, monto = excluded.monto, descripcion = excluded.descripcion,
      comprobante_path = excluded.comprobante_path, comprobante_mime = excluded.comprobante_mime, es_prueba = excluded.es_prueba,
      conciliado = excluded.conciliado, conciliado_en = excluded.conciliado_en, conciliado_por = excluded.conciliado_por,
      anulado = excluded.anulado, motivo_anulacion = excluded.motivo_anulacion, anulado_en = excluded.anulado_en, anulado_por = excluded.anulado_por,
      editado_en = case when tg_op = 'UPDATE' then now() else cj_movimientos.editado_en end;
  return new;
end $function$;

-- Lista de préstamos de YIT vigente para una carga (la última subida hasta esa fecha)
create or replace function public._cobro_lista_hasta(p_fecha date, p_antes boolean default false)
 returns bigint language sql stable security definer set search_path to 'public'
as $function$
  select c.id from cobro_cargas c
   where (case when p_antes then c.fecha < p_fecha else c.fecha <= p_fecha end)
     and exists (select 1 from cobro_prestamos x where x.carga_id = c.id)
   order by c.fecha desc limit 1
$function$;

-- Préstamos de VerifyCredit que también están en YIT (mismo cliente, fecha de desembolso y monto) en una lista de YIT
create or replace function public._cobro_gemelos(p_lista bigint)
 returns table (prestamo_id bigint, clave text, fecha date, capital numeric, tipo text, migrado boolean)
 language sql stable security definer set search_path to 'public'
as $function$
  select distinct on (p.id) p.id, y.clave, p.fecha_desembolso, p.monto, y.tipo, p.inicio_vc is not null
    from prestamos p join clientes c on c.id = p.cliente_id
    join cobro_prestamos y on y.carga_id = p_lista and y.fecha = p.fecha_desembolso and round(y.capital) = round(p.monto)
     and y.clave = coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre))
   where p.origen = 'propio' and p.estado in ('activo', 'cancelado') and not coalesce(c.es_prueba, false)
   order by p.id
$function$;

-- En Cobro, mientras el préstamo siga en YIT, se muestran las cuotas de YIT (no las de VerifyCredit) para no contarlo dos veces
create or replace view public.cobro_vc_gemelos as
  select g.prestamo_id, g.clave from public._cobro_gemelos(public._cobro_lista_hasta(public._cobro_hoy())) g where not g.migrado;

-- Pasa a VerifyCredit los pagos que detecta el reporte de YIT en los préstamos gemelos. Idempotente por carga.
create or replace function public._cobro_pasar_pagos_yit(p_carga bigint)
 returns jsonb language plpgsql security definer set search_path to 'public'
as $function$
declare v_fecha date; v_fprev date; v_lc bigint; v_lp bigint; t record; v_vc jsonb := '[]'; v_pag numeric; v_capq numeric; v_extra numeric; v_tot numeric;
  v_cprev numeric; v_ccur numeric; v_ab bigint; v_old numeric; n int := 0; v_monto numeric := 0; v_amb int := 0; v_canc jsonb := '[]'; v_capl jsonb := '[]';
begin
  select fecha into v_fecha from cobro_cargas where id = p_carga;
  if v_fecha is null then return jsonb_build_object('pasados', 0); end if;
  v_lc := _cobro_lista_hasta(v_fecha);
  if v_lc is null then return jsonb_build_object('pasados', 0); end if;
  v_lp := _cobro_lista_hasta((select fecha from cobro_cargas where id = v_lc), true);
  select max(c.fecha) into v_fprev from cobro_cargas c where c.fecha < v_fecha and exists (select 1 from cobro_cuotas q where q.carga_id = c.id);
  for t in
    select g.prestamo_id, g.clave, g.fecha, g.capital, g.tipo, p.fecha_desembolso, p.cliente_id
      from (select * from _cobro_gemelos(v_lc) union select * from _cobro_gemelos(v_lp)) g
      join prestamos p on p.id = g.prestamo_id
     where p.fecha_desembolso <= v_fecha and not g.migrado
    union
    select p.id, null, p.fecha_desembolso, p.monto, null, p.fecha_desembolso, p.cliente_id
      from prestamos_abonos a join prestamos p on p.id = a.prestamo_id where a.origen = 'yit' and a.yit_carga_id = p_carga
  loop
    v_pag := 0; v_capq := 0; v_extra := 0;
    if t.clave is not null then
      -- Pagos a cuotas de este préstamo: misma modalidad y sin otro préstamo de YIT del cliente que pueda ser el dueño de la cuota
      select coalesce(sum(x.monto), 0), coalesce(sum(greatest(x.monto - x.interes, 0)), 0) into v_pag, v_capq
        from cobro_pagos x
       where x.carga_id = p_carga and x.clave = t.clave and x.fecha_cuota >= t.fecha
         and upper(coalesce(x.modalidad, '')) = upper(coalesce(t.tipo, ''))
         and not exists (select 1 from cobro_prestamos o where o.carga_id in (v_lc, v_lp) and o.clave = t.clave
                          and upper(coalesce(o.tipo, '')) = upper(coalesce(t.tipo, ''))
                          and (o.fecha <> t.fecha or round(o.capital) <> round(t.capital)) and o.fecha <= x.fecha_cuota);
      v_amb := v_amb + (select count(*) from cobro_pagos x
       where x.carga_id = p_carga and x.clave = t.clave and x.fecha_cuota >= t.fecha
         and upper(coalesce(x.modalidad, '')) = upper(coalesce(t.tipo, ''))
         and exists (select 1 from cobro_prestamos o where o.carga_id in (v_lc, v_lp) and o.clave = t.clave
                      and upper(coalesce(o.tipo, '')) = upper(coalesce(t.tipo, ''))
                      and (o.fecha <> t.fecha or round(o.capital) <> round(t.capital)) and o.fecha <= x.fecha_cuota))::int;
      -- Abono a capital en YIT: lo que bajó el saldo de capital más allá del capital de las cuotas pagadas.
      -- No se pasa solo (VerifyCredit lo aplicaría primero a intereses); se avisa para revisarlo.
      if v_lc = p_carga and v_lp is not null then
        select y.balance_capital into v_cprev from cobro_prestamos y where y.carga_id = v_lp and y.clave = t.clave and y.fecha = t.fecha and round(y.capital) = round(t.capital) limit 1;
        select y.balance_capital into v_ccur from cobro_prestamos y where y.carga_id = v_lc and y.clave = t.clave and y.fecha = t.fecha and round(y.capital) = round(t.capital) limit 1;
        if v_cprev is not null and v_ccur is not null then
          v_extra := greatest(round(v_cprev - v_ccur - v_capq, 2), 0);
        elsif v_cprev is not null and v_ccur is null then
          v_canc := v_canc || jsonb_build_object('prestamo_id', t.prestamo_id, 'clave', t.clave);
        end if;
      end if;
    end if;
    if v_extra > 0.009 then v_capl := v_capl || jsonb_build_object('prestamo_id', t.prestamo_id, 'clave', t.clave, 'monto', v_extra); end if;
    v_tot := round(v_pag, 2);
    -- Si en esos días ya se registró un pago en VerifyCredit (caja), no se pasa el de YIT para no contarlo dos veces
    if v_tot > 0.009 and exists (select 1 from prestamos_abonos a where a.prestamo_id = t.prestamo_id and a.origen = 'vc' and not a.anulado
                                  and a.fecha > coalesce(v_fprev, t.fecha_desembolso - 1) and a.fecha <= v_fecha) then
      v_vc := v_vc || jsonb_build_object('prestamo_id', t.prestamo_id, 'monto', v_tot);
      v_tot := 0;
    end if;
    select id, monto into v_ab, v_old from prestamos_abonos where prestamo_id = t.prestamo_id and origen = 'yit' and yit_carga_id = p_carga;
    if v_tot > 0.009 then
      if v_ab is null then
        insert into prestamos_abonos (prestamo_id, fecha, monto, banco, descripcion, conciliado, conciliado_en, origen, yit_carga_id)
        values (t.prestamo_id, greatest(v_fecha, t.fecha_desembolso), v_tot, 'YIT', 'Pago detectado en el reporte de YIT', true, now(), 'yit', p_carga)
        returning id into v_ab;
        insert into prestamos_abonos_historial (abono_id, accion, despues) values (v_ab, 'registro',
          jsonb_build_object('fecha', v_fecha, 'monto', v_tot, 'banco', 'YIT', 'origen', 'reporte de YIT', 'carga', p_carga));
        perform _presta_recalcular(t.prestamo_id);
      elsif not exists (select 1 from prestamos_abonos where id = v_ab and anulado) and round(v_old, 2) <> v_tot then
        update prestamos_abonos set monto = v_tot, fecha = greatest(v_fecha, t.fecha_desembolso), editado_en = now() where id = v_ab;
        perform _presta_recalcular(t.prestamo_id);
      end if;
      n := n + 1; v_monto := v_monto + v_tot;
    elsif v_ab is not null and not exists (select 1 from prestamos_abonos where id = v_ab and anulado) then
      delete from prestamos_pagos where abono_id = v_ab;
      delete from prestamos_abonos_historial where abono_id = v_ab;
      delete from prestamos_abonos where id = v_ab;
      perform _presta_recalcular(t.prestamo_id);
    end if;
  end loop;
  return jsonb_build_object('pasados', n, 'monto', round(v_monto, 2), 'dudosos', v_amb, 'cancelados_yit', v_canc, 'ya_en_vc', v_vc, 'abonos_capital', v_capl);
end $function$;

-- Los pagos pasados desde YIT ya están en cobro_pagos: no se cuentan otra vez como pagos de VerifyCredit
create or replace view public.cobro_vc_pagos as
 SELECT COALESCE(NULLIF(TRIM(BOTH FROM c.cod_yit), ''::text), _rf_key(c.nombre)) AS clave,
    c.nombre, g.fecha AS fecha_pago, k.fecha AS fecha_cuota, g.total AS monto, g.interes, g.mora, g.capital,
    g.dias_tarde AS dias, (k.pagada_en IS NOT NULL) AS completo, p.cartera_id, p.id AS prestamo_id, g.abono_id, g.cuota_numero
   FROM prestamos_pagos g
     JOIN prestamos p ON p.id = g.prestamo_id
     JOIN clientes c ON c.id = p.cliente_id
     LEFT JOIN prestamos_cuotas k ON k.prestamo_id = g.prestamo_id AND k.numero = g.cuota_numero
  WHERE NOT COALESCE(g.anulado, false) AND p.origen = 'propio'::text AND NOT COALESCE(c.es_prueba, false)
    AND NOT EXISTS (SELECT 1 FROM prestamos_abonos a WHERE a.id = g.abono_id AND a.origen = 'yit');

create or replace view public.cobro_q_actual as
 SELECT q.clave, q.nombre, q.modalidad, q.nivelado, q.fecha_cuota, q.capital, q.interes, q.balance_cuota, q.mora, q.balance_total,
    q.int_pend, q.cap_pend, q.cuenta, q.cartera_id, NULL::bigint AS prestamo_id, NULL::bigint AS cliente_id
   FROM cobro_cuotas q
  WHERE q.balance_total > 0.004 AND q.carga_id = (SELECT c.id FROM cobro_cargas c
          WHERE EXISTS (SELECT 1 FROM cobro_cuotas x WHERE x.carga_id = c.id) ORDER BY c.fecha DESC LIMIT 1)
    AND NOT EXISTS (SELECT 1 FROM prestamos x JOIN clientes c ON c.id = x.cliente_id
          WHERE x.origen = 'propio'::text AND x.estado = 'activo'::text AND x.inicio_vc IS NOT NULL
            AND COALESCE(NULLIF(TRIM(BOTH FROM c.cod_yit), ''::text), _rf_key(c.nombre)) = q.clave)
UNION ALL
 SELECT v.clave, v.nombre, v.modalidad, v.nivelado, v.fecha_cuota, v.capital, v.interes, v.balance_cuota, v.mora, v.balance_total,
    v.int_pend, v.cap_pend, _cobro_cuenta(v.nivelado, v.balance_total, v.interes) AS cuenta, v.cartera_id, v.prestamo_id, v.cliente_id
   FROM cobro_vc_q v
  WHERE NOT EXISTS (SELECT 1 FROM cobro_vc_gemelos g WHERE g.prestamo_id = v.prestamo_id);

create or replace view public.cobro_p_actual as
 SELECT p.clave, p.nombre, p.tipo, p.fecha, p.capital, p.balance_capital, p.balance_cuotas, p.balance_mora, p.balance_total,
    p.dia_pago, p.cartera_id, NULL::bigint AS prestamo_id, NULL::bigint AS cliente_id
   FROM cobro_prestamos p
  WHERE p.carga_id = (SELECT c.id FROM cobro_cargas c
          WHERE EXISTS (SELECT 1 FROM cobro_prestamos x WHERE x.carga_id = c.id) ORDER BY c.fecha DESC LIMIT 1)
    AND NOT EXISTS (SELECT 1 FROM prestamos x JOIN clientes c ON c.id = x.cliente_id
          WHERE x.origen = 'propio'::text AND x.estado = 'activo'::text AND x.inicio_vc IS NOT NULL
            AND COALESCE(NULLIF(TRIM(BOTH FROM c.cod_yit), ''::text), _rf_key(c.nombre)) = p.clave)
UNION ALL
 SELECT v.clave, v.nombre, v.tipo, v.fecha, v.capital, v.balance_capital, v.balance_cuotas, v.balance_mora, v.balance_total,
    v.dia_pago, v.cartera_id, v.prestamo_id, v.cliente_id
   FROM cobro_vc_p v
  WHERE NOT EXISTS (SELECT 1 FROM cobro_vc_gemelos g WHERE g.prestamo_id = v.prestamo_id);

revoke all on public.cobro_vc_gemelos from anon, authenticated;
revoke all on function public._cobro_pasar_pagos_yit(bigint) from public, anon, authenticated;
revoke all on function public._cobro_gemelos(bigint) from public, anon, authenticated;
revoke all on function public._cobro_lista_hasta(date, boolean) from public, anon, authenticated;

-- cobro_cargar: después del ajuste de hora, pasa los pagos de YIT (también a la carga siguiente si se recargó un día anterior)
do $$
declare d text := pg_get_functiondef('public.cobro_cargar'::regproc);
begin
  if position('_cobro_pasar_pagos_yit' in d) = 0 then
    d := replace(d, 'fq int := 0; fp int := 0;', 'fq int := 0; fp int := 0; v_yit jsonb;');
    d := replace(d, '  perform _cobro_ajuste_hora(v_carga);',
      '  perform _cobro_ajuste_hora(v_carga);' || chr(10) ||
      '  v_yit := _cobro_pasar_pagos_yit(v_carga);' || chr(10) ||
      '  perform _cobro_pasar_pagos_yit(c.id) from (select id from cobro_cargas where fecha > v_fecha order by fecha limit 1) c;');
    d := replace(d, '''fuera_clientes'', (select count(distinct clave) from inc_prestamos where carga_id = v_carga))',
      '''fuera_clientes'', (select count(distinct clave) from inc_prestamos where carga_id = v_carga),' || chr(10) ||
      '      ''yit_vc'', v_yit)');
    if position('v_yit := _cobro_pasar_pagos_yit' in d) = 0 or position('''yit_vc''' in d) = 0 or position('v_yit jsonb' in d) = 0 then
      raise exception 'No se pudo ajustar cobro_cargar';
    end if;
    execute d;
  end if;
end $$;

-- Los pagos que vienen del reporte de YIT no se editan ni se marcan a mano (se anulan si YIT los anuló)
do $$
declare d text;
begin
  d := pg_get_functiondef('public.prestamo_abono_editar'::regproc);
  if position('reporte de YIT' in d) = 0 then
    d := replace(d, '  if a.anulado then raise exception ''El pago está anulado''; end if;',
      '  if a.anulado then raise exception ''El pago está anulado''; end if;' || chr(10) ||
      '  if a.origen = ''yit'' then raise exception ''Este pago viene del reporte de YIT y no se edita: si YIT lo anuló o cambió, anúlelo aquí''; end if;');
    if position('reporte de YIT' in d) = 0 then raise exception 'No se pudo ajustar prestamo_abono_editar'; end if;
    execute d;
  end if;
  d := pg_get_functiondef('public.prestamo_abono_conciliar'::regproc);
  if position('reporte de YIT' in d) = 0 then
    d := replace(d, '  if not _nuc_es_gerencia() then raise exception ''Solo gerencia o administración marcan pagos como conciliados''; end if;',
      '  if not _nuc_es_gerencia() then raise exception ''Solo gerencia o administración marcan pagos como conciliados''; end if;' || chr(10) ||
      '  if exists (select 1 from prestamos_abonos where id = p_abono_id and origen = ''yit'') then raise exception ''Este pago viene del reporte de YIT: no pasa por caja''; end if;');
    if position('reporte de YIT' in d) = 0 then raise exception 'No se pudo ajustar prestamo_abono_conciliar'; end if;
    execute d;
  end if;
end $$;

-- Pasar los pagos ya detectados desde el 11/12/2026 (préstamos que están en YIT y en VerifyCredit)
do $$
declare c record;
begin
  for c in select id from cobro_cargas where fecha >= '2026-12-11' and exists (select 1 from cobro_cuotas q where q.carga_id = cobro_cargas.id) order by fecha loop
    perform _cobro_pasar_pagos_yit(c.id);
  end loop;
end $$;
