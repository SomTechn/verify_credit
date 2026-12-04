-- Históricos: solicitudes rechazadas (hojas por bloques donde el rechazo es el relleno rojo).
-- Agrega hist_clientes.rechazado; hist_cargar lo guarda, hist_buscar lo devuelve y lo cuenta como "malo",
-- hist_resumen cuenta los rechazados. (Las funciones completas se aplicaron con la migración historicos_rechazados.)
alter table public.hist_clientes add column if not exists rechazado boolean not null default false;
