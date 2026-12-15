-- Los chats de quienes ya son clientes pasan directo a la asesora, sin el filtro de la asistente (pedido de Somar 15-dic-2026).
-- Cliente = el número está en clientes.telefono o telefono2 (últimos 8 dígitos), igual que la etiqueta «Cliente» de la bandeja.
-- Asesora: la de la última solicitud de ese cliente (por identidad) si está activa, es asesor y ve WhatsApp;
-- si no, la asesora activa con WhatsApp que tiene menos chats a su nombre.
-- No aplica a números de empleados, ni a chats que ya tiene un asesor o el admin, ni a los marcados No aplica.

create or replace function private.wa_asesora_para(p_tel text, out asesora uuid, out cliente text)
language plpgsql stable security definer set search_path = public as $$
declare t8 text := right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8); v_dni text;
begin
  if length(t8) <> 8 then return; end if;
  select c.nombre, c.dni into cliente, v_dni from clientes c
   where right(regexp_replace(coalesce(c.telefono, ''), '\D', '', 'g'), 8) = t8
      or right(regexp_replace(coalesce(c.telefono2, ''), '\D', '', 'g'), 8) = t8
   order by (right(regexp_replace(coalesce(c.telefono, ''), '\D', '', 'g'), 8) = t8) desc, c.id desc limit 1;
  if cliente is null then return; end if;
  if nullif(v_dni, '') is not null then
    select s.asesor_id into asesora from solicitudes s join perfiles p on p.id = s.asesor_id
     where regexp_replace(coalesce(s.dni, ''), '\D', '', 'g') = regexp_replace(v_dni, '\D', '', 'g')
       and p.activo and p.ver_whatsapp and p.rol = 'asesor'
     order by s.creado_en desc limit 1;
  end if;
  if asesora is null then
    select p.id into asesora from perfiles p where p.activo and p.ver_whatsapp and p.rol = 'asesor'
     order by (select count(*) from wa_conversaciones w where w.atendido_por = p.id and w.etapa = 'asesora'), p.nombre limit 1;
  end if;
end $$;

-- Devuelve true si pasó el chat a la asesora. p_avisar = mandarle el aviso push.
create or replace function private.wa_auto_asesora(p_tel text, p_avisar boolean) returns boolean
language plpgsql security definer set search_path = public as $$
declare c wa_conversaciones; a record;
begin
  if private.wa_es_empleado(p_tel) then return false; end if;
  select * into c from wa_conversaciones where telefono = p_tel;
  if c.telefono is null or coalesce(c.etapa, 'filtro') <> 'filtro' then return false; end if;
  if c.atendido_por is not null and coalesce((select rol from perfiles where id = c.atendido_por), '') <> 'asistente' then return false; end if;
  select * into a from private.wa_asesora_para(p_tel);
  if a.asesora is null then return false; end if;
  update wa_conversaciones set etapa = 'asesora', atendido_por = a.asesora, atendido_en = now(), pasado_por = null, pasado_en = now(),
         no_aplica_motivo = null, nombre_cliente = coalesce(nullif(trim(nombre_cliente), ''), a.cliente)
   where telefono = p_tel;
  if p_avisar then
    perform private.push_directo(array[a.asesora], 'Cliente de WhatsApp: ' || coalesce(a.cliente, p_tel),
      'Ya es cliente: el chat le llegó directo, sin pasar por la asistente.', null, 'wa-pasar-' || p_tel);
  end if;
  return true;
end $$;

