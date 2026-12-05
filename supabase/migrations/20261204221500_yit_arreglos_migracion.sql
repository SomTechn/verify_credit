-- YIT: un préstamo ARREGLO no cuenta si el cliente tiene un préstamo normal con la misma fecha o posterior
-- (intereses pendientes cargados como arreglo en la migración de Jarsoft a YIT, casi todos el 12-03-2025).
-- Aplicada con yit_arreglos_migracion: _hist_arreglo_vale(fuente, cliente, fecha); hist_buscar (n_arr y arreglo_no_cuenta por préstamo)
-- y hist_resumen la usan; hist_clientes.arreglo de YIT queda en false (el arreglo sale de los préstamos).
update public.hist_clientes set arreglo = false where fuente = 'actual' and arreglo;
