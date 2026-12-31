-- 29-dic-2026 (Somar: que no vuelva a pasar la caída): bandeja de WhatsApp de cobro y Pagos por postear sin buscar el
-- cliente chat por chat. Mismo resultado (comparado con las funciones anteriores para gestor y admin); gestor 854 ms -> 51 ms.

create or replace function public._wa_cobro_clientes(p_tels text[])
returns table(telefono text, clave text, nombre text)
language plpgsql stable security definer set search_path = public as $f$
-- 29-dic-2026: igual que _wa_cobro_cliente pero para muchos teléfonos a la vez (los permisos se calculan una sola vez).
declare v_todo boolean := _cobro_todo(); v_ges boolean := _soy_gestor(); v_mis smallint[] := _mis_carteras(); v_pres boolean := _soy_presencial();
begin
  return query
  with t as (select distinct x tel from unnest(p_tels) x where x is not null),
  tk as (select t.tel, k from t cross join lateral _cobro_claves_tel(t.tel) k where k is not null),
  ks as (select distinct tk.k from tk),
  ok as (select ks.k from ks where v_todo
           or (v_ges and _cobro_cartera_cliente(ks.k) = any(v_mis))
           or (v_pres and exists (select 1 from cobro_visitas v where v.clave = ks.k and v.gestor_id = auth.uid()
                                   and (v.estado = 'pendiente' or v.cerrada_en > now() - interval '14 days')))),
  pick as (select distinct on (tk.tel) tk.tel, tk.k from tk join ok on ok.k = tk.k order by tk.tel, tk.k)
  select pick.tel, pick.k, (select c.nombre from clientes c where coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) = pick.k limit 1) from pick;
end $f$;
revoke all on function public._wa_cobro_clientes(text[]) from public, anon;
grant execute on function public._wa_cobro_clientes(text[]) to authenticated, service_role;

create or replace function public.cobro_wa_bandeja()
 returns jsonb language plpgsql stable security definer set search_path to 'public'
as $function$
declare v jsonb;
begin
  if not exists (select 1 from _wa_cobro_proys()) then raise exception 'Aún no tiene un número de WhatsApp de cobro asignado'; end if;
  -- 29-dic-2026: el cliente de cada teléfono se busca de una vez para toda la lista (_wa_cobro_clientes), no chat por chat.
  with u as (
    select distinct on (m.proyecto, m.telefono) m.proyecto, m.telefono, m.autor, m.tipo, m.texto, m.enviado_en
      from wa_mensajes m where m.canal = 'cobro' and m.proyecto in (select _wa_cobro_proys()) and m.autor <> 'sistema'
     order by m.proyecto, m.telefono, m.enviado_en desc, m.id desc
  ), r as materialized (select * from u order by enviado_en desc limit 500),
  cls as materialized (select * from _wa_cobro_clientes(array(select distinct r.telefono from r)))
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
           left join cls cl on cl.telefono = r.telefono;
  return v;
end $function$;

create or replace function public.cobro_comprobantes_lista()
 returns jsonb language sql stable security definer set search_path to 'public'
as $function$
  -- 29-dic-2026: el cliente de cada teléfono se busca de una vez para toda la lista (_wa_cobro_clientes), no fila por fila.
  with c as materialized (
    select c.* from cobro_comprobantes c
     where (_cobro_todo() or c.gestor_id = auth.uid())
       and (c.estado = 'pendiente' or c.cerrado_en > now() - interval '7 days')
     limit 300
  ), cls as materialized (select * from _wa_cobro_clientes(array(select distinct c.telefono from c)))
  select coalesce(jsonb_agg(x order by x.pend desc, x.recibido desc), '[]') from (
    select c.id, c.mensaje_id, coalesce(c.clave, t.clave) clave, coalesce(c.nombre, t.nombre) nombre, coalesce(c.cartera_id, t.cartera_id) cartera_id,
           c.banco, c.fecha, c.monto, c.depositante, c.referencia, c.notas,
           c.duplicado_de, c.estado, c.motivo, c.cerrado_en, p.nombre cerrado_nombre, c.gestor_id, c.cuenta,
           right(c.telefono, 8) tel, m.media_path, m.media_mime, coalesce(m.enviado_en, c.creado_en) recibido, c.estado = 'pendiente' pend,
           e.nombre empleado,
           case when e.tel8 is not null then 'empleado' when exists (select 1 from _cobro_claves_tel(c.telefono)) then 'cliente' else 'otro' end remitente,
           case when e.tel8 is null then cl.nombre end remitente_nombre,
           c.asignado_en, pa.nombre asignado_nombre
      from c left join wa_mensajes m on m.id = c.mensaje_id left join perfiles p on p.id = c.cerrado_por
           left join perfiles pa on pa.id = c.asignado_por
           left join wa_empleados e on e.tel8 = right(c.telefono, 8)
           left join cls cl on cl.telefono = c.telefono
           left join lateral (
             select q.clave, min(q.nombre) nombre, mode() within group (order by q.cartera_id) cartera_id
               from cobro_q_actual q
              where c.clave is null and e.tel8 is null and c.asignado_en is null and q.clave in (select _cobro_claves_tel(c.telefono))
              group by q.clave order by count(*) desc limit 1) t on true) x
$function$;
