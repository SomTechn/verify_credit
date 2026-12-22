-- reing_datos tardaba ~11 s (buscaba la ficha de cada cliente fila por fila): ahora cruza clientes y pagos una sola vez
create or replace function reing_datos() returns jsonb language sql stable security definer set search_path = public as $$
  with cl as (select distinct on (k) k, id, dni, telefono, estado_credito
                from (select _rf_key(nombre) k, id, dni, telefono, estado_credito from clientes) z order by k, id),
  pg as (select clave, count(*) filter (where dias > 3) n, max(dias) mx, count(*) np from cobro_pagos group by clave)
  select coalesce(jsonb_agg(jsonb_build_object(
      'k', r.clave, 'nombre', r.nombre, 'cancelado', r.cancelado_en, 'fuente', r.fuente, 'f', r.ult_fecha, 'cap', r.ult_monto, 't', r.ult_tipo,
      'cart', r.ult_cartera, 'n', r.n_prestamos, 'primero', r.primer_prestamo, 'carts', r.carteras, 'arreglo', r.arreglo, 'atr_salida', r.atraso_salida,
      'activo', r.activo, 'reing_en', r.reingreso_en, 'reing_monto', r.reingreso_monto, 'reing_tipo', r.reingreso_tipo, 'reing_sol', r.reingreso_sol,
      'tard', coalesce(pg.n, 0), 'tard_max', pg.mx, 'pagos', coalesce(pg.np, 0), 'pres', (rp.clave is not null),
      'cid', cl.id, 'dni', cl.dni, 'tel', cl.telefono, 'estado', cl.estado_credito) order by r.cancelado_en desc nulls last, r.ult_fecha desc nulls last), '[]'::jsonb)
    from reing_clientes r
    left join pg on pg.clave = r.clave
    left join refi_presencial rp on rp.clave = r.clave
    left join cl on cl.k = r.clave
   where mi_rol() is not null and (r.activo or r.reingreso_en >= current_date - 120) $$;
