-- Regla del 100% (propuesta de Somar, 26-dic-2026): pagos tardíos permitidos durante el límite actual para pasar del 80% al 100%.
-- La app usa 2 si la fila no existe; la fila permite cambiarlo desde Parámetros (actualizar_parametro solo actualiza filas que ya existen).
insert into public.parametros (clave, valor, descripcion)
select 'aum100_max_tardios', 2, 'Pagos tardíos permitidos durante el límite actual para pasar del 80% al 100%'
where not exists (select 1 from public.parametros where clave = 'aum100_max_tardios');
