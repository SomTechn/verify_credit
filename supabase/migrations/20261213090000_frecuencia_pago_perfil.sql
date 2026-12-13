-- Perfil de crédito: frecuencia de pago (semanal, quincenal o mensual) antes de las fechas.
-- fechas_pago queda como texto que ya entienden los préstamos: quincenal "15 y 30", mensual "30", semanal el día ("Viernes").
alter table public.clientes add column if not exists frecuencia_pago text;
alter table public.clientes drop constraint if exists clientes_frecuencia_pago_chk;
alter table public.clientes add constraint clientes_frecuencia_pago_chk check (frecuencia_pago is null or frecuencia_pago in ('semanal', 'quincenal', 'mensual'));

-- Los perfiles que ya tienen fechas: dos días = quincenal, un día = mensual
update public.clientes c set frecuencia_pago = case x.n when 1 then 'mensual' else 'quincenal' end
from (select id, (select count(*) from regexp_matches(fechas_pago, '(\d{1,2})', 'g')) n from public.clientes where fechas_pago is not null and frecuencia_pago is null) x
where c.id = x.id and x.n between 1 and 2;

create or replace function public.cliente_guardar(p_id bigint, p_campos jsonb)
 returns void language plpgsql security definer set search_path to 'public' as $function$
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  if p_campos ? 'estado_credito' and nullif(p_campos->>'estado_credito', '') is not null
     and p_campos->>'estado_credito' not in ('Precalificando', 'Aprobado', 'Bloqueado', 'Vetado') then
    raise exception 'Aprobación no válida';
  end if;
  if p_campos ? 'frecuencia_pago' and nullif(p_campos->>'frecuencia_pago', '') is not null
     and p_campos->>'frecuencia_pago' not in ('semanal', 'quincenal', 'mensual') then
    raise exception 'Frecuencia de pago no válida';
  end if;
  update clientes set
    nombre = case when p_campos ? 'nombre' then coalesce(nullif(trim(p_campos->>'nombre'), ''), nombre) else nombre end,
    dni = case when p_campos ? 'dni' then nullif(trim(p_campos->>'dni'), '') else dni end,
    telefono = case when p_campos ? 'telefono' then nullif(trim(p_campos->>'telefono'), '') else telefono end,
    telefono2 = case when p_campos ? 'telefono2' then nullif(trim(p_campos->>'telefono2'), '') else telefono2 end,
    correo = case when p_campos ? 'correo' then nullif(trim(p_campos->>'correo'), '') else correo end,
    sexo = case when p_campos ? 'sexo' then nullif(p_campos->>'sexo', '') else sexo end,
    fecha_nacimiento = case when p_campos ? 'fecha_nacimiento' then nullif(p_campos->>'fecha_nacimiento', '')::date else fecha_nacimiento end,
    referente_nombre = case when p_campos ? 'referente_nombre' then nullif(trim(p_campos->>'referente_nombre'), '') else referente_nombre end,
    referente_telefono = case when p_campos ? 'referente_telefono' then nullif(trim(p_campos->>'referente_telefono'), '') else referente_telefono end,
    tasa_aprobada = case when p_campos ? 'tasa_aprobada' then nullif(p_campos->>'tasa_aprobada', '')::numeric else tasa_aprobada end,
    frecuencia_pago = case when p_campos ? 'frecuencia_pago' then nullif(p_campos->>'frecuencia_pago', '') else frecuencia_pago end,
    fechas_pago = case when p_campos ? 'fechas_pago' then nullif(trim(p_campos->>'fechas_pago'), '') else fechas_pago end,
    notas = case when p_campos ? 'notas' then nullif(p_campos->>'notas', '') else notas end,
    activo = case when p_campos ? 'activo' and p_campos->>'activo' in ('true', 'false') then (p_campos->>'activo')::boolean else activo end,
    estado_credito = case when p_campos ? 'estado_credito' then nullif(p_campos->>'estado_credito', '') else estado_credito end,
    nota_credito = case when p_campos ? 'nota_credito' then nullif(trim(p_campos->>'nota_credito'), '') else nota_credito end,
    actualizado_en = now()
  where id = p_id;
  if not found then raise exception 'Cliente no encontrado'; end if;
