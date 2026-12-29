-- Plazo obligatorio para crear el préstamo insoluto (29-dic-2026).
-- Caso: el refinanciamiento de Andy Zuriel Matamoros Flores pasó por "Completar con el cliente" sin plazo y, al desembolsar,
-- el préstamo no se creó ("La solicitud no tiene plazo"). Ahora completar_solicitud exige el plazo (salvo refinanciamiento
-- solo interés) y solicitud_plazo_fijar permite poner el que faltó en el desembolso pendiente o, el administrador, en una
-- desembolsada que se quedó sin préstamo.

CREATE OR REPLACE FUNCTION public.completar_solicitud(p_id bigint, p_datos jsonb, p_forma text, p_act_domicilio boolean DEFAULT false, p_act_trabajo boolean DEFAULT false, p_act_foto boolean DEFAULT false, p_verificador uuid DEFAULT NULL::uuid, p_monto_solicitado numeric DEFAULT NULL::numeric, p_plazo integer DEFAULT NULL::integer, p_cuenta text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s solicitudes; destino text; req text[] := '{}'; it text;
begin
  if not tiene_rol('asesor') then raise exception 'Sin permiso'; end if;
  s := _bloquear(p_id);
  if s.estado <> 'aprobada' then raise exception 'Solo solicitudes aprobadas pueden completarse'; end if;
  if p_forma not in ('efectivo','transferencia') then raise exception 'Indique la forma de desembolso'; end if;
  if p_forma = 'transferencia' and length(trim(coalesce(p_cuenta,''))) = 0 then
    raise exception 'Indique la cuenta bancaria para la transferencia'; end if;
  if p_monto_solicitado is not null and p_monto_solicitado > s.monto_aprobado then
    raise exception 'El monto a desembolsar excede el aprobado (L %)', s.monto_aprobado; end if;
  if p_plazo is not null and (p_plazo < 1 or p_plazo > 60) then raise exception 'Plazo no válido (1 a 60 meses)'; end if;
  -- sin plazo el préstamo no se crea al desembolsar
  if s.tipo in ('nuevo','refinanciamiento','reingreso') and coalesce(p_plazo, s.plazo_meses, 0) <= 0
     and not (s.tipo = 'refinanciamiento' and s.plan_pago = 'solo_interes') then
    raise exception 'Escoja el plazo que eligió el cliente'; end if;

  if s.tipo = 'nuevo' then
    req := array['domicilio']::text[];
    if p_act_trabajo then req := req || 'trabajo'::text; end if;
  else
    if p_act_domicilio then req := req || 'domicilio'::text; end if;
    if p_act_trabajo then req := req || 'trabajo'::text; end if;
  end if;
  if p_forma = 'efectivo' then req := req || 'entrega_efectivo'::text; end if;

  destino := case when s.tipo <> 'nuevo' and p_forma = 'transferencia' and cardinality(req) = 0
                  then 'desembolso_pendiente' else 'por_verificar' end;

  update solicitudes set datos_cliente = coalesce(datos_cliente,'{}'::jsonb) || coalesce(p_datos,'{}'::jsonb),
    forma_desembolso = p_forma, cuenta_banco = nullif(trim(coalesce(p_cuenta,'')),''),
    actualizar_domicilio = case when s.tipo = 'nuevo' then true else p_act_domicilio end,
    actualizar_trabajo = p_act_trabajo, actualizar_foto = false,
    verificador_id = case when destino='por_verificar' then p_verificador end,
    monto_solicitado = coalesce(p_monto_solicitado, s.monto_solicitado, s.monto_aprobado),
    plazo_meses = coalesce(p_plazo, s.plazo_meses),
    estado = destino, enviado_verificar_en = now()
  where id = p_id;

  delete from verificacion_items where solicitud_id = p_id;
  foreach it in array req loop
    insert into verificacion_items (solicitud_id, item) values (p_id, it);
  end loop;
  perform _evento(p_id, case when destino='por_verificar' then 'enviada_verificacion' else 'enviada_desembolso' end,
                  'aprobada', destino, null);
  return destino;
end $function$;

-- Poner el plazo que faltó: asesor, analista o admin antes de desembolsar; solo el admin en una desembolsada sin préstamo
CREATE OR REPLACE FUNCTION public.solicitud_plazo_fijar(p_id bigint, p_plazo integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s solicitudes;
begin
  if not tiene_rol('asesor','analista') then raise exception 'Sin permiso'; end if;
  if p_plazo is null or p_plazo < 1 or p_plazo > 60 then raise exception 'Plazo no válido (1 a 60 meses)'; end if;
  s := _bloquear(p_id);
  if s.tipo not in ('nuevo','refinanciamiento','reingreso') then raise exception 'Esta gestión no lleva plazo de préstamo'; end if;
  if s.estado in ('por_verificar','desembolso_pendiente') then
    null;
  elsif s.estado = 'desembolsada' and _nuc_puede_editar() then
    if exists (select 1 from prestamos p where p.solicitud_id = s.id and p.origen = 'propio') then
      raise exception 'El préstamo ya existe: el plazo se cambia en el préstamo'; end if;
  else
    raise exception 'El plazo ya no se puede cambiar en este estado';
  end if;
  update solicitudes set plazo_meses = p_plazo where id = p_id;
  perform _evento(p_id, 'plazo_fijado', s.estado, s.estado,
    case when s.plazo_meses is null then 'Plazo puesto: ' else 'Plazo cambiado de ' || s.plazo_meses || ' a ' end || p_plazo || ' meses');
end $function$;

revoke execute on function public.solicitud_plazo_fijar(bigint, integer) from public, anon;
grant execute on function public.solicitud_plazo_fijar(bigint, integer) to authenticated;
