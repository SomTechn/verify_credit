-- Rutas de cobro: punto de salida "Oficina" y minutos por visita para el tiempo estimado de la ruta (6-dic-2026)
-- La oficina la fija el administrador desde Mi ruta (0 = sin fijar). Los minutos por visita se editan en Parámetros.
insert into public.parametros (clave, valor, descripcion) values
  ('cobro_ruta_min_visita', 10, 'Rutas: minutos que se estiman por cada visita para el tiempo total de la ruta'),
  ('cobro_ruta_oficina_lat', 0, 'Rutas: latitud de la oficina (punto de salida); la fija el administrador desde Mi ruta'),
  ('cobro_ruta_oficina_lng', 0, 'Rutas: longitud de la oficina (punto de salida); la fija el administrador desde Mi ruta')
on conflict (clave) do nothing;
