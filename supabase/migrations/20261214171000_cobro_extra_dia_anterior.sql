-- Cobro: dato del día anterior en la meta del ciclo (pedido de Somar 14-dic-2026)
-- Por gestor, 'ant' = registro anterior de "Cobrado del sistema" del ciclo (fecha menor al último) con la meta a la fecha de ese día.
create or replace function cobro_extra()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare todos boolean := _cobro_todo(); mis smallint[] := '{}';
hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy()); v_fin date := (_cobro_ciclo(_cobro_hoy()) + interval '1 month')::date - 1; cm bigint;
begin
if not todos then
if not _soy_gestor() then raise exception 'Sin permiso'; end if;
mis := _mis_carteras();
end if;
select id into cm from cobro_cargas c where exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = v_ciclo) order by fecha desc limit 1;
return (
with ms as (
select distinct on (cartera_id) cartera_id, meta, fecha from cobro_meta_sistema where ciclo = v_ciclo order by cartera_id, fecha desc
), vmeta as (
select v.cartera_id, sum(k.interes) filter (where k.fecha <= hoy) i, sum(k.interes) ic from cobro_vc_p v join prestamos_cuotas k on k.prestamo_id = v.prestamo_id
where k.fecha between v_ciclo and v_fin group by v.cartera_id
), vcob as (
select cartera_id, sum(interes + mora) im, sum(mora) mora, sum(capital) cap from cobro_vc_pagos where fecha_pago >= v_ciclo group by cartera_id
)
select jsonb_build_object(
'cobrado', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'nombre', g.nombre, 'carteras', g.carteras,
'meta', round(coalesce((select sum(interes) from cobro_meta_cuotas m where m.carga_id = cm and m.cartera_id = any(g.carteras)), 0)
+ coalesce((select sum(i) from vmeta where vmeta.cartera_id = any(g.carteras)), 0), 2),
'meta_cierre', (select sum(meta) from ms where ms.cartera_id = any(g.carteras)) + coalesce((select sum(ic) from vmeta where vmeta.cartera_id = any(g.carteras)), 0),
'fecha', c.fecha, 'im', c.interes_mora + coalesce((select sum(im) from vcob where vcob.cartera_id = any(g.carteras)), 0), 'mora', c.mora + coalesce((select sum(mora) from vcob where vcob.cartera_id = any(g.carteras)), 0), 'cap', c.capital + coalesce((select sum(cap) from vcob where vcob.cartera_id = any(g.carteras)), 0), 'im_vc', coalesce((select sum(im) from vcob where vcob.cartera_id = any(g.carteras)), 0), 'meta_cierre_vc', coalesce((select sum(ic) from vmeta where vmeta.cartera_id = any(g.carteras)), 0), 'usuario', c.usuario_txt,
'ant', case when a.fecha is not null then jsonb_build_object('fecha', a.fecha,
  'im', a.interes_mora + coalesce((select sum(interes + mora) from cobro_vc_pagos vp where vp.fecha_pago between v_ciclo and a.fecha and vp.cartera_id = any(g.carteras)), 0),
  'mora', a.mora + coalesce((select sum(mora) from cobro_vc_pagos vp where vp.fecha_pago between v_ciclo and a.fecha and vp.cartera_id = any(g.carteras)), 0),
  'meta', round(coalesce((select sum(interes) from cobro_meta_cuotas m where m.carga_id = cm and m.cartera_id = any(g.carteras) and m.fecha_cuota <= a.fecha), 0)
    + coalesce((select sum(k.interes) from cobro_vc_p v join prestamos_cuotas k on k.prestamo_id = v.prestamo_id
       where v.cartera_id = any(g.carteras) and k.fecha between v_ciclo and a.fecha), 0), 2)) end) order by g.nombre), '[]')
