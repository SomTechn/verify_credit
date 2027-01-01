-- 31-dic-2026 (casos Jennifer Mendoza, José Domingo Mendez, Walter Tejada): cuadrar Cobro con YIT.
-- 1) Residual: toda cuota pendiente del préstamo actual cuenta (umbrales cobro_niv_min y cobro_prest_min a 0); 'cuenta' se calcula al leer.
--    La regla de préstamo viejo con residual (capital < L 5 y otro préstamo activo) sigue en la app.
-- 2) Solo interés: el interés de cada cuota = capital x tasa del préstamo (el reporte diario prorratea algunas cuotas).
-- 3) Mora estimada sobre la cuota del plan (tope en lo pendiente) y no si la cuota ya tuvo un pago tardío (YIT cobró la mora en ese pago).
update parametros set valor = 0 where clave in ('cobro_niv_min','cobro_prest_min');
update parametros set valor = 0 where clave = 'cobro_prest_pct';
create or replace view public.cobro_q_actual as
 WITH t AS (
         SELECT COALESCE(( SELECT parametros.valor FROM parametros WHERE (parametros.clave = 'cobro_dias_tardio'::text)), (3)::numeric) AS dias,
            _cobro_hoy() AS hoy
        ), k AS (
         SELECT c.id FROM cobro_cargas c
          WHERE (EXISTS ( SELECT 1 FROM cobro_cuotas x WHERE (x.carga_id = c.id)))
          ORDER BY c.fecha DESC LIMIT 1
        ), b AS (
         SELECT q.* FROM cobro_cuotas q, k
          WHERE q.carga_id = k.id AND q.balance_total > 0.004
            AND (NOT (EXISTS ( SELECT 1 FROM (prestamos x JOIN clientes c ON ((c.id = x.cliente_id)))
                  WHERE ((x.origen = 'propio'::text) AND (x.estado = 'activo'::text) AND (x.inicio_vc IS NOT NULL) AND (COALESCE(NULLIF(TRIM(BOTH FROM c.cod_yit), ''::text), _rf_key(c.nombre)) = q.clave)))))
        ), tasa AS (
         -- (31-dic-2026) solo interés: el reporte diario de YIT prorratea el interés de algunas cuotas recientes (ej. 746.64 en vez de 799.97);
         -- el plan de YIT usa capital x tasa. La tasa del préstamo = la proporción interés/capital que más se repite en sus cuotas (empate: la más vieja).
         SELECT DISTINCT ON (z.clave, z.modalidad) z.clave, z.modalidad, z.r
           FROM ( SELECT b.clave, b.modalidad, round(b.interes / b.capital, 4) r, count(*) n, min(b.fecha_cuota) f
                    FROM b WHERE NOT b.nivelado AND b.capital > 0 GROUP BY 1, 2, 3) z
          ORDER BY z.clave, z.modalidad, z.n DESC, z.f
        ), a AS (
         SELECT b.*, CASE WHEN NOT b.nivelado AND ta.r IS NOT NULL AND abs(round(b.capital * ta.r, 2) - b.interes) > 0.05 THEN round(b.capital * ta.r, 2) - b.interes ELSE 0::numeric END AS aj
           FROM b LEFT JOIN tasa ta ON ta.clave = b.clave AND ta.modalidad = b.modalidad
        ), a2 AS (
         SELECT a.*, a.interes + a.aj AS i2, greatest(a.int_pend + a.aj, 0) AS ip2,
            a.balance_total + (greatest(a.int_pend + a.aj, 0) - a.int_pend) AS bt2,
            a.balance_cuota + (greatest(a.int_pend + a.aj, 0) - a.int_pend) AS bc2
           FROM a
        ), q AS (
         SELECT a2.id, a2.carga_id, a2.clave, a2.nombre, a2.modalidad, a2.nivelado, a2.fecha_cuota, a2.capital,
            a2.i2 AS interes, a2.bc2 AS balance_cuota, a2.mora, a2.bt2 AS balance_total, a2.ip2 AS int_pend, a2.cap_pend,
            _cobro_cuenta(a2.nivelado, a2.bt2, a2.i2) AS cuenta, a2.cartera_txt, a2.cartera_id, a2.ajuste_hora,
                CASE
                    -- mora estimada (YIT la pone en el reporte solo cuando la cobra): sobre lo pendiente de la cuota, con tope en la cuota del plan.
                    -- Si la cuota ya tuvo un pago después de los días de gracia, YIT cobró la mora en ese pago (primero mora, luego interés y capital).
                    WHEN COALESCE(a2.mora, 0) = 0 AND _cobro_cuenta(a2.nivelado, a2.bt2, a2.i2) AND a2.fecha_cuota >= '2026-10-30'::date
                         AND _d360(a2.fecha_cuota, t.hoy)::numeric > t.dias
                         AND NOT EXISTS (SELECT 1 FROM cobro_pagos p WHERE p.clave = a2.clave AND p.fecha_cuota = a2.fecha_cuota AND p.dias > t.dias)
                      THEN _cobro_mora_yit(a2.modalidad, false, 0, CASE WHEN a2.nivelado THEN a2.capital + a2.i2 ELSE a2.i2 END, a2.bc2)
                    ELSE 0::numeric
                END AS mora_est
           FROM a2, t
        )
 SELECT q.clave, q.nombre, q.modalidad, q.nivelado, q.fecha_cuota, q.capital, q.interes, q.balance_cuota,
    round((q.mora + q.mora_est), 2) AS mora,
    round((q.balance_total + q.mora_est), 2) AS balance_total,
    round((q.int_pend + q.mora_est), 2) AS int_pend,
    q.cap_pend, q.cuenta, q.cartera_id,
    NULL::bigint AS prestamo_id, NULL::bigint AS cliente_id, q.mora_est
   FROM q
UNION ALL
 SELECT v.clave, v.nombre, v.modalidad, v.nivelado, v.fecha_cuota, v.capital, v.interes, v.balance_cuota, v.mora, v.balance_total, v.int_pend, v.cap_pend,
    _cobro_cuenta(v.nivelado, v.balance_total, v.interes) AS cuenta,
    v.cartera_id, v.prestamo_id, v.cliente_id, (0)::numeric AS mora_est
   FROM cobro_vc_q v
  WHERE (NOT (EXISTS ( SELECT 1 FROM cobro_vc_gemelos g WHERE (g.prestamo_id = v.prestamo_id))));
select nextval('private.cobro_ver');
