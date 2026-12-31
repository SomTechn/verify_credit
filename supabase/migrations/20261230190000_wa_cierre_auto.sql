-- Cierre automático de chats de WhatsApp de créditos (pedido de Somar 30-dic):
-- un chat abierto (filtro o con asesora, cualquier tipo de gestión) que pasa de 120 horas
-- sin movimiento se cierra solo. Movimiento = último mensaje del cliente, asesor o bot,
-- o el último pase del chat (lo que sea más reciente). Los chats de empleados no se tocan.
-- Si el cliente vuelve a escribir, el chat se reabre solo como cualquier chat cerrado.
-- Horas en bot_config clave 'cierre_auto_horas' (0 = apagado; sin fila = 120).
-- Cada cierre queda en private.wa_cierre_auto para poder deshacerlo.

create table if not exists private.wa_cierre_auto (
  id          bigserial primary key,
  telefono    text not null,
  cerrado_en  timestamptz not null default now(),
  etapa_antes text,
  ultimo_en   timestamptz,
  conv        jsonb,
  caso_id     bigint,
  caso        jsonb,
  deshecho_en timestamptz
);
create index if not exists wa_cierre_auto_tel_idx on private.wa_cierre_auto (telefono);
revoke all on private.wa_cierre_auto from public, anon, authenticated;

-- Disparador de etapa: en el cierre automático no pisa un caso ya cerrado (por ejemplo, ya
-- convertido en solicitud) ni la revisión de la asistente; al deshacer no toca el caso.
create or replace function private.wa_caso_etapa()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v bigint; modo text := coalesce(current_setting('wa.cierre_auto', true), '');
begin
  if modo = 'deshacer' then return null; end if;
  if new.etapa is not distinct from old.etapa and new.pasado_en is not distinct from old.pasado_en then return null; end if;
  select id into v from wa_casos where telefono = new.telefono order by (cerrado_en is null) desc, inicio desc limit 1;
  if v is null then return null; end if;
  if new.etapa = 'asesora' then
    update wa_casos set revisado_en = coalesce(new.pasado_en, now()), revisado_por = new.pasado_por, resultado = 'asesora', motivo = null,
           asesor_id = new.atendido_por, asesor_resp_en = null, cerrado_en = case when cierre in ('no_aplica','cerrado') then null else cerrado_en end,
           cierre = case when cierre in ('no_aplica','cerrado') then null else cierre end,
           tip_resultado = 'asesor', tip_perdida = null, seg_en = null, seg_cierre_en = null, seg_manual = false
     where id = v;
  elsif new.etapa = 'no_aplica' then
    update wa_casos set revisado_en = coalesce(new.pasado_en, now()), revisado_por = new.pasado_por, resultado = 'no_aplica',
           motivo = new.no_aplica_motivo, cerrado_en = coalesce(new.pasado_en, now()), cierre = 'no_aplica',
           tip_resultado = coalesce(tip_resultado, 'no_califica'), seg_en = null, seg_cierre_en = null, seg_manual = false where id = v;
  elsif new.etapa = 'cerrado' and modo = '1' then
    update wa_casos set resultado = 'cerrado', motivo = new.no_aplica_motivo, cerrado_en = coalesce(new.pasado_en, now()), cierre = 'cerrado',
           seg_en = null, seg_cierre_en = null, seg_manual = false
     where id = v and cerrado_en is null;
  elsif new.etapa = 'cerrado' then
    update wa_casos set revisado_en = coalesce(new.pasado_en, now()), revisado_por = new.pasado_por, resultado = 'cerrado',
           motivo = new.no_aplica_motivo, cerrado_en = coalesce(new.pasado_en, now()), cierre = 'cerrado',
           seg_en = null, seg_cierre_en = null, seg_manual = false where id = v;
  elsif new.etapa = 'filtro' and old.etapa in ('asesora','no_aplica','cerrado') then
    update wa_casos set revisado_en = null, revisado_por = null, resultado = null, motivo = null, asesor_id = null, asesor_resp_en = null,
           cerrado_en = case when cierre = 'solicitud' then cerrado_en else null end, cierre = case when cierre = 'solicitud' then cierre else null end,
           tip_resultado = null, tip_perdida = null, tip_nota = null, seg_n = 0
     where id = v;
  end if;
  return null;
end $function$;

