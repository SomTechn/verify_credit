-- (29-dic-2026, Somar) Empleados y comprobantes reenviados en Cobro.
-- "necesito que los mismos que están registrados como empleados en crédito, también aparezcan en cobro así, aunque en este caso
--  a veces los empleados de otras áreas o carreras también pueden reenviar comprobantes de pagos al gestor"
-- "hay ocasiones donde un mismo cliente le hace el pago desde su cuenta bancaria a otros clientes, pero cada cliente de su número
--  manda su comprobante, tomemos en cuenta esos casos también para evitar errores"
-- Reglas:
--   * Lo manda un cliente desde su número: el comprobante es de ese cliente, aunque la cuenta que pagó sea de otro
--     (el nombre de quien depositó ya no cambia el cliente).
--   * Lo reenvía un empleado (wa_empleados, los mismos del WhatsApp de créditos) o un número que no es de ningún cliente:
--     queda sin cliente; la app sugiere el cliente por el nombre de quien depositó y el gestor lo elige antes de postear.
--   * Mismo depositante con otra referencia: son pagos distintos (los repetidos siguen siendo misma referencia y monto).

alter table cobro_comprobantes add column if not exists asignado_por uuid, add column if not exists asignado_en timestamptz;

-- Registro del comprobante que leyó el bot (lo llama wa-webhook con service_role)
create or replace function wa_comprobante_registrar(p_telefono text, p_proyecto text, p_banco text, p_fecha date, p_monto numeric,
  p_depositante text, p_referencia text, p_notas text, p_cuenta text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_tel8 text := right(regexp_replace(coalesce(p_telefono, ''), '\D', '', 'g'), 8); m record;
  v_proy text; v_gestor uuid; v_clave text; v_nombre text; v_cart smallint; v_dup bigint; v_id bigint;
  v_cta text := nullif(regexp_replace(coalesce(p_cuenta, ''), '\D', '', 'g'), ''); v_banco_cta text; v_notas text := nullif(trim(p_notas), '');
  v_dep text := nullif(trim(p_depositante), ''); v_ref text := nullif(trim(p_referencia), ''); v_fecha date := p_fecha;
  v_hoy date := (now() at time zone 'America/Tegucigalpa')::date; v_f2 date; v_n int; v_b text;
  v_emp boolean := exists (select 1 from wa_empleados e where e.tel8 = v_tel8);
begin
  if length(v_tel8) < 8 then return null; end if;
  select w.id, w.telefono, w.proyecto into m from wa_mensajes w
   where right(w.telefono, 8) = v_tel8 and w.canal = 'cobro' and w.autor = 'cliente' and w.tipo in ('image', 'document')
     and w.enviado_en > now() - interval '20 minutes' and (p_proyecto is null or w.proyecto = p_proyecto)
     and not exists (select 1 from cobro_comprobantes c where c.mensaje_id = w.id)
   order by w.enviado_en desc limit 1;
  v_proy := coalesce(m.proyecto, p_proyecto);
  if v_proy is null or _wa_canal(v_proy) <> 'cobro' then return null; end if;
  select gestor_id into v_gestor from wa_numeros where proyecto = v_proy and activo and uso = 'cobro'
   order by (gestor_id is null) limit 1;

  if v_dep ~* 'chirinos' then v_dep := null; end if;
  if regexp_replace(coalesce(v_ref, ''), '[\s-]', '', 'g') ~ '^[01][0-9]{3}(19|20)[0-9]{7}$' then v_ref := null; end if;

  if v_fecha is not null and (v_fecha > v_hoy + 1 or v_fecha < v_hoy - 120) then
    begin v_f2 := make_date(extract(year from v_hoy)::int, extract(month from v_fecha)::int, extract(day from v_fecha)::int);
    exception when others then v_f2 := null; end;
    if v_f2 > v_hoy + 1 then v_f2 := (v_f2 - interval '1 year')::date; end if;
    if v_f2 is not null and v_f2 >= v_hoy - 120 then
      v_notas := concat_ws(' ', v_notas, 'Revise la fecha: el bot leyó ' || to_char(v_fecha, 'DD/MM/YYYY') || '.');
      v_fecha := v_f2;
    else
      v_notas := concat_ws(' ', v_notas, 'Revise la fecha.');
    end if;
  end if;

  -- El cliente sale del teléfono que manda la foto, nunca del nombre de quien depositó (29-dic-2026).
  -- Si el número es de un empleado, queda sin cliente: el gestor lo elige en "Ver pago".
  if not v_emp then
    select q.clave, min(q.nombre), mode() within group (order by q.cartera_id) into v_clave, v_nombre, v_cart
      from cobro_q_actual q where q.clave in (select _cobro_claves_tel(v_tel8))
     group by q.clave order by count(*) desc limit 1;
  end if;

  if v_cta is not null and length(v_cta) >= 3 then
    v_banco_cta := case when length(v_cta) >= 4 then _cuenta_empresa(v_cta) end;
    if v_banco_cta is null then
      select count(*), min(x.nombre) into v_n, v_b from cj_cuentas x
       where x.activa and coalesce(x.numero_cuenta, '') <> '' and right(x.numero_cuenta, 3) = right(v_cta, 3);
      if v_n = 1 then
        v_banco_cta := v_b;
        if length(v_cta) >= 4 then
          v_notas := concat_ws(' ', v_notas, 'La cuenta se leyó terminada en ' || right(v_cta, 4) || '; parece la de ' || v_b
                               || ' de Inversiones Chirinos. Revísela con la foto.');
        end if;
      elsif length(v_cta) >= 4 then
        v_notas := concat_ws(' ', v_notas, 'La cuenta que recibió (terminada en ' || right(v_cta, 4) || ') no es de Inversiones Chirinos.');
      end if;
    end if;
  end if;

  -- Repetido = misma referencia y mismo monto. El mismo depositante con otra referencia es otro pago.
  if v_ref is not null then
    select id into v_dup from cobro_comprobantes
     where referencia = v_ref and monto is not distinct from round(p_monto, 2) and estado <> 'descartado'
     order by id limit 1;
  end if;
  insert into cobro_comprobantes (mensaje_id, telefono, proyecto, gestor_id, clave, nombre, cartera_id, banco, fecha, monto,
                                  depositante, referencia, notas, duplicado_de, cuenta)
  values (m.id, coalesce(m.telefono, '504' || v_tel8), v_proy, v_gestor, v_clave, v_nombre, v_cart,
          coalesce(v_banco_cta, nullif(trim(p_banco), '')), v_fecha,
          case when p_monto > 0 then round(p_monto, 2) end, v_dep, v_ref,
          left(v_notas, 300), v_dup, v_cta)
  on conflict (mensaje_id) do nothing
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function wa_comprobante_registrar(text, text, text, date, numeric, text, text, text, text) from public, anon, authenticated;
grant execute on function wa_comprobante_registrar(text, text, text, date, numeric, text, text, text, text) to service_role;

-- Lista de Pagos por postear: quién lo mandó (cliente, empleado u otro número) y, si el número es de un cliente
-- que entró a la lista de mora después de mandar la foto, ese cliente.
create or replace function cobro_comprobantes_lista() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x.pend desc, x.recibido desc), '[]') from (
    select c.id, c.mensaje_id, coalesce(c.clave, t.clave) clave, coalesce(c.nombre, t.nombre) nombre, coalesce(c.cartera_id, t.cartera_id) cartera_id,
           c.banco, c.fecha, c.monto, c.depositante, c.referencia, c.notas,
           c.duplicado_de, c.estado, c.motivo, c.cerrado_en, p.nombre cerrado_nombre, c.gestor_id, c.cuenta,
           right(c.telefono, 8) tel, m.media_path, m.media_mime, coalesce(m.enviado_en, c.creado_en) recibido, c.estado = 'pendiente' pend,
           e.nombre empleado,
           case when e.tel8 is not null then 'empleado' when exists (select 1 from _cobro_claves_tel(c.telefono)) then 'cliente' else 'otro' end remitente,
           case when e.tel8 is null then (select cl.nombre from _wa_cobro_cliente(c.telefono) cl) end remitente_nombre,
           c.asignado_en, pa.nombre asignado_nombre
      from cobro_comprobantes c left join wa_mensajes m on m.id = c.mensaje_id left join perfiles p on p.id = c.cerrado_por
           left join perfiles pa on pa.id = c.asignado_por
           left join wa_empleados e on e.tel8 = right(c.telefono, 8)
           left join lateral (
             select q.clave, min(q.nombre) nombre, mode() within group (order by q.cartera_id) cartera_id
               from cobro_q_actual q
              where c.clave is null and e.tel8 is null and c.asignado_en is null and q.clave in (select _cobro_claves_tel(c.telefono))
              group by q.clave order by count(*) desc limit 1) t on true
     where (_cobro_todo() or c.gestor_id = auth.uid())
       and (c.estado = 'pendiente' or c.cerrado_en > now() - interval '7 days')
     limit 300) x
