-- Sistema actual (reportes de teléfonos, identidades y referencias) en Históricos. Aplicada con las migraciones
-- historicos_sistema_actual y cobro_telefonos_sistema_actual:
-- * hist_telefonos.fecha / nota; fuente 'actual' (código = _rf_key(nombre), la misma clave de Cobro)
-- * _hist_cart_rechazo(fuente), hist_carteras_rechazo(fuente, carteras[]): carteras que cuentan como rechazo (mapeo.carteras_rechazo)
-- * _cli_actual(dni, nombre) / cli_contacto: identidad, cartera y teléfonos (principal = fecha más reciente)
-- * hist_buscar: cartera_rechazo cuenta como "malo"; hist_resumen: con_dni y carteras de la fuente
-- * buscar_cliente: devuelve "actual" y el teléfono de fecha más reciente entre solicitudes y sistema actual
-- * cobro_datos: teléfono principal = el de fecha más reciente (sistema actual o solicitudes); 'tl' = teléfonos del sistema actual
alter table public.hist_telefonos add column if not exists fecha date, add column if not exists nota text;
insert into public.hist_fuentes (clave, nombre, formato, mapeo) values ('actual', 'Sistema actual', 'actual', '{"carteras_rechazo":[]}'::jsonb) on conflict do nothing;
