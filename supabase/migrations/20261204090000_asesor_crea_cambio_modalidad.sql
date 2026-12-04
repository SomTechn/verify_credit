-- Cambio de modalidad que negocia el asesor desde Nueva solicitud (clientes que llegan directo, sin pasar por el gestor).
-- Cuando el préstamo está en el listado de "Cámbiate a nivelado", la app usa niv_crear_solicitud (cuenta en la campaña).
-- Cuando no está, el asesor pone los saldos a mano y se usa esta función: crea la solicitud con los datos negociados
-- y el contrato firmado, y la pasa directo a análisis (mismo asesor designado que la campaña).
create or replace function crear_cambio_modalidad(p_dni text, p_nombre text, p_telefono text default null, p_cartera smallint default null,
  p_capital numeric default null, p_intereses numeric default null, p_mora numeric default null,
  p_monto numeric default null, p_plazo integer default null, p_tipo_pago text default null, p_tasa numeric default null,
  p_condonacion numeric default null, p_condonacion_nota text default null, p_contrato text default null, p_nota text default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare v_dni text := regexp_replace(coalesce(p_dni,''), '\D', '', 'g'); a solicitudes; v_id bigint; v_asesor uuid; c text[];
  v_int numeric; v_tot numeric; v_cond numeric := coalesce(p_condonacion, 0); v_monto numeric; v_tasa numeric := coalesce(p_tasa, 0.14); v_txt text;
begin
  if not tiene_rol('asesor') then raise exception 'Solo el asesor puede crear el cambio de modalidad'; end if;
  if length(trim(coalesce(p_nombre,''))) < 3 then raise exception 'Nombre del cliente requerido'; end if;
  if length(v_dni) <> 13 then raise exception 'Ingrese el número de identidad (13 dígitos)'; end if;
  if p_cartera is null or not exists (select 1 from carteras where id = p_cartera and activa) then raise exception 'Seleccione la cartera'; end if;
  if p_capital is null or p_capital <= 0 then raise exception 'Ponga el saldo de capital'; end if;
  if coalesce(p_intereses, 0) < 0 or coalesce(p_mora, 0) < 0 then raise exception 'Los intereses y la mora no pueden ser negativos'; end if;
  if p_plazo is null or p_plazo < 1 or p_plazo > 60 then raise exception 'Elija el plazo'; end if;
  if p_tipo_pago is null or p_tipo_pago not in ('Semanal','Quincenal','Mensual') then raise exception 'Elija la forma de pago'; end if;
  if v_tasa <= 0 or v_tasa > 0.5 then raise exception 'Tasa no válida'; end if;
  v_int := coalesce(p_intereses, 0) + coalesce(p_mora, 0);
  v_tot := p_capital + v_int;
  if v_cond < 0 or v_cond >= v_tot then raise exception 'La condonación no es válida'; end if;
  if v_cond > 0 and length(trim(coalesce(p_condonacion_nota,''))) = 0 then raise exception 'Indique qué se le condona'; end if;
  v_monto := round(coalesce(p_monto, floor((v_tot - v_cond) / 100) * 100), 2);
  if v_monto <= 0 then raise exception 'Monto no válido'; end if;
  if coalesce(p_contrato, '') not like 'cm/' || v_dni || '/contrato-firmado-%' then raise exception 'Suba el contrato firmado para enviar la solicitud'; end if;
  select * into a from solicitudes where regexp_replace(coalesce(dni,''), '\D', '', 'g') = v_dni
     and estado not in ('desembolsada','denegada','rechazada_verificacion','desistida') and not coalesce(importado,false)
   order by creado_en desc limit 1;
  if a.id is not null then raise exception 'Este cliente ya tiene la solicitud % en proceso', a.codigo; end if;

  v_asesor := coalesce(_asesor_cambio_modalidad(), auth.uid());
  insert into solicitudes (nombre_cliente, tipo, telefono, asesor_id, dni, cartera_id, creado_por, plan_pago, tipo_pago,
                           saldo_capital, saldo_intereses, monto_solicitado, plazo_meses, tasa_nivelado,
                           condonacion_monto, condonacion_nota, contrato_firmado_path, contrato_firmado_en, contrato_firmado_por)
  values (trim(p_nombre), 'cambio_modalidad', nullif(trim(coalesce(p_telefono,'')),''), v_asesor,
          substr(v_dni,1,4) || '-' || substr(v_dni,5,4) || '-' || substr(v_dni,9,5), p_cartera, auth.uid(), 'nivelado', p_tipo_pago,
          round(p_capital, 2), round(v_int, 2), v_monto, p_plazo,
          case when abs(v_tasa - 0.14) > 0.000001 then round(v_tasa, 6) end,
          nullif(v_cond, 0), nullif(trim(coalesce(p_condonacion_nota,'')),''), p_contrato, now(), auth.uid())
  returning id into v_id;
  perform _evento(v_id, 'creada', null, 'borrador', 'Cambio de modalidad negociado por el asesor');
  perform _evento(v_id, 'contrato_firmado', null, null, 'Contrato firmado subido por el asesor');
  c := copiar_datos_cliente(v_id);

  v_txt := 'Cambio de modalidad negociado por el asesor. '
    || 'Saldo de capital L ' || to_char(p_capital, 'FM999,999,990.00')
    || ' + intereses L ' || to_char(coalesce(p_intereses,0), 'FM999,999,990.00')
    || case when coalesce(p_mora,0) > 0 then ' + mora L ' || to_char(p_mora, 'FM999,999,990.00') else '' end
    || ' = L ' || to_char(v_tot, 'FM999,999,990.00')
    || case when v_cond > 0 then '. Condonación L ' || to_char(v_cond, 'FM999,999,990.00') || ' (' || trim(p_condonacion_nota) || ')' else '' end
    || '. Monto del nuevo préstamo L ' || to_char(v_monto, 'FM999,999,990.00')
    || ' a ' || p_plazo || ' meses, pago ' || lower(p_tipo_pago)
    || ', tasa ' || trim(trailing '.' from to_char(v_tasa * 100, 'FM990.99')) || '% mensual.'
    || coalesce(' ' || nullif(trim(coalesce(p_nota,'')),''), '');
  insert into comentarios (solicitud_id, autor_id, texto) values (v_id, auth.uid(), v_txt);

  update solicitudes set estado = 'en_analisis', enviado_analisis_en = now() where id = v_id;
  perform _evento(v_id, 'enviada_analisis', 'borrador', 'en_analisis', 'Cambio de modalidad: con contrato firmado, pasa directo a análisis');
  return jsonb_build_object('id', v_id, 'codigo', (select codigo from solicitudes where id = v_id), 'copiados', to_jsonb(c));
end $$;
revoke all on function crear_cambio_modalidad(text, text, text, smallint, numeric, numeric, numeric, numeric, integer, text, numeric, numeric, text, text, text) from public, anon;
grant execute on function crear_cambio_modalidad(text, text, text, smallint, numeric, numeric, numeric, numeric, integer, text, numeric, numeric, text, text, text) to authenticated, service_role;
