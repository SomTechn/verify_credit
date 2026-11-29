-- Dividir una zona con líneas: cada pedazo con nombre se guarda como sector.
-- Ciudad: los pedazos quedan como sectores de esa ciudad. Sector: se reemplaza por sus pedazos (en la misma ciudad).
create or replace function public.cobro_zona_dividir(p_zona bigint, p_piezas jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare z cobro_zonas; v_padre bigint; x jsonb; n int := 0; v_nombre text; m int;
begin
  if not tiene_rol('analista') then raise exception 'Solo el administrador o los analistas pueden dibujar zonas'; end if;
  select * into z from cobro_zonas where id = p_zona;
  if z.id is null then raise exception 'Zona no encontrada'; end if;
  if jsonb_typeof(p_piezas) <> 'array' or jsonb_array_length(p_piezas) = 0 then raise exception 'Ponga nombre al menos a un pedazo'; end if;
  v_padre := case when z.tipo = 'ciudad' then z.id else z.padre_id end;
  if z.tipo = 'sector' then delete from cobro_zonas where id = z.id; end if;
  for x in select * from jsonb_array_elements(p_piezas) loop
    v_nombre := nullif(trim(x->>'nombre'), '');
    if v_nombre is null then continue; end if;
    m := jsonb_array_length(x->'pol');
    if m < 3 or m > 400 then raise exception 'El pedazo % no es válido', v_nombre; end if;
    if exists (select 1 from jsonb_array_elements(x->'pol') p
               where (p->>0)::double precision not between 12 and 17 or (p->>1)::double precision not between -90 and -83) then
      raise exception 'El pedazo % tiene puntos fuera de Honduras', v_nombre;
    end if;
    if exists (select 1 from cobro_zonas where padre_id = v_padre and lower(nombre) = lower(v_nombre)) then
      raise exception 'Ya existe un sector llamado % en esta ciudad', v_nombre;
    end if;
    insert into cobro_zonas (tipo, nombre, padre_id, poligono, color) values ('sector', v_nombre, v_padre, x->'pol', nullif(x->>'color', ''));
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'Ponga nombre al menos a un pedazo'; end if;
  return n;
end $$;
grant execute on function public.cobro_zona_dividir(bigint, jsonb) to authenticated;
revoke execute on function public.cobro_zona_dividir(bigint, jsonb) from anon;
