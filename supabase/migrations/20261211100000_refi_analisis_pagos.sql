-- Refinanciar: análisis de comportamiento de pagos y monto aprobado por cliente (11-dic-2026)
alter table refi_clientes add column if not exists analisis jsonb;
-- refi_clientes_guard: el asesor tampoco puede cambiar el análisis (aplicado con apply_migration "refi_analisis_pagos")
