-- (25-dic-2026, Somar) "te paso los números de cuenta oficiales que tiene la empresa para que en base al número se pueda
-- identificar de que banco es el pago, siempre las cuentas están a nombre de inversiones Chirinos"
-- Cuentas de Inversiones Chirinos S. de R.L. (cheques). El comprobante trae la cuenta que recibió: si coincide (completa o
-- por los últimos 4 dígitos), ese es el banco. Si trae una cuenta que no es de la empresa, queda un aviso en el comprobante.
alter table public.cj_cuentas add column if not exists numero_cuenta text;
-- Los números de cuenta se cargaron directo en la base (BAC, Ficohsa, Atlántida, Banpaís), no se guardan en el repositorio.

alter table public.cobro_comprobantes add column if not exists cuenta text;

-- Banco de la empresa al que pertenece una cuenta (null si no es de la empresa o no se puede saber)
create or replace function public._cuenta_empresa(p_cuenta text)
 returns text language sql stable security definer set search_path to 'public' as $$
  with d as (select regexp_replace(coalesce(p_cuenta, ''), '\D', '', 'g') c)
  select x.nombre from cj_cuentas x, d
   where x.activa and coalesce(x.numero_cuenta, '') <> '' and length(d.c) >= 4
     and (x.numero_cuenta = d.c or x.numero_cuenta like '%' || d.c or d.c like '%' || x.numero_cuenta
          or right(x.numero_cuenta, 4) = right(d.c, 4))
   order by (x.numero_cuenta = d.c) desc limit 1
$$;
revoke execute on function public._cuenta_empresa(text) from public, anon, authenticated;

drop function if exists public.wa_comprobante_registrar(text, text, text, date, numeric, text, text, text);
create function public.wa_comprobante_registrar(p_telefono text, p_proyecto text, p_banco text, p_fecha date, p_monto numeric,
  p_depositante text, p_referencia text, p_notas text, p_cuenta text default null)
 returns bigint language plpgsql security definer set search_path to 'public' as $function$
declare v_tel8 text := right(regexp_replace(coalesce(p_telefono, ''), '\D', '', 'g'), 8); m record;
  v_proy text; v_gestor uuid; v_clave text; v_nombre text; v_cart smallint; v_dup bigint; v_id bigint;
  v_cta text := nullif(regexp_replace(coalesce(p_cuenta, ''), '\D', '', 'g'), ''); v_banco_cta text; v_notas text := nullif(trim(p_notas), '');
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
  select q.clave, min(q.nombre), mode() within group (order by q.cartera_id) into v_clave, v_nombre, v_cart
    from cobro_q_actual q where q.clave in (select _cobro_claves_tel(v_tel8))
   group by q.clave order by count(*) desc limit 1;
  -- Banco por la cuenta que recibió (cuentas de la empresa en Caja y bancos)
  if v_cta is not null and length(v_cta) >= 4 then
    v_banco_cta := _cuenta_empresa(v_cta);
    if v_banco_cta is null then
      v_notas := concat_ws(' ', v_notas, 'La cuenta que recibió (terminada en ' || right(v_cta, 4) || ') no es de Inversiones Chirinos.');
    end if;
  end if;
  if nullif(trim(p_referencia), '') is not null then
    select id into v_dup from cobro_comprobantes
     where referencia = trim(p_referencia) and monto is not distinct from round(p_monto, 2) and estado <> 'descartado'
     order by id limit 1;
  end if;
  insert into cobro_comprobantes (mensaje_id, telefono, proyecto, gestor_id, clave, nombre, cartera_id, banco, fecha, monto,
                                  depositante, referencia, notas, duplicado_de, cuenta)
  values (m.id, coalesce(m.telefono, '504' || v_tel8), v_proy, v_gestor, v_clave, v_nombre, v_cart,
          coalesce(v_banco_cta, nullif(trim(p_banco), '')), p_fecha,
          case when p_monto > 0 then round(p_monto, 2) end, nullif(trim(p_depositante), ''), nullif(trim(p_referencia), ''),
          left(v_notas, 300), v_dup, v_cta)
  on conflict (mensaje_id) do nothing
  returning id into v_id;
  return v_id;
end $function$;
revoke execute on function public.wa_comprobante_registrar(text, text, text, date, numeric, text, text, text, text) from public, anon, authenticated;
grant execute on function public.wa_comprobante_registrar(text, text, text, date, numeric, text, text, text, text) to service_role;

create or replace function public.cobro_comprobantes_lista()
 returns jsonb language sql stable security definer set search_path to 'public' as $function$
  select coalesce(jsonb_agg(x order by x.pend desc, x.recibido desc), '[]') from (
    select c.id, c.mensaje_id, c.clave, c.nombre, c.cartera_id, c.banco, c.fecha, c.monto, c.depositante, c.referencia, c.notas,
           c.duplicado_de, c.estado, c.motivo, c.cerrado_en, p.nombre cerrado_nombre, c.gestor_id, c.cuenta,
           right(c.telefono, 8) tel, m.media_path, m.media_mime, coalesce(m.enviado_en, c.creado_en) recibido, c.estado = 'pendiente' pend
      from cobro_comprobantes c left join wa_mensajes m on m.id = c.mensaje_id left join perfiles p on p.id = c.cerrado_por
     where (_cobro_todo() or c.gestor_id = auth.uid())
       and (c.estado = 'pendiente' or c.cerrado_en > now() - interval '7 days')
     limit 300) x
$function$;