from perfiles g
left join lateral (select * from cobro_cobrado x where x.gestor_id = g.id and x.ciclo = v_ciclo order by x.fecha desc limit 1) c on true
left join lateral (select * from cobro_cobrado x where x.gestor_id = g.id and x.ciclo = v_ciclo and x.fecha < c.fecha order by x.fecha desc limit 1) a on true
where g.activo and g.rol = 'gestor'),
'meta_sis', (select coalesce(jsonb_agg(jsonb_build_object('cartera_id', cartera_id, 'meta', meta, 'fecha', fecha)), '[]') from ms),
'pagos_rep', (select coalesce(jsonb_agg(jsonb_build_object('a', autor_id, 'n', n, 'monto', m, 'mora', mo, 'interes', i, 'capital', c)), '[]')
from (select autor_id, count(*) n, sum(pago_monto) m, sum(pago_mora) mo, sum(pago_interes) i, sum(pago_capital) c
from cobro_gestiones where resultado = 'ya_pago' and (creado_en at time zone 'America/Tegucigalpa')::date = hoy
and (todos or cartera_id = any(mis)) group by autor_id) z),
'pagos_rep_cart', (select coalesce(jsonb_agg(jsonb_build_object('cartera_id', cartera_id, 'hoy_n', hn, 'hoy_m', hm, 'hoy_mi', hmi,
'cic_n', cn, 'cic_m', cmo, 'cic_mi', cmi, 'cic_cap', ccap)), '[]')
from (select cartera_id,
count(*) filter (where (creado_en at time zone 'America/Tegucigalpa')::date = hoy) hn,
coalesce(sum(pago_monto) filter (where (creado_en at time zone 'America/Tegucigalpa')::date = hoy), 0) hm,
coalesce(sum(coalesce(pago_mora, 0) + coalesce(pago_interes, 0)) filter (where (creado_en at time zone 'America/Tegucigalpa')::date = hoy), 0) hmi,
count(*) cn, coalesce(sum(pago_monto), 0) cmo, coalesce(sum(coalesce(pago_mora, 0) + coalesce(pago_interes, 0)), 0) cmi,
coalesce(sum(pago_capital), 0) ccap
from cobro_gestiones
where resultado = 'ya_pago' and (creado_en at time zone 'America/Tegucigalpa')::date >= v_ciclo
and (todos or cartera_id = any(mis)) group by cartera_id) z),
'horas', (select coalesce(jsonb_agg(jsonb_build_object('a', autor_id, 'h', h, 'n', n)), '[]')
from (select autor_id, extract(hour from creado_en at time zone 'America/Tegucigalpa')::int h, count(*) n
from cobro_gestiones where (creado_en at time zone 'America/Tegucigalpa')::date = hoy and (todos or autor_id = auth.uid())
group by 1, 2) z),
'prom', (select coalesce(jsonb_agg(jsonb_build_object('a', autor_id, 'cum', cum, 'inc', inc, 'hoy_n', hn, 'hoy_m', hm)), '[]')
from (select autor_id,
count(*) filter (where estado = 'cumplida' and cerrada_en >= now() - interval '7 days') cum,
count(*) filter (where estado = 'incumplida' and cerrada_en >= now() - interval '7 days') inc,
count(*) filter (where (creado_en at time zone 'America/Tegucigalpa')::date = hoy) hn,
coalesce(sum(monto) filter (where (creado_en at time zone 'America/Tegucigalpa')::date = hoy), 0) hm
from cobro_promesas where (todos or cartera_id = any(mis)) group by 1) z),
'incumplidas', (select coalesce(jsonb_agg(jsonb_build_object('k', p.clave, 'nombre', p.nombre, 'cartera_id', p.cartera_id, 'monto', p.monto,
'fecha', p.fecha, 'en', p.cerrada_en, 'autor', (select nombre from perfiles where id = p.autor_id)) order by p.monto desc), '[]')
from cobro_promesas p
where p.estado = 'incumplida' and p.cerrada_en >= now() - interval '3 days' and (todos or p.cartera_id = any(mis))
and not exists (select 1 from cobro_gestiones g where g.clave = p.clave and g.creado_en > p.cerrada_en)
and not exists (select 1 from cobro_promesas q where q.clave = p.clave and q.estado = 'pendiente'))
));
end $$;
