-- Refinanciar se alimenta de las cargas diarias de Cobro (4-dic-2026, pedido de Somar): ya no hay que subir la lista de
-- préstamos y el reporte de cuotas dos veces. Cuando hay una carga de cobro más nueva que el último corte, se crea un corte
-- de Refinanciar con el mismo formato que los archivos (prestamos: c, t, f, cap, bal, dia, cart; cuotas: c, m, f, cap, i, bal,
-- mora, atr). Los días de atraso se calculan con la fecha de la carga. No reinicia las marcas de Aplica (eso queda en un botón).
-- Lo llaman la app al abrir Refinanciar y después de cada carga de cobro.
create or replace function public.refi_corte_sync()
returns jsonb language plpgsql security definer set search_path = public as $$
declare cq bigint; cp bigint; v_f date; v_por uuid; v_en timestamptz; v_key text; nid bigint;
begin
  if not tiene_rol('asesor', 'analista') then raise exception 'Sin permiso'; end if;
  select id, fecha, cargado_por into cq, v_f, v_por from cobro_cargas c where exists (select 1 from cobro_cuotas q where q.carga_id = c.id) order by fecha desc limit 1;
  select id into cp from cobro_cargas c where exists (select 1 from cobro_prestamos q where q.carga_id = c.id) order by fecha desc limit 1;
  if cq is null or cp is null then return jsonb_build_object('creado', false, 'motivo', 'sin cargas de cobro'); end if;
  v_key := cq || '/' || cp;
  select max(cargado_en) into v_en from cobro_cargas where id in (cq, cp);
  perform pg_advisory_xact_lock(hashtext('refi_corte_sync'));
  -- Ya existe el corte de estas cargas, o hay un corte (subido a mano) más nuevo que la carga de cobro
  if exists (select 1 from refi_cortes where archivos->>'cobro_key' = v_key and cargado_en >= v_en)
     or exists (select 1 from refi_cortes where cargado_en > v_en and coalesce(archivos->>'origen', '') <> 'cobro') then
    return jsonb_build_object('creado', false);
  end if;
  insert into refi_cortes (fecha_corte, archivos, prestamos, cuotas, cargado_por, cargado_en)
  values (v_f,
    jsonb_build_object('origen', 'cobro', 'cobro_key', v_key,
      'prestamos', 'Cobro: lista de préstamos del ' || to_char((select fecha from cobro_cargas where id = cp), 'DD/MM/YYYY'),
      'cuotas', 'Cobro: reporte de cuotas del ' || to_char(v_f, 'DD/MM/YYYY')),
    (select coalesce(jsonb_agg(jsonb_build_object('c', nombre, 't', tipo, 'f', fecha, 'cap', capital, 'bal', balance_capital,
              'dia', coalesce(dia_pago, ''), 'cart', coalesce(cartera_txt, '')) order by nombre, fecha), '[]'::jsonb)
       from cobro_prestamos where carga_id = cp),
    (select coalesce(jsonb_agg(jsonb_build_object('c', nombre, 'm', coalesce(modalidad, ''), 'f', fecha_cuota, 'cap', capital, 'i', interes,
              'bal', balance_total, 'mora', mora, 'atr', greatest(0, v_f - fecha_cuota)) order by nombre, fecha_cuota), '[]'::jsonb)
       from cobro_cuotas where carga_id = cq),
    v_por, now())
  returning id into nid;
  return jsonb_build_object('creado', true, 'id', nid, 'fecha', v_f);
end $$;
revoke all on function public.refi_corte_sync() from public, anon;
grant execute on function public.refi_corte_sync() to authenticated;
