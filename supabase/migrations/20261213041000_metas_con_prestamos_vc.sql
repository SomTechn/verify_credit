-- Fase 3: las metas de cobro cuentan bien los préstamos de VerifiCrédito.
-- 1. Meta a la fecha: solo las cuotas VC que vencen hasta hoy (antes sumaba todo el ciclo).
-- 2. Meta al cierre: meta del sistema general (YIT) + intereses de todas las cuotas VC del ciclo.
-- 3. Cobrado del ciclo: lo cobrado según el sistema general (YIT) + intereses y mora pagados en préstamos VC.
do $m$
declare d text; n text;
begin
  -- cobro_datos
  d := pg_get_functiondef('public.cobro_datos()'::regprocedure);
  n := replace(d, 'select cartera_id, sum(interes), sum(cob) from vm where fecha_cuota between v_ciclo and v_fin group by cartera_id',
                  'select cartera_id, sum(interes), sum(cob) from vm where fecha_cuota between v_ciclo and hoy group by cartera_id');
  n := replace(n, 'from vm where fecha_cuota between v_ciclo and v_fin and (todos or cartera_id = any(mis)) group by cartera_id) z',
                  'from vm where fecha_cuota between v_ciclo and hoy and (todos or cartera_id = any(mis)) group by cartera_id) z');
  if n = d and position('fecha_cuota between v_ciclo and hoy group by cartera_id' in d) = 0 then raise exception 'cobro_datos: no se encontró el texto a cambiar'; end if;
  if n <> d then execute n; end if;

  -- cobro_extra
  d := pg_get_functiondef('public.cobro_extra()'::regprocedure);
  if position('vcob as' in d) = 0 then
    n := replace(d, E'select v.cartera_id, sum(k.interes) i from cobro_vc_p v join prestamos_cuotas k on k.prestamo_id = v.prestamo_id\nwhere k.fecha between v_ciclo and v_fin group by v.cartera_id\n)',
      E'select v.cartera_id, sum(k.interes) filter (where k.fecha <= hoy) i, sum(k.interes) ic from cobro_vc_p v join prestamos_cuotas k on k.prestamo_id = v.prestamo_id\nwhere k.fecha between v_ciclo and v_fin group by v.cartera_id\n), vcob as (\nselect cartera_id, sum(interes + mora) im, sum(mora) mora, sum(capital) cap from cobro_vc_pagos where fecha_pago >= v_ciclo group by cartera_id\n)');
    n := replace(n, '''meta_cierre'', (select sum(meta) from ms where ms.cartera_id = any(g.carteras)),',
      '''meta_cierre'', (select sum(meta) from ms where ms.cartera_id = any(g.carteras)) + coalesce((select sum(ic) from vmeta where vmeta.cartera_id = any(g.carteras)), 0),');
    n := replace(n, '''im'', c.interes_mora, ''mora'', c.mora, ''cap'', c.capital,',
      '''im'', c.interes_mora + coalesce((select sum(im) from vcob where vcob.cartera_id = any(g.carteras)), 0), ''mora'', c.mora + coalesce((select sum(mora) from vcob where vcob.cartera_id = any(g.carteras)), 0), ''cap'', c.capital + coalesce((select sum(cap) from vcob where vcob.cartera_id = any(g.carteras)), 0), ''im_vc'', coalesce((select sum(im) from vcob where vcob.cartera_id = any(g.carteras)), 0), ''meta_cierre_vc'', coalesce((select sum(ic) from vmeta where vmeta.cartera_id = any(g.carteras)), 0),');
    if (length(n) - length(d)) < 600 or position('vcob as' in n) = 0 or position('''im_vc''' in n) = 0 or position('sum(ic) from vmeta' in n) = 0 then
      raise exception 'cobro_extra: no se encontró el texto a cambiar';
    end if;
    execute n;
  end if;
end $m$;
