-- Historial de la meta: traslados de préstamos entre carteras (pedido de Somar, 19-dic-2026 10:43 p. m.).
-- Compara la lista de préstamos cargada ese día con la carga anterior: mismo cliente, fecha y capital, distinta cartera.
-- El monto es la meta aproximada que se mueve: los intereses del ciclo anterior de esos clientes (carga final de la meta de ese ciclo).
-- Los préstamos que pasan a una cartera que no viene en la lista de préstamos (como Zona 2) no se pueden ver aquí.
create or replace function private.ph_traslados(p_fecha date) returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare cp bigint; cpf date; pv bigint; cmp bigint; ant date := (_cobro_ciclo(p_fecha) - interval '1 month')::date;
begin
  select id, fecha into cp, cpf from cobro_cargas c where c.fecha = p_fecha and exists (select 1 from cobro_prestamos q where q.carga_id = c.id) order by c.id desc limit 1;
  if cp is null then return '[]'::jsonb; end if;
  select id into pv from cobro_cargas c where (c.fecha < cpf or (c.fecha = cpf and c.id < cp)) and exists (select 1 from cobro_prestamos q where q.carga_id = c.id) order by c.fecha desc, c.id desc limit 1;
  if pv is null then return '[]'::jsonb; end if;
  select id into cmp from cobro_cargas c where exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = ant) order by c.fecha desc, c.id desc limit 1;
  return (
    with ip as (select clave, sum(interes) i from cobro_meta_cuotas where carga_id = cmp group by clave),
    t as (
      select a.cartera_id de, b.cartera_id a_, count(*) n, round(sum(b.balance_capital), 2) cap, round(sum(ip.i), 2) meta, count(ip.i) n_meta
      from cobro_prestamos b join cobro_prestamos a on a.carga_id = pv and a.clave = b.clave and a.fecha = b.fecha and a.capital = b.capital
      left join ip on ip.clave = b.clave
      where b.carga_id = cp and a.cartera_id is distinct from b.cartera_id group by 1, 2)
    select coalesce(jsonb_agg(jsonb_build_object('de', t.de, 'de_nombre', k1.nombre, 'a', t.a_, 'a_nombre', k2.nombre, 'n', t.n, 'capital', t.cap,
             'meta', case when t.n_meta > 0 then t.meta end, 'n_meta', t.n_meta) order by t.meta desc nulls last, t.n desc), '[]')
    from t left join carteras k1 on k1.id = t.de left join carteras k2 on k2.id = t.a_);
end $$;

-- ph_cobros devuelve también los traslados del día
do $m$ declare src text; begin
  src := pg_get_functiondef('private.ph_cobros(date, boolean)'::regprocedure);
  if position('ph_traslados' in src) = 0 then
    src := replace(src, E'  if p_extras then\n    pc := panel_cobros();', E'  r := r || jsonb_build_object(''traslados'', private.ph_traslados(p_fecha));\n  if p_extras then\n    pc := panel_cobros();');
    if position('ph_traslados' in src) = 0 then raise exception 'No se encontró dónde agregar los traslados'; end if;
    execute src;
  end if;
end $m$;

-- Los días ya guardados reciben sus traslados (sin tocar lo demás)
update panel_historial set cobros = cobros || jsonb_build_object('traslados', private.ph_traslados(fecha)) where cobros is not null;
