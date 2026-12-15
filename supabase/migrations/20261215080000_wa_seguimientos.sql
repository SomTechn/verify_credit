-- Centro de atención, fase 3: seguimientos (pedido de Somar 15-dic-2026)
-- Regla: si el cliente no contesta, seguimiento 1 a las 2 horas hábiles del último mensaje nuestro; seguimiento 2 al día
-- hábil siguiente a las 9:00 a. m.; si después del segundo no contesta en 1 día hábil (8 h hábiles), el caso se cierra
-- solo como «Sin respuesta». Cuenta como seguimiento hecho el mensaje de una persona (no del bot) cuando ya tocaba.
-- Si el cliente escribe, los seguimientos automáticos se reinician. La asistente puede programar uno a mano (fecha y nota).

alter table public.wa_casos
  add column if not exists seg_en timestamptz,
  add column if not exists seg_n int not null default 0,
  add column if not exists seg_hecho_en timestamptz,
  add column if not exists seg_cierre_en timestamptz,
  add column if not exists seg_manual boolean not null default false,
  add column if not exists seg_nota text,
  add column if not exists seg_por uuid references perfiles(id) on delete set null;

-- Suma segundos hábiles a una fecha (pasos de 15 min)
create or replace function private.wa_habil_mas(t timestamptz, s int) returns timestamptz
language plpgsql stable set search_path = public as $$
declare x timestamptz := date_trunc('minute', t); acc int := 0; i int := 0;
begin
  while acc < s and i < 3000 loop
    if public.es_hora_laboral(x) then acc := acc + 900; end if;
    x := x + interval '15 minutes'; i := i + 1;
  end loop;
  return x;
end $$;

-- Siguiente día hábil a las 9:00 a. m. (hora de Honduras)
create or replace function private.wa_dia_sig(t timestamptz) returns timestamptz
language plpgsql stable set search_path = public as $$
declare d date := (t at time zone 'America/Tegucigalpa')::date; x timestamptz; i int := 0;
begin
  loop
    d := d + 1; i := i + 1;
    x := (d + time '09:00') at time zone 'America/Tegucigalpa';
    exit when public.es_hora_laboral(x) or i > 15;
  end loop;
  return x;
end $$;

-- Mensajes: el del cliente reinicia los seguimientos automáticos; el nuestro programa el primero o cuenta como hecho
create or replace function private.wa_caso_mensaje() returns trigger
language plpgsql security definer set search_path = public as $$
declare v bigint; k wa_casos; et text; n int;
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
  -- Seguimientos (solo chats en revisión de la asistente)
  select etapa into et from wa_conversaciones where telefono = new.telefono;
  if coalesce(et, 'filtro') <> 'filtro' then return null; end if;
  select * into k from wa_casos where id = v;
  if k.cerrado_en is not null then return null; end if;
  if new.autor = 'asesor' and k.seg_en is not null and k.seg_en <= new.enviado_en + interval '30 minutes' then
    n := k.seg_n + 1;
    update wa_casos set seg_n = n, seg_hecho_en = new.enviado_en, seg_manual = false, seg_nota = null, seg_por = new.enviado_por,
           seg_en = case when n < 2 then private.wa_dia_sig(new.enviado_en) end,
           seg_cierre_en = case when n >= 2 then private.wa_habil_mas(new.enviado_en, 8 * 3600) end
     where id = v;
  elsif k.seg_en is null and k.seg_n = 0 and k.seg_cierre_en is null then
    update wa_casos set seg_en = private.wa_habil_mas(new.enviado_en, 2 * 3600) where id = v;
  end if;
  return null;
end $$;

-- Al pasarlo, cerrarlo o marcar No aplica, se quitan los seguimientos
create or replace function private.wa_caso_etapa() returns trigger
language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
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
end $$;

-- Programar un seguimiento a mano (cliente dijo «mañana le mando», etc.)
create or replace function public.wa_programar_seguimiento(p_tel text, p_en timestamptz, p_nota text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if coalesce(mi_rol(), '') not in ('asistente','admin','analista','asesor') then raise exception 'Su rol no puede programar seguimientos'; end if;
  if p_en is null or p_en < now() - interval '5 minutes' then raise exception 'Elija una fecha y hora que no haya pasado'; end if;
  if p_en > now() + interval '30 days' then raise exception 'El seguimiento debe ser dentro de los próximos 30 días'; end if;
  v := private.wa_caso_actual(p_tel);
  if v is null then raise exception 'Conversación no encontrada'; end if;
  update wa_casos set seg_en = p_en, seg_manual = true, seg_nota = nullif(left(trim(coalesce(p_nota, '')), 300), ''),
         seg_por = auth.uid(), seg_cierre_en = null where id = v;
end $$;

-- Seguimientos de los chats abiertos: { telefono: { en, n, cierre_en, manual, nota } }
create or replace function public.wa_seg_lista() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not puede_ver_whatsapp() then return '{}'::jsonb; end if;
  return coalesce((select jsonb_object_agg(telefono, jsonb_build_object('en', seg_en, 'n', seg_n, 'cierre_en', seg_cierre_en,
                    'manual', seg_manual, 'nota', seg_nota, 'hecho_en', seg_hecho_en)) from (
    select distinct on (telefono) telefono, seg_en, seg_n, seg_cierre_en, seg_manual, seg_nota, seg_hecho_en, cerrado_en from wa_casos
     order by telefono, (cerrado_en is null) desc, inicio desc) x
    where cerrado_en is null and (seg_en is not null or seg_cierre_en is not null)), '{}'::jsonb);
end $$;

-- Cierre automático: hizo los 2 seguimientos y el cliente no contestó en 1 día hábil
create or replace function private.wa_seguimientos_tick() returns void
language plpgsql security definer set search_path = public as $$
declare k record;
begin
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

revoke all on function private.wa_habil_mas(timestamptz, int) from public, anon, authenticated;
revoke all on function private.wa_dia_sig(timestamptz) from public, anon, authenticated;
revoke all on function private.wa_seguimientos_tick() from public, anon, authenticated;
revoke all on function public.wa_programar_seguimiento(text, timestamptz, text) from public, anon;
revoke all on function public.wa_seg_lista() from public, anon;
grant execute on function public.wa_programar_seguimiento(text, timestamptz, text) to authenticated;
grant execute on function public.wa_seg_lista() to authenticated;

select cron.schedule('wa_seguimientos', '*/10 * * * *', 'select private.wa_seguimientos_tick()');

-- Respuestas rápidas para los seguimientos
insert into public.wa_respuestas (atajo, texto, orden, submotivo)
select v.atajo, v.texto, v.orden, null from (values
  ('seguimiento', 'Hola {cliente}, ¿pudo conseguir lo que le falta? Cuando lo tenga, envíemelo por aquí y seguimos con su solicitud.', 30),
  ('seguimiento2', 'Hola {cliente}, le escribo para saber si sigue interesado en su préstamo. Si desea continuar, envíeme lo que falta y con gusto le atiendo. Si no recibimos respuesta, cerraremos su solicitud por ahora; puede escribirnos de nuevo cuando guste.', 31)
) as v(atajo, texto, orden)
where not exists (select 1 from public.wa_respuestas r where r.atajo = v.atajo);
