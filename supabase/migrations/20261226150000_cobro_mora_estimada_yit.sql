-- Mora estimada en las cuotas de YIT (26-dic-2026, caso José Lino).
-- El reporte de cuotas de YIT trae la mora en 0 hasta que YIT la cobra (al registrar un pago), aunque la pantalla
-- del cliente en YIT ya la muestra. Ejemplo: cuota del 15/12 de L 2,544: YIT muestra L 2,744 (L 200 de mora) y el
-- reporte dice mora 0. Aquí se estima con la regla que se ve en los reportes de YIT:
--   pasados los días de gracia (parámetro cobro_dias_tardio, 3), cargo de mora por cuota =
--   10% de la cuota con tope L 100 en semanales; 15% con tope L 200 en quincenales y L 400 en mensuales.
--   Cuota = capital + interés en nivelados; solo el interés en solo interés.
-- Solo cuotas desde el 30/10/2026 (Somar: la mora empezó a correr ese día; las anteriores no llevan recargo).
-- Solo cuando el reporte trae mora 0 y la cuota cuenta como mora. Si YIT ya la trae, se usa la de YIT.
-- La mora estimada se suma a mora, balance_total e int_pend (igual que en el reporte cuando YIT ya la cobró).
-- Las tablas cargadas no cambian: solo la vista que usan Cobro, gestiones y reportes.

create or replace function public._cobro_mora_yit(p_modalidad text, p_nivelado boolean, p_capital numeric, p_interes numeric)
returns numeric language sql immutable as $$
  select round(least(
    (case when p_nivelado then coalesce(p_capital, 0) + coalesce(p_interes, 0) else coalesce(p_interes, 0) end)
      * (case when p_modalidad ilike '%semanal%' then 0.10 else 0.15 end),
    case when p_modalidad ilike '%mensual%' then 400 when p_modalidad ilike '%semanal%' then 100 else 200 end), 2) $$;

create or replace view public.cobro_q_actual as
 with t as (select coalesce((select valor from parametros where clave = 'cobro_dias_tardio'), 3) dias, _cobro_hoy() hoy),
 q as (
 SELECT q.*,
    case when coalesce(q.mora, 0) = 0 and q.cuenta and q.fecha_cuota >= date '2026-10-30' and public._d360(q.fecha_cuota, t.hoy) > t.dias
         then public._cobro_mora_yit(q.modalidad, q.nivelado, q.capital, q.interes) else 0 end AS mora_est
   FROM cobro_cuotas q, t
  WHERE ((q.balance_total > 0.004) AND (q.carga_id = ( SELECT c.id
           FROM cobro_cargas c
          WHERE (EXISTS ( SELECT 1
                   FROM cobro_cuotas x
                  WHERE (x.carga_id = c.id)))
          ORDER BY c.fecha DESC
         LIMIT 1)) AND (NOT (EXISTS ( SELECT 1
           FROM (prestamos x
             JOIN clientes c ON ((c.id = x.cliente_id)))
          WHERE ((x.origen = 'propio'::text) AND (x.estado = 'activo'::text) AND (x.inicio_vc IS NOT NULL) AND (COALESCE(NULLIF(TRIM(BOTH FROM c.cod_yit), ''::text), _rf_key(c.nombre)) = q.clave))))))
 )
 SELECT q.clave,
    q.nombre,
    q.modalidad,
    q.nivelado,
    q.fecha_cuota,
    q.capital,
    q.interes,
    q.balance_cuota,
    round(q.mora + q.mora_est, 2) AS mora,
    round(q.balance_total + q.mora_est, 2) AS balance_total,
    round(q.int_pend + q.mora_est, 2) AS int_pend,
    q.cap_pend,
    q.cuenta,
    q.cartera_id,
    NULL::bigint AS prestamo_id,
    NULL::bigint AS cliente_id,
    q.mora_est
   FROM q
UNION ALL
 SELECT v.clave,
    v.nombre,
    v.modalidad,
    v.nivelado,
    v.fecha_cuota,
    v.capital,
    v.interes,
    v.balance_cuota,
    v.mora,
    v.balance_total,
    v.int_pend,
    v.cap_pend,
    _cobro_cuenta(v.nivelado, v.balance_total, v.interes) AS cuenta,
    v.cartera_id,
    v.prestamo_id,
    v.cliente_id,
    0::numeric AS mora_est
   FROM cobro_vc_q v
  WHERE (NOT (EXISTS ( SELECT 1
           FROM cobro_vc_gemelos g
          WHERE (g.prestamo_id = v.prestamo_id))));
