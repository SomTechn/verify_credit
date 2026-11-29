-- Reglas de refinanciamiento que estaban fijas en el código, ahora editables en Parámetros (mismos valores que la regla vigente).
insert into public.parametros (clave, valor, descripcion) values
  ('pago_tardio_dias', 3, 'Un pago cuenta como tardío si se hizo más de estos días después de la cuota (refinanciamiento y tasa preferencial)'),
  ('pref_meses', 4, 'Tasa preferencial: meses de antigüedad mínimos (solo refinanciamiento y reingreso)'),
  ('pref_max_tardios', 2, 'Tasa preferencial: máximo de pagos tardíos permitidos'),
  ('pref_max_dias', 15, 'Tasa preferencial: si algún pago se atrasó más de estos días, no aplica'),
  ('pref_alt_tardios', 3, 'Tasa preferencial: también aplica con hasta esta cantidad de pagos tardíos si todos son cortos'),
  ('pref_alt_dias', 7, 'Tasa preferencial: atraso máximo (menor a estos días) de cada pago en la regla alterna'),
  ('red_tardios_mantiene', 2, 'Límite: desde esta cantidad de pagos tardíos se mantiene el límite actual y pide aprobación especial'),
  ('red_tardios_reduce', 3, 'Límite: desde esta cantidad de pagos tardíos se reduce el límite actual'),
  ('red_pct_tardio', 10, 'Límite: % que se reduce por cada pago tardío desde la cantidad anterior'),
  ('aum_dias_ultimo', 90, 'Aumento de límite: días desde el último aumento para volver a aumentar'),
  ('aum_antig_dias', 90, 'Aumento de límite: con menos de estos días de antigüedad el límite es el porcentaje bajo del promedio'),
  ('aum_ratio_1', 40, 'Aumento de límite: si el límite actual es menos de este % del promedio, se usa el porcentaje bajo'),
  ('aum_factor_1', 50, 'Aumento de límite: porcentaje bajo del promedio'),
  ('aum_ratio_2', 70, 'Aumento de límite: si el límite actual es menos de este % del promedio, se usa el porcentaje medio'),
  ('aum_factor_2', 80, 'Aumento de límite: porcentaje medio del promedio (si no, 100%)'),
  ('tipob_activa', 0, 'Política tipo B activa (1 = sí, 0 = no)')
on conflict (clave) do nothing;
update public.parametros set descripcion = 'Refinanciar: días que deben pasar para volver a marcar "Aplica" al mismo cliente'
 where clave = 'refi_dias_reaplica' and descripcion is null;
