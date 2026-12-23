-- Cámbiate a nivelado (23-dic-2026): niv_crear_solicitud guarda plan_pago = 'insoluto' (migración nivelado_insoluto),
-- pero la restricción solo aceptaba 'nivelado' y 'solo_interes', y "Enviar a análisis" fallaba. Aplicada en la base con el sí de Somar.
alter table public.solicitudes drop constraint solicitudes_plan_pago_check;
alter table public.solicitudes add constraint solicitudes_plan_pago_check check (plan_pago = any (array['nivelado'::text,'solo_interes'::text,'insoluto'::text]));