$$;
revoke all on function cobro_comprobantes_lista() from public, anon;
grant execute on function cobro_comprobantes_lista() to authenticated;

-- "Elegir cliente" en Ver pago: el gestor dice de qué cliente de su lista de Cobro es el comprobante (p_clave null = quitarlo)
create or replace function cobro_comprobante_cliente(p_id bigint, p_clave text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_clave text; v_nombre text; v_cart smallint;
begin
  if p_clave is not null then
    select x.clave, x.nombre, x.cartera_id into v_clave, v_nombre, v_cart from _cobro_claves_visibles() x where x.clave = p_clave;
    if v_clave is null then raise exception 'Ese cliente no está en su lista de Cobro'; end if;
  end if;
  update cobro_comprobantes set clave = v_clave, nombre = v_nombre, cartera_id = v_cart, asignado_por = auth.uid(), asignado_en = now()
   where id = p_id and estado = 'pendiente' and (_cobro_todo() or gestor_id = auth.uid());
  if not found then raise exception 'Ese comprobante ya no está pendiente o no es de su número de cobro'; end if;
  return jsonb_build_object('clave', v_clave, 'nombre', v_nombre, 'cartera_id', v_cart);
end $$;
revoke all on function cobro_comprobante_cliente(bigint, text) from public, anon;
grant execute on function cobro_comprobante_cliente(bigint, text) to authenticated;

-- Bandeja de cobro: los números de empleados salen con su nombre (los mismos del WhatsApp de créditos)
create or replace function cobro_wa_bandeja() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if not exists (select 1 from _wa_cobro_proys()) then raise exception 'Aún no tiene un número de WhatsApp de cobro asignado'; end if;
  with u as (
    select distinct on (m.proyecto, m.telefono) m.proyecto, m.telefono, m.autor, m.tipo, m.texto, m.enviado_en
      from wa_mensajes m where m.canal = 'cobro' and m.proyecto in (select _wa_cobro_proys()) and m.autor <> 'sistema'
     order by m.proyecto, m.telefono, m.enviado_en desc, m.id desc
  ), r as (select * from u order by enviado_en desc limit 500)
  select coalesce(jsonb_agg(jsonb_build_object(
      'proyecto', r.proyecto, 'tel', r.telefono, 'numero', n.numero,
      'gestor', (select p.nombre from wa_numeros x join perfiles p on p.id = x.gestor_id where x.proyecto = r.proyecto and x.activo limit 1),
      'autor', r.autor, 'tipo', r.tipo, 'texto', left(r.texto, 160), 'en', r.enviado_en,
      'nombre_wa', ch.nombre_wa, 'clave', cl.clave, 'nombre', cl.nombre,
      'empleado', (select e.nombre from wa_empleados e where e.tel8 = right(r.telefono, 8)),
      'cliente_en', (select max(enviado_en) from wa_mensajes y where y.canal = 'cobro' and y.proyecto = r.proyecto and y.telefono = r.telefono and y.autor = 'cliente'),
      'no_leidos', (select count(*) from wa_mensajes y where y.canal = 'cobro' and y.proyecto = r.proyecto and y.telefono = r.telefono
                     and y.autor = 'cliente' and y.enviado_en > coalesce(ch.leido_en, '-infinity')),
      'comprobantes', (select count(*) from cobro_comprobantes cc where cc.estado = 'pendiente' and cc.proyecto = r.proyecto and cc.telefono = r.telefono)
    ) order by r.enviado_en desc), '[]') into v
    from r left join wa_numeros n on n.proyecto = r.proyecto and n.activo and n.uso <> 'creditos'
           left join wa_cobro_chats ch on ch.proyecto = r.proyecto and ch.telefono = r.telefono
           left join lateral _wa_cobro_cliente(r.telefono) cl on true;
  return v;
end $$;
revoke all on function cobro_wa_bandeja() from public, anon;
grant execute on function cobro_wa_bandeja() to authenticated;
