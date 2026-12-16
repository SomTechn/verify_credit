-- Seguimiento con cierre a las 24 horas (pedido de Somar 16-dic-2026)
-- Sin envío automático: el seguimiento solo se marca en la conversación (2 horas hábiles después de nuestro mensaje,
-- antes de que se cumplan las 24 h). Si el cliente no vuelve a escribir en 24 horas desde nuestro primer mensaje sin
-- respuesta, el caso se cierra solo como «Sin respuesta». Los mensajes que mandamos después no alargan el plazo.
-- Un seguimiento programado a mano detiene el cierre hasta que se escriba ese seguimiento (desde ahí corren 24 h).

create or replace function private.wa_caso_mensaje() returns trigger
language plpgsql security definer set search_path = public as $$
declare v bigint; k wa_casos; et text; auto boolean := private.wa_seg_auto();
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
    -- se escribió el seguimiento: queda hecho; el plazo de 24 h sigue (o empieza, si era uno programado a mano)
    update wa_casos set seg_n = k.seg_n + 1, seg_hecho_en = new.enviado_en, seg_manual = false, seg_nota = null, seg_por = new.enviado_por,
           seg_en = null,
           seg_cierre_en = case when auto then coalesce(k.seg_cierre_en, new.enviado_en + interval '24 hours') end
     where id = v;
  elsif auto and k.seg_cierre_en is null and not (k.seg_manual and k.seg_en is not null) then
    -- primer mensaje nuestro sin respuesta: marca de seguimiento y cierre a las 24 h
    update wa_casos set seg_cierre_en = new.enviado_en + interval '24 hours',
           seg_en = case when k.seg_n = 0 then least(private.wa_habil_mas(new.enviado_en, 2 * 3600), new.enviado_en + interval '22 hours') end
     where id = v;
  end if;
  return null;
end $$;

create or replace function private.wa_seguimientos_tick() returns void
language plpgsql security definer set search_path = public as $$
declare k record;
begin
  if not private.wa_seg_auto() then return; end if;
  for k in select c.id, c.telefono from wa_casos c join wa_conversaciones w on w.telefono = c.telefono
            where c.cerrado_en is null and c.seg_cierre_en is not null and c.seg_cierre_en <= now()
              and not (c.seg_manual and c.seg_en is not null)
              and coalesce(w.etapa, 'filtro') = 'filtro'
              and (c.ultimo_cliente_en is null or c.ultimo_cliente_en < c.seg_cierre_en - interval '24 hours') loop
    update wa_casos set tip_resultado = 'sin_respuesta', tip_motivo = coalesce(tip_motivo, 'credito'),
           tip_submotivo = coalesce(tip_submotivo, 'nuevo_ingreso'), tip_en = now(), tip_nota = 'Cerrado solo: no contestó en 24 horas'
     where id = k.id;
    update wa_conversaciones set etapa = 'cerrado', no_aplica_motivo = 'Sin respuesta: no contestó en 24 horas',
           pasado_por = null, pasado_en = now() where telefono = k.telefono;
  end loop;
end $$;

-- Chats abiertos que esperan respuesta: plazo desde nuestro primer mensaje sin respuesta;
-- los que ya pasaron las 24 h reciben 24 h a partir de hoy para no cerrarlos de golpe.
with base as (
  select c.id,
    (select min(m.enviado_en) from wa_mensajes m where m.telefono = c.telefono and m.autor <> 'cliente'
       and m.enviado_en > coalesce((select max(m2.enviado_en) from wa_mensajes m2 where m2.telefono = c.telefono and m2.autor = 'cliente'), '-infinity')) prim
    from wa_casos c join wa_conversaciones w on w.telefono = c.telefono
   where c.cerrado_en is null and coalesce(w.etapa, 'filtro') = 'filtro' and c.seg_cierre_en is null
     and not (coalesce(c.seg_manual, false) and c.seg_en is not null))
update wa_casos c set
  seg_cierre_en = case when b.prim + interval '24 hours' > now() + interval '1 hour' then b.prim + interval '24 hours' else now() + interval '24 hours' end,
  seg_en = case when coalesce(c.seg_n, 0) = 0 and b.prim + interval '22 hours' > now()
                then least(private.wa_habil_mas(b.prim, 2 * 3600), b.prim + interval '22 hours') else c.seg_en end
  from base b where b.id = c.id and b.prim is not null;

update bot_config set valor = 'si' where clave = 'seg_auto';
