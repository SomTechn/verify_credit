-- Lista de bloqueo del bot de créditos según «No aplica» (pedido de Somar 31-dic-2026). Parte 1: la cola y la llamada.
-- No cambia nada por sí sola: el disparador y el reloj se encienden en 20261231090100_wa_bot_lista_activar.sql.
create table if not exists public.wa_bot_lista_cola (
  id bigserial primary key,
  telefono text not null,
  creado_en timestamptz not null default now(),
  hecho_en timestamptz,
  intentos_error text
);
create index if not exists wa_bot_lista_cola_pend on public.wa_bot_lista_cola (id) where hecho_en is null;
alter table public.wa_bot_lista_cola enable row level security;
revoke all on public.wa_bot_lista_cola from anon, authenticated;

-- Llama a la función bot-lista (misma clave que usa el reloj del bot: bot_config.control_secreto)
create or replace function private.wa_bot_lista_llamar() returns void
language plpgsql security definer set search_path = public as $$
declare sec text;
begin
  select valor into sec from bot_config where clave = 'control_secreto';
  perform net.http_post(url := 'https://edmvfqelxsxevpmxgbav.supabase.co/functions/v1/bot-lista',
    body := jsonb_build_object('accion', 'procesar'),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-control-secreto', sec), timeout_milliseconds := 30000);
exception when others then raise warning 'wa_bot_lista_llamar: %', sqlerrm;
end $$;

-- Al entrar o salir de «No aplica» el número va a la cola
create or replace function private.wa_bot_lista_trg() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (coalesce(old.etapa, '') = 'no_aplica') <> (coalesce(new.etapa, '') = 'no_aplica') then
    insert into wa_bot_lista_cola (telefono) values (new.telefono);
    perform private.wa_bot_lista_llamar();
  end if;
  return null;
end $$;

-- Reintento: solo llama si hay pendientes de hace más de 1 minuto (si no, no hace nada)
create or replace function private.wa_bot_lista_tick() returns void
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from wa_bot_lista_cola where hecho_en is null and creado_en < now() - interval '1 minute') then
    perform private.wa_bot_lista_llamar();
  end if;
end $$;

revoke all on function private.wa_bot_lista_llamar() from public, anon, authenticated;
revoke all on function private.wa_bot_lista_trg() from public, anon, authenticated;
revoke all on function private.wa_bot_lista_tick() from public, anon, authenticated;
