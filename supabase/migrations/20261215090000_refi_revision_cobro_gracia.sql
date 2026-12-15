-- Revisión de Cobro para la solicitud de refinanciamiento (15-dic-2026)
-- 1) Atraso: solo cuenta la cuota con más de pago_tardio_dias (3) días vencida. La cuota del día (o dentro de
--    los días de gracia) sale aparte como "pendiente" y no bloquea la confirmación.
-- 2) Devuelve los intereses pendientes (interés + mora de las cuotas ya vencidas, int_pend) para llenar
--    "Intereses atrasados (PP)" en la solicitud.
create or replace function public.refi_revision_cobro(p_clave text, p_desde date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare k text; c record; tol numeric; dias int; r jsonb;
begin
  if mi_rol() is null then raise exception 'Sin permiso'; end if;
  k := p_clave;
  select id, fecha into c from cobro_cargas order by id desc limit 1;
  tol := coalesce((select valor from parametros where clave = 'refi_tolerancia'), 150);
  dias := coalesce((select valor from parametros where clave = 'pago_tardio_dias'), 3)::int;
  r := jsonb_build_object(
    'clave', k,
    'carga_fecha', c.fecha,
    'gracia_dias', dias,
    'pagos_desde', (select min(fecha_pago) from cobro_pagos),
    'pagos', coalesce((select jsonb_agg(jsonb_build_object('fecha_pago', g.fecha_pago, 'fecha_cuota', g.fecha_cuota, 'dias', g.dias, 'monto', g.monto) order by g.fecha_pago, g.fecha_cuota)
                        from (select distinct on (fecha_pago, fecha_cuota, monto) * from cobro_pagos where clave = k and fecha_pago >= p_desde) g), '[]'::jsonb),
    'atraso', coalesce((select jsonb_build_object('n', count(*), 'monto', round(sum(balance_total), 2), 'desde', min(fecha_cuota))
                        from cobro_cuotas where carga_id = c.id and clave = k and fecha_cuota < c.fecha - dias and balance_total > tol having count(*) > 0), 'null'::jsonb),
    'pendiente', coalesce((select jsonb_build_object('n', count(*), 'monto', round(sum(balance_total), 2), 'fecha', min(fecha_cuota))
                        from cobro_cuotas where carga_id = c.id and clave = k and fecha_cuota >= c.fecha - dias and fecha_cuota <= c.fecha and balance_total > tol having count(*) > 0), 'null'::jsonb),
    'intereses', (select round(sum(coalesce(int_pend, 0)), 2) from cobro_cuotas where carga_id = c.id and clave = k and fecha_cuota <= c.fecha),
    'saldo_capital', (select round(sum(balance_capital), 2) from cobro_prestamos where carga_id = c.id and clave = k));
  return r;
end $$;
