-- Fase 4 (piloto): préstamos de YIT con su plan completo e historial de pagos,
-- y estado del cliente / aprobación editables desde el perfil de crédito.

alter table prestamos
  add column if not exists yit_prestamo_id int,
  add column if not exists yit_tipo text,
  add column if not exists yit_plan_completo boolean not null default false;

create unique index if not exists prestamos_yit_unico
  on prestamos (cliente_id, yit_prestamo_id) where yit_prestamo_id is not null;

alter table prestamos_cuotas
  add column if not exists yit_balance numeric(12,2),
  add column if not exists yit_dias int;

create table if not exists prestamos_yit_pagos (
  id bigserial primary key,
  prestamo_id bigint not null references prestamos(id) on delete cascade,
  yit_id int,
  documento text,
  fecha date,
  valor numeric(12,2) not null default 0,
  es_desembolso boolean not null default false,
  copiado_en timestamptz not null default now()
);
create index if not exists prestamos_yit_pagos_prestamo on prestamos_yit_pagos (prestamo_id);
alter table prestamos_yit_pagos enable row level security;
revoke all on prestamos_yit_pagos from anon, authenticated;

-- Guardar cliente: ahora también estado (activo), aprobación y nota de crédito.
create or replace function public.cliente_guardar(p_id bigint, p_campos jsonb)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  if p_campos ? 'estado_credito' and nullif(p_campos->>'estado_credito', '') is not null
     and p_campos->>'estado_credito' not in ('Precalificando', 'Aprobado', 'Bloqueado', 'Vetado') then
    raise exception 'Aprobación no válida';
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
    fechas_pago = case when p_campos ? 'fechas_pago' then nullif(trim(p_campos->>'fechas_pago'), '') else fechas_pago end,
    notas = case when p_campos ? 'notas' then nullif(p_campos->>'notas', '') else notas end,
    activo = case when p_campos ? 'activo' and p_campos->>'activo' in ('true', 'false') then (p_campos->>'activo')::boolean else activo end,
    estado_credito = case when p_campos ? 'estado_credito' then nullif(p_campos->>'estado_credito', '') else estado_credito end,
    nota_credito = case when p_campos ? 'nota_credito' then nullif(trim(p_campos->>'nota_credito'), '') else nota_credito end,
    actualizado_en = now()
  where id = p_id;
  if not found then raise exception 'Cliente no encontrado'; end if;
end $function$;

