-- Meta de cobro del día: también lo pagado DESPUÉS del día de la cuota (pago tardío), según el último reporte (pedido de Somar 14-dic-2026)
-- pagt / cobt = clientes que ya pagaron y el interés cobrado de esas cuotas a la fecha (a tiempo + después)
create or replace function cobro_meta_diaria()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  todos boolean := _cobro_todo(); mis smallint[] := '{}';
  hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy());
  v_nmin numeric := coalesce((select valor from parametros where clave = 'cobro_niv_min'), 200);
  v_pmin numeric := coalesce((select valor from parametros where clave = 'cobro_prest_min'), 100);
  v_ppct numeric := coalesce((select valor from parametros where clave = 'cobro_prest_pct'), 20);
begin
  if not todos then
    if not _soy_gestor() then return jsonb_build_object('ini', v_ciclo, 'hoy', hoy, 'dias', '[]'::jsonb); end if;
    mis := _mis_carteras();
  end if;
  return (
    with cg as materialized (
      select c.id, c.fecha, c.cargado_en from cobro_cargas c
      where c.fecha >= v_ciclo and exists (select 1 from cobro_meta_cuotas m where m.carga_id = c.id and m.ciclo = v_ciclo)
    ), dias as materialized (
      select distinct m.fecha_cuota f from cobro_meta_cuotas m join cg on cg.id = m.carga_id
      where m.ciclo = v_ciclo and m.fecha_cuota between v_ciclo and hoy
    ), snap as materialized (
      select d.f, coalesce(
        (select c.id from cg c where c.fecha > d.f and exists (select 1 from cobro_meta_cuotas m where m.carga_id = c.id and m.fecha_cuota = d.f)
         order by c.fecha, c.id limit 1),
        (select c.id from cg c where exists (select 1 from cobro_meta_cuotas m where m.carga_id = c.id and m.fecha_cuota = d.f)
         order by c.fecha desc, c.id desc limit 1)) cid,
        (select c.id from cg c where exists (select 1 from cobro_meta_cuotas m where m.carga_id = c.id and m.fecha_cuota = d.f)
         order by c.fecha desc, c.id desc limit 1) uid
      from dias d
    ), u as (
      -- estado al cierre del día (cob, cuenta) y estado a la fecha según el último reporte (cobt, cuentat)
      select s.f, m.clave, m.cartera_id, m.interes, greatest(0, m.interes - coalesce(m.int_pend, 0)) cob,
        _cobro_cuenta_v(m.nivelado, m.balance_total, m.interes, v_nmin, v_pmin, v_ppct) cuenta,
        coalesce(greatest(0, m2.interes - coalesce(m2.int_pend, 0)), greatest(0, m.interes - coalesce(m.int_pend, 0))) cobt,
        coalesce(_cobro_cuenta_v(m2.nivelado, m2.balance_total, m2.interes, v_nmin, v_pmin, v_ppct), _cobro_cuenta_v(m.nivelado, m.balance_total, m.interes, v_nmin, v_pmin, v_ppct)) cuentat
      from snap s join cobro_meta_cuotas m on m.carga_id = s.cid and m.fecha_cuota = s.f
      left join lateral (select * from cobro_meta_cuotas x where x.carga_id = s.uid and x.fecha_cuota = s.f and x.clave = m.clave
        and x.interes = m.interes order by x.id limit 1) m2 on true
      union all
      select k.fecha, p.clave, p.cartera_id, k.interes,
        case when k.pagada_en is not null and k.pagada_en > k.fecha and k.fecha < hoy then 0 else least(coalesce(k.pagado_interes, 0), k.interes) end,
        not (k.pagada_en is not null and (k.pagada_en <= k.fecha or k.fecha = hoy)),
        least(coalesce(k.pagado_interes, 0), k.interes), k.pagada_en is null
      from cobro_vc_p p join prestamos_cuotas k on k.prestamo_id = p.prestamo_id
      where k.fecha between v_ciclo and hoy
    ), cli as (
      select f, clave, min(cartera_id) cartera_id, sum(interes) i, sum(cob) cob, not bool_or(cuenta) pag,
        greatest(sum(cobt), sum(cob)) cobt, not bool_or(cuenta) or not bool_or(cuentat) pagt
      from u where todos or cartera_id = any(mis) group by f, clave
    )
    select jsonb_build_object(
      'ini', v_ciclo, 'hoy', hoy,
      'cortes', (select coalesce(jsonb_agg(jsonb_build_object('f', s.f, 'fecha', c.fecha, 'en', c.cargado_en) order by s.f), '[]')
                 from snap s join cobro_cargas c on c.id = s.cid),
      'dias', (select coalesce(jsonb_agg(jsonb_build_object('f', f, 'c', cartera_id, 'n', n, 'pag', pag, 'i', i, 'cob', cob, 'pagt', pagt, 'cobt', cobt) order by f, cartera_id), '[]')
               from (select f, cartera_id, count(*) n, count(*) filter (where pag) pag, round(sum(i), 2) i, round(sum(cob), 2) cob,
                       count(*) filter (where pagt) pagt, round(sum(cobt), 2) cobt
                     from cli group by f, cartera_id) z)
    ));
end $$;

revoke all on function cobro_meta_diaria() from public, anon;
grant execute on function cobro_meta_diaria() to authenticated;
