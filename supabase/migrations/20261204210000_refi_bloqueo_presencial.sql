-- Refinanciar (4-dic-2026, regla de Somar): los clientes de las carteras Presencial, Mora Temprana y Tipo B están bloqueados para refinanciamiento y se
-- desbloquean 60 días después de regresar a Telefónica (parámetro refi_dias_presencial).
-- refi_presencial guarda, por cliente, el último día que se le vio en Presencial (ultima) y si sigue ahí (en_presencial).
-- Se alimenta de cada corte nuevo de Refinanciar (trigger en refi_cortes; los cortes salen de la carga diaria de Cobro).
-- Historial disponible desde el 28-nov-2026 (primera carga de cobro con todas las carteras; los cortes anteriores de
-- Refinanciar solo traían las carteras telefónicas).

create table if not exists public.refi_presencial (
  clave text primary key,
  nombre text,
  ultima date not null,              -- último día visto en Presencial
  en_presencial boolean not null default true,
  cartera_actual text,
  actualizado timestamptz not null default now()
);
alter table public.refi_presencial enable row level security;
drop policy if exists refi_pres_sel on public.refi_presencial;
create policy refi_pres_sel on public.refi_presencial for select to authenticated using ((select mi_rol()) is not null);

insert into public.parametros (clave, valor, descripcion)
select 'refi_dias_presencial', 60, 'Días después de salir de Presencial, Mora Temprana o Tipo B para volver a ofrecer refinanciamiento' where not exists (select 1 from public.parametros where clave = 'refi_dias_presencial');

-- p_prest: lista de préstamos [{c, cart}] de un día
create or replace function public._refi_presencial_aplicar(p_fecha date, p_prest jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  with x as (
    select _rf_key(e->>'c') k, min(e->>'c') nombre, bool_or(coalesce(e->>'cart', '') ~* '(presencial|mora temprana|tipo b)') pres,
           string_agg(distinct coalesce(e->>'cart', ''), ', ') cart
    from jsonb_array_elements(coalesce(p_prest, '[]'::jsonb)) e group by 1
  ), ins as (
    insert into refi_presencial as r (clave, nombre, ultima, en_presencial, cartera_actual, actualizado)
    select k, nombre, p_fecha, true, cart, now() from x where pres
    on conflict (clave) do update set ultima = greatest(r.ultima, excluded.ultima),
      en_presencial = case when excluded.ultima >= r.ultima then true else r.en_presencial end,
      cartera_actual = case when excluded.ultima >= r.ultima then excluded.cartera_actual else r.cartera_actual end,
      nombre = excluded.nombre, actualizado = now()
    returning 1
  )
  update refi_presencial r set en_presencial = false, cartera_actual = x.cart, actualizado = now()
  from x where r.clave = x.k and not x.pres and p_fecha > r.ultima;
end $$;
revoke all on function public._refi_presencial_aplicar(date, jsonb) from public, anon, authenticated;

create or replace function public._refi_presencial_trg()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform _refi_presencial_aplicar(new.fecha_corte, new.prestamos);
  return new;
end $$;
drop trigger if exists refi_presencial_trg on public.refi_cortes;
create trigger refi_presencial_trg after insert on public.refi_cortes for each row execute function public._refi_presencial_trg();

-- Historial: cargas diarias de cobro (desde el 28-nov) y cortes de Refinanciar, en orden de fecha
do $$
declare r record;
begin
  for r in
    select f, p from (
      select c.fecha f, (select jsonb_agg(jsonb_build_object('c', p.nombre, 'cart', p.cartera_txt)) from cobro_prestamos p where p.carga_id = c.id) p, 1 o
        from cobro_cargas c where exists (select 1 from cobro_prestamos p where p.carga_id = c.id)
      union all
      select fecha_corte, prestamos, 2 from refi_cortes
    ) z order by f, o
  loop
    perform _refi_presencial_aplicar(r.f, r.p);
  end loop;
end $$;

-- Ficha de cobro: además, situación de Presencial (para el aviso al mandar refinanciamiento)
create or replace function public.cobro_cliente(p_clave text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  return jsonb_build_object(
    'gestiones', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'en', g.creado_en, 'canal', g.canal, 'r', g.resultado, 'com', g.comentario,
                    'autor', (select nombre from perfiles where id = g.autor_id), 'dias', g.dias_atraso, 'saldo', g.saldo, 'pr', g.promesa_id,
                    'pm', g.pago_monto, 'pf', g.pago_fecha, 'pmo', g.pago_mora, 'pi', g.pago_interes, 'pc', g.pago_capital) order by g.creado_en desc), '[]')
                  from cobro_gestiones g where g.clave = p_clave),
    'promesas', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'en', p.creado_en, 'fecha', p.fecha, 'hora', p.hora, 'monto', p.monto, 'estado', p.estado,
                    'pagado', p.pagado, 'auto', p.auto, 'cerrada_en', p.cerrada_en, 'nota', p.nota_cierre, 'com', p.comentario,
                    'autor', (select nombre from perfiles where id = p.autor_id)) order by p.creado_en desc), '[]')
                 from cobro_promesas p where p.clave = p_clave),
    'pagos', (select coalesce(jsonb_agg(jsonb_build_object('f', fecha_pago, 'q', fecha_cuota, 'm', monto, 'i', interes, 'd', dias, 'c', completo) order by fecha_pago desc, fecha_cuota), '[]')
              from cobro_pagos where clave = p_clave),
    'nivelado', (select coalesce(jsonb_agg(jsonb_build_object('en', g.creado_en, 'r', g.resultado, 'nota', g.nota, 'autor', (select nombre from perfiles where id = g.autor_id)) order by g.creado_en desc), '[]')
                 from niv_gestiones g join niv_prestamos n on n.id = g.prestamo_id where n.clave = p_clave),
    'dni', (select s.dni from solicitudes s where _rf_key(s.nombre_cliente) = p_clave and nullif(trim(s.dni), '') is not null order by s.creado_en desc limit 1),
    'sols', (select coalesce(jsonb_agg(jsonb_build_object('codigo', s.codigo, 'tipo', s.tipo, 'estado', s.estado, 'en', s.creado_en) order by s.creado_en desc), '[]')
             from (select * from solicitudes s where _rf_key(s.nombre_cliente) = p_clave order by s.creado_en desc limit 5) s),
    'refi', (select jsonb_build_object('limite', r.limite, 'aplica', r.aplica, 'bloqueado', r.bloqueado, 'motivo', r.motivo_bloqueo, 'com', r.comentario)
             from refi_clientes r where r.clave = p_clave),
    'pres', (select jsonb_build_object('ultima', p.ultima, 'en', p.en_presencial,
               'hasta', p.ultima + coalesce((select valor from parametros where clave = 'refi_dias_presencial'), 60)::int)
             from refi_presencial p where p.clave = p_clave)
  );
end $$;
