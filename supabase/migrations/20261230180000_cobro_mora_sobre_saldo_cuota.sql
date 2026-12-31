-- (30-dic-2026, Somar: "no está cuadrando el dato de verify con el de la yit")
-- YIT cobra la mora sobre lo que queda pendiente de la cuota cuando pasan los días de gracia,
-- no sobre la cuota completa. Ej. Eduardo Manuel Flores Perez, cuota 15/12: abonó 609.34 el 16/12,
-- quedaron 348.87 y YIT le puso mora 52.33 (15 % de 348.87); VerifyCredit estimaba 143.73 (15 % de 958.21).
-- Nueva versión con el saldo pendiente de la cuota (tope = la cuota completa, mismos porcentajes y topes).
create or replace function public._cobro_mora_yit(p_modalidad text, p_nivelado boolean, p_capital numeric, p_interes numeric, p_saldo numeric)
returns numeric language sql immutable as $$
  select round(least(
    least(case when p_nivelado then coalesce(p_capital, 0) + coalesce(p_interes, 0) else coalesce(p_interes, 0) end,
          greatest(coalesce(p_saldo, 0), 0))
      * (case when p_modalidad ilike '%semanal%' then 0.10 else 0.15 end),
    case when p_modalidad ilike '%mensual%' then 400 when p_modalidad ilike '%semanal%' then 100 else 200 end), 2) $$;

create or replace view public.cobro_q_actual as
 WITH t AS (
         SELECT COALESCE(( SELECT parametros.valor
                   FROM parametros
                  WHERE (parametros.clave = 'cobro_dias_tardio'::text)), (3)::numeric) AS dias,
            _cobro_hoy() AS hoy
        ), q AS (
         SELECT q.id, q.carga_id, q.clave, q.nombre, q.modalidad, q.nivelado, q.fecha_cuota, q.capital, q.interes,
            q.balance_cuota, q.mora, q.balance_total, q.int_pend, q.cap_pend, q.cuenta, q.cartera_txt, q.cartera_id, q.ajuste_hora,
                CASE
                    WHEN ((COALESCE(q.mora, (0)::numeric) = (0)::numeric) AND q.cuenta AND (q.fecha_cuota >= '2026-10-30'::date) AND ((_d360(q.fecha_cuota, t.hoy))::numeric > t.dias))
                      THEN _cobro_mora_yit(q.modalidad, q.nivelado, q.capital, q.interes, q.balance_cuota)
                    ELSE (0)::numeric
                END AS mora_est
           FROM cobro_cuotas q, t
          WHERE ((q.balance_total > 0.004) AND (q.carga_id = ( SELECT c.id
                   FROM cobro_cargas c
                  WHERE (EXISTS ( SELECT 1 FROM cobro_cuotas x WHERE (x.carga_id = c.id)))
                  ORDER BY c.fecha DESC
                 LIMIT 1)) AND (NOT (EXISTS ( SELECT 1
                   FROM (prestamos x JOIN clientes c ON ((c.id = x.cliente_id)))
                  WHERE ((x.origen = 'propio'::text) AND (x.estado = 'activo'::text) AND (x.inicio_vc IS NOT NULL) AND (COALESCE(NULLIF(TRIM(BOTH FROM c.cod_yit), ''::text), _rf_key(c.nombre)) = q.clave))))))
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

revoke all on public.cobro_q_actual from anon, authenticated;
