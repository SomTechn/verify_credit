-- Revisión del bot (pedido de Somar 30-dic-2026): ver lo que el bot de WhatsApp de crédito negó o pasó a la asesora,
-- para que la asistente lo revise al día siguiente y marque «Correcto» o «Reabrir».
-- El bot (BuilderBot, flujos Rechazo …, Pasar con asesor, Expediente completo, Refinanciamiento, Pasar a cobro) no guarda
-- su decisión en la base: se reconoce por el texto fijo de cada flujo. Los mensajes que una persona manda desde el CRM de
-- BuilderBot también llegan con autor 'bot', pero su evento trae data.origin = 'CRM_AGENT'; los del bot traen data.ref.
-- Solo se calcula al abrir la pantalla (una consulta); no agrega tiempo real ni procesos a la base.

-- Regla del bot según el texto del mensaje (null si no es una decisión)
create or replace function private.wa_bot_regla(p_texto text) returns text
language sql immutable set search_path = public as $$
  select case
    when p_texto ilike '%sus ingresos actuales aún no cumplen%' then 'ingreso'
    when p_texto ilike '%la zona o colonia donde usted reside%' then 'zona'
    when p_texto ilike '%créditos para el rubro de trabajo%' then 'rubro'
    when p_texto ilike '%créditos a comerciantes individuales%' then 'comerciante'
    when p_texto ilike '%no cumple con uno de nuestros requisitos%' then 'efectivo'
    when p_texto ilike '%le paso su conversación a un asesor%' then 'asesor'
    when p_texto ilike '%ya recibimos sus datos y documentos%' then 'expediente'
    when p_texto ilike '%ya registramos su solicitud de refinanciamiento%' then 'refi'
    when p_texto ilike '%su gestor de cobro le atiende%' then 'cobro'
  end
$$;

-- Para leer rápido solo los mensajes del bot por fecha
create index if not exists wa_mensajes_bot_idx on public.wa_mensajes (enviado_en) where autor = 'bot';

-- Marcas de la revisión (una por decisión del bot)
create table if not exists public.wa_bot_revision (
  mensaje_id bigint primary key references public.wa_mensajes(id) on delete cascade,
  telefono text not null,
  regla text not null,
  marca text not null check (marca in ('correcto','reabrir')),
  por uuid default auth.uid(),
  en timestamptz not null default now()
);
alter table public.wa_bot_revision enable row level security;
revoke all on public.wa_bot_revision from anon, authenticated;

-- Decisiones del bot en el período (fechas en hora de Honduras), con lo que dijo el cliente antes y cómo está el chat ahora
create or replace function public.wa_bot_revision(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  a timestamptz := p_desde::timestamp at time zone 'America/Tegucigalpa';
  b timestamptz := (p_hasta + 1)::timestamp at time zone 'America/Tegucigalpa';
  r jsonb;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 92 then raise exception 'Período no válido'; end if;
  with d as (
    select m.id, m.telefono, m.enviado_en, private.wa_bot_regla(m.texto) regla
      from wa_mensajes m join wa_eventos e on e.id = m.evento_id
     where m.autor = 'bot' and m.canal = 'creditos' and m.enviado_en >= a and m.enviado_en < b
       and private.wa_bot_regla(m.texto) is not null
       and (e.payload -> 'data') ? 'ref' and e.payload -> 'data' ->> 'origin' is null
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', d.id, 'tel', d.telefono, 'en', d.enviado_en, 'r', d.regla,
      'nom', coalesce(nullif(trim(c.nombre_cliente), ''), nullif(trim(c.nombre), '')),
      'et', c.etapa, 'at', c.atendido_por, 'mot', c.no_aplica_motivo,
      'dijo', (select jsonb_agg(x.t order by x.en) from (
                 select left(m2.texto, 300) t, m2.enviado_en en from wa_mensajes m2
                  where m2.telefono = d.telefono and m2.canal = 'creditos' and m2.autor = 'cliente'
                    and m2.enviado_en < d.enviado_en and m2.enviado_en > d.enviado_en - interval '6 hours'
                    and coalesce(trim(m2.texto), '') <> ''
                  order by m2.enviado_en desc limit 4) x),
      'fotos', (select count(*) from wa_mensajes m3
                 where m3.telefono = d.telefono and m3.canal = 'creditos' and m3.autor = 'cliente'
                   and m3.tipo in ('image','document') and m3.enviado_en < d.enviado_en and m3.enviado_en > d.enviado_en - interval '6 hours'),
      'm', v.marca, 'mp', v.por, 'me', v.en
    ) order by d.enviado_en desc), '[]'::jsonb)
    into r
    from d left join wa_conversaciones c on c.telefono = d.telefono
           left join wa_bot_revision v on v.mensaje_id = d.id;
  return jsonb_build_object('l', r);
end $$;

-- Marcar una decisión: 'correcto', 'reabrir' (el chat vuelve a Por filtrar) o null (quitar la marca)
create or replace function public.wa_bot_marcar(p_id bigint, p_marca text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_tel text; v_regla text; v_et text;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if p_marca is not null and p_marca not in ('correcto','reabrir') then raise exception 'Marca no válida'; end if;
  select m.telefono, private.wa_bot_regla(m.texto) into v_tel, v_regla
    from wa_mensajes m join wa_eventos e on e.id = m.evento_id
   where m.id = p_id and m.autor = 'bot' and m.canal = 'creditos'
     and (e.payload -> 'data') ? 'ref' and e.payload -> 'data' ->> 'origin' is null;
  if v_regla is null then raise exception 'No es una decisión del bot'; end if;
  if p_marca is null then
    delete from wa_bot_revision where mensaje_id = p_id;
    return jsonb_build_object('m', null);
  end if;
  insert into wa_bot_revision (mensaje_id, telefono, regla, marca, por, en)
  values (p_id, v_tel, v_regla, p_marca, auth.uid(), now())
  on conflict (mensaje_id) do update set marca = excluded.marca, por = excluded.por, en = excluded.en;
  if p_marca = 'reabrir' then
    update wa_conversaciones set etapa = 'filtro', no_aplica_motivo = null, pasado_por = null, pasado_en = null
     where telefono = v_tel and etapa in ('asesora','no_aplica','cerrado');
  end if;
  select etapa into v_et from wa_conversaciones where telefono = v_tel;
  return jsonb_build_object('m', p_marca, 'mp', auth.uid(), 'me', now(), 'et', v_et);
end $$;

revoke all on function public.wa_bot_revision(date, date) from public, anon;
revoke all on function public.wa_bot_marcar(bigint, text) from public, anon;
grant execute on function public.wa_bot_revision(date, date) to authenticated;
grant execute on function public.wa_bot_marcar(bigint, text) to authenticated;
revoke all on function private.wa_bot_regla(text) from public, anon;