end $function$;

-- Al desembolsar: frecuencia y días salen de la hoja de solicitud (día de cobro); si no, de los días del préstamo o del tipo de pago.
-- Al que le pagan semanal se le guarda el día de la semana (los préstamos siguen usando 15 y 30 para él).
create or replace function public._cl_perfil_de_prestamo(p_prestamo_id bigint)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare pr prestamos; s solicitudes; ar jsonb; v_lim numeric; v_ing numeric; v_ant numeric; v_dias text; v_frec text; c jsonb;
begin
  select * into pr from prestamos where id = p_prestamo_id;
  if pr.id is null or pr.solicitud_id is null or pr.origen <> 'propio' then return jsonb_build_object('ok', false); end if;
  select * into s from solicitudes where id = pr.solicitud_id;
  ar := case when jsonb_typeof(s.analisis_resultado) = 'object' then s.analisis_resultado else '{}'::jsonb end;
  v_lim := case when jsonb_typeof(ar->'limite') = 'number' and (ar->>'limite')::numeric > 0 then (ar->>'limite')::numeric end;
  v_ing := case when jsonb_typeof(ar->'promedio') = 'number' and (ar->>'promedio')::numeric > 0 then (ar->>'promedio')::numeric end;
  select limite_credito into v_ant from clientes where id = pr.cliente_id;
  v_lim := coalesce(v_lim, greatest(coalesce(v_ant, 0), coalesce(s.monto_aprobado, pr.monto)));
  v_dias := nullif(array_to_string(pr.dias_pago, ' y '), '');
  c := s.datos_cliente->'hoja'->'cobro';
  v_frec := case
    when c->>'mod' = 'semanal' or (c->>'mod' is null and s.tipo_pago ilike 'semanal%') then 'semanal'
    when c->>'mod' in ('quincenal', 'bisemanal', 'mensual') then case when c->>'mod' = 'mensual' then 'mensual' else 'quincenal' end
    when v_dias is not null then case when array_length(pr.dias_pago, 1) = 1 then 'mensual' else 'quincenal' end
    when s.tipo_pago ilike 'mensual%' then 'mensual'
    when s.tipo_pago ilike 'quincenal%' then 'quincenal' end;
  if v_frec = 'semanal' then v_dias := nullif(c->>'sem', '');
  elsif c->>'mod' in ('quincenal', 'bisemanal', 'mensual') and c->>'d1' ~ '^\d{1,2}$' then
    -- días de cobro de la hoja (el préstamo puede ir en otra frecuencia)
    v_dias := case when v_frec = 'quincenal' and c->>'d2' ~ '^\d{1,2}$' then (c->>'d1') || ' y ' || (c->>'d2') else c->>'d1' end;
  end if;

  update clientes set
    limite_credito = v_lim,
    ingreso_verificado = coalesce(v_ing, ingreso_verificado),
    tasa_aprobada = coalesce(pr.tasa, tasa_aprobada),
    frecuencia_pago = coalesce(v_frec, frecuencia_pago),
    fechas_pago = case when v_frec = 'semanal' then coalesce(v_dias, case when frecuencia_pago = 'semanal' then fechas_pago end) else coalesce(v_dias, fechas_pago) end,
    actualizado_en = now()
  where id = pr.cliente_id;

  if v_lim is distinct from v_ant then
    insert into clientes_limite_historial (cliente_id, limite_anterior, limite_nuevo, motivo, cambiado_por)
    values (pr.cliente_id, v_ant, v_lim, 'Según el análisis de ' || coalesce(s.codigo, 'la solicitud ' || s.id), s.desembolsado_por);
  end if;
  perform _cl_desde_sol(pr.cliente_id, s.id);
  return jsonb_build_object('ok', true, 'cliente_id', pr.cliente_id, 'limite', v_lim, 'ingreso', v_ing, 'tasa', pr.tasa, 'fechas', v_dias, 'frecuencia', v_frec);
end $function$;
