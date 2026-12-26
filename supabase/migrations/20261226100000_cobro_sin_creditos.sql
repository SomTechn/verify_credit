-- (25-dic-2026, Somar: "esta mezclado el whatsapp de credito en cobros ... no deberia volver a pasar")
-- La Gestión de cobro nunca lee ni manda por el WhatsApp de crédito. Antes, el admin usaba el número "admin" (el de pruebas,
-- mismo proyecto que el bot de crédito) y el chat de cobro le mostraba la conversación de crédito del cliente.
-- Ahora: solo números con uso = 'cobro'. El admin sin número propio ve los chats de todos los números de cobro y manda
-- desde el número del gestor de la cartera del cliente.

-- Número de cobro del usuario: el suyo (uso cobro); el admin sin número ve los números de cobro activos
create or replace function public.cobro_wa_numero()
 returns text language sql stable security definer set search_path to 'public' as $$
  select coalesce(
    (select numero from wa_numeros where activo and uso = 'cobro' and gestor_id = auth.uid() and _wa_canal(proyecto) = 'cobro' limit 1),
    (select string_agg(coalesce(n.numero, 'sin número'), ', ' order by n.id) from wa_numeros n
      join perfiles p on p.id = auth.uid() and p.activo and p.rol = 'admin'
     where n.activo and n.uso = 'cobro' and _wa_canal(n.proyecto) = 'cobro'))
$$;

-- Proyecto propio de cobro del usuario (null = admin sin número: todos los de cobro)
create or replace function public.cobro_wa_proyecto()
 returns text language sql stable security definer set search_path to 'public' as $$
  select proyecto from wa_numeros where activo and uso = 'cobro' and gestor_id = auth.uid() and _wa_canal(proyecto) = 'cobro' limit 1
$$;

-- Proyecto desde el que sale un mensaje de cobro a ese cliente: el número propio; si es admin sin número,
-- el número del gestor que tiene la cartera del cliente. Nunca el de crédito.
create or replace function public.cobro_wa_proyecto_envio(p_clave text)
 returns text language sql stable security definer set search_path to 'public' as $$
  select coalesce(cobro_wa_proyecto(),
    (select n.proyecto from wa_numeros n join perfiles g on g.id = n.gestor_id and g.activo
      where n.activo and n.uso = 'cobro' and _wa_canal(n.proyecto) = 'cobro'
        and exists (select 1 from perfiles p where p.id = auth.uid() and p.activo and p.rol = 'admin')
        and _cobro_cartera_cliente(p_clave) = any(coalesce(g.carteras, '{}'))
      order by n.id limit 1))
$$;
grant execute on function public.cobro_wa_proyecto_envio(text) to authenticated;

-- Chat de cobro en la vista del cliente: solo mensajes del canal cobro
create or replace function public.cobro_wa_chat(p_clave text, p_tel text default null)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare v_tels text[]; v_tel text; v_foto text; v_proy text := cobro_wa_proyecto(); v_telefono text; v_proys text[];
begin
  if cobro_wa_numero() is null then raise exception 'Aún no tiene un número de WhatsApp de cobro asignado'; end if;
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  v_proys := case when v_proy is not null then array[v_proy] else array(select _wa_cobro_proys()) end;
  select array_agg(tel) into v_tels from _cobro_tels(p_clave);
  v_tel := right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8);
  if v_tel = '' or not v_tel = any(coalesce(v_tels, '{}')) then
    select right(m.telefono, 8) into v_tel from wa_mensajes m
     where m.canal = 'cobro' and m.proyecto = any(v_proys) and right(m.telefono, 8) = any(coalesce(v_tels, '{}'))
     order by m.enviado_en desc limit 1;
    v_tel := coalesce(v_tel, v_tels[1]);
  end if;
  select m.telefono into v_telefono from wa_mensajes m
   where m.canal = 'cobro' and m.proyecto = any(v_proys) and right(m.telefono, 8) = v_tel order by m.enviado_en desc limit 1;
  select foto_path into v_foto from clientes
   where foto_path is not null and coalesce(nullif(trim(cod_yit), ''), _rf_key(nombre)) = p_clave limit 1;
  return jsonb_build_object(
    'tel', v_tel, 'tels', coalesce(to_jsonb(v_tels), '[]'), 'foto', v_foto, 'propio', true, 'numero', cobro_wa_numero(),
    'telefono', coalesce(v_telefono, case when v_tel is not null then '504' || v_tel end),
    'atendido_por', null, 'atendido_nombre', null, 'nombre_wa', null,
    'msjs', coalesce((select jsonb_agg(m order by m.enviado_en, m.id) from (
        select id, autor, tipo, texto, media_path, media_mime, media_estado, enviado_en, enviado_por
          from wa_mensajes
         where right(telefono, 8) = v_tel and canal = 'cobro' and proyecto = any(v_proys)
         order by enviado_en desc, id desc limit 200) m), '[]'));
end $function$;
