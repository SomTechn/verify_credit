-- ===== Esquema: columnas nuevas para importar el estado real de YIT =====
alter table public.clientes add column if not exists cod_yit text;
create unique index if not exists clientes_cod_yit_idx on public.clientes (cod_yit) where cod_yit is not null;

alter table public.prestamos add column if not exists notas text;
alter table public.prestamos add column if not exists saldo_capital numeric;
alter table public.prestamos add column if not exists saldo_cuotas numeric;
alter table public.prestamos add column if not exists saldo_mora numeric;
alter table public.prestamos add column if not exists saldo_total numeric;
alter table public.prestamos add column if not exists saldo_en date;
alter table public.prestamos add column if not exists origen text not null default 'propio';
do $$ begin
  alter table public.prestamos add constraint prestamos_origen_check check (origen in ('propio','importado_yit'));
exception when duplicate_object then null; end $$;

alter table public.prestamos_cuotas add column if not exists cap_pendiente numeric;
alter table public.prestamos_cuotas add column if not exists int_pendiente numeric;
alter table public.prestamos_cuotas add column if not exists mora numeric;

-- productos que faltan para cubrir todas las combinaciones reales
insert into public.productos_credito (nombre, modalidad, frecuencia, tasa, dias_tolerancia, activo)
select * from (values
  ('Nivelado semanal', 'nivelado', 'semanal', 10, 2, true),
  ('Solo interés quincenal', 'solo_interes', 'quincenal', 10, 3, true),
  ('Solo interés semanal', 'solo_interes', 'semanal', 10, 2, true)
) as v(nombre, modalidad, frecuencia, tasa, dias_tolerancia, activo)
where not exists (select 1 from public.productos_credito p where p.nombre = v.nombre);

-- ===== 1) Clientes: roster real desde hist_clientes (fuente='actual') =====
insert into public.clientes (dni, nombre, telefono, limite_credito, activo, notas, cod_yit)
select
  nullif(trim(coalesce(dni, dni_txt)), ''),
  nombre,
  nullif(trim(telefono), ''),
  coalesce(limite, 0),
  not coalesce(incobrable, false),
  nullif(trim(concat_ws('; ',
    case when bloqueado then 'Bloqueado en YIT' end,
    case when arreglo then 'Tiene arreglo de pago' end,
    case when rechazado then 'Rechazado' end,
    nullif(trim(nota), '')
  )), ''),
  cod
from public.hist_clientes
where fuente = 'actual';

-- ===== 2) Domicilios (la fuente actual no trae dirección; queda listo por si alguna futura carga sí trae) =====
insert into public.clientes_domicilios (cliente_id, tipo, direccion, ciudad, sector, referencia)
select c.id, 'casa', nullif(trim(h.direccion),''), nullif(trim(h.ciudad),''), nullif(trim(h.sector),''), nullif(trim(h.referencia),'')
from public.hist_clientes h
join public.clientes c on c.cod_yit = h.cod
where h.fuente = 'actual'
  and (nullif(trim(h.direccion),'') is not null or nullif(trim(h.ciudad),'') is not null or nullif(trim(h.sector),'') is not null);

-- ===== 3) Préstamos activos: saldo real desde cobro_prestamos (carga más reciente) =====
with ultima_carga as (select max(id) id from public.cobro_cargas),
     base as (
       select cp.*,
         case when cp.tipo like 'NIVELADO%' then 'nivelado' else 'solo_interes' end as modalidad_c,
         case when cp.tipo like '%QUINCENAL' then 'quincenal' when cp.tipo like '%MENSUAL' then 'mensual' when cp.tipo like '%SEMANAL' then 'semanal' else 'mensual' end as frecuencia_c
       from public.cobro_prestamos cp, ultima_carga
       where cp.carga_id = ultima_carga.id
     )
insert into public.prestamos (cliente_id, producto_id, modalidad, frecuencia, monto, tasa, plazo, fecha_desembolso, estado,
                               saldo_capital, saldo_cuotas, saldo_mora, saldo_total, saldo_en, origen, notas, creado_por)
select
  c.id,
  pc.id,
  b.modalidad_c, b.frecuencia_c,
  b.capital,
  pc.tasa,
  1,
  b.fecha,
  'activo',
  b.balance_capital, b.balance_cuotas, b.balance_mora, b.balance_total,
  current_date,
  'importado_yit',
  'Importado de YIT el ' || current_date || '. Saldo real (capital/mora); no se trajo el plan de cuotas futuras (no existe fuera de YIT). Tasa y plazo son aproximados del producto, no el contrato exacto.',
  null
from base b
join public.clientes c on c.cod_yit = b.clave
left join public.productos_credito pc on pc.modalidad = b.modalidad_c and pc.frecuencia = b.frecuencia_c and pc.activo;

-- ===== 4) Cuotas vencidas (mora) para préstamos de clientes con un solo préstamo activo =====
with ultima_carga as (select max(id) id from public.cobro_cargas),
     un_prestamo as (
       select clave from public.cobro_prestamos, ultima_carga where carga_id = ultima_carga.id group by clave having count(*) = 1
     ),
     cuotas_num as (
       select cc.clave, cc.fecha_cuota, cc.capital, cc.interes, cc.cap_pend, cc.int_pend, cc.mora,
         row_number() over (partition by cc.clave order by cc.fecha_cuota) as numero
       from public.cobro_cuotas cc, ultima_carga
       where cc.carga_id = ultima_carga.id and cc.cuenta and cc.clave in (select clave from un_prestamo)
     )
insert into public.prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota, cap_pendiente, int_pendiente, mora)
select p.id, cn.numero, cn.fecha_cuota, cn.capital, cn.interes, cn.capital + cn.interes, cn.cap_pend, cn.int_pend, cn.mora
from cuotas_num cn
join public.clientes c on c.cod_yit = cn.clave
join public.prestamos p on p.cliente_id = c.id and p.origen = 'importado_yit';