-- Mensaje del cliente: además de lo de antes, si ya es cliente el chat pasa directo a la asesora
create or replace function private.wa_caso_mensaje() returns trigger
language plpgsql security definer set search_path = public as $$
declare v bigint; k wa_casos; et text; n int; auto boolean := private.wa_seg_auto();
begin
  if new.autor = 'cliente' then
    v := private.wa_caso_de(new.telefono, new.enviado_en, true);
    if v is not null then
      update wa_casos set ultimo_cliente_en = greatest(coalesce(ultimo_cliente_en, new.enviado_en), new.enviado_en),
             seg_en = case when seg_manual then seg_en end, seg_n = case when seg_manual then seg_n else 0 end,
             seg_cierre_en = null, seg_hecho_en = case when seg_manual then seg_hecho_en end
       where id = v;
    end if;
    update wa_conversaciones set etapa = 'filtro', no_aplica_motivo = null, pasado_por = null, pasado_en = null
     where telefono = new.telefono and etapa = 'cerrado';
    begin perform private.wa_auto_asesora(new.telefono, true); exception when others then raise warning 'wa_auto_asesora: %', sqlerrm; end;
    return null;
  end if;
  v := private.wa_caso_de(new.telefono, new.enviado_en, false);
  if v is null then return null; end if;
  update wa_casos set
    primera_resp_en = coalesce(primera_resp_en, new.enviado_en),
    primera_resp_autor = coalesce(primera_resp_autor, new.autor),
    primera_resp_por = case when primera_resp_en is null then new.enviado_por else primera_resp_por end,
    humano_primera_en = case when new.autor = 'asesor' then coalesce(humano_primera_en, new.enviado_en) else humano_primera_en end,
    humano_primera_por = case when new.autor = 'asesor' and humano_primera_en is null then new.enviado_por else humano_primera_por end,
    asesor_resp_en = case when new.autor = 'asesor' and revisado_en is not null and asesor_resp_en is null and new.enviado_por = asesor_id
                          and new.enviado_en >= revisado_en then new.enviado_en else asesor_resp_en end
  where id = v and new.enviado_en >= inicio;
  select etapa into et from wa_conversaciones where telefono = new.telefono;
  if coalesce(et, 'filtro') <> 'filtro' then return null; end if;
  select * into k from wa_casos where id = v;
  if k.cerrado_en is not null then return null; end if;
  if new.autor = 'asesor' and k.seg_en is not null and k.seg_en <= new.enviado_en + interval '30 minutes' then
    n := k.seg_n + 1;
    if auto then
      update wa_casos set seg_n = n, seg_hecho_en = new.enviado_en, seg_manual = false, seg_nota = null, seg_por = new.enviado_por,
             seg_en = case when n < 2 then private.wa_dia_sig(new.enviado_en) end,
             seg_cierre_en = case when n >= 2 then private.wa_habil_mas(new.enviado_en, 8 * 3600) end
       where id = v;
    else
      update wa_casos set seg_n = n, seg_hecho_en = new.enviado_en, seg_manual = false, seg_nota = null, seg_por = new.enviado_por,
             seg_en = null, seg_cierre_en = null
       where id = v;
    end if;
  elsif auto and k.seg_en is null and k.seg_n = 0 and k.seg_cierre_en is null then
    update wa_casos set seg_en = private.wa_habil_mas(new.enviado_en, 2 * 3600) where id = v;
  end if;
  return null;
end $$;

-- Los chats de clientes que ya estaban en el filtro de la asistente pasan ahora; un solo aviso por asesora
do $$
declare r record; n int := 0; ases uuid[] := '{}';
begin
  for r in select telefono from wa_conversaciones where coalesce(etapa, 'filtro') = 'filtro' order by ultimo_en loop
    if private.wa_auto_asesora(r.telefono, false) then
      n := n + 1;
      ases := array_append(ases, (select atendido_por from wa_conversaciones where telefono = r.telefono));
    end if;
  end loop;
  for r in select a, count(*) c from unnest(ases) a group by a loop
    perform private.push_directo(array[r.a], r.c || case when r.c = 1 then ' cliente de WhatsApp le pasó directo' else ' clientes de WhatsApp le pasaron directo' end,
      'Ya son clientes: sus chats le llegan directo, sin pasar por la asistente. Véalos en WhatsApp, en «Míos».', null, 'wa-pasar-lote');
  end loop;
  raise notice 'chats de clientes pasados a la asesora: %', n;
end $$;
