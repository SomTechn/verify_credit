-- Solo interés sin plazo (pedido de Somar 14-dic-2026): no aplica el periodo de gracia de los insolutos. La primera cuota es el
-- primer día de pago después del desembolso, con los intereses de los días que van del desembolso a esa fecha.
create or replace function _presta_fecha_cuota(pr prestamos, i integer, anterior date) returns date
language sql stable as $$
  select case when pr.modalidad <> 'insoluto' and not (pr.modalidad = 'solo_interes' and pr.dias_pago is not null)
                then public._presta_siguiente_fecha(anterior, pr.frecuencia)
              when pr.modalidad = 'solo_interes' then public._presta_sig_pago(anterior, public._presta_dias(pr))
              when i = 1 then public._presta_primera_ins(pr.fecha_desembolso, pr.frecuencia, public._presta_dias(pr))
              else public._presta_sig_pago(anterior, public._presta_dias(pr)) end
$$;
do $$ declare r record; begin for r in select id from prestamos where modalidad = 'solo_interes' and dias_pago is not null and estado = 'activo' loop perform _presta_recalcular(r.id); end loop; end $$;
