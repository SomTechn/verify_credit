-- Caja y bancos: funciones, asientos automáticos, comprobantes y carga inicial (ver 20261205150000_caja_bancos_tablas.sql)
-- ---------------------------------------------------------------- utilidades
create or replace function public._cj_cuenta_de(p_nombre text) returns smallint language sql stable security definer set search_path = public as $$
  select coalesce((select id from cj_cuentas where lower(nombre) = lower(trim(p_nombre)) limit 1), (select id from cj_cuentas where nombre = 'Caja'))
$$;
-- saldo de una cuenta al final de un día (sin anulados ni movimientos de prueba)
create or replace function public._cj_saldo(p_cuenta smallint, p_hasta date) returns numeric language sql stable security definer set search_path = public as $$
  select (select saldo_inicial from cj_cuentas where id = p_cuenta)
       + coalesce((select sum(case when tipo = 'ingreso' then monto else -monto end) from cj_movimientos
                    where cuenta_id = p_cuenta and fecha <= p_hasta and not anulado and not es_prueba), 0)
$$;
create or replace function public._cj_cerrado(p_cuenta smallint, p_fecha date) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from cj_cierres where cuenta_id = p_cuenta and fecha = p_fecha)
$$;

-- ---------------------------------------------------------------- asientos automáticos
-- Pago de cliente -> ingreso PP en la cuenta del pago. Sigue al pago: si se edita, anula o concilia, el movimiento cambia igual.
create or replace function public._cj_sync_abono() returns trigger language plpgsql security definer set search_path = public as $$
declare pr record;
begin
  if tg_op = 'DELETE' then delete from cj_movimientos where origen = 'pago' and origen_id = old.id; return old; end if;
  select p.id, p.cliente_id, c.nombre, coalesce(c.es_prueba, false) prueba into pr
    from prestamos p join clientes c on c.id = p.cliente_id where p.id = new.prestamo_id;
  insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id,
      comprobante_path, comprobante_mime, es_prueba, conciliado, conciliado_en, conciliado_por, anulado, motivo_anulacion, anulado_en, anulado_por, creado_por, creado_en)
  values (new.fecha, _cj_cuenta_de(new.banco), 'PP', 'ingreso', new.monto,
      'Pago a préstamo · ' || pr.nombre || coalesce(' · ' || nullif(trim(new.descripcion), ''), ''),
      pr.cliente_id, pr.id, 'pago', new.id, new.comprobante_path, new.comprobante_mime, pr.prueba,
      new.conciliado, new.conciliado_en, new.conciliado_por, new.anulado, new.motivo_anulacion, new.anulado_en, new.anulado_por, new.creado_por, new.creado_en)
  on conflict (origen, origen_id) where origen in ('pago','desembolso') do update set
      fecha = excluded.fecha, cuenta_id = excluded.cuenta_id, monto = excluded.monto, descripcion = excluded.descripcion,
      comprobante_path = excluded.comprobante_path, comprobante_mime = excluded.comprobante_mime, es_prueba = excluded.es_prueba,
      conciliado = excluded.conciliado, conciliado_en = excluded.conciliado_en, conciliado_por = excluded.conciliado_por,
      anulado = excluded.anulado, motivo_anulacion = excluded.motivo_anulacion, anulado_en = excluded.anulado_en, anulado_por = excluded.anulado_por,
      editado_en = case when tg_op = 'UPDATE' then now() else cj_movimientos.editado_en end;
  return new;
end $$;
drop trigger if exists cj_sync_abono on public.prestamos_abonos;
create trigger cj_sync_abono after insert or update or delete on public.prestamos_abonos for each row execute function public._cj_sync_abono();

-- Desembolso de préstamo propio -> egreso NP (sale de Caja; la cuenta se puede cambiar en Caja y se respeta)
create or replace function public._cj_sync_desembolso() returns trigger language plpgsql security definer set search_path = public as $$
declare c record;
begin
  if new.origen <> 'propio' then return new; end if;
  select nombre, coalesce(es_prueba, false) prueba into c from clientes where id = new.cliente_id;
  insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id, es_prueba, creado_por, creado_en)
  values (new.fecha_desembolso, _cj_cuenta_de('Caja'), 'NP', 'egreso', new.monto, 'Desembolso de préstamo nuevo · ' || c.nombre,
      new.cliente_id, new.id, 'desembolso', new.id, c.prueba, new.creado_por, new.creado_en)
  on conflict (origen, origen_id) where origen in ('pago','desembolso') do update set
      fecha = excluded.fecha, monto = excluded.monto, cliente_id = excluded.cliente_id, es_prueba = excluded.es_prueba,
      editado_en = case when tg_op = 'UPDATE' then now() else cj_movimientos.editado_en end;
  return new;
