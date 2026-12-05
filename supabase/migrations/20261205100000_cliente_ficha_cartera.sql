-- Ficha del cliente: cartera a la que pertenece (misma regla que buscar_cliente):
-- 1) última lista de préstamos (cartera_sugerida), 2) cartera del sistema actual YIT, 3) la de su última solicitud.
create or replace function cliente_ficha_extra(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_rt text; v_rn text; v_ref bigint; v_dni text; v_nom text; v_cid smallint; v_de text; v_act jsonb;
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  select referente_telefono, referente_nombre, regexp_replace(coalesce(dni, ''), '\D', '', 'g'), nombre
    into v_rt, v_rn, v_dni, v_nom from clientes where id = p_id;
  if length(_cl_tel(v_rt)) = 8 then
    select id into v_ref from clientes where id <> p_id and (_cl_tel(telefono) = _cl_tel(v_rt) or _cl_tel(telefono2) = _cl_tel(v_rt)) order by es_prueba, id limit 1;
  end if;
  if v_ref is null and nullif(trim(v_rn), '') is not null then
    select id into v_ref from clientes where id <> p_id and _cl_norm(nombre) = _cl_norm(v_rn) order by es_prueba, id limit 1;
  end if;
  -- cartera
  v_cid := cartera_sugerida(v_nom);
  if v_cid is not null then v_de := 'Lista de préstamos'; end if;
  if v_cid is null then
    v_act := _cli_actual(nullif(v_dni, ''), v_nom);
    v_cid := _cartera_por_nombre(v_act->>'cartera');
    if v_cid is not null then v_de := 'YIT'; end if;
  end if;
  if v_cid is null and length(v_dni) = 13 then
    select cartera_id into v_cid from solicitudes where regexp_replace(coalesce(dni, ''), '\D', '', 'g') = v_dni and cartera_id is not null order by creado_en desc limit 1;
    if v_cid is not null then v_de := 'Última solicitud'; end if;
  end if;
  return jsonb_build_object(
    'referente_cliente_id', v_ref,
    'cartera', case when v_cid is not null then jsonb_build_object('id', v_cid, 'nombre', (select nombre from carteras where id = v_cid), 'de', v_de)
                    when v_act->>'cartera' is not null then jsonb_build_object('id', null, 'nombre', btrim(v_act->>'cartera'), 'de', 'YIT') end,
    'abonos', (select coalesce(jsonb_object_agg(a.id::text, jsonb_build_object(
        'creado_en', a.creado_en, 'conciliado_en', a.conciliado_en,
        'por', (select nombre from perfiles where id = a.creado_por),
        'editado_por', (select nombre from perfiles where id = a.editado_por),
        'anulado_por', (select nombre from perfiles where id = a.anulado_por),
        'conciliado_por', (select nombre from perfiles where id = a.conciliado_por),
        'detalle', (select coalesce(jsonb_agg(jsonb_build_object(
            'cuota', g.cuota_numero, 'fecha_cuota', (select q.fecha from prestamos_cuotas q where q.prestamo_id = a.prestamo_id and q.numero = g.cuota_numero),
            'capital', g.capital, 'interes', g.interes, 'mora', g.mora, 'total', g.total, 'dias_tarde', g.dias_tarde
          ) order by g.cuota_numero nulls last, g.id), '[]') from prestamos_pagos g where g.abono_id = a.id)
      )), '{}') from prestamos_abonos a join prestamos pr on pr.id = a.prestamo_id where pr.cliente_id = p_id)
  );
end $$;
grant execute on function cliente_ficha_extra(bigint) to authenticated;
