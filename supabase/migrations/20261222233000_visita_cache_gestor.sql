-- 22-dic-2026: al programar una visita se borra también la copia guardada (caché de 3 min) de Cobro del gestor presencial,
-- para que la próxima vez que su app pida los datos ya venga el cliente de la visita nueva. Antes solo se borraba la del que programa.
CREATE OR REPLACE FUNCTION public.cobro_visita_programar(p_clave text, p_gestor uuid, p_fecha date, p_hora time without time zone DEFAULT NULL::time without time zone, p_motivo text DEFAULT NULL::text, p_nota text DEFAULT NULL::text)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_nombre text; v_cart smallint; hoy date := _cobro_hoy(); r bigint;
begin
if not (_soy_gestor() or _cobro_todo()) then raise exception 'Sin permiso para programar visitas'; end if;
if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
if not exists (select 1 from perfiles where id = p_gestor and activo and rol <> 'gestor' and 'presencial' = any(coalesce(roles_extra, '{}'))) then
raise exception 'Elija el gestor presencial'; end if;
if p_fecha is null or p_fecha < hoy then raise exception 'La fecha de la visita debe ser de hoy en adelante'; end if;
if p_fecha > hoy + 30 then raise exception 'La visita no puede ser a más de 30 días'; end if;
if nullif(trim(coalesce(p_motivo, '')), '') is null then raise exception 'Elija el motivo de la visita'; end if;
select min(nombre), mode() within group (order by cartera_id) into v_nombre, v_cart from cobro_q_actual where clave = p_clave;
if v_nombre is null then
select nombre, cartera_id into v_nombre, v_cart from cobro_p_actual where clave = p_clave order by prestamo_id is null, fecha desc limit 1;
end if;
if v_nombre is null then
select nombre, cartera_id into v_nombre, v_cart from cobro_prestamos p join cobro_cargas c on c.id = p.carga_id where p.clave = p_clave order by c.fecha desc limit 1;
end if;
if v_nombre is null then raise exception 'Cliente no encontrado en los reportes de cobro'; end if;
update cobro_visitas set estado = 'reprogramada', cerrada_en = now(), cerrada_por = auth.uid(), nota_cierre = 'Reemplazada por otra visita'
where clave = p_clave and estado = 'pendiente';
insert into cobro_visitas (clave, nombre, cartera_id, gestor_id, fecha, hora, motivo, nota)
values (p_clave, v_nombre, v_cart, p_gestor, p_fecha, p_hora, trim(p_motivo), nullif(trim(coalesce(p_nota, '')), ''))
returning id into r;
delete from private.rpc_cache where fn in ('cobro_datos', 'cobro_extra', 'cobro_meta_diaria') and args = p_gestor::text;
return r;
end $function$;
