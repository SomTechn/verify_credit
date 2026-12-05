-- Pagos editables y anulables sin descuadrar el préstamo.
-- Cada pago se guarda tal como llegó (prestamos_abonos). La repartición entre cuotas (prestamos_pagos) y lo pagado por cuota
-- se recalculan completos, en orden de fecha, cada vez que se registra, edita o anula un pago.
-- Mientras el pago no está conciliado lo puede editar o anular quien registra pagos; ya conciliado, solo gerencia o administración.

create table if not exists public.prestamos_abonos (
  id bigserial primary key,
  prestamo_id bigint not null references public.prestamos(id) on delete cascade,
  fecha date not null,
  monto numeric not null check (monto > 0),
  banco text not null,
  descripcion text,
  comprobante_path text,
  comprobante_mime text,
  excedente numeric not null default 0,
  conciliado boolean not null default false,
  conciliado_en timestamptz, conciliado_por uuid,
  anulado boolean not null default false,
  motivo_anulacion text, anulado_en timestamptz, anulado_por uuid,
  editado_en timestamptz, editado_por uuid,
  creado_por uuid default auth.uid(),
  creado_en timestamptz not null default now()
);
create index if not exists prestamos_abonos_pr_idx on public.prestamos_abonos (prestamo_id, fecha, id);
alter table public.prestamos_abonos enable row level security;

create table if not exists public.prestamos_abonos_historial (
  id bigserial primary key,
  abono_id bigint not null references public.prestamos_abonos(id) on delete cascade,
  accion text not null,
  antes jsonb, despues jsonb, motivo text,
  por uuid default auth.uid(),
  en timestamptz not null default now()
);
alter table public.prestamos_abonos_historial enable row level security;

alter table public.prestamos_pagos add column if not exists abono_id bigint references public.prestamos_abonos(id) on delete cascade;

-- gerencia: administrador o usuario con rol extra de gerente
create or replace function public._nuc_es_gerencia() returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select activo and (rol = 'admin' or 'gerente' = any(coalesce(roles_extra, '{}'))) from perfiles where id = auth.uid()), false)
$$;

