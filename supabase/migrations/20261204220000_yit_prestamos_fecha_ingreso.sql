-- YIT (antes "Sistema actual"): listado de préstamos y fecha de ingreso desde el primer préstamo. Aplicada con yit_prestamos_fecha_ingreso:
-- * hist_fuentes 'actual' se llama YIT
-- * _cli_primer_prestamo(dni, nombre): fecha más antigua entre préstamos de YIT (clave del nombre) y Jarsoft (identidad o nombre)
-- * _cli_actual agrega primer_prestamo; hist_cargar en YIT respeta el código del préstamo y fija la clave del cliente
-- * buscar_cliente: fecha_ingreso = la más antigua entre la anotada en solicitudes y el primer préstamo; fecha_ingreso_de = origen
update public.hist_fuentes set nombre = 'YIT' where clave = 'actual';