-- Ficha: devuelve los datos de YIT de cada préstamo, su plan completo y sus pagos.
create or replace function public.cliente_ficha(p_id bigint)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare v_tel text; v_nombre text;
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  select telefono, nombre into v_tel, v_nombre from clientes where id = p_id;
  if v_nombre is null then raise exception 'Cliente no encontrado'; end if;
  return jsonb_build_object(
    'cliente', (select to_jsonb(c) from clientes c where c.id = p_id),
    'gerencia', _nuc_es_gerencia(),
    'domicilios', (select coalesce(jsonb_agg(to_jsonb(d) || jsonb_build_object(
        'n_historial', (select count(*) from clientes_domicilios h where h.cliente_id = p_id and h.tipo = d.tipo and not h.vigente)
      ) order by d.tipo), '[]') from clientes_domicilios d where d.cliente_id = p_id and d.vigente),
    'archivos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', a.id, 'tipo', a.tipo, 'path', a.path, 'nombre', a.nombre, 'mime', a.mime, 'monto', a.monto,
        'periodo', a.periodo, 'vence_en', a.vence_en, 'domicilio_id', a.domicilio_id, 'subido_en', a.subido_en
      ) order by a.subido_en), '[]') from clientes_archivos a where a.cliente_id = p_id and a.activo),
    'referencias', (select coalesce(jsonb_agg(to_jsonb(r) order by r.id), '[]') from clientes_referencias r where r.cliente_id = p_id),
    'limite_historial', (select coalesce(jsonb_agg(jsonb_build_object(
        'limite_anterior', h.limite_anterior, 'limite_nuevo', h.limite_nuevo, 'motivo', h.motivo,
        'por', (select nombre from perfiles where id = h.cambiado_por), 'en', h.creado_en
      ) order by h.creado_en desc), '[]') from clientes_limite_historial h where h.cliente_id = p_id),
    'prestamos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', pr.id, 'modalidad', pr.modalidad, 'frecuencia', pr.frecuencia, 'monto', pr.monto, 'tasa', pr.tasa,
        'plazo', pr.plazo, 'fecha_desembolso', pr.fecha_desembolso, 'estado', pr.estado,
        'origen', pr.origen, 'notas', pr.notas, 'solicitud_id', pr.solicitud_id, 'tasa_mensual', pr.tasa_mensual, 'dias_pago', pr.dias_pago,
        'yit_prestamo_id', pr.yit_prestamo_id, 'yit_tipo', pr.yit_tipo, 'yit_plan_completo', pr.yit_plan_completo,
        'desembolso_comprobante_path', (select 'ev:' || s.desembolso_comprobante_path from solicitudes s where s.id = pr.solicitud_id and s.desembolso_comprobante_path is not null),
        'desembolso_comprobante_mime', (select s.desembolso_comprobante_mime from solicitudes s where s.id = pr.solicitud_id),
        'desembolso_banco', (select s.desembolso_banco from solicitudes s where s.id = pr.solicitud_id), 'desembolso_forma', (select s.forma_desembolso from solicitudes s where s.id = pr.solicitud_id),
        'saldo_capital', pr.saldo_capital, 'saldo_cuotas', pr.saldo_cuotas, 'saldo_mora', pr.saldo_mora,
        'saldo_total', pr.saldo_total, 'saldo_en', pr.saldo_en,
        'pagos_tardios', (select count(distinct g.abono_id) from prestamos_pagos g where g.prestamo_id = pr.id and g.dias_tarde > 3),
        'cuotas', (select coalesce(jsonb_agg(jsonb_build_object(
            'numero', q.numero, 'fecha', q.fecha, 'capital', q.capital, 'interes', q.interes, 'cuota', q.cuota,
            'cap_pendiente', q.cap_pendiente, 'int_pendiente', q.int_pendiente, 'mora', q.mora,
            'pagado_capital', q.pagado_capital, 'pagado_interes', q.pagado_interes, 'pagado_mora', q.pagado_mora,
            'mora_cargo', q.mora_cargo, 'pagada_en', q.pagada_en, 'yit_balance', q.yit_balance, 'yit_dias', q.yit_dias
          ) order by q.numero), '[]') from prestamos_cuotas q where q.prestamo_id = pr.id),
        'yit_pagos', (select coalesce(jsonb_agg(jsonb_build_object(
            'yit_id', y.yit_id, 'documento', y.documento, 'fecha', y.fecha, 'valor', y.valor, 'es_desembolso', y.es_desembolso
          ) order by y.fecha desc, y.yit_id desc), '[]') from prestamos_yit_pagos y where y.prestamo_id = pr.id),
        'abonos', (select coalesce(jsonb_agg(jsonb_build_object(
            'id', a.id, 'fecha', a.fecha, 'monto', a.monto, 'banco', a.banco, 'descripcion', a.descripcion,
            'comprobante_path', a.comprobante_path, 'comprobante_mime', a.comprobante_mime, 'excedente', a.excedente,
            'conciliado', a.conciliado, 'anulado', a.anulado, 'motivo_anulacion', a.motivo_anulacion, 'anulado_en', a.anulado_en,
            'editado_en', a.editado_en,
            'capital', (select coalesce(sum(g.capital), 0) from prestamos_pagos g where g.abono_id = a.id),
            'interes', (select coalesce(sum(g.interes), 0) from prestamos_pagos g where g.abono_id = a.id),
            'mora', (select coalesce(sum(g.mora), 0) from prestamos_pagos g where g.abono_id = a.id),
            'abono_capital', (select coalesce(sum(g.capital), 0) from prestamos_pagos g where g.abono_id = a.id and g.cuota_numero is null),
            'dias_tarde', (select coalesce(max(g.dias_tarde), 0) from prestamos_pagos g where g.abono_id = a.id),
            'cuotas', (select coalesce(jsonb_agg(g.cuota_numero order by g.cuota_numero), '[]') from prestamos_pagos g where g.abono_id = a.id and g.cuota_numero is not null)
          ) order by a.fecha desc, a.id desc), '[]') from prestamos_abonos a where a.prestamo_id = pr.id)
      ) order by (pr.estado = 'activo') desc, pr.fecha_desembolso desc), '[]') from prestamos pr where pr.cliente_id = p_id),
    'solicitudes', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'estado', s.estado, 'nombre_cliente', s.nombre_cliente, 'creado_en', s.creado_en
      ) order by s.creado_en desc), '[]')
      from solicitudes s where nullif(trim(v_tel), '') is not null and s.telefono = v_tel)
  );
end $function$;