-- ---------- Recalcular un préstamo desde sus pagos ----------
create or replace function public._presta_recalcular(p_prestamo_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare pr prestamos; a record; q record; v_rest numeric;
  v_m numeric; v_i numeric; v_c numeric; a_m numeric; a_i numeric; a_c numeric;
begin
  select * into pr from prestamos where id = p_prestamo_id for update;
  if pr.id is null or pr.origen <> 'propio' then return; end if;
  update prestamos_cuotas set pagado_capital = 0, pagado_interes = 0, pagado_mora = 0, mora_cargo = 0, pagada_en = null where prestamo_id = pr.id;
  delete from prestamos_pagos where prestamo_id = pr.id;
  for a in select * from prestamos_abonos where prestamo_id = pr.id and not anulado order by fecha, id loop
    v_rest := round(a.monto, 2);
    -- mora de las cuotas que a la fecha de este pago pasan de 3 días vencidas sin estar pagadas
    update prestamos_cuotas set mora_cargo = _presta_mora(cuota, pr.frecuencia)
     where prestamo_id = pr.id and pagada_en is null and mora_cargo = 0 and fecha + 3 < a.fecha;
    for q in select * from prestamos_cuotas where prestamo_id = pr.id and pagada_en is null order by numero loop
      exit when v_rest <= 0;
      v_m := greatest(q.mora_cargo - q.pagado_mora, 0);
      v_i := greatest(q.interes - q.pagado_interes, 0);
      v_c := greatest(q.capital - q.pagado_capital, 0);
      a_m := least(v_rest, v_m); v_rest := v_rest - a_m;
      a_i := least(v_rest, v_i); v_rest := v_rest - a_i;
      a_c := least(v_rest, v_c); v_rest := v_rest - a_c;
      if a_m + a_i + a_c = 0 then continue; end if;
      update prestamos_cuotas set pagado_mora = pagado_mora + a_m, pagado_interes = pagado_interes + a_i, pagado_capital = pagado_capital + a_c,
        pagada_en = case when (v_m - a_m) + (v_i - a_i) + (v_c - a_c) <= 0.005 then a.fecha end
       where id = q.id;
      insert into prestamos_pagos (prestamo_id, abono_id, cuota_numero, fecha, recibo, banco, capital, interes, mora, total, dias_tarde, lote, creado_por)
      values (pr.id, a.id, q.numero, a.fecha, a.descripcion, a.banco, a_c, a_i, a_m, a_m + a_i + a_c, greatest(a.fecha - q.fecha, 0), null, a.creado_por);
    end loop;
    update prestamos_abonos set excedente = greatest(round(v_rest, 2), 0) where id = a.id;
  end loop;
  update prestamos_abonos set excedente = 0 where prestamo_id = pr.id and anulado;
  update prestamos set
    saldo_capital = monto - (select coalesce(sum(pagado_capital), 0) from prestamos_cuotas where prestamo_id = pr.id),
    estado = case when estado not in ('activo', 'cancelado') then estado
                  when exists (select 1 from prestamos_cuotas where prestamo_id = pr.id and pagada_en is null) then 'activo'
                  else 'cancelado' end
  where id = pr.id;
end $$;

-- ---------- Pasar los pagos ya registrados a la nueva forma (cada lote es un pago) ----------
insert into public.prestamos_abonos (prestamo_id, fecha, monto, banco, descripcion, creado_por, creado_en)
select g.prestamo_id, min(g.fecha), sum(g.total), min(g.banco), min(g.recibo), (array_agg(g.creado_por))[1], min(g.creado_en)
from public.prestamos_pagos g
where not g.anulado and g.abono_id is null and g.lote is not null
group by g.prestamo_id, g.lote;
do $$ declare r record; begin
  for r in select distinct prestamo_id from public.prestamos_abonos loop perform public._presta_recalcular(r.prestamo_id); end loop;
end $$;

-- ---------- Registrar ----------
drop function if exists public.prestamo_pago_registrar(bigint, date, numeric, text, text);
create or replace function public.prestamo_pago_registrar(p_prestamo_id bigint, p_fecha date, p_monto numeric, p_banco text,
  p_descripcion text, p_comprobante_path text, p_comprobante_mime text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pr prestamos; v_id bigint; v_ex numeric;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  select * into pr from prestamos where id = p_prestamo_id;
  if pr.id is null then raise exception 'Préstamo no encontrado'; end if;
  if pr.origen <> 'propio' then raise exception 'Los pagos de los préstamos importados de YIT se registran en YIT'; end if;
  if pr.estado <> 'activo' then raise exception 'El préstamo no está activo'; end if;
  if coalesce(p_monto, 0) <= 0 then raise exception 'Escriba el monto del pago'; end if;
  if p_fecha is null or p_fecha > current_date then raise exception 'La fecha del pago no puede ser futura'; end if;
  if p_fecha < pr.fecha_desembolso then raise exception 'La fecha del pago es anterior al desembolso'; end if;
  if nullif(trim(p_banco), '') is null then raise exception 'Elija el banco o caja'; end if;
  if nullif(trim(p_comprobante_path), '') is null then raise exception 'Suba el comprobante del pago'; end if;
  if split_part(p_comprobante_path, '/', 1) <> pr.cliente_id::text then raise exception 'Comprobante no válido'; end if;
  insert into prestamos_abonos (prestamo_id, fecha, monto, banco, descripcion, comprobante_path, comprobante_mime)
  values (pr.id, p_fecha, round(p_monto, 2), trim(p_banco), nullif(trim(p_descripcion), ''), p_comprobante_path, p_comprobante_mime)
  returning id into v_id;
  insert into prestamos_abonos_historial (abono_id, accion, despues) values (v_id, 'registro',
    jsonb_build_object('fecha', p_fecha, 'monto', round(p_monto, 2), 'banco', trim(p_banco), 'descripcion', nullif(trim(p_descripcion), '')));
  perform _presta_recalcular(pr.id);
  select excedente into v_ex from prestamos_abonos where id = v_id;
  return jsonb_build_object('id', v_id, 'excedente', v_ex);
end $$;

-- ---------- Editar (fecha, monto, banco, descripción y, si se quiere, el comprobante) ----------
create or replace function public.prestamo_abono_editar(p_abono_id bigint, p_fecha date, p_monto numeric, p_banco text, p_descripcion text,
  p_motivo text, p_comprobante_path text default null, p_comprobante_mime text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a prestamos_abonos; pr prestamos; v_ex numeric;
begin
  select * into a from prestamos_abonos where id = p_abono_id;
  if a.id is null then raise exception 'Pago no encontrado'; end if;
  if a.anulado then raise exception 'El pago está anulado'; end if;
  if a.conciliado then
    if not _nuc_es_gerencia() then raise exception 'El pago ya está conciliado: solo gerencia o administración pueden cambiarlo'; end if;
    if nullif(trim(p_motivo), '') is null then raise exception 'Escriba el motivo del cambio'; end if;
  elsif not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  select * into pr from prestamos where id = a.prestamo_id;
  if coalesce(p_monto, 0) <= 0 then raise exception 'Escriba el monto del pago'; end if;
  if p_fecha is null or p_fecha > current_date then raise exception 'La fecha del pago no puede ser futura'; end if;
  if p_fecha < pr.fecha_desembolso then raise exception 'La fecha del pago es anterior al desembolso'; end if;
  if nullif(trim(p_banco), '') is null then raise exception 'Elija el banco o caja'; end if;
  if p_comprobante_path is not null and split_part(p_comprobante_path, '/', 1) <> pr.cliente_id::text then raise exception 'Comprobante no válido'; end if;
  insert into prestamos_abonos_historial (abono_id, accion, antes, despues, motivo) values (a.id, 'edicion',
    jsonb_build_object('fecha', a.fecha, 'monto', a.monto, 'banco', a.banco, 'descripcion', a.descripcion, 'comprobante', a.comprobante_path),
    jsonb_build_object('fecha', p_fecha, 'monto', round(p_monto, 2), 'banco', trim(p_banco), 'descripcion', nullif(trim(p_descripcion), ''), 'comprobante', coalesce(p_comprobante_path, a.comprobante_path)),
    nullif(trim(p_motivo), ''));
  update prestamos_abonos set fecha = p_fecha, monto = round(p_monto, 2), banco = trim(p_banco), descripcion = nullif(trim(p_descripcion), ''),
    comprobante_path = coalesce(p_comprobante_path, comprobante_path), comprobante_mime = coalesce(p_comprobante_mime, comprobante_mime),
    editado_en = now(), editado_por = auth.uid()
  where id = a.id;
  perform _presta_recalcular(a.prestamo_id);
  select excedente into v_ex from prestamos_abonos where id = a.id;
  return jsonb_build_object('id', a.id, 'excedente', v_ex);
end $$;

-- ---------- Anular (no se borra: queda anulado con su motivo) ----------
drop function if exists public.prestamo_pago_anular(bigint, text);
create or replace function public.prestamo_abono_anular(p_abono_id bigint, p_motivo text)
returns void language plpgsql security definer set search_path = public as $$
declare a prestamos_abonos;
begin
  select * into a from prestamos_abonos where id = p_abono_id;
  if a.id is null then raise exception 'Pago no encontrado'; end if;
  if a.anulado then raise exception 'El pago ya está anulado'; end if;
  if a.conciliado then
    if not _nuc_es_gerencia() then raise exception 'El pago ya está conciliado: solo gerencia o administración pueden anularlo'; end if;
  elsif not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  if nullif(trim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  update prestamos_abonos set anulado = true, motivo_anulacion = trim(p_motivo), anulado_en = now(), anulado_por = auth.uid() where id = a.id;
  insert into prestamos_abonos_historial (abono_id, accion, antes, motivo) values (a.id, 'anulacion',
    jsonb_build_object('fecha', a.fecha, 'monto', a.monto, 'banco', a.banco, 'descripcion', a.descripcion), trim(p_motivo));
  perform _presta_recalcular(a.prestamo_id);
end $$;

-- ---------- Conciliar (por ahora a mano; luego lo marcará la conciliación bancaria) ----------
create or replace function public.prestamo_abono_conciliar(p_abono_id bigint, p_conciliado boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not _nuc_es_gerencia() then raise exception 'Solo gerencia o administración marcan pagos como conciliados'; end if;
  update prestamos_abonos set conciliado = p_conciliado,
    conciliado_en = case when p_conciliado then now() end, conciliado_por = case when p_conciliado then auth.uid() end
  where id = p_abono_id and not anulado;
  if not found then raise exception 'Pago no encontrado o anulado'; end if;
  insert into prestamos_abonos_historial (abono_id, accion) values (p_abono_id, case when p_conciliado then 'conciliado' else 'desconciliado' end);
end $$;

-- ---------- Ficha: pagos tal como llegaron, con su repartición ----------
create or replace function public.cliente_ficha(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $function$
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
        'origen', pr.origen, 'notas', pr.notas,
        'saldo_capital', pr.saldo_capital, 'saldo_cuotas', pr.saldo_cuotas, 'saldo_mora', pr.saldo_mora,
        'saldo_total', pr.saldo_total, 'saldo_en', pr.saldo_en,
        'pagos_tardios', (select count(distinct g.abono_id) from prestamos_pagos g where g.prestamo_id = pr.id and g.dias_tarde > 3),
        'cuotas', (select coalesce(jsonb_agg(jsonb_build_object(
            'numero', q.numero, 'fecha', q.fecha, 'capital', q.capital, 'interes', q.interes, 'cuota', q.cuota,
            'cap_pendiente', q.cap_pendiente, 'int_pendiente', q.int_pendiente, 'mora', q.mora,
            'pagado_capital', q.pagado_capital, 'pagado_interes', q.pagado_interes, 'pagado_mora', q.pagado_mora,
            'mora_cargo', q.mora_cargo, 'pagada_en', q.pagada_en
          ) order by q.numero), '[]') from prestamos_cuotas q where q.prestamo_id = pr.id),
        'abonos', (select coalesce(jsonb_agg(jsonb_build_object(
            'id', a.id, 'fecha', a.fecha, 'monto', a.monto, 'banco', a.banco, 'descripcion', a.descripcion,
            'comprobante_path', a.comprobante_path, 'comprobante_mime', a.comprobante_mime, 'excedente', a.excedente,
            'conciliado', a.conciliado, 'anulado', a.anulado, 'motivo_anulacion', a.motivo_anulacion, 'anulado_en', a.anulado_en,
            'editado_en', a.editado_en,
            'capital', (select coalesce(sum(g.capital), 0) from prestamos_pagos g where g.abono_id = a.id),
            'interes', (select coalesce(sum(g.interes), 0) from prestamos_pagos g where g.abono_id = a.id),
            'mora', (select coalesce(sum(g.mora), 0) from prestamos_pagos g where g.abono_id = a.id),
            'dias_tarde', (select coalesce(max(g.dias_tarde), 0) from prestamos_pagos g where g.abono_id = a.id),
            'cuotas', (select coalesce(jsonb_agg(g.cuota_numero order by g.cuota_numero), '[]') from prestamos_pagos g where g.abono_id = a.id)
          ) order by a.fecha desc, a.id desc), '[]') from prestamos_abonos a where a.prestamo_id = pr.id)
      ) order by (pr.estado = 'activo') desc, pr.fecha_desembolso desc), '[]') from prestamos pr where pr.cliente_id = p_id),
    'solicitudes', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'estado', s.estado, 'nombre_cliente', s.nombre_cliente, 'creado_en', s.creado_en
      ) order by s.creado_en desc), '[]')
      from solicitudes s where nullif(trim(v_tel), '') is not null and s.telefono = v_tel)
  );
end $function$;

grant execute on function public.prestamo_pago_registrar(bigint, date, numeric, text, text, text, text),
  public.prestamo_abono_editar(bigint, date, numeric, text, text, text, text, text), public.prestamo_abono_anular(bigint, text),
  public.prestamo_abono_conciliar(bigint, boolean), public.cliente_ficha(bigint) to authenticated;
revoke execute on function public._presta_recalcular(bigint) from public, anon, authenticated;
