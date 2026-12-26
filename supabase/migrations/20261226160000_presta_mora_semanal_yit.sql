-- Mora de los préstamos propios con las mismas reglas de YIT (26-dic-2026, pedido de Somar).
-- Semanal: 10% de la cuota, tope L 100. Quincenal: 15%, tope L 200. Mensual: 15%, tope L 400.
-- Antes los semanales usaban 15% con tope L 200. Hoy no hay préstamos propios semanales, así que nada cargado cambia.
create or replace function public._presta_mora(p_cuota numeric, p_frecuencia text)
 returns numeric language sql immutable as $$
  select round(least(p_cuota * case when p_frecuencia = 'semanal' then 0.10 else 0.15 end,
    case when p_frecuencia = 'mensual' then 400 when p_frecuencia = 'semanal' then 100 else 200 end), 2) $$;
