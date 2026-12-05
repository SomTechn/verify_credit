-- Módulo Caja y bancos (núcleo financiero que reemplaza a YIT).
-- Prefijo cj_ para no chocar con las tablas caja_* de la app Mi Caja (flujo de efectivo).
-- Cuentas (Caja y bancos), catálogo de documentos contables de YIT, movimientos, cierres diarios y bitácora.
-- Los pagos de clientes (prestamos_abonos) y los desembolsos de préstamos propios generan su movimiento solos.
-- Por ahora solo el administrador ve y usa el módulo.

-- ---------------------------------------------------------------- tablas
create table if not exists public.cj_cuentas (
  id smallserial primary key,
  nombre text not null unique,
  orden int not null default 0,
  saldo_inicial numeric not null default 0,   -- saldo antes del primer movimiento registrado
  activa boolean not null default true,
  creado_en timestamptz not null default now()
);
insert into public.cj_cuentas (nombre, orden) values
  ('Caja', 1), ('BAC', 2), ('Ficohsa', 3), ('BAC Recuperación', 4), ('Atlántida', 5), ('Banpaís', 6), ('Banrural', 7)
on conflict (nombre) do nothing;

create table if not exists public.cj_documentos (
  codigo text primary key,
  nombre text not null,
  grupo text not null,
  tipo text not null check (tipo in ('ingreso','egreso','ambos','traslado')),
  automatico boolean not null default false,   -- lo genera el sistema (préstamos): no se registra a mano
  orden int not null default 0,
  activo boolean not null default true
);

create table if not exists public.cj_movimientos (
  id bigserial primary key,
  fecha date not null,
  cuenta_id smallint not null references public.cj_cuentas(id),
  documento text not null references public.cj_documentos(codigo) on update cascade,
  tipo text not null check (tipo in ('ingreso','egreso')),
  monto numeric not null check (monto > 0),
  descripcion text,
  cliente_id bigint references public.clientes(id),
  prestamo_id bigint references public.prestamos(id) on delete cascade,
  empleado_id uuid references public.pl_empleados(id),
  origen text not null default 'manual' check (origen in ('manual','pago','desembolso','migracion')),
  origen_id bigint,
  traslado_id uuid,                     -- los dos lados de un traslado entre cuentas comparten este id
  comprobante_path text, comprobante_mime text,
  es_prueba boolean not null default false,   -- movimientos de clientes de prueba: no suman
  conciliado boolean not null default false, conciliado_en timestamptz, conciliado_por uuid,
  anulado boolean not null default false, motivo_anulacion text, anulado_en timestamptz, anulado_por uuid,
  editado_en timestamptz, editado_por uuid,
  creado_por uuid default auth.uid(),
  creado_en timestamptz not null default now()
);
create index if not exists cj_mov_fecha_idx on public.cj_movimientos (fecha, cuenta_id, id);
create index if not exists cj_mov_traslado_idx on public.cj_movimientos (traslado_id) where traslado_id is not null;
create unique index if not exists cj_mov_origen_uq on public.cj_movimientos (origen, origen_id) where origen in ('pago','desembolso');

create table if not exists public.cj_cierres (
  id bigserial primary key,
  fecha date not null,
  cuenta_id smallint not null references public.cj_cuentas(id),
  saldo_sistema numeric not null,
  contado numeric,
  diferencia numeric not null default 0,
  nota text,
  cerrado_por uuid default auth.uid(),
  cerrado_en timestamptz not null default now(),
  unique (fecha, cuenta_id)
);

create table if not exists public.cj_bitacora (
  id bigserial primary key,
  mov_id bigint references public.cj_movimientos(id) on delete cascade,
  cuenta_id smallint, fecha date,
  accion text not null,
  antes jsonb, despues jsonb, motivo text,
  por uuid default auth.uid(),
  en timestamptz not null default now()
);
create index if not exists cj_bit_mov_idx on public.cj_bitacora (mov_id);

alter table public.cj_cuentas enable row level security;
alter table public.cj_documentos enable row level security;
alter table public.cj_movimientos enable row level security;
alter table public.cj_cierres enable row level security;
alter table public.cj_bitacora enable row level security;

-- ---------------------------------------------------------------- permisos
create or replace function public._cj_admin() returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select activo and rol = 'admin' from perfiles where id = auth.uid()), false)
$$;
drop policy if exists cj_mov_sel on public.cj_movimientos;
create policy cj_mov_sel on public.cj_movimientos for select to authenticated using (public._cj_admin());
drop policy if exists cj_cie_sel on public.cj_cierres;
create policy cj_cie_sel on public.cj_cierres for select to authenticated using (public._cj_admin());

