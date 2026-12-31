-- 29-dic-2026: la base (Micro) se quedó sin procesador al mediodía. Cambios para bajar la carga, sin cambiar resultados.

-- 1) _cobro_claves_tel (bandeja de cobro, comprobantes, respuesta al recordatorio en cada mensaje de cliente)
--    recorría toda la tabla de solicitudes por cada teléfono. Índice con la misma expresión que usa la función.
create index if not exists solicitudes_tel8 on public.solicitudes
  (right(regexp_replace(coalesce(telefono, ''), '\D', '', 'g'), 8));

-- 2) _cobro_cartera_cliente buscaba la clave en cada carga por separado.
create index if not exists cobro_cuotas_clave_idx on public.cobro_cuotas (clave, carga_id);
create index if not exists cobro_prestamos_clave_idx on public.cobro_prestamos (clave, carga_id);

-- 3) Bandeja de WhatsApp de créditos: cada equipo recargaba los ~1,900 chats completos cada 2 minutos.
--    Con cambiado_en la recarga de respaldo trae solo los chats que cambiaron.
alter table public.wa_conversaciones add column if not exists cambiado_en timestamptz not null default now();
create index if not exists wa_conversaciones_cambiado on public.wa_conversaciones (cambiado_en);

create or replace function private.wa_conv_cambiado() returns trigger
language plpgsql set search_path = '' as $$
begin new.cambiado_en := now(); return new; end $$;

drop trigger if exists wa_conv_cambiado on public.wa_conversaciones;
create trigger wa_conv_cambiado before insert or update on public.wa_conversaciones
  for each row execute function private.wa_conv_cambiado();
