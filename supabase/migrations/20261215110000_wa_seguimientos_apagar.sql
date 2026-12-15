-- Seguimientos automáticos desactivados por ahora (pedido de Somar 15-dic-2026).
-- Interruptor: bot_config.seg_auto = 'no' (apagado) / 'si' (encendido). Con 'no':
--   * no se programan solos el seguimiento 1 ni el 2, ni el cierre solo como «Sin respuesta»;
--   * el seguimiento programado a mano sigue funcionando: al escribirle al cliente queda hecho y no se programa otro.
insert into public.bot_config (clave, valor) values ('seg_auto', 'no')
  on conflict (clave) do update set valor = excluded.valor;

create or replace function private.wa_seg_auto() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select valor from bot_config where clave = 'seg_auto'), 'si') <> 'no';
$$;

-- Para la app (textos del panel)
create or replace function public.wa_seg_auto_activo() returns boolean
language sql stable security definer set search_path = public as $$
  select case when puede_ver_whatsapp() then private.wa_seg_auto() else false end;
$$;
revoke all on function public.wa_seg_auto_activo() from public, anon;
grant execute on function public.wa_seg_auto_activo() to authenticated;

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
      -- Sin automáticos: el seguimiento queda hecho y no se programa otro
      update wa_casos set seg_n = n, seg_hecho_en = new.enviado_en, seg_manual = false, seg_nota = null, seg_por = new.enviado_por,
             seg_en = null, seg_cierre_en = null
       where id = v;
    end if;
  elsif auto and k.seg_en is null and k.seg_n = 0 and k.seg_cierre_en is null then
    update wa_casos set seg_en = private.wa_habil_mas(new.enviado_en, 2 * 3600) where id = v;
  end if;
  return null;
end $$;

create or replace function private.wa_seguimientos_tick() returns void
language plpgsql security definer set search_path = public as $$
declare k record;
begin
  if not private.wa_seg_auto() then return; end if;
  for k in select c.id, c.telefono from wa_casos c join wa_conversaciones w on w.telefono = c.telefono
            where c.cerrado_en is null and c.seg_cierre_en is not null and c.seg_cierre_en <= now() and c.seg_n >= 2
              and coalesce(w.etapa, 'filtro') = 'filtro'
              and (c.ultimo_cliente_en is null or c.ultimo_cliente_en < c.seg_hecho_en) loop
    update wa_casos set tip_resultado = 'sin_respuesta', tip_motivo = coalesce(tip_motivo, 'credito'),
           tip_submotivo = coalesce(tip_submotivo, 'nuevo_ingreso'), tip_en = now(), tip_nota = 'Cerrado solo: no contestó los 2 seguimientos'
     where id = k.id;
    update wa_conversaciones set etapa = 'cerrado', no_aplica_motivo = 'Sin respuesta: no contestó los 2 seguimientos',
           pasado_por = null, pasado_en = now() where telefono = k.telefono;
  end loop;
end $$;

-- Se quitan los seguimientos automáticos que ya estaban programados (los de a mano se quedan)
update public.wa_casos set seg_en = null, seg_n = 0, seg_cierre_en = null, seg_hecho_en = null
 where cerrado_en is null and not coalesce(seg_manual, false) and (seg_en is not null or seg_cierre_en is not null);