end $$;
drop trigger if exists cj_sync_desembolso on public.prestamos;
create trigger cj_sync_desembolso after insert or update of monto, fecha_desembolso, cliente_id on public.prestamos for each row execute function public._cj_sync_desembolso();

-- ---------------------------------------------------------------- lectura
create or replace function public.caja_datos(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not _cj_admin() then raise exception 'Solo el administrador puede ver la caja'; end if;
  return jsonb_build_object(
    'cuentas', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'orden', orden, 'activa', activa,
        'saldo_inicial', saldo_inicial, 'saldo_antes', _cj_saldo(id, p_desde - 1), 'saldo_hoy', _cj_saldo(id, (now() at time zone 'America/Tegucigalpa')::date)) order by orden, id), '[]') from cj_cuentas),
    'movimientos', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'fecha', m.fecha, 'cuenta_id', m.cuenta_id, 'documento', m.documento, 'tipo', m.tipo,
        'monto', m.monto, 'descripcion', m.descripcion, 'cliente_id', m.cliente_id, 'cliente', c.nombre, 'prestamo_id', m.prestamo_id,
        'empleado_id', m.empleado_id, 'empleado', e.nombre, 'origen', m.origen, 'traslado_id', m.traslado_id,
        'comprobante_path', m.comprobante_path, 'comprobante_mime', m.comprobante_mime, 'es_prueba', m.es_prueba,
        'conciliado', m.conciliado, 'anulado', m.anulado, 'motivo_anulacion', m.motivo_anulacion, 'anulado_en', m.anulado_en, 'anulado_por', pa.nombre,
        'editado_en', m.editado_en, 'editado_por', pe.nombre, 'creado_por', pc.nombre, 'creado_en', m.creado_en) order by m.fecha, m.cuenta_id, m.id), '[]')
      from cj_movimientos m left join clientes c on c.id = m.cliente_id left join pl_empleados e on e.id = m.empleado_id
        left join perfiles pc on pc.id = m.creado_por left join perfiles pe on pe.id = m.editado_por left join perfiles pa on pa.id = m.anulado_por
      where m.fecha between p_desde and p_hasta),
    'cierres', (select coalesce(jsonb_agg(jsonb_build_object('fecha', x.fecha, 'cuenta_id', x.cuenta_id, 'saldo_sistema', x.saldo_sistema, 'contado', x.contado,
        'diferencia', x.diferencia, 'nota', x.nota, 'por', p.nombre, 'en', x.cerrado_en, 'saldo_actual', _cj_saldo(x.cuenta_id, x.fecha))), '[]')
      from cj_cierres x left join perfiles p on p.id = x.cerrado_por where x.fecha between p_desde and p_hasta),
    'documentos', (select coalesce(jsonb_agg(to_jsonb(d) order by d.orden, d.codigo), '[]') from cj_documentos d),
    'empleados', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre) order by nombre), '[]') from pl_empleados where activo)
  );
end $$;

create or replace function public.caja_mov_bitacora(p_id bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not _cj_admin() then raise exception 'Sin permiso'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('accion', b.accion, 'antes', b.antes, 'despues', b.despues, 'motivo', b.motivo, 'por', p.nombre, 'en', b.en) order by b.en), '[]')
    from cj_bitacora b left join perfiles p on p.id = b.por where b.mov_id = p_id);
end $$;

