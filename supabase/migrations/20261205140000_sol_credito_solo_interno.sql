-- sol_credito() es SECURITY DEFINER y devuelve todas las solicitudes sin pasar por RLS.
-- Solo la usan funciones internas (estadisticas, reporte_tiempos, estadisticas_tiempos, mi_progreso,
-- rendimiento_personas), que corren como postgres y ya validan el rol. Nadie más debe poder llamarla.
revoke execute on function public.sol_credito() from public, anon, authenticated;