create or replace function private.wa_cierre_auto_horas() returns int
 language sql stable security definer set search_path to 'public'
as $$
  select coalesce((select case when valor ~ '^\s*\d+\s*$' then trim(valor)::int end from bot_config where clave = 'cierre_auto_horas'), 120);
$$;

create or replace function private.wa_cierre_auto_tick(p_max int default 500) returns int
 language plpgsql security definer set search_path to 'public'
as $$
declare h int := private.wa_cierre_auto_horas(); n int := 0; r record; mot text;
begin
  if h <= 0 then return 0; end if;
  mot := 'Sin movimiento: ' || h || ' horas sin mensajes';
  perform set_config('wa.cierre_auto', '1', true);
  for r in select w.telefono, w.etapa, w.ultimo_en, w.pasado_en, w.pasado_por, w.no_aplica_motivo
             from wa_conversaciones w
            where coalesce(w.etapa, 'filtro') in ('filtro', 'asesora')
              and greatest(w.ultimo_en, w.pasado_en, w.creado_en) < now() - make_interval(hours => h)
              and not private.wa_es_empleado(w.telefono)
            order by w.ultimo_en nulls first
            limit p_max
  loop
    insert into private.wa_cierre_auto (telefono, etapa_antes, ultimo_en, conv, caso_id, caso)
    select r.telefono, r.etapa, r.ultimo_en,
           jsonb_build_object('pasado_en', r.pasado_en, 'pasado_por', r.pasado_por, 'no_aplica_motivo', r.no_aplica_motivo),
           k.id, to_jsonb(k)
      from (select 1) x
      left join lateral (select * from wa_casos c where c.telefono = r.telefono order by (c.cerrado_en is null) desc, c.inicio desc limit 1) k on true;
    update wa_conversaciones set etapa = 'cerrado', no_aplica_motivo = mot, pasado_por = null, pasado_en = now()
     where telefono = r.telefono;
    n := n + 1;
  end loop;
  perform set_config('wa.cierre_auto', '', true);
  return n;
end $$;

-- Deshacer: reabre los chats cerrados solos desde p_desde que siguen cerrados por esto
-- (si el cliente ya volvió a escribir, no se tocan) y deja su caso como estaba.
create or replace function private.wa_cierre_auto_deshacer(p_desde timestamptz) returns int
 language plpgsql security definer set search_path to 'public'
as $$
declare l record; n int := 0;
begin
  perform set_config('wa.cierre_auto', 'deshacer', true);
  for l in select a.* from private.wa_cierre_auto a
            where a.cerrado_en >= p_desde and a.deshecho_en is null
              and exists (select 1 from wa_conversaciones w where w.telefono = a.telefono
                           and w.etapa = 'cerrado' and w.no_aplica_motivo like 'Sin movimiento:%')
            order by a.id desc
  loop
    update wa_conversaciones set etapa = l.etapa_antes,
           no_aplica_motivo = l.conv->>'no_aplica_motivo',
           pasado_en = (l.conv->>'pasado_en')::timestamptz,
           pasado_por = (l.conv->>'pasado_por')::uuid
     where telefono = l.telefono;
    if l.caso_id is not null then
      update wa_casos k set cierre = s.cierre, resultado = s.resultado, motivo = s.motivo, cerrado_en = s.cerrado_en,
             seg_en = s.seg_en, seg_cierre_en = s.seg_cierre_en, seg_manual = s.seg_manual
        from jsonb_populate_record(null::wa_casos, l.caso) s
       where k.id = l.caso_id;
    end if;
    update private.wa_cierre_auto set deshecho_en = now() where id = l.id;
    n := n + 1;
  end loop;
  perform set_config('wa.cierre_auto', '', true);
  return n;
end $$;

revoke all on function private.wa_cierre_auto_tick(int), private.wa_cierre_auto_deshacer(timestamptz), private.wa_cierre_auto_horas()
  from public, anon, authenticated;

-- Cada hora al minuto 10, menos 11:10 a 13:10 hora de Honduras (17-19 UTC), que es la hora pico.
select cron.unschedule('wa_cierre_auto') where exists (select 1 from cron.job where jobname = 'wa_cierre_auto');
select cron.schedule('wa_cierre_auto', '10 0-16,20-23 * * *', 'select private.wa_cierre_auto_tick()');