-- ---------------------------------------------------------------- registrar / editar
-- p: {id, fecha, cuenta_id, cuenta_destino, documento, tipo, monto, descripcion, empleado_id, comprobante_path, comprobante_mime, motivo}
create or replace function public.caja_mov_guardar(p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare d cj_documentos; m cj_movimientos; par cj_movimientos; v_id bigint; v_tipo text; v_tr uuid;
  v_f date := (p->>'fecha')::date; v_c smallint := (p->>'cuenta_id')::smallint; v_cd smallint := nullif(p->>'cuenta_destino', '')::smallint;
  v_monto numeric := round((p->>'monto')::numeric, 2); v_desc text := nullif(trim(p->>'descripcion'), '');
  v_emp uuid := nullif(p->>'empleado_id', '')::uuid; v_mot text := nullif(trim(p->>'motivo'), '');
  v_hoy date := (now() at time zone 'America/Tegucigalpa')::date;
begin
  if not _cj_admin() then raise exception 'Solo el administrador puede registrar movimientos de caja'; end if;
  if nullif(p->>'id', '') is not null then
    select * into m from cj_movimientos where id = (p->>'id')::bigint for update;
    if m.id is null then raise exception 'Movimiento no encontrado'; end if;
    if m.anulado then raise exception 'El movimiento está anulado'; end if;
    if m.origen = 'pago' then raise exception 'Este movimiento es un pago de cliente: edítelo desde el pago en la ficha del cliente'; end if;
    if (m.conciliado or _cj_cerrado(m.cuenta_id, m.fecha) or (v_c is not null and _cj_cerrado(v_c, coalesce(v_f, m.fecha)))) and v_mot is null then
      raise exception 'El movimiento está conciliado o el día ya se cerró: escriba el motivo del cambio'; end if;
    if m.origen = 'desembolso' then   -- el monto y la fecha vienen del préstamo; aquí solo la cuenta, la descripción y el empleado
      update cj_movimientos set cuenta_id = coalesce(v_c, cuenta_id), descripcion = coalesce(v_desc, descripcion), empleado_id = v_emp,
        editado_en = now(), editado_por = auth.uid() where id = m.id;
      insert into cj_bitacora (mov_id, cuenta_id, fecha, accion, antes, despues, motivo)
        values (m.id, m.cuenta_id, m.fecha, 'editado', to_jsonb(m), (select to_jsonb(x) from cj_movimientos x where x.id = m.id), v_mot);
      return m.id;
    end if;
  end if;

  select * into d from cj_documentos where codigo = p->>'documento';
  if d.codigo is null then raise exception 'Elija el tipo de documento'; end if;
  if d.automatico then raise exception 'Los documentos de préstamos los genera el sistema'; end if;
  if m.id is null and not d.activo then raise exception 'Ese documento está desactivado'; end if;
  if v_f is null then raise exception 'Escriba la fecha'; end if;
  if v_f > v_hoy then raise exception 'La fecha no puede ser futura'; end if;
  if v_c is null then raise exception 'Elija la cuenta'; end if;
  if not (v_monto > 0) then raise exception 'Escriba el valor'; end if;
  if d.tipo = 'traslado' then
    if v_cd is null or v_cd = v_c then raise exception 'Elija la cuenta de destino (distinta a la de origen)'; end if;
  elsif d.tipo = 'ambos' then
    v_tipo := p->>'tipo'; if v_tipo is null or v_tipo not in ('ingreso','egreso') then raise exception 'Elija si es ingreso o egreso'; end if;
  else v_tipo := d.tipo; end if;
  if m.id is null and (_cj_cerrado(v_c, v_f) or (v_cd is not null and _cj_cerrado(v_cd, v_f))) and v_mot is null then
    raise exception 'Ese día ya se cerró en esa cuenta: escriba el motivo para registrarlo'; end if;
  if v_desc is null and d.tipo = 'traslado' then
    v_desc := d.nombre || ' · ' || (select nombre from cj_cuentas where id = v_c) || ' a ' || (select nombre from cj_cuentas where id = v_cd); end if;

  if m.id is null then
    if d.tipo = 'traslado' then
      v_tr := gen_random_uuid();
      insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, empleado_id, traslado_id, comprobante_path, comprobante_mime)
        values (v_f, v_c, d.codigo, 'egreso', v_monto, v_desc, v_emp, v_tr, p->>'comprobante_path', p->>'comprobante_mime') returning id into v_id;
      insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, empleado_id, traslado_id, comprobante_path, comprobante_mime)
        values (v_f, v_cd, d.codigo, 'ingreso', v_monto, v_desc, v_emp, v_tr, p->>'comprobante_path', p->>'comprobante_mime');
    else
      insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, empleado_id, comprobante_path, comprobante_mime)
        values (v_f, v_c, d.codigo, v_tipo, v_monto, v_desc, v_emp, p->>'comprobante_path', p->>'comprobante_mime') returning id into v_id;
    end if;
    insert into cj_bitacora (mov_id, cuenta_id, fecha, accion, despues, motivo) select id, cuenta_id, fecha, 'registrado', to_jsonb(x), v_mot
      from cj_movimientos x where id = v_id or (v_tr is not null and traslado_id = v_tr);
    return v_id;
  end if;

  -- edición de un movimiento manual (si es traslado, cambian los dos lados)
  if m.traslado_id is not null then
    if d.tipo <> 'traslado' then raise exception 'Un traslado solo puede cambiarse a otro documento de traslado'; end if;
    select * into par from cj_movimientos where traslado_id = m.traslado_id and id <> m.id;
    insert into cj_bitacora (mov_id, cuenta_id, fecha, accion, antes, motivo) select id, cuenta_id, fecha, 'editado', to_jsonb(x), v_mot from cj_movimientos x where traslado_id = m.traslado_id;
    -- v_c es la cuenta del lado que se abrió; v_cd la del otro lado
    update cj_movimientos set fecha = v_f, documento = d.codigo, monto = v_monto, descripcion = v_desc, empleado_id = v_emp,
        cuenta_id = case when id = m.id then v_c else v_cd end,
        comprobante_path = coalesce(p->>'comprobante_path', comprobante_path), comprobante_mime = coalesce(p->>'comprobante_mime', comprobante_mime),
        editado_en = now(), editado_por = auth.uid()
      where traslado_id = m.traslado_id;
    update cj_bitacora b set despues = to_jsonb(x) from cj_movimientos x where b.mov_id = x.id and x.traslado_id = m.traslado_id and b.despues is null and b.accion = 'editado';
  else
    if d.tipo = 'traslado' then raise exception 'Para un traslado registre un movimiento nuevo y anule este'; end if;
    update cj_movimientos set fecha = v_f, cuenta_id = v_c, documento = d.codigo, tipo = v_tipo, monto = v_monto, descripcion = v_desc, empleado_id = v_emp,
        comprobante_path = coalesce(p->>'comprobante_path', comprobante_path), comprobante_mime = coalesce(p->>'comprobante_mime', comprobante_mime),
        editado_en = now(), editado_por = auth.uid()
      where id = m.id;
    insert into cj_bitacora (mov_id, cuenta_id, fecha, accion, antes, despues, motivo)
      values (m.id, m.cuenta_id, m.fecha, 'editado', to_jsonb(m), (select to_jsonb(x) from cj_movimientos x where x.id = m.id), v_mot);
  end if;
  return m.id;
