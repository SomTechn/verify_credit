-- Ingresos en el perfil del chat de WhatsApp (31-dic-2026, pedido de Somar: que la asistente anote los ingresos
-- del cliente en el chat y vea de una vez si aplica por ingresos). Se guardan en wa_conversaciones.perfil.ing:
--   { "tp": "Semanal" | "Quincenal" | "Mensual", "p": [ { "f": "2026-12-15", "m": 6500 }, ... ] }   (hasta 12 pagos)
-- Solo cambia la limpieza del perfil (wa_perfil_limpio), que antes descartaba cualquier clave que no estuviera en la lista.
create or replace function public.wa_ing_limpio(v jsonb)
returns jsonb language sql immutable as $$
  select case when jsonb_typeof(v) is distinct from 'object' then null else
    jsonb_strip_nulls(jsonb_build_object(
      'tp', case when v->>'tp' in ('Semanal','Quincenal','Mensual') then v->>'tp' end,
      'p', coalesce((
        select jsonb_agg(jsonb_build_object('f', x->>'f', 'm', round((x->>'m')::numeric, 2)) order by x->>'f')
        from (
          select x from jsonb_array_elements(case when jsonb_typeof(v->'p') = 'array' then v->'p' else '[]'::jsonb end) as e(x)
          where jsonb_typeof(x) = 'object'
            and (x->>'f') ~ '^\d{4}-\d{2}-\d{2}$'
            and (x->>'m') ~ '^\d{1,7}(\.\d{1,2})?$'
            and (x->>'m')::numeric between 1 and 1000000
          limit 12
        ) s), '[]'::jsonb)
    )) end
$$;

create or replace function public.wa_perfil_limpio(p jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_object_agg(k, case when k = 'docs' then public.wa_docs_limpio(v) when k = 'ing' then public.wa_ing_limpio(v) else v end), '{}'::jsonb)
  from jsonb_each(coalesce(p, '{}'::jsonb)) as e(k, v)
  where k in ('empresa','puesto','antiguedad','ciudad','sector','colonia','nota','docs','ing')
    and v is not null and v <> 'null'::jsonb and v <> '""'::jsonb
$$;

-- Pasar el chat a la asesora y dejar creada la solicitud (31-dic-2026, Somar: "la idea es que la solicitud se cree desde que
-- el asistente le de pasar con el asesor"). Solo préstamo nuevo (tipo de gestión nuevo ingreso o sin tipo).
-- La solicitud queda en borrador a nombre de la asesora, con: nombre, identidad, teléfono del chat, origen WhatsApp (asumido,
-- la asesora lo puede revisar), lo que el cliente dio en el chat (hoja: empresa, dónde vive) y los pagos anotados (ingresos).
-- Si el cliente ya existe o ya tiene una solicitud abierta, no se crea nada ni se pasa el chat: la asistente lo pasa sin crear.
create or replace function public.wa_pasar_crear_solicitud(p_tel text, p_asesora uuid, p_perfil jsonb, p_nombre text, p_dni text, p_hoja jsonb default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare v_dni text := regexp_replace(coalesce(p_dni, ''), '\D', '', 'g'); v_sub text; v_caso bigint; v_bc jsonb; v_id bigint; v_cod text;
        v_ing jsonb; v_t8 text := right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8); d jsonb; x jsonb;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if coalesce(mi_rol(), '') not in ('asistente','admin','analista','asesor') then raise exception 'Su rol no puede pasar conversaciones'; end if;
  select id, tip_submotivo into v_caso, v_sub from wa_casos where telefono = p_tel order by (cerrado_en is null) desc, inicio desc limit 1;
  if coalesce(v_sub, 'nuevo_ingreso') <> 'nuevo_ingreso' then raise exception 'La solicitud se crea al pasar el chat solo en préstamo nuevo'; end if;
  if length(trim(coalesce(p_nombre, ''))) < 3 then raise exception 'Escriba el nombre completo del cliente'; end if;
  if length(v_dni) <> 13 then raise exception 'La identidad debe tener 13 dígitos'; end if;
  if length(v_t8) <> 8 then raise exception 'Número de teléfono no válido'; end if;
  v_bc := buscar_cliente(v_dni);
  if jsonb_typeof(v_bc->'abierta') = 'object' then
    raise exception 'Este cliente ya tiene la solicitud % en proceso', v_bc->'abierta'->>'codigo'; end if;
  if jsonb_typeof(v_bc->'actual') = 'object' or nullif(v_bc->'ultima'->>'desembolsada', '') is not null then
    raise exception 'Este cliente ya existe: páselo sin crear la solicitud y la asesora la crea con el tipo que corresponda'; end if;
  perform wa_pasar_asesora(p_tel, p_asesora, p_perfil);   -- valida perfil completo y la asesora; avisa a la asesora
  v_ing := wa_ing_limpio(p_perfil->'ing');
  d := case when jsonb_typeof(p_hoja->'dom') = 'object' then p_hoja->'dom' else '{}'::jsonb end;
  insert into solicitudes (nombre_cliente, tipo, telefono, asesor_id, dni, creado_por, origen_canal, origen_asumido, tipo_pago, datos_cliente, dom_sector, dom_ciudad)
  values (trim(p_nombre), 'nuevo', left(v_t8, 4) || '-' || right(v_t8, 4), p_asesora,
          substr(v_dni, 1, 4) || '-' || substr(v_dni, 5, 4) || '-' || substr(v_dni, 9, 5), auth.uid(), 'whatsapp', true,
          case when v_ing->>'tp' in ('Semanal','Quincenal','Mensual') then v_ing->>'tp' end,
          case when jsonb_typeof(p_hoja) = 'object' then jsonb_build_object('hoja', p_hoja) else '{}'::jsonb end,
          nullif(coalesce(nullif(trim(coalesce(d->>'colonia', '')), ''), trim(coalesce(d->>'sector', ''))), ''), nullif(trim(coalesce(d->>'ciudad', '')), ''))
  returning id, codigo into v_id, v_cod;
  perform _evento(v_id, 'creada', null, 'borrador', 'Creada desde WhatsApp al pasar el chat');
  for x in select value from jsonb_array_elements(coalesce(v_ing->'p', '[]'::jsonb)) loop
    insert into ingresos (solicitud_id, fecha, monto, categoria, creado_por) values (v_id, (x->>'f')::date, (x->>'m')::numeric, 'salario', auth.uid());
  end loop;
  if v_caso is not null then update wa_casos set solicitud_id = v_id, solicitud_en = coalesce(solicitud_en, now()) where id = v_caso and solicitud_id is null; end if;
  update bot_leads set estado = 'convertido', solicitud_id = v_id, atendido_por = auth.uid(), atendido_en = now()
   where right(regexp_replace(coalesce(telefono, ''), '\D', '', 'g'), 8) = v_t8 and coalesce(estado, '') not in ('convertido','descartado');
  return jsonb_build_object('id', v_id, 'codigo', v_cod);
end $$;
grant execute on function public.wa_pasar_crear_solicitud(text, uuid, jsonb, text, text, jsonb) to authenticated;