-- ---------------------------------------------------------------- catálogo de documentos (tal como está en YIT)
insert into public.cj_documentos (codigo, nombre, grupo, tipo, automatico, orden) values
  ('AS','Adelanto de salario','Planilla','egreso',false,101), ('RAS','Pago de adelanto de salario','Planilla','ingreso',false,102),
  ('AC','Adelanto de comisiones','Planilla','egreso',false,103), ('RAC','Pago de adelanto de comisiones','Planilla','ingreso',false,104),
  ('OP','Otros gastos de planilla','Planilla','egreso',false,105), ('PPP','Pago de prestaciones laborales','Planilla','egreso',false,106),
  ('PPQ','Pago de planilla quincenal','Planilla','egreso',false,107), ('PCM','Comisiones y bonificaciones','Planilla','egreso',false,108),
  ('OIP','Otros ingresos de planilla','Planilla','ingreso',false,109), ('DAT','Deducción por ausencias o tardanzas','Planilla','ambos',false,110),
  ('DPC','Deducción por penalización clientes en mora','Planilla','ambos',false,111), ('DSE','Deducciones de salario por empleado','Planilla','ambos',false,112),
  ('PS','Pago de salario','Planilla','egreso',false,113),
  ('GAJ','Gastos de alimentación jornadas especiales','Gestión de personal','egreso',false,201), ('UNI','Uniformes','Gestión de personal','egreso',false,202),
  ('CAR','Elaboración de carnets','Gestión de personal','egreso',false,203), ('VIA','Viáticos autorizados','Gestión de personal','egreso',false,204),
  ('GRCE','Gasto por reuniones, capacitaciones y entrevistas','Gestión de personal','egreso',false,205),
  ('FBE','Festejos y beneficios colaboradores','Bonos','egreso',false,301), ('OB','Otros bonos','Bonos','egreso',false,302),
  ('AM','Apertura de mes','Bancos','ingreso',false,401), ('TFB','Traslado de fondos entre bancos','Bancos','traslado',false,402),
  ('IFB','Ingreso de fondos entre bancos','Bancos','traslado',false,403), ('SBE','Salida hacia bancos externos','Bancos','egreso',false,404),
  ('DDD','Depósito desconocido','Bancos','ingreso',false,405), ('GB','Cargos por servicios bancarios','Bancos','egreso',false,406),
  ('NI','Nueva inversión (de pasivos)','Inversiones','ingreso',false,501), ('NIC','Nueva inversión de capital (activos)','Inversiones','ingreso',false,502),
  ('AD','Adelanto de dividendos','Inversiones','egreso',false,503), ('ADE','Adelanto de dividendos empresarial','Inversiones','egreso',false,504),
  ('SC','Sobrantes de clientes','Otros movimientos','ingreso',false,601), ('SCI','Sobrantes de clientes (intereses)','Otros movimientos','ingreso',false,602),
  ('DSC','Devolución de sobrantes','Otros movimientos','egreso',false,603),
  ('VAE','Otros ingresos','Artículos / Otros ingresos','ingreso',false,701),
  ('NP','Nuevo préstamo','Préstamos','egreso',true,801), ('PP','Pago a préstamo','Préstamos','ingreso',true,802),
  ('PPR','Pago a préstamo con refinanciamiento','Préstamos','ingreso',true,803), ('PCR','Condonación por reestructuración','Préstamos','ambos',true,804),
  ('CC','Condonación de capital e intereses','Préstamos','ambos',true,805), ('CDI','Condonación por deuda incobrable','Préstamos','ambos',true,806),
  ('CR','Condonación por refinanciamiento','Préstamos','ambos',true,807), ('CA','Condonación por arreglo','Préstamos','ambos',true,808),
  ('DI','Descuento de intereses','Préstamos','ambos',true,809),
  ('GCVE','Combustible Ford Explorer','Transporte y movilización','egreso',false,901), ('MFE','Mantenimiento Ford Explorer','Transporte y movilización','egreso',false,902),
  ('CHC','Combustible Honda CRV 2009','Transporte y movilización','egreso',false,903), ('MHC','Mantenimiento Honda CRV 2009','Transporte y movilización','egreso',false,904),
  ('CTR','Combustible Toyota Rav4 2016','Transporte y movilización','egreso',false,905), ('MTR','Mantenimiento Toyota Rav4 2016','Transporte y movilización','egreso',false,906),
  ('CME','Combustible motocicleta empresa','Transporte y movilización','egreso',false,907), ('MME','Mantenimiento motocicleta empresa','Transporte y movilización','egreso',false,908),
  ('CCO','Combustible colaboradores','Transporte y movilización','egreso',false,909), ('GCT','Combustible de terceros','Transporte y movilización','egreso',false,910),
  ('TCO','Transporte colaboradores','Transporte y movilización','egreso',false,911), ('DP','Depreciación de vehículos colaboradores','Transporte y movilización','egreso',false,912),
  ('PEA','Peajes','Transporte y movilización','egreso',false,913), ('PRQ','Parqueos','Transporte y movilización','egreso',false,914),
  ('GR','Gastos de recuperación','Gastos de cobro y recuperación','egreso',false,1001), ('HRE','Honorarios de recuperación externa','Gastos de cobro y recuperación','egreso',false,1002),
  ('PYU','Papelería y útiles','Gastos administrativos','egreso',false,1101), ('GAL','Material de limpieza','Gastos administrativos','egreso',false,1102),
  ('AGP','Agua purificada','Gastos administrativos','egreso',false,1103), ('CIO','Café y otros insumos de oficina','Gastos administrativos','egreso',false,1104),
  ('OGA','Otros gastos administrativos','Gastos administrativos','egreso',false,1105),
  ('INT','Internet','Comunicaciones','egreso',false,1201), ('AT','Compra de teléfonos y accesorios','Comunicaciones','egreso',false,1202),
  ('RTE','Reparación de teléfonos','Comunicaciones','egreso',false,1203), ('PL','Telefonía móvil corporativa','Comunicaciones','egreso',false,1204),
  ('REC','Recargas telefónicas','Comunicaciones','egreso',false,1205), ('GO','Compra de chips','Comunicaciones','egreso',false,1206),
  ('GSS','Gastos de sistemas','Gastos tecnológicos','egreso',false,1301), ('DES','Desarrollo de sistema','Gastos tecnológicos','egreso',false,1302),
  ('MDS','Mantenimiento de sistema','Gastos tecnológicos','egreso',false,1303), ('MET','Mantenimiento de equipo tecnológico','Gastos tecnológicos','egreso',false,1304),
  ('GEC','Compra de equipo de cómputo menor','Gastos tecnológicos','egreso',false,1305),
  ('GL','Alquiler de local','Gastos de instalaciones','egreso',false,1401), ('ALB','Alquiler de bodega','Gastos de instalaciones','egreso',false,1402),
  ('BTA','Mantenimiento de oficinas','Gastos de instalaciones','egreso',false,1403), ('BE','Compra de mobiliario y equipo menor','Gastos de instalaciones','egreso',false,1404),
  ('ABE','Herramientas y equipo menor','Gastos de instalaciones','egreso',false,1405), ('GLL','Servicio de limpieza','Gastos de instalaciones','egreso',false,1406),
  ('GTL','Honorarios legales','Gastos legales y profesionales','egreso',false,1501), ('HCO','Honorarios contables','Gastos legales y profesionales','egreso',false,1502),
  ('PC','Auditorías externas','Gastos legales y profesionales','egreso',false,1503), ('APP','Servicios notariales','Gastos legales y profesionales','egreso',false,1504),
  ('GOE','Trámites gubernamentales','Gastos legales y profesionales','egreso',false,1505), ('GRAV','Gastos de representación','Gastos legales y profesionales','egreso',false,1506),
  ('MPF','Marketing y publicidad','Marketing y publicidad','egreso',false,1601), ('MOM','Producción de videos','Marketing y publicidad','egreso',false,1602),
  ('MPG','Diseño gráfico','Marketing y publicidad','egreso',false,1603), ('GAE','Honorarios de marketing','Marketing y publicidad','egreso',false,1604),
  ('GCP','Publicidad en redes sociales','Marketing y publicidad','egreso',false,1605), ('GMV','Viáticos de marketing','Marketing y publicidad','egreso',false,1606),
  ('MTP','Campañas promocionales','Marketing y publicidad','egreso',false,1607),
  ('RCO','Regalos corporativos','Atención al cliente','egreso',false,1701), ('SOR','Sorteos','Atención al cliente','egreso',false,1702),
  ('GC','Refrigerio para eventos','Atención al cliente','egreso',false,1703), ('EPP','Atención a clientes','Atención al cliente','egreso',false,1704),
  ('ISR','Impuestos sobre la renta','Impuestos y obligaciones','egreso',false,1801), ('IMU','Impuestos municipales','Impuestos y obligaciones','egreso',false,1802),
  ('GMAV','Matrículas','Impuestos y obligaciones','egreso',false,1803), ('POP','Permisos de operación','Impuestos y obligaciones','egreso',false,1804),
  ('OFI','Obligaciones fiscales','Impuestos y obligaciones','egreso',false,1805),
  ('FRC','Fraudes comprobados','Pérdidas','egreso',false,1901), ('PRB','Pérdidas por robo','Pérdidas','egreso',false,1902),
  ('FAL','Faltantes','Pérdidas','egreso',false,1903)
on conflict (codigo) do nothing;

