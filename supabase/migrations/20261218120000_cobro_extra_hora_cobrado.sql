-- Imagen del ranking de gestores (pedido de Somar 18-dic-2026): cobro_extra devuelve en cada gestor 'en' = cuándo se pegó
-- lo cobrado del sistema general (cobro_cobrado.cargado_en), para mostrar la fecha y hora de la última actualización.
-- Solo agrega ese campo a private.cobro_extra_calc; el resto de la función queda igual.
do $$
declare d text := pg_get_functiondef('private.cobro_extra_calc()'::regprocedure);
        a text := '''usuario'', c.usuario_txt,';
begin
  if position('''en'', c.cargado_en' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'cobro_extra_calc cambió: revisar a mano'; end if;
  execute replace(d, a, a || ' ''en'', c.cargado_en,');
end $$;
-- Que el caché de cobro se recalcule con el campo nuevo
select nextval('private.cobro_ver');