end $$;

create or replace function public.caja_mov_anular(p_id bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare m cj_movimientos;
begin
  if not _cj_admin() then raise exception 'Sin permiso'; end if;
  if nullif(trim(p_motivo), '') is null then raise exception 'Escriba el motivo'; end if;
  select * into m from cj_movimientos where id = p_id for update;
  if m.id is null or m.anulado then raise exception 'El movimiento no existe o ya está anulado'; end if;
  if m.origen = 'pago' then raise exception 'Es un pago de cliente: anúlelo desde el pago en la ficha del cliente'; end if;
  if m.origen = 'desembolso' then raise exception 'Es el desembolso de un préstamo: se corrige desde el préstamo'; end if;
  insert into cj_bitacora (mov_id, cuenta_id, fecha, accion, antes, motivo)
    select id, cuenta_id, fecha, 'anulado', to_jsonb(x), trim(p_motivo) from cj_movimientos x
     where id = m.id or (m.traslado_id is not null and traslado_id = m.traslado_id);
  update cj_movimientos set anulado = true, motivo_anulacion = trim(p_motivo), anulado_en = now(), anulado_por = auth.uid()
   where id = m.id or (m.traslado_id is not null and traslado_id = m.traslado_id);
end $$;

create or replace function public.caja_mov_conciliar(p_id bigint, p_conciliado boolean) returns void
language plpgsql security definer set search_path = public as $$
declare m cj_movimientos;
begin
  if not _cj_admin() then raise exception 'Sin permiso'; end if;
  select * into m from cj_movimientos where id = p_id;
  if m.id is null then raise exception 'Movimiento no encontrado'; end if;
  if m.origen = 'pago' then   -- el pago es la fuente: se concilia ahí y el trigger lo copia
    update prestamos_abonos set conciliado = p_conciliado, conciliado_en = case when p_conciliado then now() end, conciliado_por = case when p_conciliado then auth.uid() end where id = m.origen_id;
  else
    update cj_movimientos set conciliado = p_conciliado, conciliado_en = case when p_conciliado then now() end, conciliado_por = case when p_conciliado then auth.uid() end where id = m.id;
  end if;
  insert into cj_bitacora (mov_id, cuenta_id, fecha, accion) values (m.id, m.cuenta_id, m.fecha, case when p_conciliado then 'conciliado' else 'conciliación quitada' end);
end $$;

-- ---------------------------------------------------------------- cierre diario
create or replace function public.caja_cierre(p_fecha date, p_cuenta smallint, p_contado numeric, p_nota text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_s numeric; v_dif numeric;
begin
  if not _cj_admin() then raise exception 'Sin permiso'; end if;
  if p_fecha > (now() at time zone 'America/Tegucigalpa')::date then raise exception 'No se puede cerrar un día futuro'; end if;
  if _cj_cerrado(p_cuenta, p_fecha) then raise exception 'Ese día ya está cerrado'; end if;
  v_s := _cj_saldo(p_cuenta, p_fecha);
  v_dif := case when p_contado is null then 0 else round(p_contado - v_s, 2) end;
  if v_dif <> 0 and nullif(trim(p_nota), '') is null then raise exception 'Hay diferencia: escriba una nota'; end if;
  insert into cj_cierres (fecha, cuenta_id, saldo_sistema, contado, diferencia, nota) values (p_fecha, p_cuenta, v_s, p_contado, v_dif, nullif(trim(p_nota), ''));
  insert into cj_bitacora (cuenta_id, fecha, accion, despues) values (p_cuenta, p_fecha, 'cierre', jsonb_build_object('saldo', v_s, 'contado', p_contado, 'diferencia', v_dif));
  return jsonb_build_object('saldo', v_s, 'diferencia', v_dif);
end $$;

create or replace function public.caja_cierre_quitar(p_fecha date, p_cuenta smallint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare x cj_cierres;
begin
  if not _cj_admin() then raise exception 'Sin permiso'; end if;
  if nullif(trim(p_motivo), '') is null then raise exception 'Escriba el motivo'; end if;
  delete from cj_cierres where fecha = p_fecha and cuenta_id = p_cuenta returning * into x;
  if x.id is null then raise exception 'Ese día no está cerrado'; end if;
  insert into cj_bitacora (cuenta_id, fecha, accion, antes, motivo) values (p_cuenta, p_fecha, 'cierre reabierto', to_jsonb(x), trim(p_motivo));
end $$;

-- ---------------------------------------------------------------- configuración
create or replace function public.caja_cuenta_guardar(p_id smallint, p_nombre text, p_saldo_inicial numeric, p_activa boolean) returns smallint
language plpgsql security definer set search_path = public as $$
declare v smallint;
begin
  if not _cj_admin() then raise exception 'Sin permiso'; end if;
  if nullif(trim(p_nombre), '') is null then raise exception 'Escriba el nombre de la cuenta'; end if;
  if p_id is null then
    insert into cj_cuentas (nombre, orden, saldo_inicial, activa) values (trim(p_nombre), (select coalesce(max(orden), 0) + 1 from cj_cuentas), coalesce(p_saldo_inicial, 0), coalesce(p_activa, true)) returning id into v;
  else
    update cj_cuentas set nombre = trim(p_nombre), saldo_inicial = coalesce(p_saldo_inicial, 0), activa = coalesce(p_activa, true) where id = p_id returning id into v;
  end if;
  insert into cj_bitacora (cuenta_id, accion, despues) values (v, 'cuenta guardada', (select to_jsonb(c) from cj_cuentas c where id = v));
  return v;
end $$;

create or replace function public.caja_doc_guardar(p_codigo text, p_nombre text, p_grupo text, p_tipo text, p_activo boolean, p_nuevo boolean) returns void
language plpgsql security definer set search_path = public as $$
declare d cj_documentos; v_cod text := upper(trim(p_codigo));
begin
  if not _cj_admin() then raise exception 'Sin permiso'; end if;
  if coalesce(v_cod, '') = '' or nullif(trim(p_nombre), '') is null or nullif(trim(p_grupo), '') is null then raise exception 'Escriba el código, el nombre y el grupo'; end if;
  if p_tipo not in ('ingreso','egreso','ambos','traslado') then raise exception 'Tipo no válido'; end if;
  select * into d from cj_documentos where codigo = v_cod;
  if p_nuevo then
    if d.codigo is not null then raise exception 'Ya existe un documento con ese código'; end if;
    insert into cj_documentos (codigo, nombre, grupo, tipo, orden, activo)
      values (v_cod, trim(p_nombre), trim(p_grupo), p_tipo,
              coalesce((select max(orden) + 1 from cj_documentos where grupo = trim(p_grupo)), (select coalesce(max(orden), 0) + 100 from cj_documentos)), coalesce(p_activo, true));
  else
    if d.codigo is null then raise exception 'Documento no encontrado'; end if;
    update cj_documentos set nombre = trim(p_nombre), grupo = trim(p_grupo), tipo = case when automatico then tipo else p_tipo end, activo = coalesce(p_activo, true) where codigo = v_cod;
  end if;
end $$;

revoke all on function public.caja_datos(date, date), public.caja_mov_bitacora(bigint), public.caja_mov_guardar(jsonb), public.caja_mov_anular(bigint, text),
  public.caja_mov_conciliar(bigint, boolean), public.caja_cierre(date, smallint, numeric, text), public.caja_cierre_quitar(date, smallint, text),
  public.caja_cuenta_guardar(smallint, text, numeric, boolean), public.caja_doc_guardar(text, text, text, text, boolean, boolean) from public, anon;
grant execute on function public.caja_datos(date, date), public.caja_mov_bitacora(bigint), public.caja_mov_guardar(jsonb), public.caja_mov_anular(bigint, text),
  public.caja_mov_conciliar(bigint, boolean), public.caja_cierre(date, smallint, numeric, text), public.caja_cierre_quitar(date, smallint, text),
  public.caja_cuenta_guardar(smallint, text, numeric, boolean), public.caja_doc_guardar(text, text, text, text, boolean, boolean) to authenticated;

-- ---------------------------------------------------------------- comprobantes (bucket privado, carpeta por mes AAAA-MM)
insert into storage.buckets (id, name, public) values ('caja', 'caja', false) on conflict (id) do nothing;
drop policy if exists caja_files_sel on storage.objects;
create policy caja_files_sel on storage.objects for select to authenticated using (bucket_id = 'caja' and public._cj_admin());
drop policy if exists caja_files_ins on storage.objects;
create policy caja_files_ins on storage.objects for insert to authenticated
  with check (bucket_id = 'caja' and public._cj_admin() and (storage.foldername(name))[1] ~ '^[0-9]{4}-[0-9]{2}$');

-- ---------------------------------------------------------------- tiempo real
do $$ begin
  begin alter publication supabase_realtime add table public.cj_movimientos; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.cj_cierres; exception when duplicate_object then null; end;
end $$;

-- ---------------------------------------------------------------- carga inicial: préstamos propios y pagos que ya existen
insert into public.cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id, es_prueba, creado_por, creado_en)
select p.fecha_desembolso, public._cj_cuenta_de('Caja'), 'NP', 'egreso', p.monto, 'Desembolso de préstamo nuevo · ' || c.nombre,
       p.cliente_id, p.id, 'desembolso', p.id, coalesce(c.es_prueba, false), p.creado_por, p.creado_en
  from public.prestamos p join public.clientes c on c.id = p.cliente_id
 where p.origen = 'propio'
on conflict (origen, origen_id) where origen in ('pago','desembolso') do nothing;

insert into public.cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id,
    comprobante_path, comprobante_mime, es_prueba, conciliado, conciliado_en, conciliado_por, anulado, motivo_anulacion, anulado_en, anulado_por, creado_por, creado_en)
select a.fecha, public._cj_cuenta_de(a.banco), 'PP', 'ingreso', a.monto,
       'Pago a préstamo · ' || c.nombre || coalesce(' · ' || nullif(trim(a.descripcion), ''), ''),
       p.cliente_id, p.id, 'pago', a.id, a.comprobante_path, a.comprobante_mime, coalesce(c.es_prueba, false),
       a.conciliado, a.conciliado_en, a.conciliado_por, a.anulado, a.motivo_anulacion, a.anulado_en, a.anulado_por, a.creado_por, a.creado_en
  from public.prestamos_abonos a join public.prestamos p on p.id = a.prestamo_id join public.clientes c on c.id = p.cliente_id
on conflict (origen, origen_id) where origen in ('pago','desembolso') do nothing;
