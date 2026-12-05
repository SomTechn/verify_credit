-- Edición total de la solicitud por el administrador (aplicada con admin_edicion_total):
-- * admin_editar_solicitud(p_id, p_cambios, p_motivo): valida mi_rol() = 'admin' en la base; actualiza cualquier columna de solicitudes
--   menos id, actualizado_en, estado_desde, cerrado_en, duracion_total_seg y duracion_total_habil_seg; registra evento edicion_admin
--   (y cambio_estado_admin si cambia el estado); pone app.sin_aviso = '1' para que private.push_evento no notifique.
-- * admin_guardar_ingresos(p_id, p_ingresos, p_motivo): reemplaza los ingresos (solo admin), con evento.
-- * private.push_evento: sale sin notificar si app.sin_aviso = '1'.
select 1;
