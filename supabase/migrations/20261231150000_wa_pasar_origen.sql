-- Cómo llegó el cliente al pasar el chat a la asesora (31-dic-2026, Somar: "Veo que no está pidiendo como llego el cliente, ese dato
-- es importante"). wa_pasar_crear_solicitud recibe p_origen (lo que elige la asistente en «¿Cómo llegó a nosotros?») y lo guarda
-- con las mismas reglas que guardar_origen_cliente. Sin p_origen (app sin actualizar) sigue quedando WhatsApp asumido.
drop function if exists public.wa_pasar_crear_solicitud(text, uuid, jsonb, text, text, jsonb);
create or replace function public.wa_pasar_crear_solicitud(p_tel text, p_asesora uuid, p_perfil jsonb, p_nombre text, p_dni text, p_hoja jsonb default null, p_origen jsonb default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare v_dni text := regexp_replace(coalesce(p_dni, ''), '\D', '', 'g'); v_sub text; v_caso bigint; v_bc jsonb; v_id bigint; v_cod text;
        v_ing jsonb; v_canal text := nullif(p_origen->>'p_canal', ''); v_emp empleados; v_t8 text := right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8); d jsonb; x jsonb;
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
  -- Cómo llegó el cliente (31-dic-2026, Somar: "ese dato es importante"): lo elige la asistente al pasar; sin él (app vieja) queda WhatsApp asumido
  if v_canal is not null and v_canal not in ('facebook','instagram','tiktok','whatsapp','referido_cliente','referido_empleado','oficina','volante','otro') then
    raise exception 'Canal no válido'; end if;
  if v_canal = 'referido_cliente' and coalesce(trim(p_origen->>'p_referido_nombre'), '') = '' then raise exception 'Escriba el nombre del cliente que lo refirió'; end if;
  if v_canal = 'referido_empleado' then
    select * into v_emp from empleados where id = nullif(p_origen->>'p_referido_empleado_id', '')::bigint;
    if v_emp.id is null then raise exception 'Seleccione el empleado que lo refirió'; end if;
  end if;
  perform wa_pasar_asesora(p_tel, p_asesora, p_perfil);   -- valida perfil completo y la asesora; avisa a la asesora
  v_ing := wa_ing_limpio(p_perfil->'ing');
  d := case when jsonb_typeof(p_hoja->'dom') = 'object' then p_hoja->'dom' else '{}'::jsonb end;
  insert into solicitudes (nombre_cliente, tipo, telefono, asesor_id, dni, creado_por, origen_canal, origen_asumido, tipo_pago, datos_cliente, dom_sector, dom_ciudad,
                           referido_nombre, referido_telefono, referido_empleado, referido_empleado_id)
  values (trim(p_nombre), 'nuevo', left(v_t8, 4) || '-' || right(v_t8, 4), p_asesora,
          substr(v_dni, 1, 4) || '-' || substr(v_dni, 5, 4) || '-' || substr(v_dni, 9, 5), auth.uid(), coalesce(v_canal, 'whatsapp'), v_canal is null,
          case when v_ing->>'tp' in ('Semanal','Quincenal','Mensual') then v_ing->>'tp' end,
          case when jsonb_typeof(p_hoja) = 'object' then jsonb_build_object('hoja', p_hoja) else '{}'::jsonb end,
          nullif(coalesce(nullif(trim(coalesce(d->>'colonia', '')), ''), trim(coalesce(d->>'sector', ''))), ''), nullif(trim(coalesce(d->>'ciudad', '')), ''),
          case when v_canal = 'referido_empleado' then v_emp.nombre when v_canal in ('referido_cliente','otro') then nullif(trim(coalesce(p_origen->>'p_referido_nombre', '')), '') end,
          case when v_canal = 'referido_cliente' then nullif(trim(coalesce(p_origen->>'p_referido_telefono', '')), '') end,
          case when v_canal = 'referido_empleado' then v_emp.perfil_id end,
          case when v_canal = 'referido_empleado' then v_emp.id end)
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
grant execute on function public.wa_pasar_crear_solicitud(text, uuid, jsonb, text, text, jsonb, jsonb) to authenticated;
