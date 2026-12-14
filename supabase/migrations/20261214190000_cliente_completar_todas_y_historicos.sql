-- Perfil del cliente (pedido de Somar 14-dic-2026): completar lo vacío con TODAS sus solicitudes (no solo una; un refinanciamiento
-- casi no trae datos de la hoja) y con los históricos de otros sistemas (Excel de solicitudes y Jarsoft): fecha de nacimiento,
-- referente, ingreso, domicilio, trabajo y referencias. Solo llena lo que está vacío; nunca cambia lo que ya tiene el perfil.
create or replace function _cl_completar(p_cliente_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c clientes; s solicitudes; h jsonb; hx hist_clientes; v_dni text; v_n int := 0; v_nh int := 0; v_primera bigint;
  v_parte text; v_tel text; v_nom text; v_par text; v_sueldo numeric;
begin
  select * into c from clientes where id = p_cliente_id;
  if c.id is null then return jsonb_build_object('encontrada', false); end if;
  v_dni := nullif(regexp_replace(coalesce(c.dni, ''), '\D', '', 'g'), '');

  -- 1. Solicitudes de VerifyCredit: primero las que traen hoja, luego la más reciente
  for s in select x.* from solicitudes x
     where (v_dni is not null and regexp_replace(coalesce(x.dni, ''), '\D', '', 'g') = v_dni)
        or (v_dni is null and length(_cl_tel(c.telefono)) = 8 and _cl_tel(x.telefono) = _cl_tel(c.telefono))
        or (v_dni is null and length(coalesce(_cl_tel(c.telefono), '')) <> 8 and _cl_norm(x.nombre_cliente) = _cl_norm(c.nombre))
     order by (x.datos_cliente ? 'hoja') desc, (x.estado = 'desembolsada') desc, x.creado_en desc
  loop
    v_n := v_n + 1; if v_primera is null then v_primera := s.id; end if;
    h := case when jsonb_typeof(s.datos_cliente->'hoja') = 'object' then s.datos_cliente->'hoja' else '{}'::jsonb end;
    update clientes set
      dni = coalesce(nullif(dni, ''), nullif(trim(s.dni), '')),
      telefono = coalesce(nullif(telefono, ''), nullif(trim(s.telefono), '')),
      fecha_nacimiento = coalesce(fecha_nacimiento, _cl_fecha(coalesce(h->>'nac', s.datos_cliente->>'fecha_nacimiento'))),
      sexo = coalesce(sexo, case lower(h->>'sexo') when 'h' then 'M' when 'm' then 'F' end),
      referente_nombre = coalesce(referente_nombre, nullif(trim(s.referido_nombre), '')),
      referente_telefono = coalesce(referente_telefono, nullif(trim(s.referido_telefono), '')),
      ingreso_declarado = coalesce(ingreso_declarado, case when jsonb_typeof(h->'salario') = 'number' then (h->>'salario')::numeric end)
    where id = p_cliente_id;
    if not exists (select 1 from clientes_referencias where cliente_id = p_cliente_id) and jsonb_typeof(h->'refs') = 'array' then
      insert into clientes_referencias (cliente_id, nombre, parentesco, celular, creado_por)
      select p_cliente_id, trim(e->>'nombre'), nullif(trim(e->>'par'), ''), nullif(trim(e->>'tel'), ''), null
      from jsonb_array_elements(h->'refs') e where jsonb_typeof(e) = 'object' and nullif(trim(e->>'nombre'), '') is not null;
    end if;
    if not exists (select 1 from clientes_domicilios where cliente_id = p_cliente_id and tipo = 'casa' and vigente)
       and (jsonb_typeof(h->'dom') = 'object' or s.dom_lat is not null or nullif(trim(s.dom_sector), '') is not null) then
      insert into clientes_domicilios (cliente_id, tipo, vigente, desde, colonia, sector, ciudad, departamento, referencia, lat, lng, ubicacion_en)
      values (p_cliente_id, 'casa', true, coalesce(_cl_fecha(h->'dom_desde'->>'f'), s.creado_en::date),
        nullif(trim(h->'dom'->>'colonia'), ''), coalesce(nullif(trim(h->'dom'->>'sector'), ''), nullif(trim(s.dom_sector), '')),
        coalesce(nullif(trim(h->'dom'->>'ciudad'), ''), nullif(trim(s.dom_ciudad), '')), nullif(trim(h->'dom'->>'depto'), ''),
        coalesce(nullif(trim(h->'dom'->>'ref'), ''), nullif(trim(s.dom_ref), '')), s.dom_lat, s.dom_lng,
        case when s.dom_lat is not null then coalesce(s.verificado_en, s.creado_en) end);
    end if;
    if not exists (select 1 from clientes_domicilios where cliente_id = p_cliente_id and tipo = 'trabajo' and vigente)
       and (nullif(trim(h->>'empresa'), '') is not null or jsonb_typeof(h->'trab') = 'object' or s.trab_lat is not null) then
      insert into clientes_domicilios (cliente_id, tipo, vigente, desde, empresa, cargo, fecha_ingreso, colonia, sector, ciudad, departamento, referencia, lat, lng, ubicacion_en)
      values (p_cliente_id, 'trabajo', true, s.creado_en::date, nullif(trim(h->>'empresa'), ''), nullif(trim(h->>'puesto'), ''), _cl_fecha(h->'emp_desde'->>'f'),
        nullif(trim(h->'trab'->>'colonia'), ''), coalesce(nullif(trim(h->'trab'->>'sector'), ''), nullif(trim(s.trab_sector), '')),
        coalesce(nullif(trim(h->'trab'->>'ciudad'), ''), nullif(trim(s.trab_ciudad), '')), nullif(trim(h->'trab'->>'depto'), ''),
        coalesce(nullif(trim(h->'trab'->>'ref'), ''), nullif(trim(s.trab_ref), '')), s.trab_lat, s.trab_lng,
        case when s.trab_lat is not null then coalesce(s.verificado_en, s.creado_en) end);
    end if;
  end loop;

  -- 2. Históricos de otros sistemas (no el reporte de YIT, que solo trae cartera y teléfonos): misma identidad o el mismo
  --    nombre completo (3 palabras o más). Primero el Excel de solicitudes (el más completo) y lo más reciente.
  for hx in select x.* from hist_clientes x
     where x.fuente <> 'actual'
       and ((v_dni is not null and length(v_dni) >= 13 and regexp_replace(coalesce(x.dni, ''), '\D', '', 'g') = v_dni)
         or (array_length(regexp_split_to_array(_cl_norm(c.nombre), ' '), 1) >= 3 and x.nombre_n = _cl_norm(c.nombre)))
     order by (x.fuente = 'solicitudes_excel') desc, x.actualizado_en desc
  loop
    v_nh := v_nh + 1;
    v_sueldo := case when coalesce(hx.extra->>'sueldo', '') ~ '^\d{1,7}(\.\d+)?$' then case when (hx.extra->>'sueldo')::numeric between 1 and 2000000 then (hx.extra->>'sueldo')::numeric end end;   -- descarta cifras mal escritas
    update clientes set
      fecha_nacimiento = coalesce(fecha_nacimiento, _cl_fecha(hx.extra->>'f_nac')),
      referente_nombre = coalesce(referente_nombre, nullif(trim(hx.extra->>'referente'), '')),
      ingreso_declarado = coalesce(ingreso_declarado, v_sueldo),
      telefono = coalesce(nullif(telefono, ''), nullif(trim(hx.telefono), ''))
    where id = p_cliente_id;
    if not exists (select 1 from clientes_domicilios where cliente_id = p_cliente_id and tipo = 'casa' and vigente)
       and nullif(trim(hx.direccion), '') is not null then
      insert into clientes_domicilios (cliente_id, tipo, vigente, desde, direccion, sector, ciudad, tipo_vivienda)
      values (p_cliente_id, 'casa', true, coalesce(hx.fecha_reg, hx.actualizado_en::date), trim(hx.direccion), nullif(trim(hx.sector), ''), nullif(trim(hx.ciudad), ''),
        nullif(trim(hx.extra->>'vivienda'), ''));
    end if;
    if not exists (select 1 from clientes_domicilios where cliente_id = p_cliente_id and tipo = 'trabajo' and vigente)
       and nullif(trim(hx.extra->>'empresa'), '') is not null then
      insert into clientes_domicilios (cliente_id, tipo, vigente, desde, empresa, cargo, direccion, salario)
      values (p_cliente_id, 'trabajo', true, coalesce(hx.fecha_reg, hx.actualizado_en::date), trim(hx.extra->>'empresa'), nullif(trim(hx.extra->>'puesto'), ''),
        nullif(trim(hx.extra->>'dir_trabajo'), ''), v_sueldo);
    end if;
    -- Referencias del Excel: "Nombre 9999-9999 parentesco // Nombre 9999-9999 parentesco"
    if hx.fuente = 'solicitudes_excel' and nullif(trim(hx.referencia), '') is not null
       and not exists (select 1 from clientes_referencias where cliente_id = p_cliente_id) then
      foreach v_parte in array regexp_split_to_array(hx.referencia, '\s*(//|\||;|\n)\s*') loop
        v_tel := substring(v_parte from '([2389]\d{3}[\s.-]?\d{4})');
        if v_tel is not null then
          v_nom := trim(both ' ,.-' from split_part(v_parte, v_tel, 1));
          v_par := nullif(trim(both ' ,.-()' from split_part(v_parte, v_tel, 2)), '');
          v_tel := regexp_replace(v_tel, '\D', '', 'g'); v_tel := left(v_tel, 4) || '-' || right(v_tel, 4);
        else
          v_nom := trim(both ' ,.-' from v_parte); v_par := null;
        end if;
        if nullif(v_nom, '') is not null then
          insert into clientes_referencias (cliente_id, nombre, parentesco, celular, creado_por) values (p_cliente_id, v_nom, v_par, v_tel, null);
        end if;
      end loop;
    end if;
  end loop;

  return jsonb_build_object('encontrada', v_n + v_nh > 0, 'solicitud_id', v_primera, 'solicitudes', v_n, 'historicos', v_nh);
end $$;
