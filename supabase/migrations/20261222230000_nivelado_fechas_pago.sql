-- Cámbiate a nivelado (pedido de Somar 22-dic-2026): el gestor confirma con el cliente sus fechas de pago.
-- Si el cliente pide fechas distintas a las del préstamo actual, debe enviar sus comprobantes de pago (se suben a evidencias/niv/<id>/comprobante-pago-*).
-- Las fechas quedan en la hoja de la solicitud (hoja.cobro, de donde el préstamo nuevo toma sus días de pago) y en datos_cliente.niv_fechas.

create or replace function _niv_puede_ruta(p_name text)
returns boolean language plpgsql stable security definer set search_path to 'public' as $$
declare f text[] := storage.foldername(p_name); p niv_prestamos;
begin
  if not _soy_gestor() then return false; end if;
  if f[1] is distinct from 'niv' or coalesce(f[2], '') !~ '^[0-9]+$' or length(f[2]) > 15 then return false; end if;
  if storage.filename(p_name) not like 'contrato-firmado-%' and storage.filename(p_name) not like 'comprobante-pago-%' then return false; end if;
  select * into p from niv_prestamos where id = f[2]::bigint;
  return p.id is not null and _niv_puede(p);
end $$;

drop function if exists niv_crear_solicitud(bigint, text, text, numeric, integer, text, numeric, text, numeric, numeric, text, text);
create or replace function niv_crear_solicitud(p_id bigint, p_dni text, p_telefono text default null, p_monto numeric default null, p_plazo integer default null,
  p_nota text default null, p_monto_extra numeric default null, p_tipo_pago text default null, p_tasa numeric default null,
  p_condonacion numeric default null, p_condonacion_nota text default null, p_contrato text default null,
  p_dias integer[] default null, p_dias_cambio boolean default null, p_comprobantes text[] default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare p niv_prestamos; s solicitudes; a solicitudes; v_dni text := regexp_replace(coalesce(p_dni,''), '\D', '', 'g');
  v_id bigint; v_asesor uuid; v_tp text; v_txt text; c text[]; v_int numeric; v_tot numeric; v_monto numeric; v_cond numeric := coalesce(p_condonacion, 0);
  v_dias int[] := p_dias; v_comp text[] := coalesce(p_comprobantes, '{}'); v_dtxt text; x text;
begin
  select * into p from niv_prestamos where id = p_id for update;
  if p.id is null then raise exception 'Préstamo no encontrado'; end if;
  if not _niv_puede(p) then raise exception 'Este cliente no es de su cartera'; end if;
  if length(v_dni) <> 13 then raise exception 'Ingrese el número de identidad (13 dígitos)'; end if;
  if p_plazo is null or p_plazo < 1 or p_plazo > 60 then raise exception 'Elija el plazo'; end if;
  if coalesce(p_contrato, '') not like 'niv/' || p_id || '/contrato-firmado-%' then raise exception 'Suba el contrato firmado para generar la solicitud'; end if;
  -- Fechas de pago confirmadas con el cliente; si pide cambiarlas, sus comprobantes de pago (pedido de Somar 22-dic-2026)
  if v_dias is not null then
    if coalesce(array_length(v_dias, 1), 0) not in (1, 2) or exists (select 1 from unnest(v_dias) d where d is null or d < 1 or d > 31) then
      raise exception 'Revise las fechas de pago del cliente'; end if;
  end if;
  if coalesce(p_dias_cambio, false) and coalesce(array_length(v_comp, 1), 0) = 0 then
    raise exception 'El cliente pide cambiar las fechas de pago: suba sus comprobantes de pago'; end if;
  foreach x in array v_comp loop
    if coalesce(x, '') not like 'niv/' || p_id || '/comprobante-pago-%' then raise exception 'Comprobante de pago no válido'; end if;
  end loop;
  v_int := coalesce(p.balance_cuotas, 0) + coalesce(p.balance_mora, 0);
  v_tot := coalesce(p.balance_capital, 0) + v_int;
  if v_cond < 0 or v_cond >= v_tot then raise exception 'La condonación no es válida'; end if;
  if v_cond > 0 and length(trim(coalesce(p_condonacion_nota,''))) = 0 then raise exception 'Indique qué se le condona'; end if;
  v_monto := coalesce(p_monto, floor((v_tot - v_cond + coalesce(p_monto_extra, 0)) / 100) * 100);
  v_monto := round(v_monto, 2);
  if v_monto <= 0 then raise exception 'Monto no válido'; end if;
  if p.solicitud_id is not null then
    select * into s from solicitudes where id = p.solicitud_id;
    if s.id is not null and s.estado not in ('denegada','rechazada_verificacion','desistida') then
      raise exception 'Ya se generó la solicitud % para este préstamo', s.codigo;
    end if;
  end if;
  select * into a from solicitudes where regexp_replace(coalesce(dni,''), '\D', '', 'g') = v_dni
     and estado not in ('desembolsada','denegada','rechazada_verificacion','desistida') and not coalesce(importado,false)
   order by creado_en desc limit 1;
  if a.id is not null then raise exception 'Este cliente ya tiene la solicitud % en proceso', a.codigo; end if;

  v_asesor := coalesce(_asesor_cambio_modalidad(), case when coalesce(mi_rol(),'') = 'asesor' then auth.uid() else _asesor_para_gestor() end);
  if p_tasa is not null and (p_tasa <= 0 or p_tasa > 0.5) then raise exception 'Tasa no válida'; end if;
  if p_tipo_pago is not null and p_tipo_pago not in ('Semanal','Quincenal','Mensual') then raise exception 'Forma de pago no válida'; end if;
  v_tp := coalesce(p_tipo_pago, case when upper(coalesce(p.tipo,'')) like '%SEMANAL%' then 'Semanal' when upper(coalesce(p.tipo,'')) like '%MENSUAL%' then 'Mensual' else 'Quincenal' end);

  insert into solicitudes (nombre_cliente, tipo, telefono, asesor_id, dni, cartera_id, creado_por, plan_pago, tipo_pago,
                           saldo_capital, saldo_intereses, monto_solicitado, plazo_meses, campana, tasa_nivelado,
                           condonacion_monto, condonacion_nota, contrato_firmado_path, contrato_firmado_en, contrato_firmado_por)
  values (p.nombre, 'cambio_modalidad', coalesce(nullif(trim(coalesce(p_telefono,'')),''), p.telefono), v_asesor,
          substr(v_dni,1,4) || '-' || substr(v_dni,5,4) || '-' || substr(v_dni,9,5), p.cartera_id, auth.uid(), 'nivelado', v_tp,
          p.balance_capital, v_int, v_monto, p_plazo, 'nivelado',
          case when p_tasa is not null and abs(p_tasa - 0.14) > 0.000001 then round(p_tasa, 6) end,
          nullif(v_cond, 0), nullif(trim(coalesce(p_condonacion_nota,'')),''), p_contrato, now(), auth.uid())
  returning id into v_id;
  perform _evento(v_id, 'creada', null, 'borrador', 'Campaña Cámbiate a nivelado');
  perform _evento(v_id, 'contrato_firmado', null, null, 'Contrato firmado subido por el ' || case when _soy_gestor() then 'gestor' else 'asesor' end);
  c := copiar_datos_cliente(v_id);
  if v_dias is not null then
    v_dtxt := case when array_length(v_dias, 1) = 2 then v_dias[1] || ' y ' || v_dias[2] else v_dias[1]::text end;
    -- hoja.cobro: el préstamo nuevo toma de aquí sus días de pago (_presta_dias_sol)
    update solicitudes set datos_cliente = coalesce(datos_cliente, '{}'::jsonb)
      || jsonb_build_object('hoja', coalesce(datos_cliente->'hoja', '{}'::jsonb)
           || case when v_tp in ('Quincenal', 'Mensual') then jsonb_build_object(
                'cobro', jsonb_strip_nulls(jsonb_build_object('mod', lower(v_tp), 'd1', v_dias[1], 'd2', v_dias[2])),
                'dia', v_tp || ': ' || v_dtxt) else '{}'::jsonb end)
      || jsonb_build_object('niv_fechas', jsonb_build_object('dias', to_jsonb(v_dias), 'cambio', coalesce(p_dias_cambio, false), 'antes', p.dia_pago, 'antes_tipo', p.tipo,
           'comprobantes', to_jsonb(v_comp), 'por', auth.uid(), 'en', now()))
    where id = v_id;
  end if;

  v_txt := 'Campaña Cámbiate a nivelado. Préstamo solo interés del ' || to_char(p.fecha, 'DD/MM/YYYY')
    || ' por L ' || to_char(p.capital, 'FM999,999,990') || coalesce(', ' || p.tipo, '') || coalesce(', ' || p.dia_pago, '') || '. '
    || 'Saldo de capital L ' || to_char(coalesce(p.balance_capital,0), 'FM999,999,990.00')
    || ' + intereses acumulados L ' || to_char(coalesce(p.balance_cuotas,0), 'FM999,999,990.00')
    || case when coalesce(p.balance_mora,0) > 0 then ' + mora L ' || to_char(p.balance_mora, 'FM999,999,990.00') else '' end
    || ' = L ' || to_char(v_tot, 'FM999,999,990.00')
    || case when v_cond > 0 then '. Condonación L ' || to_char(v_cond, 'FM999,999,990.00') || ' (' || trim(p_condonacion_nota) || ')' else '' end
    || '. Monto del nuevo préstamo L ' || to_char(v_monto, 'FM999,999,990.00') || ' (redondeado a cientos hacia abajo)'
    || ' a ' || p_plazo || ' meses, pago ' || lower(v_tp)
    || case when p_tasa is not null then ', tasa ' || trim(trailing '.' from to_char(p_tasa * 100, 'FM990.99')) || '% mensual' else '' end || '.'
    || case when v_dias is null then ''
            when coalesce(p_dias_cambio, false) then ' Cambio de fechas de pago: antes ' || coalesce(nullif(trim(coalesce(p.dia_pago,'')),''), 'sin fecha') || ', ahora ' || v_dtxt
                 || '; ' || array_length(v_comp, 1) || ' comprobante(s) de pago adjunto(s).'
            else ' Fechas de pago confirmadas con el cliente: ' || v_dtxt || '.' end
    || coalesce(' ' || nullif(trim(coalesce(p_nota,'')),''), '');
  insert into comentarios (solicitud_id, autor_id, texto) values (v_id, auth.uid(), v_txt);

  insert into niv_gestiones (prestamo_id, resultado, nota, monto_extra, solicitud_id)
  values (p.id, 'solicitud', nullif(trim(coalesce(p_nota,'')),''), greatest(v_monto - (v_tot - v_cond), 0), v_id);
  update niv_prestamos set solicitud_id = v_id, resultado = 'solicitud', resultado_en = now(), resultado_por = auth.uid(),
    seguimiento_en = null, monto_extra = greatest(v_monto - (v_tot - v_cond), 0), gestiones = gestiones + 1,
    dni = substr(v_dni,1,4) || '-' || substr(v_dni,5,4) || '-' || substr(v_dni,9,5),
    telefono = coalesce(nullif(trim(coalesce(p_telefono,'')),''), telefono), actualizado_en = now()
  where id = p.id;
  update solicitudes set estado = 'en_analisis', enviado_analisis_en = now() where id = v_id;
  perform _evento(v_id, 'enviada_analisis', 'borrador', 'en_analisis', 'Cámbiate a nivelado: con contrato firmado, pasa directo a análisis');
  return jsonb_build_object('id', v_id, 'codigo', (select codigo from solicitudes where id = v_id), 'copiados', to_jsonb(c));
end $$;
grant execute on function niv_crear_solicitud(bigint, text, text, numeric, integer, text, numeric, text, numeric, numeric, text, text, integer[], boolean, text[]) to authenticated;
revoke execute on function niv_crear_solicitud(bigint, text, text, numeric, integer, text, numeric, text, numeric, numeric, text, text, integer[], boolean, text[]) from public;
grant execute on function niv_crear_solicitud(bigint, text, text, numeric, integer, text, numeric, text, numeric, numeric, text, text, integer[], boolean, text[]) to service_role;
